import Foundation
import SwiftData

struct ReportValue: Identifiable {
    let id: Date
    let cents: Int
}

enum ReportPeriod: Hashable {
    case month, year

    var unit: Calendar.Component { self == .month ? .month : .year }
    var bucket: Calendar.Component { self == .month ? .day : .month }

    func start(of date: Date) -> Date {
        Calendar.current.dateInterval(of: unit, for: date)?.start ?? date
    }

    func contains(_ date: Date, in period: Date) -> Bool {
        Calendar.current.isDate(date, equalTo: period, toGranularity: unit)
    }

    func bills(in date: Date) -> FetchDescriptor<Bill> {
        guard let interval = Calendar.current.dateInterval(of: unit, for: date) else {
            return History.bills(from: date, until: date)
        }
        return History.bills(from: interval.start, until: interval.end)
    }

    func series(for date: Date, bills: [Bill]) -> [ReportValue] {
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: unit, for: date),
            let count = calendar.range(of: bucket, in: unit, for: date)?.count
        else { return [] }
        var totals = Array(repeating: 0, count: count)
        for bill in bills where bill.occurredAt >= interval.start && bill.occurredAt < interval.end {
            let index = calendar.component(bucket, from: bill.occurredAt) - 1
            if totals.indices.contains(index) { totals[index] += bill.cents }
        }
        return totals.indices.compactMap { index in
            guard let date = calendar.date(byAdding: bucket, value: index, to: interval.start) else { return nil }
            return ReportValue(id: date, cents: totals[index])
        }
    }
}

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

    static func recordedPeriods(_ bills: [Bill], period: ReportPeriod) -> [Date] {
        let calendar = Calendar.current
        var dates = Set<Date>()
        var recent: DateInterval?
        for bill in bills {
            if let recent, bill.occurredAt >= recent.start, bill.occurredAt < recent.end { continue }
            recent = calendar.dateInterval(of: period.unit, for: bill.occurredAt)
            if let recent { dates.insert(recent.start) }
        }
        return dates.sorted(by: >)
    }

    /// Load the full set of dates only while the period selector is presented.
    static func reportDates() -> FetchDescriptor<Bill> {
        var descriptor = FetchDescriptor<Bill>(sortBy: [SortDescriptor(\.occurredAt, order: .reverse)])
        descriptor.propertiesToFetch = [\.occurredAt]
        return descriptor
    }

    static func nearestBill(to date: Date, earlier: Bool, period: ReportPeriod = .month) -> FetchDescriptor<Bill> {
        let interval = Calendar.current.dateInterval(of: period.unit, for: date)
        let boundary = (earlier ? interval?.start : interval?.end) ?? date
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
