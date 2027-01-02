import Foundation
import Observation
import SwiftData
import SwiftUI
import UserNotifications

enum SectionTab: String, CaseIterable {
    case ledger = "账本"
    case places = "足迹"
    case report = "统计"
    case settings = "设置"
    var icon: String {
        switch self {
        case .ledger: "book.closed"
        case .places: "map"
        case .report: "chart.bar"
        case .settings: "gearshape"
        }
    }
}

enum SettingsPage: String {
    case notifications = "通知"
    case appearance = "外观"
    case shortcuts = "快捷指令"
    case residents = "常驻地点"
    case services = "识别服务"
    case records = "数据管理"
    case about = "关于与隐私"

    var symbol: String {
        switch self {
        case .notifications: "bell"
        case .services: "slider.horizontal.3"
        case .residents: "mappin.and.ellipse"
        case .appearance: "paintpalette"
        case .shortcuts: "square.stack.3d.up"
        case .records: "tray.full"
        case .about: "info.circle"
        }
    }
}

enum ReceiptInput {
    case select
    case image(Data)
    case text(String)

    var promptSource: ReceiptPromptSource {
        if case .text = self { return .text }
        return .image
    }
}

enum Screen {
    case tutorial
    case information(AboutDocument)
    case capture(ReceiptInput)
    case manual
    case edit(Bill)
    case review(PendingReceipt)
    case calendar, search, recap
    case recordPlace
    case resident(ResidentPlace?, pending: String? = nil)
    case visit(UUID)
    case prompts, export, cover, transfer, cleanup
    case category(Category, [Bill])
}
struct Modal: Identifiable {
    let id = UUID()
    let screen: Screen
}

enum TutorialProgress {
    private static let key = "tutorialCompleted"

    static func shouldPresent(in storage: UserDefaults, existingLedger: Bool) -> Bool {
        if let finished = storage.object(forKey: key) as? Bool { return !finished }
        // A background launch or interruption must not turn a new installation into an upgrade.
        storage.set(existingLedger, forKey: key)
        return !existingLedger
    }

