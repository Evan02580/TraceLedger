import Foundation

enum CoordinateSystem: String, CaseIterable, Identifiable {
    case amap = "高德 GCJ-02"
    case gps = "设备 WGS-84"
    var id: Self { self }
}

/// The preview owns these values. Swift arrays share storage with the already loaded sheet.
struct ImportRow: Sendable {
    let sheet: String
    let headers: [String]
    let row: TableRow
    let indexes: [ImportField: Int]
    let epoch1904: Bool
    var line: String { (sheet.isEmpty ? "" : sheet + " · ") + "第 \(row.number) 行" }

    func issue(_ reason: String, _ fields: ImportField...) -> ImportIssue {
        ImportIssue(source: self, reason: reason, affected: fields.compactMap { indexes[$0] })
    }
}

struct ImportIssue: Identifiable, Error, Sendable {
    let source: ImportRow
    let reason: String
    let affected: [Int]
    var line: String { source.line }
    var id: String { line }

    struct Cell: Identifiable {
        let id: Int
        let header: String
        let value: String
        let formattedDate: String?
        let flagged: Bool
        var letter: String {
            var result = ""
            var number = id + 1
            while number > 0 {
                number -= 1
                result = String(UnicodeScalar(65 + number % 26)!) + result
                number /= 26
            }
            return result
        }
    }

    // Build display cells on demand, including missing trailing values and unlabeled columns.
    func cells(masked: Bool) -> [Cell] {
        let row = source.row
        let dates = ImportDate()
        return (0..<max(source.headers.count, row.cells.count)).map { index in
            let name = source.headers.indices.contains(index) ? source.headers[index].trimmed : ""
            let text = row.errors[index] ?? (row.cells.indices.contains(index) ? row.cells[index] : "")
            let key = ImportField.header(name)
            let field = ImportField.labels[key]
            let hidden =
                masked
                && (field == .amount || field == .refund
                    || ["金额", "实付", "退款", "净支出", "amount", "price", "refund"].contains(where: key.contains))
            var date: String?
            if !hidden, field == .time || field == .recorded || field == .locationTime, Double(text) != nil {
                date = dates.parse(text, epoch1904: source.epoch1904)?.label("yyyy/MM/dd HH:mm:ss")
            }
            return Cell(
                id: index, header: name.isEmpty ? "未命名列" : name,
                value: hidden && !text.trimmed.isEmpty ? "¥••••" : text,
                formattedDate: date, flagged: affected.contains(index))
        }
    }
}

struct BillInput: Identifiable {
    let row: ImportRow
    var id: String { row.line }
    let uuid: UUID?
    let draft: Draft
    let recorded: Date?
}

struct PlaceInput: Identifiable {
    let row: ImportRow
    var id: String { row.line }
    let uuid: UUID?
    let billID: UUID?
    let place: Place
    let source: Source
}

struct ImportBatch {
    var bills: [BillInput] = []
    var visits: [PlaceInput] = []
    var issues: [ImportIssue] = []
    var ignored: [String] = []
    var needsCoordinates = false
}

enum ImportField: Hashable {
    case time, recorded, object, category, amount, refund, note, direction, status
    case name, lng, lat, locationTime, coordinateSystem, relatedID, uuid, accuracy, source, reused, preset,
        candidate, amapLng, amapLat

