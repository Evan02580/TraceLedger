import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

@MainActor
final class ImportIssueTests: XCTestCase {
    func testXLSXPreviewKeepsEmptyCellsHeadersDatesAndPrivateAmounts() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let source = ExcelWriter.Table(
            name: "消费记录", headers: ["交易时间", "金额", "消费产品", "原支付金额", "退款金额", "备注"],
            widths: [22, 14, 19, 15, 15, 24], visibleColumns: 3, count: 3
        ) { index in
            [
                .date(date), .money(2780), index == 0 ? .blank : .text("面包房"),
                .money(3280), .money(500), .blank,
            ]
        }
        let data = try ExcelWriter.data([source])
        let tables = try TableFile.tables(data: data, fileExtension: "xlsx")
        let box = try Ledger.container(memory: true)
        let plan = try ImportPlan(TableMapper.parse(tables, coordinates: .gps), in: box.mainContext)
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan.issues.count, 1)
        let issue = try XCTUnwrap(plan.issues.first)
        XCTAssertEqual(issue.line, "消费记录 · 第 2 行")
        XCTAssertEqual(issue.reason, "商户或商品名称为空")
        let visible = issue.cells(masked: false)
        XCTAssertEqual(visible.count, 6)
        XCTAssertEqual(visible.first?.formattedDate, date.label("yyyy/MM/dd HH:mm:ss"))
        XCTAssertEqual(visible[2].header, "消费产品")
        XCTAssertEqual(visible[2].value, "")
        XCTAssertEqual(visible[5].value, "")
        XCTAssertEqual(visible.filter(\.flagged).map(\.letter), ["C"])
        let masked = issue.cells(masked: true)
        for index in [1, 3, 4] {
            XCTAssertEqual(masked[index].value, "¥••••")
            XCTAssertEqual(visible[index].value, tables[0].rows[1].cells[index])
        }
        XCTAssertEqual(plan.duplicates, 1)
        let duplicate = try XCTUnwrap(plan.duplicateRows.first)
        XCTAssertEqual(duplicate.line, "消费记录 · 第 4 行")
        XCTAssertEqual(duplicate.cells(masked: false)[2].value, "面包房")
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Bill>()), 0)
    }

    func testConflictingAndOrphanedLocationsRetainOriginalRows() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let bill = try Ledger.save(
            Draft(product: "便当", amount: "18", place: Place(name: "东门", observedAt: .now)), in: context)
        let orphan = UUID().uuidString
        let table = ImportTable(
            name: "位置记录",
            rows: [
                TableRow(number: 3, cells: ["导入数据"]),
                TableRow(number: 6, cells: ["时间", "经度", "纬度", "地址", "关联账单ID"]),
                TableRow(number: 9, cells: ["2026/01/01", "117", "39", "西门", bill.id.uuidString]),
                TableRow(number: 12, cells: ["2026/01/01", "117", "39", "南门", orphan]),
            ])
        let plan = try ImportPlan(TableMapper.parse([table], coordinates: .gps), in: context)
        XCTAssertEqual(plan.issues.map(\.line), ["位置记录 · 第 9 行", "位置记录 · 第 12 行"])
        XCTAssertEqual(plan.issues[0].cells(masked: false)[3].value, "西门")
        XCTAssertEqual(plan.issues[1].cells(masked: false)[4].value, orphan)
        XCTAssertEqual(plan.issues[1].affected, [4])
        XCTAssertEqual(plan.count, 0)
        XCTAssertEqual(bill.visit?.title, "东门")
    }

    func testDelimitedPhysicalLinesAndExtraColumns() throws {
        let text = "sep=;\r\n\r\ntime;amount;object;备注\r\n2026/01/10;5;店铺;\"第一行\r\n第二行\"\r\n无效;78;超市;;附加"
        let tables = try TableFile.tables(data: Data(text.utf8), fileExtension: "csv")
        let batch = try TableMapper.parse(tables, coordinates: .amap)
        let issue = try XCTUnwrap(batch.issues.first)
        XCTAssertEqual(issue.line, "第 6 行")
        let cells = issue.cells(masked: true)
        XCTAssertEqual(cells[0].value, "无效")
        XCTAssertEqual(cells[1].value, "¥••••")
        XCTAssertEqual(cells[4].header, "未命名列")
        XCTAssertEqual(cells[4].value, "附加")
    }
}
