import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

final class HistoryTests: XCTestCase {
    @MainActor func testRecapKeepsDelayedAndUnrelatedLocationEventsSeparate() throws {
        let container = try Ledger.container(memory: true)
        let context = container.mainContext
        let noon = try XCTUnwrap(ImportDate().parse("2026/11/01 12:00"))
        let evening = noon.addingTimeInterval(6 * 3600)
        let point = Point(lng: 117.2, lat: 39.1)
        let near = Place(name: "商场", observedAt: noon.addingTimeInterval(25), device: point)
        let later = Place(name: "路口", observedAt: evening, device: point)
        let next = Place(name: "第二天", observedAt: noon.addingDays(1), device: point)
        let purchase = try Ledger.save(
            .init(product: "餐馆", amount: "78", time: noon, place: near, refund: "10"), in: context)
        try Ledger.addVisit(near, source: .automatic, in: context)
        let delayed = try Ledger.save(
            .init(product: "蛋糕", amount: "16", time: noon.addingTimeInterval(300), place: later), in: context)
        let overnight = try Ledger.save(
            .init(product: "咖啡", amount: "12", time: evening.addingTimeInterval(120), place: next), in: context)
        let cash = try Ledger.save(
            .init(product: "书店", amount: "28", time: noon.addingTimeInterval(-300)), in: context)
        let independent = try XCTUnwrap(context.fetch(History.visits(on: noon)).first(where: { $0.bill == nil }))
        let events = DayEvent.timeline(
            bills: try context.fetch(History.bills(on: noon)), visits: try context.fetch(History.visits(on: noon)))
        let expected: [DayEvent] = [
            .purchase(cash), .purchase(purchase), .location(independent), .purchase(delayed),
            .location(try XCTUnwrap(delayed.visit)), .purchase(overnight),
        ]
        XCTAssertEqual(events.map(\.id), expected.map(\.id))
        XCTAssertTrue(DayEvent.together(purchase, try XCTUnwrap(purchase.visit)))
        XCTAssertFalse(DayEvent.together(purchase, independent))
        XCTAssertFalse(DayEvent.together(delayed, try XCTUnwrap(delayed.visit)))
        let tomorrow = DayEvent.timeline(
            bills: [], visits: try context.fetch(History.visits(on: noon.addingDays(1))))
        XCTAssertEqual(tomorrow.map(\.time), [next.observedAt])
        XCTAssertEqual(purchase.cents, 6800)
    }

    @MainActor func testDayAndWeekAcrossMonthBoundary() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let start = try XCTUnwrap(ImportDate().parse("2026-11-01 00:00"))
        let times = [
            start.addingDays(-8), start.addingTimeInterval(-1), start, start.addingDays(1).addingTimeInterval(-1),
            start.addingDays(1), start.addingDays(30),
        ]
        for (n, time) in times.enumerated() {
            try Ledger.addVisit(Place(name: "地点 \(n)", observedAt: time), source: .manual, in: context)
            try Ledger.save(.init(product: "商户 \(n)", amount: "1.50", time: time), in: context)
        }
        XCTAssertEqual(try context.fetch(History.visits(on: start)).map(\.title), ["地点 3", "地点 2"])
        let window = try context.fetch(History.visits(around: start))
        XCTAssertEqual(window.count, 4)
        XCTAssertEqual(VisitTimeline(window, on: start.addingDays(-1)).visits.map(\.title), ["地点 1"])
        XCTAssertEqual(VisitTimeline(window, on: start).visits.map(\.title), ["地点 3", "地点 2"])
        XCTAssertEqual(VisitTimeline(window, on: start.addingDays(1)).visits.map(\.title), ["地点 4"])
        XCTAssertEqual(try context.fetch(History.bills(inMonthOf: start)).map(\.product), ["商户 4", "商户 3", "商户 2"])
        let month = try context.fetch(History.bills(inMonthOf: start))
        let firstDay = JournalBills(month: month, day: start)
        XCTAssertEqual(firstDay.items.map(\.product), ["商户 3", "商户 2"])
        XCTAssertEqual(firstDay.total, 300)
        XCTAssertEqual(firstDay.monthTotal, 450)
        XCTAssertEqual(firstDay.neighbors(on: start.addingDays(1)).map(\.product), ["商户 4"])
        let secondDay = JournalBills(month: month, day: start.addingDays(1))
        XCTAssertEqual(secondDay.neighbors(on: start).map(\.id), firstDay.items.map(\.id))
        XCTAssertEqual(secondDay.total, 150)
        XCTAssertTrue(secondDay.neighbors(on: start.addingDays(2)).isEmpty)
        XCTAssertEqual(
            try context.fetch(History.bills(inMonthOf: start, includeWeek: true)).map(\.product),
            ["商户 4", "商户 3", "商户 2", "商户 1"])
        let last = start.addingDays(29)
        XCTAssertEqual(
            try context.fetch(History.bills(inMonthOf: last, includeWeek: true)).map(\.product),
            ["商户 5", "商户 4", "商户 3", "商户 2"])
    }

    @MainActor func testOldReceiptDuplicateIsFoundOutsideFavorites() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let start = try XCTUnwrap(ImportDate().parse("2025/12/31 23:59"))
        let old = Draft(
            product: "Cafe", category: .food, amount: "27.80", time: start, note: "外带",
            place: Place(name: "北门", observedAt: start))
        let bill = try Ledger.save(old, in: context)
        for i in 1...155 {
            _ = try Ledger.stage(
                .init(product: "小店 \(i)", amount: "5.20", time: start.addingTimeInterval(TimeInterval(60 * i))),
                in: context)
        }
        try Ledger.commit(context)
        let recent = try context.fetch(History.recentBills())
        XCTAssertEqual(recent.count, 150)
        XCTAssertFalse(recent.contains { $0.id == bill.id })
        var copy = old
        copy.time = start.addingTimeInterval(59.5)
        XCTAssertTrue(try Ledger.duplicate(copy, in: context, except: nil))
        XCTAssertFalse(try Ledger.duplicate(copy, in: context, except: bill.id))
        copy.time = start.addingTimeInterval(60)
        XCTAssertFalse(try Ledger.duplicate(copy, in: context, except: nil))
        for term in ["", "  cafe ", "外带", "北门", "2025/12/31", "餐饮", "27.8"] {
            XCTAssertTrue(BillSearch(term).matches(bill), term)
        }
        XCTAssertFalse(BillSearch("12/30").matches(bill))
    }

    @MainActor func testBackgroundImportAttachesToExistingBillAndRejectsStalePlan() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let bill = try Ledger.save(.init(product: "车站", amount: "3.00"), in: context)
        let text = """
            定位时间,经度,纬度,地点,关联账单ID
            2026/5/10 12:00,117.2,39.1,东门,\(bill.id)
            """
        let tables = try TableFile.tables(data: Data(text.utf8), fileExtension: "csv")
        XCTAssertNil(bill.visit)
        let preview = try await ImportPlan.prepare(tables, coordinates: .gps, in: box)
        XCTAssertEqual(preview.count, 1)
        XCTAssertNil(bill.visit)
        try await preview.write(in: box)
        let locations = try context.fetch(FetchDescriptor<Visit>())
        XCTAssertEqual(locations.count, 1)
        XCTAssertEqual(locations.first?.bill?.id, bill.id)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Bill>()).first?.visit?.title, "东门")
        do {
            try await preview.write(in: box)
            XCTFail("不能重复提交过期预览")
        } catch TableError.changed {}
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 1)
    }
}
