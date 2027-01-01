import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct JournalDocument: FileDocument {
    static let excel =
        UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet")
    static let readableContentTypes: [UTType] = [excel, .commaSeparatedText]
    let data: Data

    init(_ data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct JournalCSV {
    let data: Data

    static func protect(_ field: String) -> String {
        let dangerous = field.trimmed.first.map { "=+-@＝＋－＠".contains($0) } ?? false
        let value = (dangerous ? "'" : "") + field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"" + value + "\""
    }

    init(bills: [Bill], places: Bool) {
        let date = DateFormatter()
        date.locale = Locale(identifier: "zh_CN")
        date.calendar = Calendar(identifier: .gregorian)
        date.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var output = "\u{feff}消费时间,类型,商户或商品,原支付金额(元),退款(元),净支出(元),备注,来源,记账时间,迹账ID"
        if places { output += ",地点,位置记录时间" }
        output += "\r\n"
        for bill in bills {
            var fields = [
                date.string(from: bill.occurredAt), bill.kind, Self.protect(bill.product),
                Money.string(bill.cents + bill.refunded, grouped: false),
                Money.string(bill.refunded, grouped: false), Money.string(bill.cents, grouped: false),
                Self.protect(bill.note), bill.origin, date.string(from: bill.recordedAt), bill.id.uuidString,
            ]
            if places {
                fields.append(Self.protect(bill.visit?.title ?? ""))
                fields.append(bill.visit.map { date.string(from: $0.observedAt) } ?? "")
            }
            output += fields.joined(separator: ",") + "\r\n"
        }
        data = Data(output.utf8)
    }

    init(visits: [Visit]) {
        let date = DateFormatter()
        date.locale = Locale(identifier: "zh_CN")
        date.calendar = Calendar(identifier: .gregorian)
        date.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var output = "\u{feff}定位时间,地点名称,设备经度,设备纬度,坐标系,高德经度,高德纬度,定位精度,来源,沿用名称,预设地点,候选地点,迹账ID,关联账单ID\r\n"
        func number(_ value: Double?) -> String { value.map { String($0) } ?? "" }
        for row in visits {
            let fields = [
                date.string(from: row.observedAt), Self.protect(row.title),
                number(row.longitude), number(row.latitude), "WGS-84", number(row.amapLongitude),
                number(row.amapLatitude),
                number(row.accuracy), row.origin, row.reusedName ? "是" : "否", row.matchedPreset ? "是" : "否",
                row.candidate ? "是" : "否", row.id.uuidString, row.bill?.id.uuidString ?? "",
            ]
            output += fields.joined(separator: ",") + "\r\n"
        }
        data = Data(output.utf8)
    }
}
