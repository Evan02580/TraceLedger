import Foundation
import zlib

/// A row-at-a-time SpreadsheetML writer. Only the compressed workbook, one row and
/// the fixed-size deflate buffers need to be resident in addition to the source records.
enum ExcelWriter {
    enum Cell {
        case text(String)
        case number(Double)
        case money(Int)
        case date(Date)
        case blank
    }

    struct Table {
        let name: String
        let headers: [String]
        let widths: [Double]
        let visibleColumns: Int
        let count: Int
        /// Zero-based data row, excluding the header.
        let row: (Int) -> [Cell]
    }

    fileprivate enum Failure: LocalizedError {
        case invalid, tooLarge, compression
        var errorDescription: String? {
            switch self {
            case .invalid: "表格中有无效的列、日期或数字，请检查后再导出。"
            case .tooLarge: "数据超出 Excel 工作簿的限制，请缩小导出范围。"
            case .compression: "未能生成 Excel 工作簿，请重试。"
            }
        }
    }

    private static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let package = "http://schemas.openxmlformats.org/package/2006"
    private static let mime = "application/vnd.openxmlformats-officedocument.spreadsheetml"

    static func data(_ tables: [Table]) throws -> Data {
        try Task.checkCancellation()
        guard (1...2).contains(tables.count) else { throw Failure.invalid }
        let zone = TimeZone.current
        let zip = ExcelArchive()
        var names = Set<String>()
        var types = """
            <Types xmlns="\(package)/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Override PartName="/xl/workbook.xml" ContentType="\(mime).sheet.main+xml"/>
            <Override PartName="/xl/styles.xml" ContentType="\(mime).styles+xml"/>
            """
        var links = """
            <Relationships xmlns="\(package)/relationships">
            <Relationship Id="styles" Type="\(rel)/styles" Target="styles.xml"/>
            """
        var book = """
            <workbook xmlns="\(main)" xmlns:r="\(rel)">
            <bookViews><workbookView/></bookViews><sheets>
            """
        for (i, table) in tables.enumerated() {
            let name = table.name
            guard !name.isEmpty, name.utf16.count <= 31, !name.contains(where: { "[]:*?/\\".contains($0) }),
                name.rangeOfCharacter(from: .controlCharacters) == nil, !name.hasPrefix("'"), !name.hasSuffix("'"),
                names.insert(name.lowercased()).inserted
            else { throw Failure.invalid }
            let n = i + 1
            let path = "worksheets/sheet\(n).xml"
            types += #"<Override PartName="/xl/\#(path)" ContentType="\#(mime).worksheet+xml"/>"#
            links += #"<Relationship Id="rId\#(n)" Type="\#(rel)/worksheet" Target="\#(path)"/>"#
            book += #"<sheet name="\#(escape(name))" sheetId="\#(n)" r:id="rId\#(n)"/>"#
            try zip.add("xl/" + path) { emit in try sheet(table, zone: zone, emit: emit) }
        }
        try zip.add("[Content_Types].xml") { try $0(types + "</Types>") }
        try zip.add("_rels/.rels") {
            try $0(
                """
                <Relationships xmlns="\(package)/relationships">
                <Relationship Id="rId1" Type="\(rel)/officeDocument" Target="xl/workbook.xml"/>
                </Relationships>
                """)
        }
        try zip.add("xl/workbook.xml") { try $0(book + "</sheets></workbook>") }
        try zip.add("xl/_rels/workbook.xml.rels") { try $0(links + "</Relationships>") }
        try zip.add("xl/styles.xml") { try $0(styles) }
        return try zip.finish()
    }

    private static func column(_ index: Int) -> String {
        var n = index + 1
        var letters = ""
        while n > 0 {
            n -= 1
            letters = String(UnicodeScalar(65 + n % 26)!) + letters
            n /= 26
        }
        return letters
    }

