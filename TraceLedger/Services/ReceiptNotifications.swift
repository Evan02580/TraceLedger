import Foundation
import UIKit
import UserNotifications

enum ReceiptRoute: Hashable, Sendable {
    case bill(UUID)
    case review(UUID)

    // Keep old IDs for clearing existing notifications. Only reviews open an editor.
    var notificationID: String {
        switch self {
        case .bill(let id): "receipt.bill." + id.uuidString
        case .review(let id): "receipt.review." + id.uuidString
        }
    }

    init?(notificationID: String) {
        let parts = notificationID.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "receipt", let id = UUID(uuidString: String(parts[2])) else {
            return nil
        }
        switch parts[1] {
        case "bill": self = .bill(id)
        case "review": self = .review(id)
        default: return nil
        }
    }
}

enum NotificationKind: String, CaseIterable, Sendable {
    case bill, review, visit

    init?(identifier: String) {
        if let receipt = ReceiptRoute(notificationID: identifier) {
            switch receipt {
            case .bill: self = .bill
            case .review: self = .review
            }
        } else {
            let prefix = ReceiptNotifications.visitPrefix
            guard identifier.hasPrefix(prefix), UUID(uuidString: String(identifier.dropFirst(prefix.count))) != nil
            else { return nil }
            self = .visit
        }
    }

    fileprivate var key: String { "notifications." + rawValue }
}

struct NotificationPreferences: Equatable, Sendable {
    private var disabled: Set<NotificationKind> = []

    init(storage: UserDefaults?) {
        for kind in NotificationKind.allCases where storage?.object(forKey: kind.key) as? Bool == false {
            disabled.insert(kind)
        }
    }

    subscript(kind: NotificationKind) -> Bool {
        get { !disabled.contains(kind) }
        set {
            if newValue { disabled.remove(kind) } else { disabled.insert(kind) }
        }
    }

    func store(_ kind: NotificationKind, in storage: UserDefaults?) {
        storage?.set(self[kind], forKey: kind.key)
    }

    func allows(_ identifier: String) -> Bool {
        guard let kind = NotificationKind(identifier: identifier) else { return false }
        return self[kind]
    }
}

enum ReceiptNotifications {
    fileprivate static let visitPrefix = "visit."