    static func finish(in storage: UserDefaults) {
        storage.set(true, forKey: key)
    }
}

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    let demo: Bool
    private let preferences: UserDefaults?
    var isolated: Bool { preferences == nil }
    let container: ModelContainer?
    let covers: CoverLibrary
    let recordUndo = RecordUndo()
    var locations: Locations?
    // Browsing weeks changes only the shared strip. Selecting a date brings its week back into view.
    var journalWeekOffset = 0
    var journalWeekStart: Date {
        day.addingDays(7 * journalWeekOffset).weekStart
    }
    var billToReveal: UUID?
    var day = Date() {
        didSet {
            journalWeekOffset = 0
            billToReveal = nil
        }
    }
    var tab = SectionTab.ledger
    var settingsPage: SettingsPage?
    var modal: Modal?
    var toast: String?
    var busy = false
    var autoRecord = false {
        didSet { preferences?.set(autoRecord, forKey: "autoRecord") }
    }
    private(set) var notificationPreferences: NotificationPreferences
    private(set) var notificationUnavailable = false
    private(set) var needsTutorial = false
    private var queuedReviews: [UUID] = []
    private var pendingHomeAction: HomeAction?
    var masked = false {
        didSet {
            preferences?.set(masked, forKey: "hideAmounts")
            refreshWidget()
        }
    }
    var appearance: LedgerAppearance = .system {
        didSet {
            appearance.store(in: preferences)
            refreshWidget()
        }
    }
    var theme: LedgerTheme = .blue {
        didSet {
            theme.store(in: preferences)
            refreshWidget()
        }
    }
    var receiptPrompts = ReceiptPrompts() {
        didSet { receiptPrompts.store(in: preferences) }
    }
    private var toastTask: Task<Void, Never>?
    private var activeDay = Date()

    init() {
        #if DEBUG
        let flags = ProcessInfo.processInfo.arguments
        demo = flags.contains("-demo")
        let memory = demo || flags.contains("-isolated") || NSClassFromString("XCTestCase") != nil
        preferences = memory ? nil : .standard
        #else
        demo = false
        let memory = false
        preferences = .standard
        #endif
        covers = CoverLibrary(
            url: preferences == nil ? nil : URL.applicationSupportDirectory.appending(path: "LedgerCover.plist"))
        notificationPreferences = NotificationPreferences(storage: preferences)
        // Check before opening SwiftData. A store with no tutorial flag belongs to an earlier release.
        let existingLedger =
            !memory
            && FileManager.default.fileExists(
                atPath: ModelConfiguration(cloudKitDatabase: .none).url.path)
        let container = try? Ledger.container(memory: memory)
        self.container = container
        self.appearance = LedgerAppearance(preferences: preferences)
        self.theme = LedgerTheme(preferences: preferences)
        self.receiptPrompts = ReceiptPrompts(preferences: preferences)
        self.masked = preferences?.bool(forKey: "hideAmounts") ?? false
        self.autoRecord = preferences?.bool(forKey: "autoRecord") ?? false
        if let container {
            if let preferences {
                needsTutorial = TutorialProgress.shouldPresent(in: preferences, existingLedger: existingLedger)
            }
            self.locations = Locations(context: container.mainContext, demo: demo, storage: preferences)
            #if DEBUG
            if memory, flags.contains("-showTutorial") { needsTutorial = true }
            if demo {
                try? Samples.seed(in: container.mainContext)
                if flags.contains("-map") { tab = .places }
                if flags.contains("-recap") {
                    tab = .places
                    open(.recap)
                }
                if flags.contains("-report") { tab = .report }
                if flags.contains("-settings") { tab = .settings }
                if flags.contains("-shortcuts") {
                    tab = .settings
                    settingsPage = .shortcuts
                }
                if flags.contains("-automatic") {
                    tab = .settings
                    settingsPage = .residents
                }
                if flags.contains("-residentMenuTest") {
                    for (index, name) in ["Garden", "Studio", "Library"].enumerated() {
                        let point = Point(lng: 117.1 + Double(index) / 100, lat: 39.1)
                        locations?.saveResident(ResidentPlace(name: name, center: point, radius: 100))
                    }
                }
                if flags.contains("-manual") { open(.manual) }
                if flags.contains("-cover") { open(.cover) }
                if flags.contains("-import") || flags.contains("-previewImport") {
                    tab = .settings
                    settingsPage = .records
                    open(.transfer)
                }
                if flags.contains("-input") { open(.capture(.select)) }
                if flags.contains("-services") {
                    tab = .settings
                    settingsPage = .services
                }
                if flags.contains("-prompts") {
                    tab = .settings
                    settingsPage = .services
                    open(.prompts)
                }
                if flags.contains("-export") {
                    tab = .settings
                    settingsPage = .records
                    open(.export)
                }
                if flags.contains("-cleanup") {
                    tab = .settings
                    settingsPage = .records
                    open(.cleanup)
                }
            }
            #endif
        }
    }

    func presentTutorialIfNeeded() {
        guard needsTutorial, modal == nil, !busy else { return }
        open(.tutorial)
    }

    func finishTutorial() {
        if needsTutorial {
            if let preferences { TutorialProgress.finish(in: preferences) }
            needsTutorial = false
        }
        modal = nil
    }

    func dayChanged(now: Date = .now) {
        if !now.sameDay(activeDay), day.sameDay(activeDay) { day = now }
        activeDay = now
        confirmOverdue(now: now)
        refreshWidget()
    }

    private func confirmOverdue(now: Date = .now) {
        guard !busy, let context = container?.mainContext else { return }
        // Do not invalidate an open editor. Dismissing it will run the check again.
        var editing: UUID?
        if case .review(let item) = modal?.screen, item.modelContext != nil { editing = item.id }
        do {
            let confirmed = try ShortcutRecorder.confirmOverdue(in: context, now: now, excluding: editing)
            queuedReviews.removeAll { confirmed.contains($0) }
            for id in confirmed { ReceiptNotifications.clear(.review(id)) }
        } catch {
            show("跨日自动确认未完成，账单仍在待确认列表中。")
        }
    }

    private func refreshWidget() {
        guard !isolated, let context = container?.mainContext else { return }
        WidgetPublisher.refresh(in: context)
    }

    func receiveHomeAction(_ action: HomeAction) {
        // Keep a partially filled form intact and avoid stacking the same sheet on reactivation.
        if action == .addExpense, case .manual = modal?.screen { return }
        pendingHomeAction = action
        resumeNotifications()
    }

    func open(_ screen: Screen) { modal = Modal(screen: screen) }
    func show(_ message: String) {
        toastTask?.cancel()
        toast = message
        UIAccessibility.post(notification: .announcement, argument: message)
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { toast = nil }
        }
    }

    func deleteRecord(_ bill: Bill) {
        guard let context = container?.mainContext else { return }
        do { try recordUndo.delete(bill, in: context) } catch { show(error.localizedDescription) }
    }

    func importReceipt(_ input: ReceiptInput) throws {
        guard container != nil else { throw LedgerError.storage }
        guard modal == nil && !busy else { throw LedgerError.busy }
        tab = .ledger
        open(.capture(input))
    }

    func recordInBackground(_ input: ReceiptInput) async throws {
        guard let context = container?.mainContext else { throw LedgerError.storage }
        let outcome = try await ShortcutRecorder.process(
            input, in: context, locations: locations, key: isolated ? nil : Secret.deepSeek.read(),
            prompts: receiptPrompts)
        await notify(ReceiptNotifications.requests(for: outcome, masked: masked))
    }

    func setNotification(_ kind: NotificationKind, enabled: Bool) {
        guard notificationPreferences[kind] != enabled else { return }
        notificationPreferences[kind] = enabled
        notificationPreferences.store(kind, in: preferences)
        if !enabled && !isolated {
            Task { await ReceiptNotifications.clear(kind: kind) }
        }
    }

    func notify(_ requests: [UNNotificationRequest]) async {
        let enabled = requests.filter { notificationPreferences.allows($0.identifier) }
        guard !enabled.isEmpty else { return }
        do {
            try await ReceiptNotifications.post(enabled) { self.notificationPreferences.allows($0) }
            notificationUnavailable = false
        } catch {
            // A notification failure must never cause Shortcuts to retry an already committed payment.
            notificationUnavailable = true
        }
    }

    // Form saves give feedback in the app. Only background shortcuts post notifications.
    func didSaveBill(_ bill: Bill, editing: Bool, previousVisitID: UUID?) {
        if editing { ReceiptNotifications.clear(.bill(bill.id)) }
        if let previousVisitID, previousVisitID != bill.visit?.id {
            ReceiptNotifications.clearVisit(previousVisitID)
        }
        show("账单已保存")
    }

    func receive(_ route: ReceiptRoute) {
        guard case .review(let id) = route else { return }
        if !queuedReviews.contains(id) { queuedReviews.append(id) }
        resumeNotifications()
    }

    func resumeNotifications() {
        guard let context = container?.mainContext, modal == nil, !busy else { return }
        confirmOverdue()
        if let action = pendingHomeAction {
            pendingHomeAction = nil
            day = .now
            tab = .ledger
            if action == .addExpense {
                open(.manual)
                return
            }
        }
        while !queuedReviews.isEmpty {
            let id = queuedReviews.removeFirst()
            do {
                let query = FetchDescriptor<PendingReceipt>(predicate: #Predicate { $0.id == id })
                guard let item = try context.fetch(query).first else { throw LedgerError.missing }
                tab = .ledger
                open(.review(item))
                return
            } catch { show("这笔账单已处理或暂时无法打开。") }
        }
    }

    func updateVisit(_ visit: Visit, title: String, observedAt: Date) throws {
        guard let context = container?.mainContext, visit.modelContext === context, !visit.isDeleted else {
            throw LedgerError.missing
        }
        let name = title.trimmed
        guard !name.isEmpty || visit.place.device != nil else { throw LedgerError.model("请填写地点名称。") }
        if name != visit.title {
            visit.title = name
            visit.candidate = false
            visit.reusedName = false
            visit.matchedPreset = false
        }
        visit.observedAt = observedAt
        try Ledger.commit(context)
        ReceiptNotifications.clearVisit(visit.id)
        if !day.sameDay(observedAt) { day = observedAt }
        show("位置记录已更新")
    }

    func saveManualVisit(_ point: Place) throws {
        guard let context = container?.mainContext else { throw LedgerError.storage }
        var place = point
        if point.name.trimmed.isEmpty || point.matchedPreset || point.reusedName {
            place = try locations?.localMatch(for: point) ?? point
        } else if let device = point.device {
            // Keep an explicit name or a search result, but respect area boundaries when merging stays.
            place.residentID = locations?.residentPlace(at: device)?.id
        }
        try Ledger.addVisit(place, source: .manual, in: context)
        day = point.observedAt
        show(demo ? "已添加示例足迹" : "已在本机记录位置")
    }
}