    private static func sheet(_ table: Table, zone: TimeZone, emit: (String) throws -> Void) throws {
        let width = table.headers.count
        guard (1...16_384).contains(width), (0..<1_048_576).contains(table.count) else { throw Failure.tooLarge }
        guard (1...width).contains(table.visibleColumns) else { throw Failure.invalid }
        let columns = table.headers.indices.map(column)
        try emit(
            """
            <worksheet xmlns="\(main)">
            <dimension ref="A1:\(columns[width - 1])\(table.count + 1)"/>
            <sheetViews><sheetView workbookViewId="0">
            <pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>
            <selection pane="bottomLeft" activeCell="A2" sqref="A2"/>
            </sheetView></sheetViews>
            <cols>
            """)
        for i in columns.indices {
            let w = table.widths.indices.contains(i) ? table.widths[i] : 16
            guard w.isFinite, w > 0, w <= 255 else { throw Failure.invalid }
            let hidden = i >= table.visibleColumns ? #" hidden="1""# : ""
            try emit(#"<col min="\#(i + 1)" max="\#(i + 1)" width="\#(w)" customWidth="1"\#(hidden)/>"#)
        }
        try emit("</cols><sheetData>")
        for index in 0...table.count {
            if index % 128 == 0 { try Task.checkCancellation() }
            let cells = index == 0 ? table.headers.map(Cell.text) : table.row(index - 1)
            guard cells.count <= width else { throw Failure.invalid }
            let n = String(index + 1)
            var xml = #"<row r="\#(n)">"#
            for (c, cell) in cells.enumerated() {
                let ref = columns[c] + n
                switch cell {
                case .blank: continue
                case .text(let value):
                    if value.isEmpty { continue }
                    guard value.utf16.count <= 32_767 else { throw Failure.tooLarge }
                    // A literal text cell cannot be evaluated as a formula, even if it begins with '='.
                    let style = index == 0 ? #" s="1""# : ""
                    xml += #"<c r="\#(ref)" t="inlineStr"\#(style)><is><t xml:space="preserve">"#
                    xml += escape(value) + "</t></is></c>"
                case .number(let number):
                    guard number.isFinite else { throw Failure.invalid }
                    xml += #"<c r="\#(ref)"><v>\#(number)</v></c>"#
                case .money(let cents):
                    let v = cents.magnitude
                    let amount = (cents < 0 ? "-" : "") + "\(v / 100).\(v / 10 % 10)\(v % 10)"
                    xml += #"<c r="\#(ref)" s="2"><v>\#(amount)</v></c>"#
                case .date(let date):
                    guard date.timeIntervalSince1970.isFinite else { throw Failure.invalid }
                    // Excel stores local wall time. The Unix epoch is day 25569 in the 1900 date system.
                    let seconds = date.timeIntervalSince1970.rounded(.down) + Double(zone.secondsFromGMT(for: date))
                    var serial = seconds / 86_400 + 25_569
                    if serial < 61 { serial -= 1 }  // Excel's fictitious 1900-02-29.
                    guard (1..<2_958_466).contains(serial) else { throw Failure.invalid }
                    xml += #"<c r="\#(ref)" s="3"><v>\#(serial)</v></c>"#
                }
            }
            try emit(xml + "</row>")
        }
        try emit("</sheetData></worksheet>")
    }

    private static func escape(_ value: String) -> String {
        var xml = ""
        xml.reserveCapacity(value.utf8.count)
        for char in value.unicodeScalars {
            switch char {
            case "&": xml += "&amp;"
            case "<": xml += "&lt;"
            case ">": xml += "&gt;"
            case "\"": xml += "&quot;"
            case "'": xml += "&apos;"
            case "\r": xml += "&#13;"
            case "\n", "\t": xml.unicodeScalars.append(char)
            default:
                if char.value >= 32, char.value != 0xFFFE, char.value != 0xFFFF { xml.unicodeScalars.append(char) }
            }
        }
        return xml
    }

    private static let styles = """
        <styleSheet xmlns="\(main)">
        <numFmts count="1"><numFmt numFmtId="164" formatCode="yyyy/mm/dd hh:mm"/></numFmts>
        <fonts count="2">
        <font><sz val="11"/><name val="Calibri"/></font>
        <font><b/><sz val="11"/><name val="Calibri"/></font>
        </fonts>
        <fills count="2">
        <fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>
        </fills>
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="4">
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
        <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>
        <xf numFmtId="2" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
        </cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
}

/// Minimal ZIP32 container, with a separate raw deflate stream per XML part.
private final class ExcelArchive {
    private var archive = Data()
    private var directory = Data()
    private var count = 0

    func add(_ path: String, build: (_ emit: (String) throws -> Void) throws -> Void) throws {
        let offset = archive.count
        let name = Data(path.utf8)
        var fields = Data()
        fields.u16(20)  // ZIP 2.0
        fields.u16(0x800)  // UTF-8
        fields.u16(8)  // deflate
        fields.u16(0)
        fields.u16(33)  // DOS 1980-01-01
        archive.u32(0x0403_4b50)
        archive.append(fields)
        archive.append(Data(count: 12))  // CRC and sizes filled after the XML part is complete.
        archive.u16(name.count)
        archive.u16(0)
        archive.append(name)
        let start = archive.count

        var stream = z_stream()
        var checksum: uLong = 0
        try withUnsafeMutablePointer(to: &stream) { z in
            guard
                deflateInit2_(
                    z, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                    ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
            else { throw ExcelWriter.Failure.compression }
            defer { deflateEnd(z) }
            let capacity = 32 * 1024
            let output = UnsafeMutablePointer<Bytef>.allocate(capacity: capacity)
            defer { output.deallocate() }
            var pending = Data()
            func flush(final: Bool) throws {
                guard z.pointee.total_in + uLong(pending.count) <= UInt32.max else {
                    throw ExcelWriter.Failure.tooLarge
                }
                try pending.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                    let input = bytes.bindMemory(to: Bytef.self).baseAddress
                    if !bytes.isEmpty { checksum = crc32(checksum, input, uInt(bytes.count)) }
                    z.pointee.next_in = UnsafeMutablePointer(mutating: input)
                    z.pointee.avail_in = uInt(bytes.count)
                    repeat {
                        z.pointee.next_out = output
                        z.pointee.avail_out = uInt(capacity)
                        let result = deflate(z, final ? Z_FINISH : Z_NO_FLUSH)
                        guard result == Z_OK || result == Z_STREAM_END else {
                            throw ExcelWriter.Failure.compression
                        }
                        archive.append(output, count: capacity - Int(z.pointee.avail_out))
                        guard archive.count <= UInt32.max else { throw ExcelWriter.Failure.tooLarge }
                        if result == Z_STREAM_END { break }
                    } while final || z.pointee.avail_in > 0
                }
                pending.removeAll(keepingCapacity: true)
            }
            try build { text in
                pending.append(contentsOf: text.utf8)
                if pending.count >= capacity { try flush(final: false) }
            }
            try flush(final: true)
        }
        var sizes = Data()
        sizes.u32(Int(checksum))
        sizes.u32(archive.count - start)
        sizes.u32(Int(stream.total_in))
        archive.replaceSubrange((offset + 14)..<(offset + 26), with: sizes)

        directory.u32(0x0201_4b50)
        directory.u16(20)
        directory.append(fields)
        directory.append(sizes)
        directory.u16(name.count)
        directory.append(Data(count: 12))  // extra, comment, disk, internal and external attributes
        directory.u32(offset)
        directory.append(name)
        count += 1
    }

    func finish() throws -> Data {
        let offset = archive.count
        guard offset + directory.count + 22 <= UInt32.max else { throw ExcelWriter.Failure.tooLarge }
        archive.append(directory)
        archive.u32(0x0605_4b50)
        archive.u32(0)
        archive.u16(count)
        archive.u16(count)
        archive.u32(directory.count)
        archive.u32(offset)
        archive.u16(0)
        return archive
    }
}

extension Data {
    fileprivate mutating func u16(_ value: Int) {
        var encoded = UInt16(value).littleEndian
        Swift.withUnsafeBytes(of: &encoded) { append(contentsOf: $0) }
    }
    fileprivate mutating func u32(_ value: Int) {
        var encoded = UInt32(value).littleEndian
        Swift.withUnsafeBytes(of: &encoded) { append(contentsOf: $0) }
    }
}
