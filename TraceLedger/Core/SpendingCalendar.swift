import Foundation
import SwiftData

enum SpendingCalendar {
    /// A fully refunded day has a zero balance. An empty day has no entry.
    static func dailyTotals(_ bills: [Bill]) -> [Date: Int] {
        let calendar = Calendar.current
        return bills.reduce(into: [:]) { result, bill in
            result[calendar.startOfDay(for: bill.occurredAt), default: 0] += bill.cents
        }
    }

    static func monthCells(containing date: Date) -> [Date?] {
        let calendar = Calendar.current
        guard let first = calendar.dateInterval(of: .month, for: date)?.start,
            let days = calendar.range(of: .day, in: .month, for: first)
        else { return [] }
        // Match the Monday-first week in the ledger.
        let leading = (calendar.component(.weekday, from: first) + 5) % 7
        return Array(repeating: nil, count: leading) + days.map { first.addingDays($0 - 1) }
    }

    static func recordedMonths(_ bills: [Bill]) -> [Date] {
        let calendar = Calendar.current
        var months = Set<Date>()
        var recent: DateInterval?
        for bill in bills {
            if let recent, bill.occurredAt >= recent.start, bill.occurredAt < recent.end { continue }
            recent = calendar.dateInterval(of: .month, for: bill.occurredAt)
            if let recent { months.insert(recent.start) }
        }
        return months.sorted(by: >)
    }

    /// Load the full set of dates only while the month selector is presented.
    static func reportDates() -> FetchDescriptor<Bill> {
        var descriptor = FetchDescriptor<Bill>(sortBy: [SortDescriptor(\.occurredAt, order: .reverse)])
        descriptor.propertiesToFetch = [\.occurredAt]
        return descriptor
    }

    static func nearestBill(to month: Date, earlier: Bool) -> FetchDescriptor<Bill> {
        let interval = Calendar.current.dateInterval(of: .month, for: month)
        let boundary = (earlier ? interval?.start : interval?.end) ?? month
        let predicate: Predicate<Bill> =
            earlier
            ? #Predicate<Bill> { $0.occurredAt < boundary }
            : #Predicate<Bill> { $0.occurredAt >= boundary }
        var descriptor = FetchDescriptor<Bill>(
            predicate: predicate, sortBy: [SortDescriptor(\.occurredAt, order: earlier ? .reverse : .forward)])
        descriptor.fetchLimit = 1
        return descriptor
    }
}
