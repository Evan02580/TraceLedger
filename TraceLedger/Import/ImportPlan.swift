import Foundation
import SwiftData

private struct BillIdentity: Hashable {
    let minute: Int
    let merchant: String
    let paid: Int
    init(time: Date, product: String, gross: Int) {
        minute = Int(time.timeIntervalSince1970 / 60)
        merchant = product.trimmed.lowercased()
        paid = gross
    }
}

private struct VisitIdentity: Hashable {
    let second: Int
    let value: String
    init(_ place: Place) {
        second = Int(place.observedAt.timeIntervalSince1970.rounded(.down))
        value = place.device?.pair ?? place.name.trimmed.lowercased()
    }
}

struct ImportPlan: Sendable {
    var bills: [BillInput] = []
    var visits: [PlaceInput] = []
    private(set) var duplicateRows: [ImportIssue] = []
    var duplicates: Int { duplicateRows.count }
    var issues: [ImportIssue]
    var ignored: [String]
    var needsCoordinates: Bool
    var count: Int { bills.count + visits.count }
    private(set) var total = 0

    // All managed objects stay inside one synchronous operation. Only plain values cross executors.
    private static func background<Result: Sendable>(
        in container: ModelContainer,
        _ operation: @escaping @Sendable (ModelContext) throws -> Result
    ) async throws -> Result {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let context = ModelContext(container)
            context.autosaveEnabled = false
            return try operation(context)
        }
        return try await withTaskCancellationHandler(
            operation: { try await worker.value }, onCancel: { worker.cancel() })
    }

    static func prepare(
        _ tables: [ImportTable], coordinates: CoordinateSystem, in container: ModelContainer
    )
        async throws -> Self
    {
        try await background(in: container) { context in
            let batch = try TableMapper.parse(tables, coordinates: coordinates)
            return try Self(batch, in: context)
        }
    }

    func write(in container: ModelContainer) async throws {
        try await Self.background(in: container) { context in try commit(in: context) }
    }

    init(_ batch: ImportBatch, in context: ModelContext) throws {
        issues = batch.issues
        ignored = batch.ignored
        needsCoordinates = batch.needsCoordinates
        let needsLinks = batch.visits.contains { $0.billID != nil }
        let storedBills = batch.bills.isEmpty && !needsLinks ? [] : try context.fetch(FetchDescriptor<Bill>())
        let storedVisits = batch.visits.isEmpty ? [] : try context.fetch(FetchDescriptor<Visit>())
        var ids = Set(storedBills.map(\.id))
        var spotIDs = Set(storedVisits.map(\.id))
        var billKeys = Set(
            storedBills.map {
                BillIdentity(time: $0.occurredAt, product: $0.product, gross: $0.cents + $0.refunded)
            })
        var visitKeys = Set(storedVisits.filter { $0.bill == nil }.map { VisitIdentity($0.place) })
        var linked = [UUID: Place]()
        if needsLinks {
            for bill in storedBills { linked[bill.id] = bill.visit?.place }
        }
        try Task.checkCancellation()
        for item in batch.bills {
            try Task.checkCancellation()
            let key = BillIdentity(
                time: item.draft.time, product: item.draft.product, gross: Money.cents(item.draft.amount) ?? 0)
            let repeats = item.uuid.map(ids.contains) ?? billKeys.contains(key)
            guard !repeats else {
                duplicateRows.append(
                    item.uuid != nil
                        ? item.row.issue("已有相同 ID 的账单", .uuid)
                        : item.row.issue("同一分钟内已有商户和原支付金额相同的账单", .time, .object, .amount))
                continue
            }
            bills.append(item)
            total += item.draft.cents ?? 0
            billKeys.insert(key)
            if let id = item.uuid {
                ids.insert(id)
                linked[id] = item.draft.place
            }
        }
        for item in batch.visits {
            try Task.checkCancellation()
            let key = VisitIdentity(item.place)
            if let id = item.uuid, spotIDs.contains(id) {
                duplicateRows.append(item.row.issue("已有相同 ID 的位置记录", .uuid))
                continue
            }
            if let parent = item.billID {
                guard ids.contains(parent) else {
                    issues.append(item.row.issue("请先导入对应的账单，再导入其关联位置", .relatedID))
                    continue
                }
                if let existing = linked[parent] {
                    if existing.device != nil || item.place.device == nil {
                        duplicateRows.append(item.row.issue("这笔账单已有位置记录", .relatedID, .name))
                        continue
                    }
                    if !existing.name.isEmpty && existing.name != item.place.name {
                        issues.append(item.row.issue("该账单已有不同的地点，已保留原记录", .relatedID, .name))
                        continue
                    }
                }
                linked[parent] = item.place
            } else {
                guard !visitKeys.contains(key) else {
                    duplicateRows.append(
                        item.place.device == nil
                            ? item.row.issue("同一秒内已有同名地点", .time, .name)
                            : item.row.issue("同一秒内已有相同坐标", .time, .lng, .lat))
                    continue
                }
                visitKeys.insert(key)
            }
            visits.append(item)
            if let id = item.uuid { spotIDs.insert(id) }
        }
    }

    func commit(in context: ModelContext) throws {
        // Location sampling can add rows between preview and confirmation.
        let current = try ImportPlan(ImportBatch(bills: bills, visits: visits), in: context)
        guard current.count == count && count > 0 else { throw TableError.changed }
        do {
            var byID: [UUID: Bill] = [:]
            if visits.contains(where: { $0.billID != nil }) {
                for bill in try context.fetch(FetchDescriptor<Bill>()) { byID[bill.id] = bill }
            }
            for item in bills {
                try Task.checkCancellation()
                let bill = try Ledger.stage(
                    item.draft, importedID: item.uuid, recordedAt: item.recorded, in: context)
                byID[bill.id] = bill
            }
            for item in visits {
                try Task.checkCancellation()
                let visit = Visit(item.place, source: item.billID == nil ? item.source : .expense)
                if let uuid = item.uuid { visit.id = uuid }
                context.insert(visit)
                if let parent = item.billID {
                    guard let bill = byID[parent] else { throw TableError.changed }
                    if let old = bill.visit {
                        bill.visit = nil
                        context.delete(old)
                    }
                    bill.visit = visit
                }
            }
            try Task.checkCancellation()
            try Ledger.commit(context)
        } catch {
            context.rollback()
            throw error
        }
    }
}
