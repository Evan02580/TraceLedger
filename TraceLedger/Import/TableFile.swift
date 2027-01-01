import CoreFoundation
import Foundation

enum TableError: LocalizedError {
    case empty, size, unsupported, damaged, encoding, unclosedQuote, noHeaders, encrypted, changed
    var errorDescription: String? {
        switch self {
        case .empty: "没有找到可读取的数据行。"
        case .size: "表格过大。请按月份拆分后重试，每次不超过 16 MB、5 万行和 128 列。"
        case .unsupported: "请选择 Excel 工作簿（.xlsx）、CSV 或制表符文本。旧版 .xls 请先另存为 .xlsx。"
        case .damaged: "无法读取这个工作簿，请重新导出为 .xlsx 或 CSV。"
        case .encoding: "无法识别文本编码，请另存为 UTF-8 CSV。"
        case .unclosedQuote: "表格的引号没有成对出现，请检查文件后重试。"
        case .noHeaders: "未找到表头。账单需包含时间、金额和商户，位置需包含时间和地点名称或经纬度。"
        case .encrypted: "暂不支持加密的工作簿，请使用可读取的表格副本。"
        case .changed: "账本已发生变化，请重新预览后再导入。"
        }
    }
}

struct TableRow: Sendable {
    let number: Int
    let cells: [String]
    var errors: [Int: String] = [:]
}

struct ImportTable: Sendable {
    var name: String
    var rows: [TableRow]
    var epoch1904 = false
}

enum TableFile {
    static let limit = 16 * 1024 * 1024
    static let maxRows = 50_000
    static let maxCells = 800_000

    static func read(_ url: URL) async throws -> [ImportTable] {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard (size ?? 0) <= limit else { throw TableError.size }
        try Task.checkCancellation()
        let file = try Data(contentsOf: url, options: .mappedIfSafe)
        return try tables(data: file, fileExtension: url.pathExtension)
    }

    static func tables(data: Data, fileExtension ext: String) throws -> [ImportTable] {
        guard !data.isEmpty else { throw TableError.empty }
        guard data.count <= limit else { throw TableError.size }
        if ext.lowercased() == "xlsx" {
            if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw TableError.encrypted }
            return try WorkbookReader.tables(in: data)
        }
        guard ["csv", "tsv", "txt", "tab"].contains(ext.lowercased()) else { throw TableError.unsupported }
        let gb = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let utf16 = data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE])
        guard
            var text = utf16
                ? String(data: data, encoding: .utf16)
                : (String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb)),
            !text.contains("\0")
        else { throw TableError.encoding }
        if text.first == "\u{feff}" { text.removeFirst() }
        let dialects: [Character] = [",", "\t", ";", "，"]
        let firstLines = text.split(maxSplits: 20, whereSeparator: \.isNewline).prefix(20)
        let separator: Character
        var startLine = 1
        if let first = firstLines.first, first.lowercased().hasPrefix("sep="), let char = first.last,
            dialects.contains(char)
        {
            separator = char
            let body = text.dropFirst(first.count)
            startLine += body.prefix(while: \.isNewline).count
            text = String(body.dropFirst(startLine - 1))
        } else {
            // A title or a preamble above the table should not influence the delimiter.
            let scored = dialects.map { symbol -> (Character, Int) in
                let score = firstLines.map { $0.prefix(1024).filter { $0 == symbol }.count }.max() ?? 0
                return (symbol, score)
            }
            separator = ext.lowercased() == "tsv" ? "\t" : scored.max(by: { $0.1 < $1.1 })?.0 ?? ","
        }
        return [ImportTable(name: "", rows: try delimited(text, delimiter: separator, firstLine: startLine))]
    }

    static func delimited(_ text: String, delimiter: Character, firstLine: Int = 1) throws -> [TableRow] {
        var rows: [TableRow] = []
        var columns: [String] = []
        var value = ""
        var inQuotes = false
        var afterQuote = false
        var line = firstLine
        var startLine = firstLine
        var count = 0
        func appendField() throws {
            guard columns.count < 128, count < maxCells else { throw TableError.size }
            columns.append(value)
            value = ""
            count += 1
            afterQuote = false
        }
        func appendRow() throws {
            try appendField()
            if columns.contains(where: { !$0.trimmed.isEmpty }) {
                guard rows.count <= maxRows else { throw TableError.size }
                rows.append(.init(number: startLine, cells: columns))
            }
            columns = []
        }
        // Swift treats CRLF as a single Character. Newlines in quoted notes remain in the field.
        for ch in text {
            if inQuotes {
                if ch == "\"" {
                    inQuotes = false
                    afterQuote = true
                } else {
                    if ch.isNewline { line += 1 }
                    value.append(ch)
                }
            } else if ch == "\"", afterQuote {
                value.append(ch)
                afterQuote = false
                inQuotes = true
            } else if ch == "\"", value.isEmpty {
                inQuotes = true
            } else if ch == delimiter {
                try appendField()
            } else if ch.isNewline {
                try appendRow()
                line += 1
                startLine = line
                if line % 500 == 0 { try Task.checkCancellation() }
            } else if afterQuote {
                if !ch.isWhitespace { throw TableError.unclosedQuote }
            } else {
                value.append(ch)
            }
        }
        guard !inQuotes else { throw TableError.unclosedQuote }
        if !value.isEmpty || !columns.isEmpty || afterQuote { try appendRow() }
        guard !rows.isEmpty else { throw TableError.empty }
        return rows
    }
}
