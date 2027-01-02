import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

final class SpendingCalendarTests: XCTestCase {
    @MainActor func testPickerWindowIncludesBothAdjacentMonthsAndMovesWithTheSelection() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let december = try XCTUnwrap(ImportDate().parse("2023/12/01 00:00"))
        let january = try XCTUnwrap(ImportDate().parse("2024/01/31 23:59"))
        let february = try XCTUnwrap(ImportDate().parse("2024/02/29 00:00"))
        let march = february.addingDays(1)
        let times = [
            december.addingTimeInterval(-1), december, january, february, march.addingTimeInterval(-1), march,
        ]
        for time in times {
            try Ledger.save(.init(product: "早餐", amount: "3.25", time: time), in: context)
        }
        let saved = ModelContext(box)
        let first = try saved.fetch(SpendingCalendar.pickerBills(around: january))
        let totals = SpendingCalendar.dailyTotals(first)
        XCTAssertEqual(first.count, 4)
        XCTAssertEqual(totals[december], 325)
        XCTAssertEqual(totals[february], 650)
        XCTAssertNil(totals[march])
        let second = try saved.fetch(SpendingCalendar.pickerBills(around: february))
        XCTAssertEqual(second.count, 4)
        let shifted = SpendingCalendar.dailyTotals(second)
        XCTAssertEqual(shifted[march], 325)
        XCTAssertNil(shifted[december])
    }

    @MainActor func testWeekTotalsAcrossYearIncludeFullyRefundedDays() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let day = try XCTUnwrap(ImportDate().parse("2027/01/01 00:00"))
        let prior = day.addingTimeInterval(-1)
        try Ledger.save(.init(product: "年末", amount: "7", time: prior, refund: "7"), in: context)
        try Ledger.save(.init(product: "早餐", amount: "11", time: day, refund: "0.20"), in: context)
        try Ledger.save(
            .init(product: "夜宵", amount: "4.25", time: day.addingDays(1).addingTimeInterval(-1)), in: context)
        let rows = try context.fetch(History.bills(inMonthOf: day, includeWeek: true))
        let amounts = SpendingCalendar.dailyTotals(rows)
        XCTAssertEqual(amounts[day.addingDays(-1)], 0)
        XCTAssertEqual(amounts[day], 1505)
        XCTAssertNil(amounts[day.addingDays(1)])
    }

    @MainActor func testRecordedMonthNavigationSkipsGapsAndTracksDeletions() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let june = try XCTUnwrap(ImportDate().parse("2026/06/01 00:00"))
        let january = try XCTUnwrap(ImportDate().parse("2027/01/01 00:00"))
        let february = try XCTUnwrap(ImportDate().parse("2027/02/01 00:00"))
        for date in [june.addingDays(29), january, january.addingDays(30), february] {
            try Ledger.save(.init(product: "测试", amount: "10", time: date), in: context)
        }
        func months() throws -> [SpendingCalendar.RecordedPeriod] {
            SpendingCalendar.recordedPeriods(try context.fetch(SpendingCalendar.reportDates()), period: .month)
        }
        func nearest(_ earlier: Bool) throws -> Bill? {
            try context.fetch(SpendingCalendar.nearestBill(to: january.addingDays(15), earlier: earlier)).first
        }
        let choices = try months()
        XCTAssertEqual(choices.map(\.start), [february, january, june])
        XCTAssertEqual(choices.map(\.selection), [february, january.addingDays(30), june.addingDays(29)])
        XCTAssertEqual(try nearest(true)?.occurredAt, june.addingDays(29))
        XCTAssertEqual(try nearest(false)?.occurredAt, february)
        context.delete(try XCTUnwrap(nearest(false)))
        try Ledger.commit(context)
        XCTAssertNil(try nearest(false))
        XCTAssertEqual(try months().map(\.start), [january, june])
    }

    @MainActor func testYearRolloverMonthlyNetAndSkippedYears() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let first = try XCTUnwrap(ImportDate().parse("2024/01/01 00:00"))
        let leapDay = first.addingDays(59)
        let last = first.addingDays(366).addingTimeInterval(-1)
        let next = try XCTUnwrap(ImportDate().parse("2026/01/01 00:00"))
        for date in [first.addingTimeInterval(-1), first, leapDay, last, next] {
            try Ledger.save(.init(product: "早餐", amount: "10", time: date), in: context)
        }
        try Ledger.save(.init(product: "午餐", amount: "8", time: leapDay, refund: "2.50"), in: context)
        try Ledger.save(.init(product: "退单", amount: "2", time: first.addingDays(60), refund: "2"), in: context)
        let year = ReportPeriod.year
        let rows = try context.fetch(year.bills(in: leapDay))
        XCTAssertEqual(rows.count, 5)
        let series = year.series(for: leapDay, bills: rows)
        XCTAssertEqual(series.map(\.cents), [1000, 1550, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1000])
        XCTAssertEqual(series.last?.id.label("yyyy-MM-dd"), "2024-12-01")
        let days = ReportPeriod.month.series(
            for: leapDay, bills: try context.fetch(ReportPeriod.month.bills(in: leapDay)))
        XCTAssertEqual(days.count, 29)
        XCTAssertEqual(days.last?.cents, 1550)
        let dates = try context.fetch(SpendingCalendar.reportDates())
        XCTAssertEqual(year.series(for: leapDay, bills: dates).map(\.cents), series.map(\.cents))
        let choices = SpendingCalendar.recordedPeriods(dates, period: year)
        XCTAssertEqual(choices.map { $0.start.label("yyyy") }, ["2026", "2024", "2023"])
        XCTAssertEqual(choices.map(\.selection), [next, last, first.addingTimeInterval(-1)])
        let after = try context.fetch(SpendingCalendar.nearestBill(to: leapDay, earlier: false, period: year))
        let before = try context.fetch(SpendingCalendar.nearestBill(to: leapDay, earlier: true, period: year))
        XCTAssertEqual(after.first?.occurredAt, next)
        XCTAssertEqual(before.first?.occurredAt, first.addingTimeInterval(-1))
    }

    func testMonthCalendarUsesMondayAndHandlesLeapDay() throws {
        let leapDay = try XCTUnwrap(ImportDate().parse("2024/02/29 00:00"))
        let february = SpendingCalendar.monthCells(containing: leapDay)
        XCTAssertEqual(february.count, 32)
        XCTAssertEqual(february.prefix(while: { $0 == nil }).count, 3)
        XCTAssertEqual(february.compactMap { $0 }.last, leapDay)
        let monday = try XCTUnwrap(ImportDate().parse("2024/01/01 00:00"))
        let january = SpendingCalendar.monthCells(containing: monday)
        XCTAssertEqual(january.compactMap { $0 }.count, 31)
        XCTAssertEqual(january[0], monday)
        let sunday = try XCTUnwrap(ImportDate().parse("2026/11/01 00:00"))
        let november = SpendingCalendar.monthCells(containing: sunday)
        XCTAssertEqual(november.prefix(while: { $0 == nil }).count, 6)
        XCTAssertEqual(november.count, 36)
    }
}
