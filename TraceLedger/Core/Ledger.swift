import CoreLocation
import Foundation
import SwiftData

enum Category: String, Codable, CaseIterable, Identifiable {
    case food = "餐饮"
    case market = "超市"
    case online = "网购"
    case transit = "交通"
    case leisure = "娱乐"
    case living = "生活"
    case health = "医疗"
    case transfer = "转账"
    case other = "其他"

    var id: Self { self }
    var supportsNearbySearch: Bool { [.food, .market, .leisure, .health].contains(self) }

    var icon: String {
        switch self {
        case .food: "fork.knife"
        case .market: "cart.fill"
        case .online: "bag.fill"
        case .transit: "tram.fill"
        case .leisure: "ticket.fill"
        case .living: "house.fill"
        case .health: "cross.case.fill"
        case .transfer: "arrow.left.arrow.right"
        case .other: "square.grid.2x2.fill"
        }
    }

    func icon(for product: String) -> String {
        if self == .food
            && product.range(of: "咖啡|星巴克|瑞幸|Manner|茶饮|奶茶|Coffee", options: [.regularExpression, .caseInsensitive])
                != nil
        {
            return "cup.and.saucer.fill"
        }
        if self == .transit && product.range(of: "打车|滴滴|出租|快车", options: .regularExpression) != nil {
            return "car.fill"
        }
        return icon
    }
}

enum Source: String, Codable {
    case manual = "手动"
    case screenshot = "截图识别"
    case text = "文字识别"
    case shortcut = "快捷指令"
    case automatic = "定时"
    case expense = "随账单"
    case imported = "导入"
    case demo = "示例"
}

struct Point: Codable, Hashable {
    let lng: Double
    let lat: Double
    var valid: Bool { (-180...180).contains(lng) && (-90...90).contains(lat) }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    var pair: String { String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), lng, lat) }
}

struct Place: Equatable, Codable {
    var name: String
    var observedAt: Date
    var device: Point?
    var amap: Point?
    var accuracy: Double?
    var matchedPreset: Bool = false
    var candidate: Bool = false
    var reusedName: Bool = false
    var residentID: UUID?

    var displayName: String { name.trimmed.isEmpty ? (device == nil ? "未添加地点" : "已记录坐标") : name.trimmed }
}

struct Draft: Equatable, Codable {
    var product = ""
    var category = Category.other
    var amount = ""
    var time = Date()
    var note = ""
    var source = Source.manual
    var place: Place?
    var refund = ""
    var returnedCents: Int? { refund.trimmed.isEmpty ? 0 : Money.cents(refund) }
    var cents: Int? {
        guard let paid = Money.cents(amount), let returned = returnedCents, paid >= returned else { return nil }
        return paid - returned
    }
    var valid: Bool { !product.trimmed.isEmpty && cents != nil && product.count <= 120 && note.count <= 1000 }
}

extension Money {
    static func cents(_ text: String) -> Int? {
        guard let value = parseCents(text, rounding: false), value > 0 else { return nil }
        return value
    }

    /// Imported refunds may round to zero. The importer separately validates positive payments.
    static func importedCents(_ text: String) -> Int? {
        parseCents(text, rounding: true)
    }

