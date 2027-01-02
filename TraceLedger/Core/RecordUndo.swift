import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class RecordUndo {
    // Hold only values. SwiftData can invalidate the original models as soon as the delete commits.
    private struct BillValue: Equatable {
        let id: UUID
        let recordedAt: Date
        let kind: String
        let origin: String
        var draft: Draft

        init(_ bill: Bill) {
            id = bill.id
            recordedAt = bill.recordedAt
            kind = bill.kind
            origin = bill.origin
            draft = bill.draft
            draft.place = nil
        }
    }

    private struct VisitValue {
        let id: UUID
        let place: Place
        let origin: String

        init(_ visit: Visit) {
            id = visit.id
            place = visit.place
            origin = visit.origin
        }
    }

    private enum Deletion {
        case bill(BillValue, VisitValue?)
        case visit(VisitValue, owner: BillValue?)
    }

    private struct Entry {
        let deletion: Deletion
        let store: ObjectIdentifier
        let deadline: ContinuousClock.Instant
    }

    private enum Failure: LocalizedError {
        case expired, changed
        var errorDescription: String? {
            switch self {
            case .expired: "已超过 5 秒，无法撤销。"
            case .changed: "记录已变化，无法撤销。现有数据已保留。"
            }
        }
    }

    private var entries: [Entry] = []
    private let now: () -> ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
    }

    var message: String? {
        guard let entry = entries.last, now() < entry.deadline else { return nil }
        switch entry.deletion {
        case .bill: return "账单已删除"
        case .visit: return "位置记录已删除"
        }
    }

    func delete(_ bill: Bill, in context: ModelContext) throws {
        guard bill.modelContext === context, !bill.isDeleted else { throw LedgerError.missing }
        guard !context.hasChanges else { throw LedgerError.busy }
        let value = BillValue(bill)
        let linked = bill.visit.map(VisitValue.init)
        context.delete(bill)
        try Ledger.commit(context)
        remember(.bill(value, linked), in: context)
        ReceiptNotifications.clear(.bill(value.id))
        if let linked { ReceiptNotifications.clearVisit(linked.id) }
    }

    func delete(_ visit: Visit, in context: ModelContext) throws {
        guard visit.modelContext === context, !visit.isDeleted else { throw LedgerError.missing }
        guard !context.hasChanges else { throw LedgerError.busy }
        let value = VisitValue(visit)
        let owner = visit.bill.map(BillValue.init)
        context.delete(visit)
        try Ledger.commit(context)
        remember(.visit(value, owner: owner), in: context)
        ReceiptNotifications.clearVisit(value.id)
    }

    private func remember(_ deletion: Deletion, in context: ModelContext) {
        let deadline = now().advanced(by: .seconds(5))
        entries.append(Entry(deletion: deletion, store: ObjectIdentifier(context.container), deadline: deadline))
        Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            self?.discardExpired()
        }
    }

    private func discardExpired() {
        let instant = now()
        entries.removeAll { $0.deadline <= instant }
    }

    func undo(in context: ModelContext) throws {
        discardExpired()
        guard let entry = entries.last else { throw Failure.expired }
        guard entry.store == ObjectIdentifier(context.container) else { throw Failure.changed }
        guard !context.hasChanges else { throw LedgerError.busy }
        do {
            try restore(entry.deletion, in: context)
            try Ledger.commit(context)
            entries.removeLast()
        } catch Failure.changed {
            // A conflicting import must not overwrite a record or block earlier, unrelated undos.
            entries.removeLast()
            throw Failure.changed
        }
    }

    private func restore(_ deletion: Deletion, in context: ModelContext) throws {
        // Check both unique IDs before inserting anything to prevent SwiftData upserts.
        func checkVisit(_ id: UUID) throws {
            let query = FetchDescriptor<Visit>(predicate: #Predicate { $0.id == id })
            guard try context.fetchCount(query) == 0 else { throw Failure.changed }
        }
        func existingBill(_ id: UUID) throws -> Bill? {
            try context.fetch(FetchDescriptor<Bill>(predicate: #Predicate { $0.id == id })).first
        }
        let visit: VisitValue?
        let owner: Bill?
        switch deletion {
        case .bill(let bill, let linked):
            guard try existingBill(bill.id) == nil else { throw Failure.changed }
            if let linked { try checkVisit(linked.id) }
            let restored = try Ledger.stage(
                bill.draft, importedID: bill.id, recordedAt: bill.recordedAt, in: context)
            restored.kind = bill.kind
            restored.origin = bill.origin
            owner = restored
            visit = linked
        case .visit(let value, let original):
            try checkVisit(value.id)
            if let original {
                guard let bill = try existingBill(original.id), bill.visit == nil, BillValue(bill) == original
                else { throw Failure.changed }
                owner = bill
            } else {
                owner = nil
            }
            visit = value
        }
        if let visit {
            // Restore the exact sample without running live location deduplication.
            let restored = Visit(visit.place, source: Source(rawValue: visit.origin) ?? .manual)
            restored.id = visit.id
            restored.origin = visit.origin
            context.insert(restored)
            owner?.visit = restored
        }
    }
}