    private enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "通知未开启，请打开迹账查看处理结果。" }
    }

    // UNUserNotificationCenter holds a weak delegate. Install during app initialization
    // so a tap that launches the app can reach the same handler as a foreground tap.
    @MainActor private static var delegate: Delegate?

    @MainActor static func install(_ onOpen: @escaping @MainActor @Sendable (ReceiptRoute) -> Void) {
        let handler = Delegate(onOpen)
        delegate = handler
        UNUserNotificationCenter.current().delegate = handler
    }

    static func authorized(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral: true
        case .denied, .notDetermined: false
        @unknown default: false
        }
    }

    /// Called only for foreground actions. Background shortcuts never prompt for access.
    @MainActor static func authorize() async throws {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .notDetermined, UIApplication.shared.applicationState == .active else { return }
        _ = try await center.requestAuthorization(options: [.alert, .sound])
    }

    static func available(_ settings: UNNotificationSettings) -> Bool {
        return authorized(settings.authorizationStatus)
            && (settings.alertSetting == .enabled || settings.notificationCenterSetting == .enabled
                || settings.lockScreenSetting == .enabled)
    }

    @MainActor static func post(_ requests: [UNNotificationRequest], allows: (String) -> Bool) async throws {
        let center = UNUserNotificationCenter.current()
        guard available(await center.notificationSettings()) else { throw Failure.unavailable }
        for request in requests where allows(request.identifier) {
            do {
                try await center.add(request)
            } catch {
                // Some sessions accept immediate notifications but reject scheduling. Retry only
                // the companion banner with its original identifier, never the ledger operation.
                guard let delay = request.trigger as? UNTimeIntervalNotificationTrigger else { throw error }
                try await Task.sleep(for: .seconds(delay.timeInterval))
                guard allows(request.identifier) else { continue }
                try await center.add(
                    UNNotificationRequest(identifier: request.identifier, content: request.content, trigger: nil))
            }
            // A switch may have changed while the notification was being scheduled.
            if !allows(request.identifier) { clear([request.identifier]) }
        }
    }

    static func clear(kind: NotificationKind) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let ids = (pending + delivered).filter { NotificationKind(identifier: $0) == kind }
        if !ids.isEmpty { clear(ids) }
    }

    static func clear(_ route: ReceiptRoute) {
        clear([route.notificationID])
    }

    static func clearVisit(_ id: UUID) {
        clear([visitPrefix + id.uuidString])
    }

    private static func clear(_ ids: [String]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func requests(for outcome: ShortcutRecorder.Outcome, masked: Bool) -> [UNNotificationRequest] {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "receipts"
        content.sound = .default
        let draft = outcome.draft
        let timestamp = draft.time.label("HH:mm")
        switch outcome.route {
        case .bill:
            content.title = "已自动记账"
            let merchant = draft.product.trimmed.prefix(while: { !$0.isNewline }).prefix(32)
            var fields = [timestamp, draft.category.rawValue]
            if !masked, let cents = draft.cents { fields.append("¥" + Money.string(cents)) }
            if !merchant.isEmpty { fields.append(String(merchant)) }
            content.body = fields.joined(separator: " · ")
        case .review:
            content.title = "账单待确认"
            content.body = timestamp + " · " + reviewMessage(outcome.reason ?? "")
        }
        let receipt = UNNotificationRequest(
            identifier: outcome.route.notificationID, content: content, trigger: nil)
        guard let id = outcome.visitID, let place = draft.place else { return [receipt] }
        return [receipt, visitRequest(id: id, place: place, afterBill: true)]
    }

    static func visitRequest(id: UUID, place: Place, afterBill: Bool = false) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "visits"
        content.sound = .default
        content.title = "已记录位置"
        let name = place.displayName.prefix(while: { !$0.isNewline })
        content.body = place.observedAt.label("HH:mm") + " · " + name
        // Let the system deliver the second banner even if Shortcuts has already suspended us.
        let trigger = afterBill ? UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false) : nil
        return UNNotificationRequest(identifier: visitPrefix + id.uuidString, content: content, trigger: trigger)
    }

    private static func reviewMessage(_ reason: String) -> String {
        // Never interpolate OCR, service errors or an unconfirmed draft into a lock-screen notification.
        if reason.contains("重复") || reason.contains("相同") { return "可能重复记账，请核对后再保存。" }
        if reason.contains("多笔") { return "可能包含多笔交易，请核对要保存的账单。" }
        if reason.contains("交易状态") { return "请先确认这笔交易是否付款成功。" }
        if reason.contains("快捷指令") { return "请在付款详情页重新截屏。" }
        if reason.contains("金额") { return "付款金额需要核对，点按确认。" }
        if reason.contains("商户") || reason.contains("商家") { return "商户名称需要核对，点按确认。" }
        if reason.contains("时间") { return "消费时间需要核对，点按确认。" }
        if reason.contains("未识别") || reason.contains("未能识别") { return "未识别出完整账单，点按补填。" }
        return "未自动保存，请点按核对账单。"
    }

    private final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        let onOpen: @MainActor @Sendable (ReceiptRoute) -> Void

        init(_ onOpen: @escaping @MainActor @Sendable (ReceiptRoute) -> Void) {
            self.onOpen = onOpen
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions {
            let id = notification.request.identifier
            guard await AppState.shared.notificationPreferences.allows(id) else { return [] }
            return [.banner, .list, .sound]
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping @Sendable () -> Void
        ) {
            let tapped = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            let route = ReceiptRoute(notificationID: response.notification.request.identifier)
            // UIKit restores the scene from this completion handler. The async delegate bridge
            // may call it on a worker thread even when navigation itself hops to MainActor.
            Task { @MainActor [onOpen] in
                defer { completionHandler() }
                if tapped, let route { onOpen(route) }
            }
        }
    }
}