    private static func parseCents(_ text: String, rounding: Bool) -> Int? {
        let normalized = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        let value = normalized.trimmed.replacingOccurrences(of: "^[¥￥]\\s*", with: "", options: .regularExpression)
        guard
            value.range(
                of: #"^(?:[0-9]{1,9}|[0-9]{1,3}(?:,[0-9]{3}){1,2})(?:\.[0-9]+)?$"#,
                options: .regularExpression) != nil
        else { return nil }
        let parts = value.replacingOccurrences(of: ",", with: "").split(separator: ".")
        guard let whole = Int(parts[0]) else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard rounding || fraction.utf8.count <= 2 else { return nil }
        // Round once from the decimal digits. A Double conversion can turn 1.005 into 1.004999...
        guard let thousandths = Int((fraction.prefix(3) + "000").prefix(3)) else { return nil }
        let result = whole * 100 + (thousandths + 5) / 10
        return result < 100_000_000_000 ? result : nil
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension Date {
    // Configure formatters once and never mutate them after publishing to the cache.
    private static let labelFormatters: NSCache<NSString, DateFormatter> = {
        let cache = NSCache<NSString, DateFormatter>()
        cache.countLimit = 48
        return cache
    }()

    func label(_ format: String) -> String {
        let zone = TimeZone.current
        let key = "\(zone.identifier)|\(format)" as NSString
        if let cached = Self.labelFormatters.object(forKey: key) {
            return cached.string(from: self)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = format
        Self.labelFormatters.setObject(formatter, forKey: key)
        return formatter.string(from: self)
    }
    func addingDays(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: self) ?? self }
    func sameDay(_ other: Date) -> Bool { Calendar.current.isDate(self, inSameDayAs: other) }
    func sameMonth(_ other: Date) -> Bool { Calendar.current.isDate(self, equalTo: other, toGranularity: .month) }
    var weekStart: Date {
        let calendar = Calendar.current
        let offset = (calendar.component(.weekday, from: self) + 5) % 7
        return calendar.startOfDay(for: addingDays(-offset))
    }
    var week: [Date] {
        let offset = (Calendar.current.component(.weekday, from: self) + 5) % 7
        return (0..<7).map { addingDays($0 - offset) }
    }
    var dayName: String {
        if Calendar.current.isDateInToday(self) { return "今天" }
        if Calendar.current.isDateInYesterday(self) { return "昨天" }
        return label("M月d日")
    }
}

@Model
final class Bill {
    @Attribute(.unique) var id: UUID
    var occurredAt: Date
    var recordedAt: Date
    var refunded: Int = 0
    var cents: Int
    var product: String
    var kind: String
    var note: String
    var origin: String
    @Relationship(deleteRule: .cascade) var visit: Visit?

    init(_ draft: Draft, cents: Int, recordedAt: Date = .now) {
        self.id = UUID()
        self.occurredAt = draft.time
        self.recordedAt = recordedAt
        self.cents = cents
        self.refunded = draft.returnedCents ?? 0
        self.product = draft.product.trimmed
        self.kind = draft.category.rawValue
        self.note = draft.note.trimmed
        self.origin = draft.source.rawValue
    }

    var category: Category { Category(rawValue: kind) ?? .other }
    var draft: Draft {
        Draft(
            product: product, category: category, amount: Money.string(cents + refunded, grouped: false),
            time: occurredAt, note: note, source: Source(rawValue: origin) ?? .manual, place: visit?.place,
            refund: refunded > 0 ? Money.string(refunded, grouped: false) : "")
    }
}

@Model
final class Visit {
    @Attribute(.unique) var id: UUID
    var title: String
    var observedAt: Date
    var longitude: Double?
    var latitude: Double?
    var amapLongitude: Double?
    var amapLatitude: Double?
    var accuracy: Double?
    var origin: String
    var matchedPreset: Bool
    var candidate: Bool
    var reusedName: Bool = false
    var residentID: UUID?
    @Relationship(inverse: \Bill.visit) var bill: Bill?

    init(_ place: Place, source: Source) {
        id = UUID()
        origin = source.rawValue
        title = place.name.trimmed
        observedAt = place.observedAt
        longitude = place.device?.lng
        latitude = place.device?.lat
        amapLongitude = place.amap?.lng
        amapLatitude = place.amap?.lat
        accuracy = place.accuracy
        matchedPreset = place.matchedPreset
        candidate = place.candidate
        reusedName = place.reusedName
        residentID = place.residentID
    }

    var recordingSummary: String {
        let source = origin + "记录"
        if reusedName { return source + " · 沿用名称" }
        guard matchedPreset else { return source }
        return source + (residentID == nil ? " · 预设地点" : " · 常驻点")
    }

    var place: Place {
        var value = Place(
            name: title, observedAt: observedAt, accuracy: accuracy, matchedPreset: matchedPreset,
            candidate: candidate, reusedName: reusedName, residentID: residentID)
        if let longitude, let latitude { value.device = Point(lng: longitude, lat: latitude) }
        if let amapLongitude, let amapLatitude { value.amap = Point(lng: amapLongitude, lat: amapLatitude) }
        return value
    }
}

enum LedgerError: Error, LocalizedError {
    case invalid, storage, missing, unrecognized, shortcutScreen, network, denied, timedOut
    case model(String)
    case busy
    var errorDescription: String? {
        switch self {
        case .invalid: "请填写消费项目和有效金额，金额最多保留两位小数。"
        case .storage: "无法保存到本机，请检查剩余空间后再试。"
        case .missing: "找不到这条记录，请重新打开账本。"
        case .unrecognized: "没有识别到清晰的账单文字，请更换截图或手动填写。"
        case .shortcutScreen: "截到的是「快捷指令」页面。请停留在付款详情页，用轻点背面或操作按钮触发。也可以从相册选择已保存的付款截图。"
        case .network: "网络暂时不可用，请稍后重试。"
        case .denied: "定位权限未开启。请在系统设置中允许迹账使用位置，或手动填写地点。"
        case .timedOut: "暂时无法取得当前位置，请稍后再试。"
        case .model(let reason): reason
        case .busy: "请先完成或取消正在编辑的内容，再试一次。"
        }
    }
}

@MainActor
enum Ledger {
    static func container(memory: Bool) throws -> ModelContainer {
        let schema = Schema([Bill.self, Visit.self, PendingReceipt.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: memory, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        container.mainContext.autosaveEnabled = false
        return container
    }

    // Called synchronously on the owning executor of the supplied context.
    nonisolated static func commit(_ context: ModelContext) throws {
        let billsChanged =
            context.insertedModelsArray.contains { $0 is Bill }
            || context.changedModelsArray.contains { $0 is Bill }
            || context.deletedModelsArray.contains { $0 is Bill }
        do { try context.save() } catch {
            context.rollback()
            throw LedgerError.storage
        }
        if billsChanged { WidgetPublisher.refresh(in: context) }
    }

    @discardableResult
    static func save(_ draft: Draft, editing: Bill? = nil, in context: ModelContext) throws -> Bill {
        let bill = try stage(draft, editing: editing, in: context)
        try commit(context)
        return bill
    }

    nonisolated static func stage(
        _ draft: Draft, editing: Bill? = nil, importedID: UUID? = nil, recordedAt: Date? = nil,
        in context: ModelContext
    ) throws -> Bill {
        guard draft.valid, let cents = draft.cents else { throw LedgerError.invalid }
        let bill: Bill
        if let editing {
            guard editing.modelContext != nil && !editing.isDeleted else { throw LedgerError.missing }
            bill = editing
            bill.cents = cents
            bill.refunded = draft.returnedCents ?? 0
            bill.kind = draft.category.rawValue
            bill.product = draft.product.trimmed
            bill.note = draft.note.trimmed
        } else {
            bill = Bill(draft, cents: cents, recordedAt: recordedAt ?? .now)
            if let importedID { bill.id = importedID }
            context.insert(bill)
        }
        var linkedPlace = draft.place
        // A text-only place follows the purchase until its time is edited separately.
        if linkedPlace?.device == nil, bill.visit == nil || bill.visit?.observedAt == bill.occurredAt {
            linkedPlace?.observedAt = draft.time
        }
        bill.occurredAt = draft.time
        if bill.visit?.place != linkedPlace {
            if let old = bill.visit {
                bill.visit = nil
                context.delete(old)
            }
            if let place = linkedPlace, !place.name.trimmed.isEmpty || place.device != nil {
                let visit = Visit(place, source: .expense)
                context.insert(visit)
                bill.visit = visit
            }
        }
        return bill
    }

    @discardableResult
    static func addVisit(_ place: Place, source: Source, in context: ModelContext) throws -> Visit {
        if [.manual, .shortcut, .automatic].contains(source), !place.candidate, place.device != nil {
            // Include newer samples so a delayed callback can never remove a later observation.
            let prior = try recentIndependent(through: .distantFuture, limit: 2, in: context)
            if prior.count == 2 {
                let last = prior[0]
                let first = prior[1].place
                let middle = last.place
                // A stay can reuse a name overnight, but each local day keeps its own endpoints.
                let calendar = Calendar.current
                if first.observedAt < middle.observedAt, middle.observedAt < place.observedAt,
                    calendar.isDate(first.observedAt, inSameDayAs: place.observedAt),
                    calendar.isDate(middle.observedAt, inSameDayAs: place.observedAt),
                    !first.candidate, !middle.candidate,
                    first.residentID == middle.residentID, middle.residentID == place.residentID,
                    PlaceMatcher.nearby(first.device, middle.device),
                    PlaceMatcher.nearby(first.device, place.device),
                    PlaceMatcher.nearby(middle.device, place.device)
                {
                    context.delete(last)
                }
            }
        }
        let visit = Visit(place, source: source)
        context.insert(visit)
        try commit(context)
        return visit
    }

    // Read the saved samples, including unnamed fixes, so renames and deletions take effect immediately.
    static func previousIndependent(at time: Date, in context: ModelContext) throws -> Place? {
        try recentIndependent(through: time, limit: 1, in: context).first?.place
    }

    private static func recentIndependent(
        through time: Date, limit: Int, in context: ModelContext
    ) throws -> [Visit] {
        let manual = Source.manual.rawValue
        let shortcut = Source.shortcut.rawValue
        let automatic = Source.automatic.rawValue
        var query = FetchDescriptor<Visit>(
            predicate: #Predicate<Visit> { visit in
                (visit.origin == manual || visit.origin == shortcut || visit.origin == automatic)
                    && visit.bill == nil && visit.observedAt <= time
            },
            sortBy: [SortDescriptor(\Visit.observedAt, order: .reverse)]
        )
        query.fetchLimit = limit
        return try context.fetch(query)
    }

    static func duplicate(_ draft: Draft, in context: ModelContext, except id: UUID?) throws -> Bool {
        guard let minute = Calendar.current.dateInterval(of: .minute, for: draft.time) else {
            throw LedgerError.invalid
        }
        let nearby = try context.fetch(History.bills(from: minute.start, until: minute.end))
        return duplicate(draft, in: nearby, except: id)
    }

    static func duplicate(_ draft: Draft, in bills: [Bill], except id: UUID?) -> Bool {
        guard let gross = Money.cents(draft.amount) else { return false }
        let name = draft.product.trimmed
        return bills.contains { bill in
            bill.id != id && bill.cents + bill.refunded == gross
                && bill.product.localizedCaseInsensitiveCompare(name) == .orderedSame
                && Calendar.current.isDate(bill.occurredAt, equalTo: draft.time, toGranularity: .minute)
        }
    }
}
