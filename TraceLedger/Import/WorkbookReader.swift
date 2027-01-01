import Foundation
import zlib

/// Read only the XML parts needed for a sheet. No extraction to disk, macros,
/// external URLs or formula evaluation. Formulas can contribute their cached result.
enum WorkbookReader {
    static func tables(in data: Data) throws -> [ImportTable] {
        let archive = try SheetArchive(data)
        let workbook = try SheetXML.read(archive.xml("xl/workbook.xml"))
        let links = try SheetXML.read(archive.xml("xl/_rels/workbook.xml.rels"))
        let strings =
            archive.contains("xl/sharedStrings.xml")
            ? try SheetXML.read(archive.xml("xl/sharedStrings.xml")).strings : []
        var tables = [ImportTable]()
        var rows = 0
        var cells = 0
        var budget = 48 * 1024 * 1024
        var seen = Set<String>()
        for (name, id) in workbook.sheets {
            try Task.checkCancellation()
            guard let path = links.paths[id], seen.insert(path).inserted else { continue }
            guard tables.count < 64 else { throw TableError.size }
            let xml = try archive.xml(path)
            budget -= xml.count
            guard budget >= 0 else { throw TableError.size }
            let sheet = try SheetXML.read(xml, shared: strings)
            rows += max(0, sheet.rows.count - 1)
            cells += sheet.cellCount
            guard rows <= TableFile.maxRows, cells <= TableFile.maxCells else { throw TableError.size }
            if !sheet.rows.isEmpty {
                tables.append(ImportTable(name: name, rows: sheet.rows, epoch1904: workbook.epoch1904))
            }
        }
        guard !tables.isEmpty else { throw TableError.empty }
        return tables
    }
}

private struct SheetArchive {
    private struct Part {
        var start: Int
        var length: Int
        var unpacked: Int
        var method: Int
        var checksum: UInt32
    }
    private let bytes: Data
    private var parts = [String: Part]()
    func contains(_ path: String) -> Bool { parts[path] != nil }

    init(_ data: Data) throws {
        bytes = data
        func word(_ i: Int) -> Int { Int(data[i]) | (Int(data[i + 1]) << 8) }
        func dword(_ i: Int) -> Int { word(i) | (word(i + 2) << 16) }
        guard data.count >= 22,
            let end = stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1)
                .first(where: { dword($0) == 0x0605_4b50 && $0 + 22 + word($0 + 20) == data.count })
        else { throw TableError.damaged }
        let count = word(end + 10)
        var cursor = dword(end + 16)
        guard count <= 4096, cursor + dword(end + 12) <= end else { throw TableError.size }
        for _ in 0..<count {
            guard cursor + 46 <= end, dword(cursor) == 0x0201_4b50 else { throw TableError.damaged }
            guard word(cursor + 8) & 1 == 0 else { throw TableError.encrypted }
            let nameEnd = cursor + 46 + word(cursor + 28)
            let next = nameEnd + word(cursor + 30) + word(cursor + 32)
            let local = dword(cursor + 42)
            guard next <= end, local + 30 <= end, dword(local) == 0x0403_4b50 else { throw TableError.damaged }
            let name = String(decoding: data[cursor + 46..<nameEnd], as: UTF8.self)
            let offset = local + 30 + word(local + 26) + word(local + 28)
            let size = dword(cursor + 20)
            guard offset + size <= end, parts[name] == nil else { throw TableError.damaged }
            parts[name] = Part(
                start: offset, length: size, unpacked: dword(cursor + 24),
                method: word(cursor + 10), checksum: UInt32(dword(cursor + 16)))
            cursor = next
        }
    }

    func xml(_ path: String) throws -> Data {
        guard let part = parts[path], part.length > 0, part.unpacked > 0 else { throw TableError.damaged }
        guard part.unpacked <= 32 * 1024 * 1024 else { throw TableError.size }
        let chunk = bytes.subdata(in: part.start..<part.start + part.length)
        let content: Data
        switch part.method {
        case 0: content = chunk
        case 8:
            var output = Data(count: part.unpacked)
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
            else { throw TableError.damaged }
            defer { inflateEnd(&stream) }
            let code = chunk.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                output.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                    stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                    stream.avail_in = uInt(input.count)
                    stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(out.count)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard code == Z_STREAM_END, stream.total_out == part.unpacked else { throw TableError.damaged }
            content = output
        default: throw TableError.unsupported
        }
        let crc = content.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
        guard content.count == part.unpacked, crc == part.checksum else { throw TableError.damaged }
        return content
    }
}