#if DEBUG
enum Samples {
    static let sampleTime = Date().addingTimeInterval(-5 * 60)
    static func receipt() -> String {
        """
        账单详情
        支付成功
        商户名称  山野面包房
        交易时间  \(sampleTime.label("yyyy/MM/dd HH:mm"))
        订单金额  ¥32.80
        优惠券  ¥5.00
        实付金额  ¥27.80
        """
    }

    @MainActor static func seed(in context: ModelContext) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func date(_ offset: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date().addingDays(offset)) ?? .now
        }
        func item(
            _ d: Int, _ h: Int, _ m: Int, _ name: String, _ kind: Category, _ price: Int,
            _ spot: String, _ lng: Double, _ lat: Double
        ) throws {
            let time = date(d, h, m)
            let p = Place(name: spot, observedAt: time, device: Point(lng: lng, lat: lat), accuracy: 18)
            let draft = Draft(
                product: name, category: kind, amount: Money.string(price, grouped: false), time: time,
                source: .demo, place: p)
            try Ledger.save(draft, in: context)
        }
        try item(0, 18, 26, "盒马鲜生", .market, 6380, "天津大悦城", 117.17072, 39.13143)
        try item(0, 15, 42, "Manner Coffee", .food, 1800, "恒隆广场", 117.19516, 39.12604)
        try item(0, 12, 15, "西北角牛肉面", .food, 3200, "南开区", 117.1592, 39.1420)
        try item(0, 8, 34, "天津地铁", .transit, 300, "营口道站", 117.18759, 39.11625)
        try item(0, 8, 9, "早点铺", .food, 980, "五大道", 117.19421, 39.10731)
        try Ledger.addVisit(
            Place(
                name: "民园广场", observedAt: date(0, 9, 20), device: Point(lng: 117.1952, lat: 39.1048), accuracy: 26),
            source: .automatic, in: context)
        try Ledger.addVisit(
            Place(
                name: "海河沿岸", observedAt: date(0, 16, 30), device: Point(lng: 117.1905, lat: 39.1316), accuracy: 35),
            source: .automatic, in: context)
        // Include a complete prior-year sample even in January, without writing to the user's ledger.
        let lastYear = RecordCleanup.previousYear()
        let archiveDay = calendar.date(from: DateComponents(year: lastYear, month: 6, day: 15))!
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: archiveDay).day!
        try item(offset, 9, 30, "老街早点", .food, 1200, "古文化街", 117.188, 39.143)
        try Ledger.addVisit(
            Place(name: "海河广场", observedAt: date(offset, 10, 15), device: Point(lng: 117.19, lat: 39.14)),
            source: .demo, in: context)
        let merchants: [(String, Category, Int)] = [
            ("轻食沙拉", .food, 2680), ("便利店", .market, 1560), ("哔哩哔哩", .leisure, 2500),
            ("滴滴出行", .transit, 2180), ("书店", .leisure, 4900), ("盒马鲜生", .market, 12380),
            ("小区电费", .living, 10000), ("学校食堂", .food, 1450), ("京东", .online, 8900),
            ("日式拉面", .food, 3400), ("水果店", .market, 3760),
        ]
        for i in 1...48 {
            for n in 0..<(i % 3 + 1) {
                let m = merchants[(i * 3 + n * 2) % merchants.count]
                let draft = Draft(
                    product: m.0, category: m.1, amount: Money.string(m.2, grouped: false),
                    time: date(-i, 10 + n * 3, (i * 7) % 60), source: .demo)
                try Ledger.save(draft, in: context)
            }
        }
    }
}
#endif
