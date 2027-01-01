import QuickLook
import SwiftUI

struct Settings: View {
    @Environment(AppState.self) var state
    @Environment(Locations.self) var locations
    var body: some View {
        @Bindable var manager = locations
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Header("设置") { DemoTag() }
                VStack(spacing: 0) {
                    NavigationRow(title: "快捷指令", symbol: "square.stack.3d.up") { state.open(.shortcuts) }
                    Divider().padding(.leading, 36)
                    NavigationRow(
                        title: "账本封面", symbol: "photo",
                        detail: state.covers.choice == nil ? "海河" : "自定义"
                    ) { state.open(.cover) }
                    Divider().padding(.leading, 36)
                    NavigationRow(title: "识别与地图服务", symbol: "text.viewfinder") { state.open(.services) }
                    Divider().padding(.leading, 36)
                    NavigationRow(title: "自定义提示词", symbol: "text.quote") { state.open(.prompts) }
                    Divider().padding(.leading, 36)
                    NavigationRow(title: "优先匹配的地点", symbol: "mappin.and.ellipse") { state.open(.sampling) }
                }.padding(.horizontal, 16).settingsGroup()
                VStack(alignment: .leading, spacing: 0) {
                    AutomaticRecordingToggle()
                    Divider()
                    SettingsToggle(
                        title: "记账时补充地点", isOn: $manager.attach,
                        explanation: "识别账单时，只为过去 15 分钟内的餐饮、超市、娱乐和医疗消费补充地点。")
                    Divider()
                    AppearanceToggle()
                }.tint(Ink.positive).padding(.horizontal, 16).settingsGroup()
                VStack(spacing: 0) {
                    NavigationRow(title: "导入账单和位置", symbol: "square.and.arrow.down") { state.open(.transfer) }
                    Divider().padding(.leading, 36)
                    NavigationRow(title: "导出账单和位置", symbol: "square.and.arrow.up", detail: "Excel / CSV") {
                        state.open(.export)
                    }
                    Divider().padding(.leading, 36)
                    NavigationRow(title: "批量删除记录", symbol: "trash") { state.open(.cleanup) }
                }.padding(.horizontal, 16).settingsGroup()
                VStack(alignment: .leading, spacing: 6) {
                    Text(state.demo ? "示例账本会在重启后重置。" : "账单和位置保存在这台设备上。")
                    Text("截图在本机识别。启用 DeepSeek 会发送账单文字，启用高德会发送地点查询。底图由系统地图提供。")
                }.font(.footnote).foregroundStyle(Ink.sub).lineSpacing(2).padding(.horizontal, 6)
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("迹账 \(version)").font(.footnote).foregroundStyle(Ink.sub)
                        .frame(maxWidth: .infinity)
                }
            }.screenMargins()
        }.background(Ink.canvas.ignoresSafeArea())
    }
}

private struct SettingsToggle: View {
    let title: String
    @Binding var isOn: Bool
    let explanation: String
    var requesting = false
    var notificationsUnavailable = false

    var body: some View {
        HStack(spacing: 0) {
            Text(title).lineLimit(1).minimumScaleFactor(0.7).accessibilityHidden(true)
            SettingsInfo(
                label: title + "说明", explanation: explanation, notificationsUnavailable: notificationsUnavailable)
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn).labelsHidden().accessibilityLabel(title)
                .disabled(requesting).layoutPriority(1)
        }.frame(minHeight: 52)
    }
}

private struct SettingsInfo: View {
    let label: String
    let explanation: String
    var notificationsUnavailable = false
    @State private var showInfo = false
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 238

    var body: some View {
        Button {
            showInfo = true
        } label: {
            Image(systemName: notificationsUnavailable ? "info.circle.fill" : "info.circle")
                .foregroundStyle(notificationsUnavailable ? Ink.caution : Ink.sub)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(Press()).accessibilityLabel(label)
        .accessibilityValue(notificationsUnavailable ? "通知未开启" : "")
        .popover(isPresented: $showInfo, attachmentAnchor: .rect(.bounds)) {
            VStack(alignment: .leading, spacing: 10) {
                Text(explanation)
                if notificationsUnavailable {
                    Text("暂时无法发送通知。请在账本查看已记账和待确认的记录。")
                        .foregroundStyle(Ink.caution)
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("前往通知设置", destination: url)
                            .tint(Ink.accent).frame(minHeight: 44)
                    }
                }
            }
            .font(.subheadline).foregroundStyle(Ink.main).lineSpacing(3)
            .frame(width: min(width, 262), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true).padding(16)
            .presentationCompactAdaptation(.popover)
        }
    }
}