private final class SheetXML: NSObject, XMLParserDelegate {
    var sheets: [(String, String)] = []
    var paths: [String: String] = [:]
    var strings: [String] = []
    var rows: [TableRow] = []
    var epoch1904 = false
    private(set) var cellCount = 0
    private var shared: [String] = []
    private var columns: [String] = []
    private var errors: [Int: String] = [:]
    private var row = 0, column = 0
    private var text = "", kind = ""
    private var reading = false
    private var failure: TableError?

    static func read(_ data: Data, shared: [String] = []) throws -> SheetXML {
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil
        else { throw TableError.damaged }
        let handler = SheetXML()
        handler.shared = shared
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = handler
        let success = parser.parse()
        try Task.checkCancellation()
        if let failure = handler.failure { throw failure }
        guard success else { throw TableError.damaged }
        return handler
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes a: [String: String] = [:]
    ) {
        switch elementName.split(separator: ":").last {
        case "workbookPr": epoch1904 = ["1", "true"].contains(a["date1904"] ?? "")
        case "sheet":
            if a["state"] != "hidden", a["state"] != "veryHidden", let name = a["name"], let id = a["r:id"] {
                sheets.append((name, id))
            }
        case "Relationship":
            if let id = a["Id"], let target = a["Target"], a["TargetMode"] != "External" {
                let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
                if path.hasPrefix("xl/worksheets/") && path.hasSuffix(".xml") && !path.contains("..") {
                    paths[id] = path
                }
            }
        case "row":
            row = Int(a["r"] ?? "") ?? (row + 1)
            guard (1...1_048_576).contains(row) else {
                failure = .damaged
                parser.abortParsing()
                return
            }
            columns = []
            errors = [:]
            if Task.isCancelled { parser.abortParsing() }
        case "si": text = ""
        case "c":
            kind = a["t"] ?? ""
            text = ""
            column = columns.count
            if let ref = a["r"] {
                var n = 0
                for ch in ref.utf8 {
                    guard (65...90).contains(ch) else { break }
                    n = n * 26 + Int(ch) - 64
                    if n > 128 { break }
                }
                if n > 0 { column = n - 1 }
            }
        case "v", "t": reading = true
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if reading {
            text += string
            if text.utf8.count > 131072 {
                failure = .size
                parser.abortParsing()
            }
        }
    }
    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        switch elementName.split(separator: ":").last {
        case "v", "t": reading = false
        case "si":
            if strings.count >= TableFile.maxCells {
                failure = .size
                parser.abortParsing()
                return
            }
            strings.append(text)
            text = ""
        case "c":
            guard !text.isEmpty else { return }
            if kind == "s" {
                guard let index = Int(text), shared.indices.contains(index) else {
                    failure = .damaged
                    parser.abortParsing()
                    return
                }
                text = shared[index]
            } else if kind == "e" {
                // A spreadsheet error is useful when diagnosing a row, never a valid field value.
                errors[column] = text
                text = ""
            }
            guard column < 128, cellCount + max(0, column + 1 - columns.count) <= TableFile.maxCells else {
                failure = .size
                parser.abortParsing()
                return
            }
            while columns.count <= column {
                columns.append("")
                cellCount += 1
            }
            columns[column] = text
        case "row":
            if !errors.isEmpty || columns.contains(where: { !$0.trimmed.isEmpty }) {
                guard rows.count <= TableFile.maxRows else {
                    failure = .size
                    parser.abortParsing()
                    return
                }
                rows.append(.init(number: row, cells: columns, errors: errors))
            }
        default: break
        }
    }
}