    static let labels: [String: ImportField] = {
        let groups: [(ImportField, [String])] = [
            (
                .time,
                [
                    "time", "datetime", "date", "timestamp", "时间", "日期", "消费日期", "消费时间", "交易时间", "支付时间", "付款时间",
                    "日期时间", "定位时间", "采集时间", "发生时间", "打卡时间", "定位日期", "记录时间",
                ]
            ),
            (.recorded, ["录入时间", "记账时间", "创建时间", "recordedat"]),
            (
                .object,
                [
                    "object", "merchant", "product", "商户或商品", "商户或商品名称", "商户", "商户名称", "商家", "商家名称", "商品", "商品名称",
                    "消费项目", "消费产品", "消费对象", "记账对象", "对象", "项目", "交易对方", "支出项目", "消费内容",
                ]
            ),
            (.category, ["type", "category", "类别", "类型", "分类", "消费类型", "消费类别", "消费分类", "支出类别", "支出分类", "账单类型"]),
            (
                .amount,
                [
                    "amount", "price", "金额", "支付金额", "实付金额", "实付", "原支付金额", "订单金额", "交易金额", "支出金额", "支出", "消费金额",
                    "花费",
                ]
            ),
            (.refund, ["refund", "refunded", "退款", "已退款", "退款金额"]),
            (.direction, ["收支", "收/支", "方向", "收支类型", "收入支出", "direction"]),
            (.status, ["交易状态", "当前状态", "支付状态", "status"]),
            (.note, ["note", "notes", "memo", "备注", "说明", "描述"]),
            (
                .name,
                [
                    "poi", "location", "place", "地点名称", "位置名称", "定位名称", "地址", "地点", "位置", "位置描述", "店铺地址", "消费地点",
                    "地名", "地点名",
                ]
            ),
            (.lng, ["lng", "lon", "longitude", "经度", "设备经度"]),
            (.lat, ["lat", "latitude", "纬度", "设备纬度"]),
            (.amapLng, ["高德经度"]), (.amapLat, ["高德纬度"]),
            (.locationTime, ["位置记录时间", "位置时间", "足迹时间", "observedat"]),
            (.coordinateSystem, ["坐标系", "坐标类型", "crs"]),
            (.relatedID, ["关联账单id"]), (.uuid, ["迹账id", "账单id", "足迹id"]),
            (.accuracy, ["定位精度", "精度", "accuracy"]), (.source, ["来源", "source"]),
            (.reused, ["沿用名称"]), (.preset, ["预设地点"]), (.candidate, ["候选地点"]),
        ]
        var labels: [String: ImportField] = [:]
        for (key, values) in groups { for text in values { labels[text] = key } }
        return labels
    }()

    static func header(_ raw: String) -> String {
        raw.trimmed.lowercased().replacingOccurrences(
            of: #"\s|_|[\(（](元|米|人民币|¥|￥)[\)）]"#, with: "", options: .regularExpression)
    }
}

struct ImportDate {
    private var cal: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }()
    private let iso = ISO8601DateFormatter()
    private let preciseISO: ISO8601DateFormatter = {
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return date
    }()

    func parse(_ raw: String, epoch1904: Bool = false) -> Date? {
        let s = raw.trimmed
        if s.contains("T"), let date = iso.date(from: s) ?? preciseISO.date(from: s) { return date }
        if let n = Double(s), n.isFinite {
            if (1_000_000_000_000..<4_102_444_800_000).contains(n) { return Date(timeIntervalSince1970: n / 1000) }
            if (1_000_000_000..<4_102_444_800).contains(n) { return Date(timeIntervalSince1970: n) }
            if (10_000..<74_000).contains(n) {
                let epoch =
                    epoch1904
                    ? DateComponents(year: 1904, month: 1, day: 1) : DateComponents(year: 1899, month: 12, day: 30)
                guard let base = cal.date(from: epoch), let day = cal.date(byAdding: .day, value: Int(n), to: base)
                else { return nil }
                return day.addingTimeInterval(((n - n.rounded(.down)) * 86_400).rounded())
            }
        }
        let normalized = s.replacingOccurrences(of: "：", with: ":")
        let rule =
            #/^(\d{4})[/.\-年](\d{1,2})[/.\-月](\d{1,2})日?(?:(?:\s+|T)(上午|下午)?\s*(\d{1,2}):(\d{1,2})(?::(\d{1,2})(?:\.\d+)?)?)?$/#
        guard let m = normalized.wholeMatch(of: rule) else { return nil }
        var hour = m.5.flatMap { Int($0) } ?? 0
        if m.4 == "下午", hour < 12 { hour += 12 }
        if m.4 == "上午", hour == 12 { hour = 0 }
        let parts = DateComponents(
            year: Int(m.1), month: Int(m.2), day: Int(m.3), hour: hour,
            minute: m.6.flatMap { Int($0) } ?? 0, second: m.7.flatMap { Int($0) } ?? 0)
        guard parts.isValidDate(in: cal) else { return nil }
        return cal.date(from: parts)
    }
}
