import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

final class SpendingCalendarTests: XCTestCase {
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
        func months() throws -> [Date] {
            SpendingCalendar.recordedMonths(try context.fetch(SpendingCalendar.reportDates()))
        }
        func nearest(_ earlier: Bool) throws -> Bill? {
            try context.fetch(SpendingCalendar.nearestBill(to: january.addingDays(15), earlier: earlier)).first
        }
        XCTAssertEqual(try months(), [february, january, june])
        XCTAssertEqual(try nearest(true)?.occurredAt, june.addingDays(29))
        XCTAssertEqual(try nearest(false)?.occurredAt, february)
        context.delete(try XCTUnwrap(nearest(false)))
        try Ledger.commit(context)
        XCTAssertNil(try nearest(false))
        XCTAssertEqual(try months(), [january, june])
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
