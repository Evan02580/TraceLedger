import Foundation
import SwiftData

/// Use half-open intervals to exclude midnight of the following day and handle days of varying length.
enum History {
    static func visits(on day: Date) -> FetchDescriptor<Visit> {
        let start = Calendar.current.startOfDay(for: day)
        let end = start.addingDays(1)
        return FetchDescriptor(
            predicate: #Predicate<Visit> { $0.observedAt >= start && $0.observedAt < end },
            sortBy: [SortDescriptor(\.observedAt, order: .reverse)])
    }

    /// VisitTimeline sorts the visible day. Keep its two possible neighbors ready for a pan.
    static func visits(around day: Date) -> FetchDescriptor<Visit> {
        let midnight = Calendar.current.startOfDay(for: day)
        let start = midnight.addingDays(-1)
        let end = midnight.addingDays(2)
        return FetchDescriptor(predicate: #Predicate<Visit> { $0.observedAt >= start && $0.observedAt < end })
    }

    static func bills(inMonthOf day: Date, includeWeek: Bool = false) -> FetchDescriptor<Bill> {
        let calendar = Calendar.current
        guard let month = calendar.dateInterval(of: .month, for: day) else { return FetchDescriptor<Bill>() }
        // A week crossing the month boundary still needs dots for the adjoining days.
        let week = includeWeek ? day.week : []
        let start = min(month.start, calendar.startOfDay(for: week.first ?? day))
        let end = max(month.end, calendar.startOfDay(for: week.last ?? day).addingDays(1))
        return bills(from: start, until: end)
    }

    static func bills(from start: Date, until end: Date) -> FetchDescriptor<Bill> {
        FetchDescriptor(
            predicate: #Predicate<Bill> { $0.occurredAt >= start && $0.occurredAt < end },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse)])
    }

    static func bills(on day: Date) -> FetchDescriptor<Bill> {
        let start = Calendar.current.startOfDay(for: day)
        return bills(from: start, until: start.addingDays(1))
    }

    static func recentBills() -> FetchDescriptor<Bill> {
        var descriptor = FetchDescriptor<Bill>(sortBy: [SortDescriptor(\.occurredAt, order: .reverse)])
        descriptor.fetchLimit = 150
        return descriptor
    }
}

/// Link only a bill's own location. Nearby independent samples do not establish where a payment occurred.
enum DayEvent: Identifiable {
    case purchase(Bill)
    case location(Visit)

    var id: String {
        switch self {
        case .purchase(let bill): "b" + bill.id.uuidString
        case .location(let visit): "v" + visit.id.uuidString
        }
    }
    var time: Date {
        switch self {
        case .purchase(let bill): bill.occurredAt
        case .location(let visit): visit.observedAt
        }
    }

    static func together(_ bill: Bill, _ visit: Visit) -> Bool {
        Calendar.current.isDate(visit.observedAt, equalTo: bill.occurredAt, toGranularity: .minute)
            && bill.visit?.id == visit.id
    }

    static func timeline(bills: [Bill], visits: [Visit]) -> [DayEvent] {
        let merged = Set(
            bills.compactMap { bill -> UUID? in
                guard let visit = bill.visit, together(bill, visit) else { return nil }
                return visit.id
            })
        let other = visits.filter { !merged.contains($0.id) }.map(DayEvent.location)
        return (bills.map(DayEvent.purchase) + other).sorted {
            $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time
        }
    }
}

struct BillSearch {
    private let term: String
    private let dates: DateFormatter?
    private let checkPrice: Bool

    init(_ text: String) {
        let term = text.trimmed
        self.term = term
        checkPrice = !term.isEmpty && term.allSatisfy { $0.isNumber || $0 == "." }
        if !term.isEmpty && term.allSatisfy({ $0.isNumber || $0 == "/" }) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = "yyyy/M/d"
            dates = formatter
        } else {
            dates = nil
        }
    }

    func matches(_ bill: Bill) -> Bool {
        if term.isEmpty || bill.product.localizedCaseInsensitiveContains(term)
            || bill.kind.localizedCaseInsensitiveContains(term) || bill.note.localizedCaseInsensitiveContains(term)
        {
            return true
        }
        if checkPrice && Money.string(bill.cents, grouped: false).contains(term) { return true }
        if let dates, dates.string(from: bill.occurredAt).contains(term) { return true }
        return bill.visit?.title.localizedCaseInsensitiveContains(term) == true
    }
}
