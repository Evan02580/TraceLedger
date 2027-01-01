import XCTest

@testable import TraceLedger

final class ExcelWriterTests: XCTestCase {
    func testRoundTripPreservesSheetOrderHiddenValuesAndLocalSeconds() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_123)
        let charges = ExcelWriter.Table(
            name: "账单 & 退款", headers: ["时间", "金额", "文字", "可空", "ID"], widths: [22, 14, 28],
            visibleColumns: 4, count: 3
        ) { i in
            [
                .date(date), .money([0, -7, 1250][i]),
                .text("=1+2\n<商户> & \"备注\"\t\u{0}🍜"), .blank, .text("00\(i)"),
            ]
        }
        let places = ExcelWriter.Table(
            name: "足迹", headers: ["经度", "纬度"], widths: [16, 16], visibleColumns: 2, count: 1
        ) { _ in [.number(-0.25), .number(0)] }
        let result = try WorkbookReader.tables(in: ExcelWriter.data([charges, places]))
        XCTAssertEqual(result.map(\.name), ["账单 & 退款", "足迹"])
        let bills = try XCTUnwrap(result.first)
        XCTAssertEqual(bills.rows.first?.cells, charges.headers)
        let rows = bills.rows.dropFirst()
        XCTAssertEqual(rows.map { $0.cells[1] }, ["0.00", "-0.07", "12.50"])
        let first = try XCTUnwrap(rows.first?.cells)
        XCTAssertEqual(ImportDate().parse(first[0]), date)
        XCTAssertEqual(Array(first.suffix(3)), ["=1+2\n<商户> & \"备注\"\t🍜", "", "000"])
        let point = try XCTUnwrap(result.last?.rows.last?.cells)
        XCTAssertEqual(point.compactMap(Double.init), [-0.25, 0])
    }

    func testStreamingRowsBeyondColumnZ() throws {
        let columns = (1...27).map { "列\($0)" }
        var cursor = 0
        let table = ExcelWriter.Table(
            name: "表格", headers: columns, widths: [], visibleColumns: 26, count: 300
        ) { i in
            XCTAssertEqual(i, cursor)
            cursor += 1
            return Array(repeating: .blank, count: 26) + [.text("行\(i) · " + String(repeating: "账", count: 60))]
        }
        let results = try WorkbookReader.tables(in: ExcelWriter.data([table]))
        XCTAssertEqual(cursor, 300)
        XCTAssertEqual(results.first?.rows.count, 301)
        let last = try XCTUnwrap(results.first?.rows.last)
        XCTAssertEqual(last.cells.count, 27)
        XCTAssertTrue(last.cells.last?.hasPrefix("行299 · ") == true)
    }

    func testRejectsInvalidWorkbooksBeforeWritingCorruptData() {
        let badNumber = ExcelWriter.Table(
            name: "单表", headers: ["数字"], widths: [], visibleColumns: 1, count: 1
        ) { _ in [.number(.nan)] }
        let headerOnly = ExcelWriter.Table(
            name: "空表", headers: ["列"], widths: [], visibleColumns: 1, count: 0
        ) { _ in
            XCTFail("空表只应生成表头")
            return []
        }
        XCTAssertThrowsError(try ExcelWriter.data([]))
        XCTAssertThrowsError(try ExcelWriter.data([badNumber]))
        XCTAssertNoThrow(try ExcelWriter.data([headerOnly]))
        XCTAssertThrowsError(try ExcelWriter.data([headerOnly, headerOnly]))
    }
}
