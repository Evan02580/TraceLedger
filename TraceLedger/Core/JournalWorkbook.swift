import Foundation

/// Visible columns are for reading the ledger. Hidden columns preserve fields used on import.
enum JournalWorkbook {
    static func data(scope: RecordCleanup.Scope, bills: [Bill], visits: [Visit]) throws -> Data {
        var sheets = [ExcelWriter.Table]()
        if scope.includesBills { sheets.append(purchases(bills)) }
        if scope.includesPositions { sheets.append(positions(visits)) }
        return try ExcelWriter.data(sheets)
    }

    private static func purchases(_ bills: [Bill]) -> ExcelWriter.Table {
        let month = DateFormatter()
        month.locale = Locale(identifier: "en_US_POSIX")
        month.calendar = Calendar(identifier: .gregorian)
        month.timeZone = .current
        month.dateFormat = "yyyy-MM"
        return ExcelWriter.Table(
            name: "消费记录",
            headers: ["时间", "类型", "金额", "消费产品", "月份", "原支付金额", "退款金额", "备注", "来源", "记账时间", "迹账ID"],
            widths: [23, 13, 16, 36, 13, 16, 16, 40, 14, 23, 40],
            visibleColumns: 5, count: bills.count
        ) { index in
            let bill = bills[index]
            return [
                .date(bill.occurredAt), .text(bill.kind), .money(bill.cents), .text(bill.product),
                .text(month.string(from: bill.occurredAt)), .money(bill.cents + bill.refunded),
                .money(bill.refunded), .text(bill.note), .text(bill.origin), .date(bill.recordedAt),
                .text(bill.id.uuidString),
            ]
        }
    }

    private static func positions(_ visits: [Visit]) -> ExcelWriter.Table {
        func number(_ value: Double?) -> ExcelWriter.Cell { value.map(ExcelWriter.Cell.number) ?? .blank }
        return ExcelWriter.Table(
            name: "位置记录",
            headers: [
                "时间", "经度", "纬度", "地址", "坐标系", "高德经度", "高德纬度", "定位精度", "来源", "沿用名称", "预设地点", "候选地点", "迹账ID",
                "关联账单ID",
            ],
            widths: [23, 20, 20, 44, 12, 20, 20, 13, 14, 12, 12, 12, 40, 40],
            visibleColumns: 4, count: visits.count
        ) { index in
            let visit = visits[index]
            return [
                .date(visit.observedAt), number(visit.longitude), number(visit.latitude), .text(visit.title),
                .text("WGS-84"), number(visit.amapLongitude), number(visit.amapLatitude), number(visit.accuracy),
                .text(visit.origin), .text(visit.reusedName ? "是" : "否"),
                .text(visit.matchedPreset ? "是" : "否"), .text(visit.candidate ? "是" : "否"),
                .text(visit.id.uuidString), visit.bill.map { .text($0.id.uuidString) } ?? .blank,
            ]
        }
    }
}
