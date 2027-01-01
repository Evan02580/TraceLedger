import Foundation

private struct Columns {
    var indexes: [ImportField: Int] = [:]
    var isBill = false
    var explicitSystem: CoordinateSystem?

    init?(_ row: TableRow) {
        for (index, label) in row.cells.enumerated() {
            let text = ImportField.header(label)
            if text == "设备经度" { explicitSystem = .gps }
            if let field = ImportField.labels[text] {
                if indexes[field] == nil
                    || ["原支付金额", "消费时间", "商户或商品", "time", "object", "amount", "type", "poi"].contains(text)
                {
                    indexes[field] = index
                }
            }
        }
        if indexes[.time] == nil { indexes[.time] = indexes[.recorded] ?? indexes[.locationTime] }
        guard indexes[.time] != nil else { return nil }
        isBill = indexes[.amount] != nil
        if isBill {
            guard indexes[.object] != nil else { return nil }
        } else {
            guard indexes[.name] != nil || (indexes[.lng] != nil && indexes[.lat] != nil) else { return nil }
        }
    }

    func text(_ key: ImportField, in row: TableRow) -> String {
        guard let index = indexes[key], row.cells.indices.contains(index) else { return "" }
        let raw = row.cells[index].trimmed
        // Remove only the apostrophe used to quote a spreadsheet formula on export.
        if raw.first == "'", let next = raw.dropFirst().first, "=+-@＝＋－＠".contains(next) {
            return String(raw.dropFirst())
        }
        return raw
    }
}

enum TableMapper {
    static func parse(_ tables: [ImportTable], coordinates: CoordinateSystem) throws -> ImportBatch {
        var output = ImportBatch()
        let date = ImportDate()
        var recognized = false
        for table in tables {
            let header = table.rows.prefix(40).enumerated().compactMap { index, row in
                Columns(row).map { (index, $0) }
            }.first
            guard let (offset, columns) = header else {
                if !table.name.isEmpty { output.ignored.append(table.name) }
                continue
            }
            recognized = true
            for (index, row) in table.rows.dropFirst(offset + 1).enumerated() {
                if index % 200 == 0 { try Task.checkCancellation() }
                let source = ImportRow(
                    sheet: table.name, headers: table.rows[offset].cells, row: row, indexes: columns.indexes,
                    epoch1904: table.epoch1904)
                let record = Record(source: source, columns: columns, dates: date)
                do {
                    guard let time = record.time(.time) else { throw source.issue("时间无法识别", .time) }
                    if !record[.lng].isEmpty && record[.coordinateSystem].isEmpty && columns.explicitSystem == nil {
                        output.needsCoordinates = true
                    }
                    if columns.isBill {
                        output.bills.append(try record.bill(time: time, coordinates: coordinates))
                    } else {
                        output.visits.append(try record.visit(time: time, coordinates: coordinates))
                    }
                } catch let error as ImportIssue { output.issues.append(error) }
            }
        }
        guard recognized else { throw TableError.noHeaders }
        guard !output.bills.isEmpty || !output.visits.isEmpty || !output.issues.isEmpty else {
            throw TableError.empty
        }
        return output
    }

    private struct Record {
        let source: ImportRow
        let columns: Columns
        let dates: ImportDate
        subscript(_ key: ImportField) -> String { columns.text(key, in: source.row) }
        func time(_ field: ImportField) -> Date? { dates.parse(self[field], epoch1904: source.epoch1904) }
        func flag(_ field: ImportField) -> Bool { ["是", "1", "true"].contains(self[field].lowercased()) }

