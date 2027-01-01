import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

@MainActor
final class ImportRoundingTests: XCTestCase {
    private func workbook(
        _ rows: [(String, ExcelWriter.Cell, ExcelWriter.Cell)], withOriginal: Bool = false
    ) throws -> [ImportTable] {
        let table = ExcelWriter.Table(
            name: "消费记录",
            headers: withOriginal
                ? ["时间", "消费产品", "金额", "原支付金额", "退款金额"]
                : ["时间", "消费产品", "金额", "退款金额"],
            widths: [], visibleColumns: 3, count: rows.count
        ) { index in
            let (product, amount, refund) = rows[index]
            var cells: [ExcelWriter.Cell] = [.text("2026/01/03 10:23"), .text(product)]
            // A gross amount column takes precedence over the visible net amount.
            if withOriginal { cells.append(.money(900)) }
            return cells + [amount, refund]
        }
        return try TableFile.tables(data: ExcelWriter.data([table]), fileExtension: "xlsx")
    }

    func testExcelPrecisionTailAndRoundedDuplicates() async throws {
        let box = try Ledger.container(memory: true)
        // Preserve the exact decimal spelling through XML. A Double literal would write back as 16.1.
        let raw = "16.100000000000001"
        let tables = try workbook([
            ("样例甲", .text(raw), .blank),
            ("样例甲", .money(1610), .blank),
            ("样例甲", .number(16.105), .blank),
        ])
        XCTAssertEqual(tables.first?.rows.dropFirst().first?.cells[2], raw)
        let plan = try await ImportPlan.prepare(tables, coordinates: .gps, in: box)
        XCTAssertTrue(plan.issues.isEmpty)
        XCTAssertEqual(plan.duplicates, 1)
        XCTAssertEqual(plan.bills.map(\.draft.amount), ["16.10", "16.11"])
        XCTAssertEqual(plan.total, 3221)
        try await plan.write(in: box)
        let saved = try box.mainContext.fetch(FetchDescriptor<Bill>())
        XCTAssertEqual(saved.map(\.cents).sorted(), [1610, 1611])
        let repeated = try await ImportPlan.prepare(tables, coordinates: .gps, in: box)
        XCTAssertEqual(repeated.count, 0)
        XCTAssertEqual(repeated.duplicates, 3)
    }

    func testHalfCentRoundsUpIncludingCarryAndNearZero() async throws {
        let box = try Ledger.container(memory: true)
        let tables = try workbook([
            ("样例甲", .number(0.005), .blank),
            ("样例乙", .number(1.005), .blank),
            ("样例丙", .number(19.995), .blank),
            ("样例丁", .number(2.004), .blank),
            ("样例戊", .number(0.0049), .blank),
        ])
        let plan = try await ImportPlan.prepare(tables, coordinates: .gps, in: box)
        XCTAssertEqual(plan.bills.map(\.draft.amount), ["0.01", "1.01", "20.00", "2.00"])
        XCTAssertEqual(plan.total, 2302)
        XCTAssertEqual(plan.issues.map(\.line), ["消费记录 · 第 6 行"])
    }

    func testRoundPaymentAndRefundBeforeSubtracting() async throws {
        let box = try Ledger.container(memory: true)
        let tables = try workbook(
            [
                ("样例甲", .number(10.005), .number(1.004)),
                ("样例乙", .number(10.004), .number(1.005)),
                ("样例丙", .number(4.995), .number(0.004)),
            ], withOriginal: true)
        let plan = try await ImportPlan.prepare(tables, coordinates: .gps, in: box)
        XCTAssertTrue(plan.issues.isEmpty)
        XCTAssertEqual(plan.bills.map(\.draft.amount), ["10.01", "10.00", "5.00"])
        XCTAssertEqual(plan.bills.map(\.draft.returnedCents), [100, 101, 0])
        XCTAssertEqual(plan.total, 2300)
        try await plan.write(in: box)
        let saved = try box.mainContext.fetch(FetchDescriptor<Bill>())
        XCTAssertEqual(saved.first { $0.product == "样例甲" }?.cents, 901)
        XCTAssertEqual(saved.first { $0.product == "样例乙" }?.cents, 899)
        XCTAssertEqual(saved.first { $0.product == "样例丙" }?.cents, 500)
        XCTAssertEqual(saved.map(\.refunded).sorted(), [0, 100, 101])
    }

    func testInvalidAmountsAndRefundsStayOutOfLedger() async throws {
        let box = try Ledger.container(memory: true)
        let tables = try workbook([
            ("样例甲", .number(0), .blank),
            ("样例乙", .text("NaN"), .blank),
            ("样例丙", .text("Infinity"), .blank),
            ("样例丁", .text("16.1.0"), .blank),
            ("样例戊", .text("1,2.00"), .blank),
            ("样例己", .number(2), .number(2.005)),
            ("样例庚", .number(2), .text("未知")),
            ("样例辛", .number(2), .number(0)),
        ])
        let plan = try await ImportPlan.prepare(tables, coordinates: .gps, in: box)
        XCTAssertEqual(plan.issues.count, 7)
        XCTAssertEqual(plan.bills.map(\.draft.product), ["样例辛"])
        try await plan.write(in: box)
        XCTAssertEqual(try box.mainContext.fetch(FetchDescriptor<Bill>()).map(\.cents), [200])
    }
}
