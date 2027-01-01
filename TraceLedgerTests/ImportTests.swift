import SwiftData
import XCTest

@testable import TraceLedger

final class ImportTests: XCTestCase {
    private func convert(
        _ text: String, ext: String = "csv", system: CoordinateSystem = .amap
    ) throws -> ImportBatch {
        try TableMapper.parse(TableFile.tables(data: Data(text.utf8), fileExtension: ext), coordinates: system)
    }

    @MainActor func testExcelWithTwoTablesIsPreviewedThenCommitted() throws {
        let book = try XCTUnwrap(Bundle.main.url(forResource: "导入样例", withExtension: "xlsx"))
        let raw = try Data(contentsOf: book)
        let tables = try TableFile.tables(data: raw, fileExtension: "xlsx")
        XCTAssertEqual(tables.map(\.name), ["账单", "位置"])
        let batch = try TableMapper.parse(tables, coordinates: .amap)
        XCTAssertTrue(batch.issues.isEmpty)
        XCTAssertTrue(batch.needsCoordinates)
        XCTAssertEqual(batch.bills.first?.draft.product, "山野 & 面包房")
        XCTAssertEqual(batch.bills.first?.draft.time.label("yyyy/MM/dd HH:mm:ss"), "2025/12/31 23:59:54")
        XCTAssertEqual(batch.visits.first?.place.observedAt.label("HH:mm:ss"), "07:21:12")
        let box = try Ledger.container(memory: true)
        let plan = try ImportPlan(batch, in: box.mainContext)
        XCTAssertEqual(plan.bills.count, 2)
        XCTAssertEqual(plan.total, 3080)
        XCTAssertEqual(plan.visits.count, 1)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Bill>()), 0)
        try plan.commit(in: box.mainContext)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Bill>()), 2)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Visit>()), 1)
        XCTAssertThrowsError(try plan.commit(in: box.mainContext))
        let second = try ImportPlan(batch, in: box.mainContext)
        XCTAssertEqual(second.duplicates, 3)
        XCTAssertEqual(second.count, 0)
    }

    @MainActor func testCSVAndTSVRejectBadRowsAndDetectDuplicates() throws {
        let input =
            "\u{feff}time,type,amount,object,备注\r\n2026/03/12 10:35,餐饮,\"1,012.50\",\"小食,铺\",\"测试\"\"换行\r\n第二行\"\r\n2026-03-12 10:35:34,餐饮,1012.50,\"小食,铺\",\r\n2026年3月13日,交通,3.358,地铁,\r\n2026/2/30,其他,1,商户,"
        let raw = try convert(input)
        XCTAssertEqual(raw.issues.count, 1)
        XCTAssertEqual(raw.bills.last?.draft.amount, "3.36")
        XCTAssertEqual(raw.bills.first?.draft.note, "测试\"换行\r\n第二行")
        let box = try Ledger.container(memory: true)
        let plan = try ImportPlan(raw, in: box.mainContext)
        XCTAssertEqual(plan.duplicates, 1)
        XCTAssertEqual(plan.count, 2)
        XCTAssertEqual(plan.total, 101586)
        let positions = try convert(
            "time\tlng\tlat\tpoi\n2026-03-05 08:00\t117.12642767813\t39.12115861457\t北门\n2026-03-05\t255\t200\t超界",
            ext: "tsv")
        XCTAssertEqual(positions.issues.count, 1)
        let v = try XCTUnwrap(positions.visits.first)
        XCTAssertEqual(try XCTUnwrap(v.place.device?.lng), 117.12, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(v.place.device?.lat), 39.12, accuracy: 0.000001)
        XCTAssertNotNil(v.place.amap)
        let gps = try convert("记录时间,经度,纬度,地点\n1700000000000,117.25,39.1,北门", system: .gps)
        XCTAssertEqual(gps.visits.first?.place.device, Point(lng: 117.25, lat: 39.1))
        XCTAssertEqual(gps.visits.first?.place.observedAt.timeIntervalSince1970, 1_700_000_000)
    }

    @MainActor func testExportThenImportRestoresRefundAndLinkedLocation() throws {
        let source = try Ledger.container(memory: true)
        let point = Point(lng: 117.1, lat: 39.1)
        let place = Place(
            name: "南门", observedAt: Date(), device: point, amap: point.forAMap, accuracy: 12, candidate: true)
        let bill = try Ledger.save(
            .init(
                product: "=商户,名称", category: .market, amount: "31.58", note: "一行\n二行", place: place, refund: "3.22"),
            in: source.mainContext)
        try Ledger.addVisit(
            Place(name: "路口", observedAt: Date(), device: point, reusedName: true), source: .automatic,
            in: source.mainContext)
        let visits = try source.mainContext.fetch(FetchDescriptor<Visit>())
        func decode(_ csv: JournalCSV) throws -> ImportBatch {
            try TableMapper.parse(TableFile.tables(data: csv.data, fileExtension: "csv"), coordinates: .amap)
        }
        let b = try decode(JournalCSV(bills: [bill], places: true))
        let p = try decode(JournalCSV(visits: visits))
        XCTAssertTrue(b.issues.isEmpty && p.issues.isEmpty)
        XCTAssertFalse(p.needsCoordinates)
        let dest = try Ledger.container(memory: true)
        let context = dest.mainContext
        XCTAssertEqual(try ImportPlan(p, in: context).issues.count, 1)
        try ImportPlan(b, in: context).commit(in: context)
        try ImportPlan(p, in: context).commit(in: context)
        let row = try XCTUnwrap(context.fetch(FetchDescriptor<Bill>()).first)
        XCTAssertEqual(row.id, bill.id)
        XCTAssertEqual(row.cents, 2836)
        XCTAssertEqual(row.refunded, 322)
        XCTAssertEqual(row.product, "=商户,名称")
        XCTAssertEqual(row.note, "一行\n二行")
        XCTAssertEqual(row.visit?.place.device, point)
        XCTAssertEqual(row.visit?.place.amap, point.forAMap)
        XCTAssertEqual(row.visit?.id, bill.visit?.id)
        XCTAssertEqual(row.visit?.candidate, true)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 2)
        XCTAssertEqual(try ImportPlan(p, in: context).duplicates, 2)
        XCTAssertEqual(try ImportPlan(b, in: context).duplicates, 1)
    }

    func testInvalidSheetsAndDates() throws {
        XCTAssertThrowsError(try convert("日期,内容\n2026/1/1,说明"))
        XCTAssertThrowsError(try convert("time,type,amount,object\n\"2026/03/02 13:35,生活,5.5,商店"))
        XCTAssertThrowsError(try convert("PKbroken", ext: "xlsx"))
        XCTAssertThrowsError(try convert("test", ext: "xls"))
        let blocked = try convert(
            "消费时间,类别,商户,金额(元),收/支,交易状态\n2026-01-01,生活,商家,20,收入,成功\n2026-01-01,交通,地铁,3,支出,交易失败")
        XCTAssertEqual(blocked.issues.count, 2)
        let dates = ImportDate()
        XCTAssertEqual(dates.parse("2025年12月9日 下午1:20")?.label("HH:mm"), "13:20")
        XCTAssertNotNil(dates.parse("2026-05-02T11:00:00+08:00"))
        XCTAssertNil(dates.parse("2025-02-29"))
    }
}
