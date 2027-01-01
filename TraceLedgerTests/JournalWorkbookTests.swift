import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

final class JournalWorkbookTests: XCTestCase {
    @MainActor func testDualWorkbookRestoresRefundAndCrossYearLocation() throws {
        let source = try Ledger.container(memory: true)
        let context = source.mainContext
        let time = try XCTUnwrap(ImportDate().parse("2026/12/31 23:59:59"))
        let point = Point(lng: 117.195612, lat: 39.112348)
        let delayed = Place(
            name: "南门 <A>", observedAt: time.addingTimeInterval(2), device: point, amap: point.forAMap,
            accuracy: 12, candidate: true)
        let bill = try Ledger.save(
            Draft(
                product: "=商户 & 门店", category: .market, amount: "24.50", time: time, note: "第一行\n第二行",
                source: .screenshot, place: delayed, refund: "3.25"), in: context)
        try Ledger.save(
            Draft(product: "全额退款", amount: "10", time: time.addingDays(-40), refund: "10"), in: context)
        try Ledger.addVisit(
            Place(name: "北门", observedAt: time.addingDays(-1), device: point, reusedName: true),
            source: .automatic, in: context)
        try Ledger.addVisit(Place(name: "次年独立位置", observedAt: time.addingDays(1)), source: .manual, in: context)

        let preview = try RecordCleanup.preview(.year(2026), scope: .all, in: context)
        let data = try RecordCleanup.workbook(preview, in: context)
        let tables = try TableFile.tables(data: data, fileExtension: "xlsx")
        XCTAssertEqual(tables.map(\.name), ["消费记录", "位置记录"])
        guard let bills = tables.first?.rows, let visits = tables.last?.rows,
            bills.count == 3, visits.count == 3
        else { return XCTFail("两张表均应有一行表头和两条记录") }
        XCTAssertEqual(Array(bills[0].cells.prefix(5)), ["时间", "类型", "金额", "消费产品", "月份"])
        XCTAssertEqual(Array(visits[0].cells.prefix(4)), ["时间", "经度", "纬度", "地址"])
        XCTAssertEqual(Array(bills[1].cells.dropFirst(2).prefix(3)), ["0.00", "全额退款", "2026-11"])
        XCTAssertEqual(Array(bills[2].cells.dropFirst().prefix(4)), ["超市", "21.25", "=商户 & 门店", "2026-12"])
        XCTAssertEqual(visits[1].cells[3], "北门")
        XCTAssertEqual(visits[2].cells[3], "南门 <A>")

        let batch = try TableMapper.parse(tables, coordinates: .amap)
        XCTAssertTrue(batch.issues.isEmpty)
        XCTAssertFalse(batch.needsCoordinates)
        let restored = try Ledger.container(memory: true)
        let target = restored.mainContext
        let plan = try ImportPlan(batch, in: target)
        XCTAssertEqual(plan.count, 4)
        try plan.commit(in: target)
        let purchases = try target.fetch(FetchDescriptor<Bill>(sortBy: [SortDescriptor(\.occurredAt)]))
        XCTAssertEqual(purchases.map(\.cents), [0, 2125])
        XCTAssertEqual(purchases.map(\.refunded), [1000, 325])
        let saved = try XCTUnwrap(purchases.last)
        XCTAssertEqual(saved.id, bill.id)
        XCTAssertEqual(saved.origin, bill.origin)
        XCTAssertEqual(saved.product, bill.product)
        XCTAssertEqual(saved.note, bill.note)
        XCTAssertEqual(saved.occurredAt, time)
        XCTAssertEqual(saved.visit?.id, bill.visit?.id)
        XCTAssertEqual(saved.visit?.place, delayed)
        let independent = try XCTUnwrap(target.fetch(FetchDescriptor<Visit>()).first { $0.bill == nil })
        XCTAssertTrue(independent.reusedName)
        XCTAssertEqual(independent.origin, Source.automatic.rawValue)
    }

    @MainActor func testSingleSheetPrivacyIncludesHiddenColumns() throws {
        let source = try Ledger.container(memory: true)
        let context = source.mainContext
        let day = try XCTUnwrap(ImportDate().parse("2026/07/03 09:48:01"))
        let place = Place(name: "私密地址", observedAt: day, device: Point(lng: 117.12345, lat: 39.12345))
        try Ledger.save(Draft(product: "私人消费", amount: "9", time: day, note: "私人备注", place: place), in: context)
        let range = RecordCleanup.Range.days(day, day)
        for scope in [RecordCleanup.Scope.bills, .positions] {
            let preview = try RecordCleanup.preview(range, scope: scope, in: context)
            let data = try RecordCleanup.workbook(preview, in: context)
            let tables = try TableFile.tables(data: data, fileExtension: "xlsx")
            XCTAssertEqual(tables.map(\.name), scope == .bills ? ["消费记录"] : ["位置记录"])
            let text = tables.flatMap(\.rows).flatMap(\.cells).joined(separator: "|")
            XCTAssertEqual(text.contains("私人消费"), scope == .bills)
            XCTAssertEqual(text.contains("私人备注"), scope == .bills)
            XCTAssertEqual(text.contains("私密地址"), scope == .positions)
            XCTAssertEqual(text.contains("117.12345"), scope == .positions)
        }
    }

    @MainActor func testEmptySheetStaysInDualExportAndStalePreviewIsRejected() throws {
        let source = try Ledger.container(memory: true)
        let context = source.mainContext
        try Ledger.save(Draft(product: "日用品", amount: "6"), in: context)
        let initial = try RecordCleanup.preview(.all, scope: .all, in: context)
        XCTAssertTrue(try RecordCleanup.preview(.all, scope: .positions, in: context).isEmpty)
        let data = try RecordCleanup.workbook(initial, in: context)
        let tables = try TableFile.tables(data: data, fileExtension: "xlsx")
        XCTAssertEqual(tables.map(\.name), ["消费记录", "位置记录"])
        XCTAssertEqual(tables.last?.rows.count, 1)
        try Ledger.addVisit(Place(name: "新纪录", observedAt: .now), source: .manual, in: context)
        XCTAssertThrowsError(try RecordCleanup.workbook(initial, in: context)) {
            XCTAssertEqual($0 as? RecordCleanup.Failure, .changed)
        }
    }
}
