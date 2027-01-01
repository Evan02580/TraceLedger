import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

final class RecordCleanupTests: XCTestCase {
    @MainActor func testMonthAndSingleTableScopesDoNotPermitArchiveDeletion() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let first = try XCTUnwrap(ImportDate().parse("2024/02/01 00:00"))
        let next = try XCTUnwrap(ImportDate().parse("2024/03/01 00:00"))
        let last = next.addingTimeInterval(-1)
        let point = Point(lng: 117.18, lat: 39.03)
        let early = Place(name: "二月定位", observedAt: last, device: point)
        let late = Place(name: "三月定位", observedAt: next, device: point)
        try Ledger.save(.init(product: "二月消费", amount: "15", time: last, place: late), in: context)
        try Ledger.save(.init(product: "三月消费", amount: "16", time: next, place: early), in: context)
        try Ledger.addVisit(
            Place(name: "上个月", observedAt: first.addingTimeInterval(-1)), source: .manual, in: context)
        try Ledger.addVisit(Place(name: "第一天", observedAt: first), source: .manual, in: context)
        let month = RecordCleanup.Range.month(last)
        let dual = try RecordCleanup.preview(month, scope: .all, in: context)
        XCTAssertEqual(dual.billCount, 1)
        XCTAssertEqual(dual.linkedCount, 1)
        XCTAssertEqual(dual.independentCount, 1)
        let both = try RecordCleanup.archive(dual, in: context, includePlaces: true)
        XCTAssertFalse(String(decoding: both.bills.data, as: UTF8.self).contains("三月定位"))
        XCTAssertThrowsError(try RecordCleanup.delete(dual, in: context, matching: both))

        let locations = try RecordCleanup.preview(month, scope: .positions, in: context)
        XCTAssertEqual(locations.billCount, 0)
        XCTAssertEqual(locations.linkedCount, 1)
        XCTAssertEqual(locations.independentCount, 1)
        let positions = try RecordCleanup.archive(locations, in: context)
        XCTAssertEqual(positions.visits.data, both.visits.data)
        let text = String(decoding: positions.visits.data, as: UTF8.self)
        XCTAssertTrue(text.contains("三月定位") && text.contains("第一天"))
        XCTAssertFalse(text.contains("二月定位") || text.contains("上个月") || text.contains("消费"))
        XCTAssertThrowsError(try RecordCleanup.delete(locations, in: context))

