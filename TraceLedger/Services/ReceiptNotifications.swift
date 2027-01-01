import Foundation
import UIKit
import UserNotifications

enum ReceiptRoute: Hashable, Sendable {
    case bill(UUID)
    case review(UUID)

    // The request ID is also the deep link. No receipt or image goes into userInfo.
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

enum ReceiptNotifications {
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

    /// Called only from the user's opt-in action. Posting never asks for permission.
    static func authorize() async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .notDetermined else { return authorized(status) }
        let active = await MainActor.run { UIApplication.shared.applicationState == .active }
        guard active else { return false }
        return try await center.requestAuthorization(options: [.alert, .sound])
    }

    static func available() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return authorized(settings.authorizationStatus)
            && (settings.alertSetting == .enabled || settings.notificationCenterSetting == .enabled
                || settings.lockScreenSetting == .enabled)
    }

    static func post(_ route: ReceiptRoute, draft: Draft?, reason: String?, masked: Bool) async throws {
        guard await available() else { throw Failure.unavailable }
        let notification = request(route, draft: draft, reason: reason, masked: masked)
        try await UNUserNotificationCenter.current().add(notification)
    }

    static func clear(_ route: ReceiptRoute) {
        let ids = [route.notificationID]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func request(
        _ route: ReceiptRoute, draft: Draft?, reason: String?, masked: Bool
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "receipts"
        content.sound = .default
        switch route {
        case .bill:
            content.title = "已自动记账"
            if let draft {
                let merchant = draft.product.trimmed.prefix(while: { !$0.isNewline }).prefix(32)
                var fields = [draft.time.label("HH:mm")]
                if !merchant.isEmpty { fields.append(String(merchant)) }
                if !masked, let cents = draft.cents { fields.append("¥" + Money.string(cents)) }
                fields.append(draft.category.rawValue)
                content.body = fields.joined(separator: " · ")
            } else {
                content.body = "点按查看或修改这笔账单。"
            }
        case .review:
            content.title = "账单待确认"
            let timestamp = (draft?.time ?? .now).label("HH:mm")
            content.body = timestamp + " · " + reviewMessage(reason ?? "")
        }
        return UNNotificationRequest(identifier: route.notificationID, content: content, trigger: nil)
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
            guard ReceiptRoute(notificationID: notification.request.identifier) != nil else { return [] }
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
