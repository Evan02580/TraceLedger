import Foundation
import SwiftData

enum RecordCleanup {
    enum Scope: Hashable {
        case all, bills, visits, positions

        var includesBills: Bool { self == .all || self == .bills }
        var includesPositions: Bool { self != .bills }
    }

    private static var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = .current
        return result
    }

    static func previousYear(from today: Date = .now) -> Int {
        calendar.component(.year, from: today) - 1
    }

    enum Range: Equatable {
        case all
        case month(Date)
        case before(Date)
        case days(Date, Date)

        static func year(_ number: Int) -> Self {
            let calendar = RecordCleanup.calendar
            guard (1...9999).contains(number),
                let first = calendar.date(from: DateComponents(year: number, month: 1, day: 1)),
                let last = calendar.date(from: DateComponents(year: number, month: 12, day: 31)),
                calendar.component(.year, from: last) == number
            else {
                // Invalid years must fail validation, never widen the deletion range.
                return .days(.distantFuture, .distantPast)
            }
            return .days(first, last)
        }

        fileprivate var isYear: Bool {
            guard case .days(let first, _) = self else { return false }
            return self == .year(RecordCleanup.calendar.component(.year, from: first))
        }

        fileprivate func interval() throws -> DateInterval? {
            let calendar = RecordCleanup.calendar
            switch self {
            case .all: return nil
            case .month(let date):
                guard let month = calendar.dateInterval(of: .month, for: date) else { throw Failure.invalidRange }
                return month
            case .before(let cutoff):
                let end = calendar.startOfDay(for: cutoff)
                guard end > .distantPast else { throw Failure.invalidRange }
                return DateInterval(start: .distantPast, end: end)
            case .days(let first, let last):
                let start = calendar.startOfDay(for: first)
                guard let end = calendar.dateInterval(of: .day, for: last)?.end, start < end else {
                    throw Failure.invalidRange
                }
                return DateInterval(start: start, end: end)
            }
        }
    }

    enum Failure: LocalizedError, Equatable {
        case invalidRange, changed, unsaved, exportOnly
        var errorDescription: String? {
            switch self {
            case .invalidRange: "请检查开始日期和结束日期。"
            case .changed: "记录已变化，本次没有删除。请重新核对，已导出的文件也需要重新生成。"
            case .unsaved: "还有未保存的修改，请先保存再清理。"
            case .exportOnly: "该导出范围不能直接删除。如需清理，请前往批量删除。"
            }
        }
    }

    // A bill owns its location, even when the payment and the fix fall on different days.
    fileprivate struct BillKey: Hashable {
        let id: PersistentIdentifier
        let linked: PersistentIdentifier?
    }

    struct Preview: Equatable {
        let range: Range
        let scope: Scope
        fileprivate let interval: DateInterval?
        fileprivate let bills: Set<BillKey>
        fileprivate let independent: Set<PersistentIdentifier>

        var billCount: Int { scope.includesBills ? bills.count : 0 }
        var linkedCount: Int { bills.count { $0.linked != nil } }
        var independentCount: Int { independent.count }
        var isEmpty: Bool { bills.isEmpty && independent.isEmpty }
    }

    struct Archive {
        let bills: JournalCSV
        let visits: JournalCSV
        fileprivate let preview: Preview
    }

    static func oneYearAgo(from today: Date = .now) -> Date {
        guard let day = calendar.date(byAdding: .year, value: -1, to: today) else { return .distantPast }
        return calendar.startOfDay(for: day)
    }

    @MainActor
    private struct Selection {
        let range: Range
        let scope: Scope
        let interval: DateInterval?
        let bills: [Bill]
        let independent: FetchDescriptor<Visit>?

        init(_ range: Range, scope: Scope, in context: ModelContext) throws {
            guard !context.hasChanges else { throw Failure.unsaved }
            self.range = range
            self.scope = scope
            interval = try range.interval()
            if scope == .visits {
                bills = []
            } else {
                var request = FetchDescriptor<Bill>()
                if let interval {
                    let start = interval.start
                    let end = interval.end
                    request.predicate = #Predicate { $0.occurredAt >= start && $0.occurredAt < end }
                }
                request.relationshipKeyPathsForPrefetching = [\Bill.visit]
                let selected = try context.fetch(request)
                bills = scope == .positions ? selected.filter { $0.visit != nil } : selected
            }
            if !scope.includesPositions {
                independent = nil
            } else if let interval {
                let start = interval.start
                let end = interval.end
                independent = FetchDescriptor<Visit>(
                    predicate: #Predicate { $0.bill == nil && $0.observedAt >= start && $0.observedAt < end })
            } else {
                independent = FetchDescriptor<Visit>(predicate: #Predicate { $0.bill == nil })
            }
        }

        func snapshot(_ ids: Set<PersistentIdentifier>) -> Preview {
            let keys = bills.map { BillKey(id: $0.persistentModelID, linked: $0.visit?.persistentModelID) }
            return Preview(range: range, scope: scope, interval: interval, bills: Set(keys), independent: ids)
        }
    }

    @MainActor static func preview(_ range: Range, scope: Scope, in context: ModelContext) throws -> Preview {
        let selection = try Selection(range, scope: scope, in: context)
        // Avoid loading every coordinate and title while adjusting the date picker.
        let ids = try selection.independent.map { try context.fetchIdentifiers($0) } ?? []
        return selection.snapshot(Set(ids))
    }

    @MainActor
    private struct Records {
        let preview: Preview
        let bills: [Bill]
        let independent: [Visit]

        init(_ preview: Preview, in context: ModelContext) throws {
            let selection = try Selection(preview.range, scope: preview.scope, in: context)
            let visits = try selection.independent.map { try context.fetch($0) } ?? []
            guard selection.snapshot(Set(visits.map(\.persistentModelID))) == preview else {
                throw Failure.changed
            }
            self.preview = preview
            bills = selection.bills
            independent = visits
        }

        // The same rows and tie-breaking order feed XLSX, CSV and the pre-deletion export check.
        var purchases: [Bill] {
            guard preview.scope.includesBills else { return [] }
            return bills.sorted {
                if $0.occurredAt == $1.occurredAt { return $0.id.uuidString < $1.id.uuidString }
                return $0.occurredAt < $1.occurredAt
            }
        }

        var locations: [Visit] {
            guard preview.scope.includesPositions else { return [] }
            return (independent + bills.compactMap(\.visit)).sorted {
                if $0.observedAt == $1.observedAt { return $0.id.uuidString < $1.id.uuidString }
                return $0.observedAt < $1.observedAt
            }
        }

        func archive(includePlaces: Bool = false) -> Archive {
            Archive(
                bills: JournalCSV(bills: purchases, places: preview.scope == .bills && includePlaces),
                visits: JournalCSV(visits: locations),
                preview: preview)
        }
    }

    @MainActor static func archive(
        _ preview: Preview, in context: ModelContext, includePlaces: Bool = false
    ) throws -> Archive {
        try Records(preview, in: context).archive(includePlaces: includePlaces)
    }

    @MainActor static func workbook(_ preview: Preview, in context: ModelContext) throws -> Data {
        let records = try Records(preview, in: context)
        return try JournalWorkbook.data(
            scope: preview.scope, bills: records.purchases, visits: records.locations)
    }

    @MainActor static func delete(
        _ preview: Preview, in context: ModelContext, matching archive: Archive? = nil
    ) throws {
        guard preview.scope != .positions else { throw Failure.exportOnly }
        if archive != nil && (preview.scope != .all || !preview.range.isYear) { throw Failure.exportOnly }
        let records = try Records(preview, in: context)
        if let archive {
            guard archive.preview == preview else { throw Failure.changed }
            let current = records.archive()
            guard current.bills.data == archive.bills.data, current.visits.data == archive.visits.data else {
                throw Failure.changed
            }
        }
        guard !preview.isEmpty else { return }

        // No suspension between checking the exact targets and committing the deletion.
        // Bill.visit cascades. Independent visits are the only locations deleted directly.
        for bill in records.bills { context.delete(bill) }
        for visit in records.independent { context.delete(visit) }
        try Ledger.commit(context)
    }
}