        let expenses = try RecordCleanup.preview(.year(2024), scope: .bills, in: context)
        let plain = try RecordCleanup.archive(expenses, in: context)
        let named = try RecordCleanup.archive(expenses, in: context, includePlaces: true)
        XCTAssertFalse(String(decoding: plain.bills.data, as: UTF8.self).contains("三月定位"))
        XCTAssertTrue(String(decoding: named.bills.data, as: UTF8.self).contains("三月定位"))
        XCTAssertThrowsError(try RecordCleanup.delete(expenses, in: context, matching: named))
        let all = try RecordCleanup.preview(.all, scope: .all, in: context)
        XCTAssertEqual(all.billCount, 2)
        XCTAssertEqual(all.linkedCount, 2)
        XCTAssertEqual(all.independentCount, 2)
    }

    @MainActor func testJanuaryArchiveCleansOnlyPreviousYearAndCanBeImported() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let start = try XCTUnwrap(ImportDate().parse("2026/01/01 00:00"))
        let now = try XCTUnwrap(ImportDate().parse("2027/01/01 00:00"))
        let last = now.addingTimeInterval(-1)
        let year = RecordCleanup.previousYear(from: now)
        XCTAssertEqual(year, 2026)
        XCTAssertEqual(RecordCleanup.previousYear(from: last), 2025)
        let early = Place(name: "旧地点", observedAt: last, device: Point(lng: 117.1, lat: 39.1))
        let late = Place(name: "跨年定位", observedAt: now, device: Point(lng: 117.2, lat: 39.2))
        try Ledger.save(.init(product: "前年", amount: "1", time: start.addingTimeInterval(-1)), in: context)
        try Ledger.save(.init(product: "元旦", amount: "2", time: start), in: context)
        let payment = try Ledger.save(
            .init(product: "年末", amount: "12", time: last, place: late, refund: "3"), in: context)
        try Ledger.save(.init(product: "今年", amount: "4", time: now, place: early), in: context)
        try Ledger.addVisit(early, source: .automatic, in: context)
        try Ledger.addVisit(late, source: .manual, in: context)

        let plan = try RecordCleanup.preview(.year(year), scope: .all, in: context)
        XCTAssertEqual(plan.billCount, 2)
        XCTAssertEqual(plan.linkedCount, 1)
        XCTAssertEqual(plan.independentCount, 1)
        let archive = try RecordCleanup.archive(plan, in: context)
        let restored = try Ledger.container(memory: true)
        for file in [archive.bills, archive.visits] {
            let tables = try TableFile.tables(data: file.data, fileExtension: "csv")
            let batch = try TableMapper.parse(tables, coordinates: .gps)
            let imported = try ImportPlan(batch, in: restored.mainContext)
            XCTAssertTrue(imported.issues.isEmpty)
            try imported.commit(in: restored.mainContext)
        }
        let bills = try restored.mainContext.fetch(FetchDescriptor<Bill>(sortBy: [SortDescriptor(\.occurredAt)]))
        XCTAssertEqual(bills.map(\.product), ["元旦", "年末"])
        XCTAssertEqual(bills.last?.id, payment.id)
        XCTAssertEqual(bills.last?.cents, 900)
        XCTAssertEqual(bills.last?.visit?.id, payment.visit?.id)
        XCTAssertEqual(bills.last?.visit?.place.device, late.device)
        let saved = try restored.mainContext.fetch(FetchDescriptor<Visit>())
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved.filter { $0.bill == nil }.map(\.title), ["旧地点"])

        try RecordCleanup.delete(plan, in: context, matching: archive)
        let retained = try context.fetch(FetchDescriptor<Bill>(sortBy: [SortDescriptor(\.occurredAt)]))
        XCTAssertEqual(retained.map(\.product), ["前年", "今年"])
        XCTAssertEqual(retained.last?.visit?.title, "旧地点")
        let remaining = try context.fetch(FetchDescriptor<Visit>())
        XCTAssertEqual(remaining.count, 2)
        XCTAssertEqual(remaining.filter { $0.bill == nil }.map(\.title), ["跨年定位"])
    }

    @MainActor func testLeapYearArchiveSortsTiesByID() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let leap = try XCTUnwrap(ImportDate().parse("2024/02/29 12:00"))
        let end = try XCTUnwrap(ImportDate().parse("2025/01/01 00:00"))
        for time in [end, end.addingTimeInterval(-0.5), leap, leap] {
            try Ledger.save(.init(product: "餐馆", amount: "22", time: time), in: context)
            try Ledger.addVisit(Place(name: "商场", observedAt: time), source: .manual, in: context)
        }
        let plan = try RecordCleanup.preview(.year(2024), scope: .all, in: context)
        XCTAssertEqual(plan.billCount, 3)
        XCTAssertEqual(plan.independentCount, 3)
        let archive = try RecordCleanup.archive(plan, in: context)
        let bills = try context.fetch(History.bills(on: leap)).sorted { $0.id.uuidString < $1.id.uuidString }
        let visits = try context.fetch(History.visits(on: leap)).sorted { $0.id.uuidString < $1.id.uuidString }
        let expectedBills = bills + (try context.fetch(History.bills(on: end.addingDays(-1))))
        let expectedVisits = visits + (try context.fetch(History.visits(on: end.addingDays(-1))))
        XCTAssertEqual(archive.bills.data, JournalCSV(bills: expectedBills, places: false).data)
        XCTAssertEqual(archive.visits.data, JournalCSV(visits: expectedVisits).data)
        XCTAssertThrowsError(try RecordCleanup.preview(.year(0), scope: .all, in: context))
    }

    @MainActor func testArchiveRejectsEditedContentAndStaleSelection() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let day = try XCTUnwrap(ImportDate().parse("2026/06/01 12:00"))
        let bill = try Ledger.save(.init(product: "苹果", amount: "6", time: day), in: context)
        try Ledger.addVisit(Place(name: "门口", observedAt: day), source: .automatic, in: context)
        let plan = try RecordCleanup.preview(.year(2026), scope: .all, in: context)
        let original = try RecordCleanup.archive(plan, in: context)
        bill.note = "导出后补写"
        try Ledger.commit(context)
        XCTAssertThrowsError(try RecordCleanup.delete(plan, in: context, matching: original)) {
            XCTAssertEqual($0 as? RecordCleanup.Failure, .changed)
        }
        let replacement = try RecordCleanup.archive(plan, in: context)
        let visit = try XCTUnwrap(context.fetch(FetchDescriptor<Visit>()).first)
        visit.title = "南门"
        try Ledger.commit(context)
        XCTAssertThrowsError(try RecordCleanup.delete(plan, in: context, matching: replacement)) {
            XCTAssertEqual($0 as? RecordCleanup.Failure, .changed)
        }
        try Ledger.addVisit(Place(name: "广场", observedAt: day), source: .manual, in: context)
        XCTAssertThrowsError(try RecordCleanup.archive(plan, in: context)) {
            XCTAssertEqual($0 as? RecordCleanup.Failure, .changed)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 2)
    }

    @MainActor func testKeepOneYearAndDeleteLinkedLocationByPaymentDate() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let today = try XCTUnwrap(ImportDate().parse("2025/02/28 16:30"))
        let cutoff = RecordCleanup.oneYearAgo(from: today)
        XCTAssertEqual(cutoff, try XCTUnwrap(ImportDate().parse("2024/02/28 00:00")))
        let old = cutoff.addingTimeInterval(-1)
        let point = Point(lng: 117.2, lat: 39.1)
        let early = Place(name: "北门", observedAt: old, device: point)
        let late = Place(name: "南门", observedAt: cutoff, device: point)
        try Ledger.save(.init(product: "旧账", amount: "8", time: old, place: late), in: context)
        try Ledger.save(.init(product: "新账", amount: "9", time: cutoff, place: early), in: context)
        try Ledger.addVisit(early, source: .imported, in: context)
        try Ledger.addVisit(late, source: .automatic, in: context)

        let preview = try RecordCleanup.preview(.before(cutoff.addingTimeInterval(60)), scope: .all, in: context)
        XCTAssertEqual(preview.billCount, 1)
        XCTAssertEqual(preview.linkedCount, 1)
        XCTAssertEqual(preview.independentCount, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 4)
        try RecordCleanup.delete(preview, in: context)

        let retained = try context.fetch(FetchDescriptor<Bill>())
        XCTAssertEqual(retained.map(\.product), ["新账"])
        XCTAssertEqual(retained.first?.visit?.title, "北门")
        let visits = try context.fetch(FetchDescriptor<Visit>())
        XCTAssertEqual(visits.count, 2)
        XCTAssertEqual(visits.filter { $0.bill == nil }.map(\.title), ["南门"])
        XCTAssertTrue(try RecordCleanup.preview(.before(cutoff), scope: .all, in: context).isEmpty)
    }

    @MainActor func testInclusiveDaysAndSeparateScopes() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let start = try XCTUnwrap(ImportDate().parse("2026/12/31 00:00"))
        let end = start.addingDays(2)
        let times = [start.addingTimeInterval(-1), start, end.addingTimeInterval(-0.5), end]
        for (i, time) in times.enumerated() {
            let place = Place(name: "车站 \(i)", observedAt: time)
            try Ledger.addVisit(place, source: .manual, in: context)
            try Ledger.save(.init(product: "店 \(i)", amount: "9", time: time, place: place), in: context)
        }
        let range = RecordCleanup.Range.days(start.addingTimeInterval(120), start.addingDays(1))
        let visits = try RecordCleanup.preview(range, scope: .visits, in: context)
        XCTAssertEqual(visits.independentCount, 2)
        XCTAssertEqual(visits.billCount + visits.linkedCount, 0)
        try RecordCleanup.delete(visits, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 4)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 6)

        try Ledger.addVisit(Place(name: "独立位置", observedAt: start), source: .shortcut, in: context)
        let bills = try RecordCleanup.preview(range, scope: .bills, in: context)
        XCTAssertEqual(bills.billCount, 2)
        XCTAssertEqual(bills.linkedCount, 2)
        XCTAssertEqual(bills.independentCount, 0)
        try RecordCleanup.delete(bills, in: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Bill>()).map(\.product).sorted(), ["店 0", "店 3"])
        XCTAssertEqual(try context.fetch(History.visits(on: start)).map(\.title), ["独立位置"])
        XCTAssertThrowsError(try RecordCleanup.preview(.days(end, start), scope: .all, in: context))
    }

    @MainActor func testDeclineStalePreviewEvenWhenCountsMatch() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let day = Date()
        let place = Place(name: "商场", observedAt: day)
        let bill = try Ledger.save(.init(product: "书", amount: "18", time: day, place: place), in: context)
        try Ledger.addVisit(place, source: .automatic, in: context)
        let range = RecordCleanup.Range.days(day, day)
        let first = try RecordCleanup.preview(range, scope: .all, in: context)
        let sample = try XCTUnwrap(context.fetch(History.visits(on: day)).first { $0.bill == nil })
        context.delete(sample)
        try Ledger.addVisit(place, source: .shortcut, in: context)
        XCTAssertThrowsError(try RecordCleanup.delete(first, in: context)) {
            XCTAssertEqual($0 as? RecordCleanup.Failure, .changed)
        }
        let second = try RecordCleanup.preview(range, scope: .all, in: context)
        var revised = bill.draft
        revised.place?.name = "书店"
        try Ledger.save(revised, editing: bill, in: context)
        XCTAssertThrowsError(try RecordCleanup.delete(second, in: context)) {
            XCTAssertEqual($0 as? RecordCleanup.Failure, .changed)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 2)
        XCTAssertEqual(bill.visit?.title, "书店")
    }

    @MainActor func testRejectPendingChangesWithoutDiscardingThem() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let bill = try Ledger.save(.init(product: "咖啡", amount: "18"), in: context)
        let preview = try RecordCleanup.preview(.before(Date().addingDays(1)), scope: .bills, in: context)
        bill.note = "正在编辑"
        XCTAssertThrowsError(try RecordCleanup.delete(preview, in: context)) {
            XCTAssertEqual($0 as? RecordCleanup.Failure, .unsaved)
        }
        XCTAssertTrue(context.hasChanges)
        XCTAssertFalse(bill.isDeleted)
        XCTAssertEqual(bill.note, "正在编辑")
    }
}