private struct AppearanceToggle: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = Binding(
            get: { (state.appearance.colorScheme ?? colorScheme) == .dark },
            set: { state.appearance = $0 ? .dark : .light })
        HStack(spacing: 12) {
            Text("深色模式").accessibilityHidden(true)
            Spacer(minLength: 0)
            if state.appearance == .system {
                Text("跟随系统").font(.subheadline).foregroundStyle(Ink.sub)
            } else {
                Button("跟随系统") { state.appearance = .system }
                    .font(.subheadline).foregroundStyle(Ink.accent)
                    .frame(minHeight: 44).buttonStyle(Press())
                    .accessibilityHint("恢复随系统切换外观")
            }
            Toggle("深色模式", isOn: isDark).labelsHidden()
                .accessibilityLabel("深色模式").layoutPriority(1)
        }.lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 52)
    }
}

private struct AutomaticRecordingToggle: View {
    @Environment(AppState.self) private var state
    @Environment(\.scenePhase) private var phase
    @State private var requesting = false

    var body: some View {
        SettingsToggle(
            title: "自动记账", isOn: Binding(get: { state.autoRecord }, set: setEnabled),
            explanation: "快捷指令在后台记账，点通知可修改。识别失败、信息不全或疑似重复的账单会留在账本里待确认。",
            requesting: requesting,
            notificationsUnavailable: state.autoRecord && state.notificationUnavailable && !requesting
        )
        .task(id: phase) {
            guard phase == .active, state.autoRecord, !requesting else { return }
            state.notificationUnavailable = !(await ReceiptNotifications.available())
        }
    }

    private func setEnabled(_ enabled: Bool) {
        state.autoRecord = enabled
        guard enabled else { return }
        requesting = true
        Task {
            _ = try? await ReceiptNotifications.authorize()
            state.notificationUnavailable = !(await ReceiptNotifications.available())
            requesting = false
        }
    }
}

extension View {
    fileprivate func settingsGroup() -> some View {
        background(Ink.panel, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

private struct NavigationRow: View {
    let title: String
    let symbol: String
    var detail = ""
    var action: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let stacked = type >= .xxLarge && !detail.isEmpty
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 8))
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(Ink.sub)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: 24).accessibilityHidden(true)
                layout {
                    Text(title).multilineTextAlignment(.leading)
                    if !stacked { Spacer(minLength: 0) }
                    if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Ink.sub) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(Ink.sub)
            }.padding(.vertical, 6).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(Press())
    }
}

struct Integrations: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    shortcutRow("截屏记账", symbol: "text.viewfinder", kind: .receipt)
                    Divider().padding(.leading, 36)
                    shortcutRow("记录位置", symbol: "location.fill", kind: .location)
                }.padding(.horizontal, 16).settingsGroup()
                    .frame(maxWidth: 580).padding(.horizontal, 18).padding(.top, 12)
            }.sheetStyle().navigationTitle("快捷指令")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.presentationDetents(type.isAccessibilitySize ? [.large] : [.height(240), .large])
    }

    private func shortcutRow(_ title: String, symbol: String, kind: BundledShortcut) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Ink.accent).frame(width: 24).accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 0)
            ImportShortcut(kind: kind, compact: true).layoutPriority(1)
        }.frame(minHeight: 60)
    }
}

enum BundledShortcut: String {
    case receipt = "迹账截屏记账"
    case location = "迹账记录位置"
    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "shortcut") }
    var title: String { self == .receipt ? "一键导入截屏记账" : "导入记录位置" }
}

struct ImportShortcut: View {
    let kind: BundledShortcut
    var prominent = true
    var compact = false
    @Environment(\.dismiss) private var dismiss
    @State private var preview: URL?
    @State private var missing = false
    var body: some View {
        Button {
            guard let url = kind.url else {
                missing = true
                return
            }
            UIApplication.shared.open(url) { accepted in
                if accepted { dismiss() } else { preview = url }
            }
        } label: {
            if compact {
                Text("导入").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Ink.accent)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .background(Ink.chip, in: Capsule())
                    .frame(minWidth: 60, minHeight: 48)
            } else {
                ActionLabel(
                    text: kind.title, symbol: "square.and.arrow.down", primary: prominent && kind == .receipt)
            }
        }.buttonStyle(Press()).accessibilityLabel(kind.title).quickLookPreview($preview)
            .alert("未找到快捷指令文件", isPresented: $missing) {
                Button("好", role: .cancel) {}
            } message: {
                Text("当前版本缺少「\(kind.rawValue)」文件，请更新迹账后再试。")
            }
    }
}