        private func point(_ lon: ImportField, _ lat: ImportField) throws -> Point? {
            let longitude = self[lon]
            let latitude = self[lat]
            if longitude.isEmpty && latitude.isEmpty { return nil }
            guard let x = Double(longitude), let y = Double(latitude) else {
                throw source.issue("请核对经度和纬度，两者需成对填写", lon, lat)
            }
            let pt = Point(lng: x, lat: y)
            guard pt.valid else { throw source.issue("经纬度超出范围，请确认经度、纬度顺序", lon, lat) }
            return pt
        }
        private func place(time: Date, coordinates: CoordinateSystem) throws -> Place? {
            let name = self[.name]
            let raw = try point(.lng, .lat)
            let amap = try point(.amapLng, .amapLat)
            guard !name.isEmpty || raw != nil || amap != nil else { return nil }
            let system: CoordinateSystem
            switch self[.coordinateSystem].lowercased().replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: " ", with: "")
            {
            case "": system = columns.explicitSystem ?? coordinates
            case "gps", "wgs84", "设备", "设备wgs84": system = .gps
            case "gcj02", "高德", "高德gcj02", "amap": system = .amap
            default: throw source.issue("坐标系无法识别，请标明 WGS-84 或 GCJ-02", .coordinateSystem)
            }
            let device = raw.map { system == .amap ? $0.fromAMap : $0 } ?? amap?.fromAMap
            let provider = amap ?? (system == .amap ? raw : nil)
            let accuracy = Double(self[.accuracy])
            guard accuracy.map({ (0...100_000).contains($0) }) ?? true else {
                throw source.issue("定位精度不合法", .accuracy)
            }
            let locationTime = self[.locationTime].isEmpty ? time : self.time(.locationTime)
            guard let locationTime else { throw source.issue("位置时间格式不正确", .locationTime) }
            return Place(
                name: name, observedAt: locationTime, device: device, amap: provider, accuracy: accuracy,
                matchedPreset: flag(.preset), candidate: flag(.candidate), reusedName: flag(.reused))
        }

        func visit(time: Date, coordinates: CoordinateSystem) throws -> PlaceInput {
            guard let value = try place(time: time, coordinates: coordinates) else {
                throw source.issue("缺少地点名称或坐标", .name, .lng, .lat)
            }
            let parent = UUID(uuidString: self[.relatedID])
            if parent == nil && !self[.relatedID].isEmpty { throw source.issue("关联账单 ID 无效", .relatedID) }
            let id = UUID(uuidString: self[.uuid])
            let origin = id != nil ? Source(rawValue: self[.source]) : nil
            return PlaceInput(
                row: source, uuid: id, billID: parent, place: value,
                source: parent == nil && origin != .expense ? origin ?? .imported : .imported)
        }

        func bill(time: Date, coordinates: CoordinateSystem) throws -> BillInput {
            let status = self[.status]
            if ["失败", "关闭", "已取消", "待支付", "已撤销"].contains(where: status.contains) {
                throw source.issue("未完成的交易", .status)
            }
            if ["收入", "收", "转入", "不计收支", "退款", "income"].contains(self[.direction].lowercased())
                || ["收入", "退款", "收款"].contains(self[.category])
                || self[.amount].hasPrefix("+")
            {
                throw source.issue("收入或独立退款不计入支出", .direction, .category, .amount)
            }
            let gross = self[.amount].replacingOccurrences(of: "元", with: "").replacingOccurrences(
                of: #"^[-−]"#, with: "", options: .regularExpression)
            guard let amount = Money.importedCents(gross) else { throw source.issue("请核对人民币金额格式或数值范围", .amount) }
            guard amount > 0 else { throw source.issue("金额四舍五入后需至少为 0.01 元", .amount) }
            let refund = self[.refund].replacingOccurrences(of: "元", with: "")
            guard let refunded = refund.isEmpty ? 0 : Money.importedCents(refund), refunded <= amount else {
                throw source.issue("退款金额不合法或超过原支付金额", .refund, .amount)
            }
            if refunded == 0, status.contains("退款") {
                throw source.issue("有退款状态但缺少有效退款金额", .status, .refund)
            }
            let product = self[.object]
            guard !product.isEmpty else { throw source.issue("商户或商品名称为空", .object) }
            let existing = Category(rawValue: self[.category])
            let category = existing ?? Receipt.category(self[.category] + " " + product)
            let categoryNote = existing == nil && !self[.category].isEmpty ? "原分类 " + self[.category] : ""
            let note = [self[.note], categoryNote].filter { !$0.isEmpty }.joined(separator: "\n")
            let uuid = UUID(uuidString: self[.uuid])
            let origin = uuid != nil ? Source(rawValue: self[.source]) ?? .imported : .imported
            let draft = Draft(
                product: product, category: category, amount: Money.string(amount, grouped: false),
                time: time, note: note, source: origin, place: try place(time: time, coordinates: coordinates),
                refund: refunded == 0 ? "" : Money.string(refunded, grouped: false))
            guard product.count <= 120 else { throw source.issue("商户或商品名称超过 120 字", .object) }
            guard draft.valid else { throw source.issue("备注与原分类合计超过 1000 字", .note, .category) }
            return BillInput(row: source, uuid: uuid, draft: draft, recorded: timeValue())
        }

        private func timeValue() -> Date? { time(.recorded) }
    }
}
