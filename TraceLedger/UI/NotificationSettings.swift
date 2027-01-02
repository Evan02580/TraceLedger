import SwiftUI
import UserNotifications

extension NotificationKind {
    fileprivate var title: String {
        switch self {
        case .bill: "成功记账通知"
        case .review: "待确认账单通知"
        case .visit: "位置记录通知"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .bill: "checkmark.circle"
        case .review: "doc.text.magnifyingglass"
        case .visit: "mappin.and.ellipse"
        }
    }

    private var purpose: String {
        switch self {
        case .bill: "快捷指令在后台成功入账后提醒你。"
        case .review: "识别不完整、疑似重复等需要核对时提醒你。"
        case .visit: "快捷指令随账单保存地点或单独记录足迹后提醒你。"
        }
    }

    fileprivate var explanation: String {
        purpose + "\n\n关闭时会一并移除这类已送达和待发送的通知，不影响记账和足迹记录。"
    }
}

struct NotificationSettings: View {
    @Environment(AppState.self) private var state
    private let reviewReminder = "待确认账单仍会保存在 App 内，需要自己打开「账本」查看。"

    var body: some View {
        NotificationPermissionRow()
        SettingsGroup {
            ForEach(NotificationKind.allCases, id: \.self) { kind in
                SettingsToggle(
                    title: kind.title, symbol: kind.symbol,
                    isOn: Binding(
                        get: { state.notificationPreferences[kind] },
                        set: { state.setNotification(kind, enabled: $0) }
                    ), explanation: kind.explanation)
            }
        }
        .onChange(of: state.notificationPreferences[.review]) { _, enabled in
            if !enabled { UIAccessibility.post(notification: .announcement, argument: reviewReminder) }
        }
        if !state.notificationPreferences[.review] {
            Message(text: reviewReminder, warning: true)
        }
    }
}

struct NotificationPermissionRow: View {
    @Environment(\.scenePhase) private var phase
    @Environment(AppState.self) private var state
    @State private var settings: UNNotificationSettings?
    @State private var requesting = false
    @State private var requestFailed = false
    var inTutorial = false

    private var status: String {
        guard let settings else { return "正在读取" }
        switch settings.authorizationStatus {
        case .notDetermined: return "尚未请求"
        case .denied: return "未允许"
        case .provisional: return "静默通知"
        case .ephemeral: return "临时允许"
        case .authorized: return ReceiptNotifications.available(settings) ? "已允许" : "提醒方式已关闭"
        @unknown default: return "暂不可用"
        }
    }

    private var detail: String {
        if let settings, settings.authorizationStatus != .notDetermined, !ReceiptNotifications.available(settings) {
            return "想收到快捷指令的处理结果，可在系统「设置 → App → 迹账 → 通知」中开启提醒。关闭通知不影响记录。"
        }
        return "提醒快捷指令的处理结果。锁屏可能显示商户、金额或地名，不允许通知也能正常记录。"
    }

    var body: some View {
        Group {
            if inTutorial {
                PermissionCard(title: "系统通知", symbol: "bell", status: status, detail: detail) {
                    controls
                }
            } else {
                SettingsGroup {
                    SettingsInfoRow(title: "系统通知", symbol: "bell", explanation: detail) {
                        Text(status).font(.subheadline).foregroundStyle(Ink.sub)
                    }
                    controls
                }
            }
        }
        .task(id: phase) {
            if phase == .active && !requesting { await refresh() }
        }
    }

    @ViewBuilder private var controls: some View {
        if let settings {
            if requestFailed && !ReceiptNotifications.available(settings) {
                Message(text: "暂时无法请求通知权限，请稍后重试或前往系统设置。", warning: true)
                    .padding(.vertical, 10)
            } else if state.notificationUnavailable && ReceiptNotifications.available(settings) {
                Message(text: "上次通知未能发送，请在账本中查看处理结果。", warning: true)
                    .padding(.vertical, 10)
            }
            if !ReceiptNotifications.available(settings) {
                let first = settings.authorizationStatus == .notDetermined
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { actions(first: first) }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) { actions(first: first) }
                }
                .frame(maxWidth: .infinity, minHeight: settingsRowHeight, alignment: .leading)
                .padding(.leading, inTutorial ? 0 : 36)
            }
        }
    }

    @ViewBuilder private func actions(first: Bool) -> some View {
        if first {
            Button(action: request) {
                SettingsActionLabel(title: "允许通知")
            }.buttonStyle(Press()).disabled(requesting)
        }
        SystemSettingsLink(notifications: !first)
    }

    private func refresh() async {
        let updated = await UNUserNotificationCenter.current().notificationSettings()
        if !Task.isCancelled { settings = updated }
    }

    private func request() {
        guard !requesting, phase == .active else { return }
        requesting = true
        requestFailed = false
        Task {
            do { try await ReceiptNotifications.authorize() } catch { requestFailed = true }
            await refresh()
            requesting = false
        }
    }
}

struct LocationPermissionRow: View {
    @Environment(Locations.self) private var locations

    private var detail: String {
        if locations.status == .denied {
            return "仅在选点、记录足迹或补充地点时定位。可在系统「设置 → App → 迹账 → 位置」中更改授权，也可以手动选点。"
        }
        return "只在记录位置、地图选点或为账单补充地点时使用，不持续跟踪。也可以手动选点。"
    }

    var body: some View {
        PermissionCard(title: "定位", symbol: "location", status: status, detail: detail) {
            if locations.status == .notDetermined {
                Button {
                    locations.requestAccess()
                } label: {
                    SettingsActionLabel(title: "允许定位")
                }.buttonStyle(Press())
            } else if locations.status == .denied {
                SystemSettingsLink(notifications: false)
            }
        }
    }

    private var status: String {
        switch locations.status {
        case .authorizedAlways, .authorizedWhenInUse: "已允许"
        case .notDetermined: "尚未请求"
        case .denied: "未允许"
        case .restricted: "受限"
        @unknown default: "暂不可用"
        }
    }
}

private struct PermissionCard<Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    let title: String
    let symbol: String
    let status: String
    let detail: String
    @ViewBuilder var actions: Actions

    var body: some View {
        SettingsGroup {
            VStack(alignment: .leading, spacing: 10) {
                let layout =
                    type.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    SettingsIcon(symbol: symbol)
                    layout {
                        Text(title).font(.headline)
                        if !type.isAccessibilitySize { Spacer(minLength: 0) }
                        Text(status).font(.subheadline).foregroundStyle(Ink.sub)
                    }
                }.accessibilityElement(children: .combine)
                Text(detail).font(.subheadline).lineSpacing(2).foregroundStyle(Ink.sub)
                    .fixedSize(horizontal: false, vertical: true)
                actions
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
        }
    }
}

private struct SystemSettingsLink: View {
    @Environment(\.ledgerPalette) private var palette
    let notifications: Bool

    var body: some View {
        let address =
            notifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString
        if let url = URL(string: address) {
            Link(destination: url) {
                HStack(spacing: 4) {
                    Text("前往系统设置")
                    Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(palette.accent)
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(Press())
        }
    }
}