struct ServiceSettings: View {
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if state.isolated {
                        Message(text: "预览中不读取或保存真实密钥。", symbol: "lock")
                    }
                    VStack(spacing: 0) {
                        ServicePanel(
                            kind: .deepSeek, title: "DeepSeek",
                            info: "使用 deepseek-flash 整理账单。启用后会发送账单文字、当前时间和对应提示词，原始图片留在本机。可能产生 API 费用。")
                        Divider()
                        ServicePanel(
                            kind: .amap, title: "高德地图",
                            info: "使用高德 Web 服务密钥。查找地点时会发送转换后的坐标和查询词，例如预设地点或商户名。")
                    }
                    .padding(.horizontal, 16).settingsGroup()
                    Message(text: "密钥保存在本机钥匙串。移除后恢复本机处理，已存记录不受影响。", symbol: "key")
                }.screenMargins()
            }
            .scrollDismissesKeyboard(.interactively).sheetStyle().navigationTitle("识别与地图服务")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents(type >= .xxLarge ? [.large] : [.height(state.isolated ? 405 : 370), .large])
    }
}

private struct ServicePanel: View {
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    let kind: Secret
    let title: String
    let info: String
    @State private var input = ""
    @State private var configured = false
    @State private var failure: String?
    @State private var confirm = false
    @FocusState private var focused: Bool

    var body: some View {
        let layout =
            type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 4) {
            layout {
                HStack(spacing: 0) {
                    Text(title).font(.headline)
                    SettingsInfo(label: title + " 说明", explanation: info)
                }
                if !type.isAccessibilitySize { Spacer(minLength: 0) }
                HStack(spacing: 12) {
                    Text(configured ? "已启用" : "未启用").font(.footnote)
                        .foregroundStyle(configured ? Ink.positive : Ink.sub)
                    if configured {
                        Button("移除", role: .destructive) { confirm = true }
                            .font(.subheadline).frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("移除 " + title + " 密钥")
                            .confirmationDialog(
                                "移除 \(title) 密钥并关闭此服务？", isPresented: $confirm, titleVisibility: .visible
                            ) {
                                Button("移除", role: .destructive) { write("") }
                                Button("取消", role: .cancel) {}
                            }
                    }
                }
            }
            layout {
                SecureField(configured ? "输入新密钥" : "输入 API Key", text: $input)
                    .accessibilityLabel(title + " 密钥")
                    .font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused).submitLabel(.done).onSubmit { save() }
                    .onChange(of: input) { _, _ in failure = nil }
                    .frame(minHeight: 44).padding(.horizontal, 12)
                    .background(Ink.canvas, in: RoundedRectangle(cornerRadius: 10))
                Button(action: save) {
                    Text(configured ? "更新密钥" : "保存并启用")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Ink.accent)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Ink.chip, in: RoundedRectangle(cornerRadius: 10))
                }.fixedSize(horizontal: true, vertical: false)
                    .buttonStyle(Press()).disabled(input.trimmed.isEmpty)
                    .opacity(state.isolated || input.trimmed.isEmpty ? 0.55 : 1)
            }
            .disabled(state.isolated)
            if let failure { Message(text: failure, warning: true).padding(.top, 4) }
        }
        .padding(.top, 4).padding(.bottom, 14)
        .onAppear { configured = !state.isolated && kind.read() != nil }
    }

    private func save() {
        guard !input.trimmed.isEmpty, !input.trimmed.contains(where: \.isWhitespace) else {
            failure = "请输入完整密钥，不能含有空格。"
            return
        }
        write(input)
    }

    private func write(_ value: String) {
        guard !state.isolated else { return }
        do {
            try kind.replace(with: value)
            focused = false
            configured = kind.read() != nil
            input = ""
            failure = nil
        } catch { failure = "无法更新钥匙串，请解锁设备后重试。" }
    }
}
