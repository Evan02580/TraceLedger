import Foundation

enum Money {
    static func string(_ cents: Int, grouped: Bool = true) -> String {
        let whole = cents / 100
        let integer = grouped ? whole.formatted(.number.locale(Locale(identifier: "zh_CN"))) : String(whole)
        return integer + String(format: ".%02d", cents % 100)
    }
}

/// Only totals are shared. No individual transactions, places or merchant names leave the app.
struct WidgetLedger: Codable, Equatable {
    static let kind = "TraceLedgerToday"
    static let home = URL(string: "traceledger://home")!

    struct Totals: Codable, Equatable {
        var count = 0
        var cents = 0
    }
    struct Summary: Equatable {
        let count: Int
        let today: Int?
        let month: Int?
    }

    let masked: Bool
    let theme: LedgerTheme
    let appearance: LedgerAppearance
    private var days: [Date: Totals] = [:]
    private var months: [Date: Int] = [:]

    init(masked: Bool, theme: LedgerTheme, appearance: LedgerAppearance) {
        self.masked = masked
        self.theme = theme
        self.appearance = appearance
    }

    mutating func add(_ cents: Int, at date: Date, from today: Date, calendar: Calendar) {
        guard let month = calendar.dateInterval(of: .month, for: date), month.end > today else { return }
        if !masked { months[month.start, default: 0] += cents }
        let day = calendar.startOfDay(for: date)
        guard day >= today else { return }
        days[day, default: Totals()].count += 1
        if !masked { days[day, default: Totals()].cents += cents }
    }

    func summary(at date: Date, calendar: Calendar = .current) -> Summary {
        let day = days[calendar.startOfDay(for: date)] ?? Totals()
        let month = calendar.dateInterval(of: .month, for: date).flatMap { months[$0.start] } ?? 0
        return Summary(count: day.count, today: masked ? nil : day.cents, month: masked ? nil : month)
    }
}
