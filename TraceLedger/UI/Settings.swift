import QuickLook
import SwiftUI

struct Settings: View {
    @Environment(AppState.self) private var state
    @Environment(\.ledgerPalette) private var palette

    private func row(_ page: SettingsPage) -> some View {
        NavigationRow(title: page.rawValue, symbol: page.symbol) { state.settingsPage = page }
    }

    var body: some View {
        @Bindable var app = state
        VStack(spacing: 0) {
            Header("设置") { DemoTag() }.pageHeadingMargins()
            ScrollView {
                VStack(spacing: 18) {
                    SettingsGroup {
                        row(.notifications)
                        row(.appearance)
                    }
                    SettingsGroup {
                        row(.shortcuts)
                        row(.residents)
                        row(.services)
                    }
                    SettingsGroup {
                        row(.records)
                        TutorialRow()
                        row(.about)
                    }
                }.screenMargins(top: 18)
            }
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text(version).font(.footnote).foregroundStyle(Ink.sub).padding(.vertical, 16)
                    .accessibilityLabel("迹账版本 \(version)")
            }
        }
        .background(palette.canvas.ignoresSafeArea())
        .navigationTitle("设置")
        .navigationDestination(item: $app.settingsPage) { page in
            SettingsDetail(page: page)
        }
    }
}

private struct SettingsDetail: View {
    @Environment(AppState.self) private var state
    @Environment(Locations.self) private var locations
    @Environment(\.ledgerPalette) private var palette
    let page: SettingsPage

    var body: some View {
        @Bindable var manager = locations
        @Bindable var app = state
        Group {
            switch page {
            case .notifications:
                options { NotificationSettings() }
            case .about:
                options { AboutSettings() }
            case .residents:
                ResidentSettings()
            case .services:
                options {
                    if state.isolated {
                        Message(text: "预览中不读取或保存真实密钥。", symbol: "lock")
                    }
                    SettingsGroup(dividerInset: 0) {
                        ServicePanel(kind: .deepSeek)
                        NavigationRow(title: "识别提示词", symbol: "text.quote", detail: "高级") {
                            state.open(.prompts)
                        }
                    }
                    SettingsGroup(dividerInset: 0) {
                        ServicePanel(kind: .amap)
                    }
                    Message(text: "密钥保存在本机钥匙串。移除后恢复本机处理，已存记录不受影响。", symbol: "key")
                }
            case .appearance:
                options {
                    SettingsGroup {
                        NavigationRow(
                            title: "账本封面", symbol: "photo",
                            detail: state.covers.choice == nil ? "海河" : "自定义"
                        ) { state.open(.cover) }
                        ThemePicker()
                        AppearanceToggle()
                    }
                }
            case .shortcuts:
                options {
                    SettingsGroup {
                        ShortcutRow(kind: .receipt)
                        ShortcutRow(kind: .location)
                    }
                    SettingsGroup {
                        SettingsToggle(
                            title: "快捷指令自动入账", symbol: "bolt", isOn: $app.autoRecord,
                            explanation:
                                "快捷指令在后台记账。未写时间时用当前时间，相差满 3 天时先核对。过零点再打开迹账，会自动确认已核实的单笔消费。疑似重复、付款异常或信息不全的账单仍需手动确认。关闭后会打开表单供你核对。"
                        )
                        SettingsToggle(
                            title: "记账时补充地点", symbol: "location", isOn: $manager.attach,
                            explanation: "识别账单时，仅为 15 分钟内的餐饮、超市、娱乐和医疗消费查找商户。需要允许定位并启用高德地图，匹配到 500 米内的商户后才会随账单保存地点。"
                        )
                    }
                    Message(text: "后台处理结果可在「设置 → 通知」中选择提醒方式。导入「记录位置」后，请先在系统「快捷指令」中运行一次，按提示允许定位。", symbol: "bell")
                    if locations.attach && !locations.authorized && !locations.demo {
                        LocationPermissionRow()
                    }
                }
            case .records:
                options {
                    SettingsGroup {
                        NavigationRow(title: "导入账单和位置", symbol: "square.and.arrow.down") { state.open(.transfer) }
                        NavigationRow(title: "导出账单和位置", symbol: "square.and.arrow.up", detail: "Excel / CSV") {
                            state.open(.export)
                        }
                        NavigationRow(title: "批量删除记录", symbol: "trash", destructive: true) { state.open(.cleanup) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            SettingsBar(title: page.rawValue).background(palette.canvas.ignoresSafeArea(edges: .top))
        }
        .background(palette.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func options(@ViewBuilder content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18, content: content).screenMargins()
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// The stack's shared bar stays at the screen edge during an interactive pop.
// A bar inside the destination keeps the native title and button on the moving page.
private struct SettingsBar: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let title: String

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        controller.bar.standardAppearance = appearance
        controller.bar.scrollEdgeAppearance = appearance
        let item = UINavigationItem(title: title)
        let image = UIImage(
            systemName: "chevron.backward", withConfiguration: UIImage.SymbolConfiguration(weight: .semibold))
        let back = UIBarButtonItem(primaryAction: UIAction(image: image) { [dismiss] _ in dismiss() })
        back.accessibilityLabel = "返回设置"
        back.tintColor = .label
        item.leftBarButtonItem = back
        controller.bar.items = [item]
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.bar.topItem?.title = title
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Controller, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let height = uiViewController.bar.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            .height
        return CGSize(width: width, height: max(44, height))
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        let bar = UINavigationBar()
        private weak var edge: UIGestureRecognizer?
        private weak var previousDelegate: UIGestureRecognizerDelegate?
        private var wasEnabled = false

        override func loadView() { view = bar }

        // A hidden stack bar can disable edge swipes. Restore the native interaction
        // only while this detail is visible, including when a swipe is cancelled.
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let gesture = navigationController?.interactivePopGestureRecognizer,
                gesture.delegate !== self
            else { return }
            edge = gesture
            previousDelegate = gesture.delegate
            wasEnabled = gesture.isEnabled
            gesture.delegate = self
            gesture.isEnabled = true
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            guard let edge, edge.delegate === self else { return }
            edge.delegate = previousDelegate
            edge.isEnabled = wasEnabled
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let navigationController else { return false }
            return navigationController.viewControllers.count > 1
                && navigationController.transitionCoordinator == nil
        }
    }
}

let settingsRowHeight: CGFloat = 52

struct SettingsGroup<Content: View>: View {
    @Environment(\.ledgerPalette) private var palette
    var dividerInset: CGFloat = 36
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider().padding(.leading, dividerInset) }
                    row
                }
            }
        }
        .padding(.horizontal, 16)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

struct SettingsIcon: View {
    @Environment(\.ledgerPalette) private var palette
    let symbol: String
    var destructive = false

    var body: some View {
        Image(systemName: symbol).font(.body.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(destructive ? Ink.red : palette.accent)
            .frame(width: 24).accessibilityHidden(true)
    }
}

private struct ThemePicker: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                label
                Spacer(minLength: 0)
                colors
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                colors
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        }.frame(minHeight: settingsRowHeight)
    }

    private var label: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: "paintpalette")
            Text("主题")
        }
    }

    private var colors: some View {
        HStack(spacing: 0) {
            ForEach(LedgerTheme.allCases, id: \.self) { theme in
                let selected = state.theme == theme
                Button {
                    state.theme = theme
                } label: {
                    Circle().fill(theme.palette.button).frame(width: 26, height: 26)
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(theme.palette.buttonLabel)
                                Circle().stroke(theme.palette.accent, lineWidth: 2).padding(-4)
                            }
                        }
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(Press()).accessibilityLabel(theme.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

struct SettingsToggle: View {
    @Environment(\.ledgerPalette) private var palette
    let title: String
    let symbol: String
    @Binding var isOn: Bool
    let explanation: String

    var body: some View {
        SettingsInfoRow(title: title, symbol: symbol, explanation: explanation, accessoryIncludesTitle: true) {
            Toggle(title, isOn: $isOn).tint(palette.button).labelsHidden().accessibilityLabel(title)
        }
    }
}

struct SettingsInfoRow<Accessory: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    let title: String
    let symbol: String
    let explanation: String
    var accessoryIncludesTitle = false
    @ViewBuilder var accessory: Accessory

    var body: some View {
        let layout =
            type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            HStack(spacing: 12) {
                SettingsIcon(symbol: symbol)
                Text(title).fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(accessoryIncludesTitle)
            }.layoutPriority(1)
            HStack(spacing: 0) {
                SettingsInfo(label: title + "说明", explanation: explanation)
                Spacer(minLength: 0)
                accessory
            }
        }.padding(.vertical, type.isAccessibilitySize ? 12 : 0).frame(minHeight: settingsRowHeight)
    }
}

private struct SettingsInfo: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height
    let label: String
    let explanation: String
    @State private var showInfo = false
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 238

    var body: some View {
        Button {
            showInfo = true
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(Ink.sub)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(Press()).accessibilityLabel(label)
        .popover(isPresented: $showInfo, attachmentAnchor: .rect(.bounds)) {
            let text = Text(explanation)
                .font(.subheadline).foregroundStyle(Ink.main).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if type.isAccessibilitySize || height == .compact {
                    ScrollView { text }.frame(idealHeight: 290)
                } else {
                    text
                }
            }
            .frame(width: min(width, 262), alignment: .leading).padding(16)
            .presentationCompactAdaptation(.popover)
        }
    }
}

private struct AppearanceToggle: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = Binding(
            get: { (state.appearance.colorScheme ?? colorScheme) == .dark },
            set: { state.appearance = $0 ? .dark : .light })
        HStack(spacing: 12) {
            SettingsIcon(symbol: "moon")
            Text("深色模式").accessibilityHidden(true)
            Spacer(minLength: 0)
            if state.appearance == .system {
                Text("跟随系统").font(.subheadline).foregroundStyle(Ink.sub)
            } else {
                Button("跟随系统") { state.appearance = .system }
                    .font(.subheadline).foregroundStyle(palette.accent)
                    .frame(minHeight: 44).buttonStyle(Press())
                    .accessibilityHint("恢复随系统切换外观")
            }
            Toggle("深色模式", isOn: isDark).tint(palette.button).labelsHidden()
                .accessibilityLabel("深色模式").layoutPriority(1)
        }.lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: settingsRowHeight)
    }
}

struct NavigationRow: View {
    let title: String
    let symbol: String
    var detail = ""
    var destructive = false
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
                SettingsIcon(symbol: symbol, destructive: destructive)
                layout {
                    Text(title).multilineTextAlignment(.leading).foregroundStyle(destructive ? Ink.red : Ink.main)
                    if !stacked { Spacer(minLength: 0) }
                    if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Ink.sub) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.weight(.medium))
                    .foregroundStyle(destructive ? Ink.red : Ink.sub)
            }.padding(.vertical, 6).frame(minHeight: settingsRowHeight).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(title).accessibilityValue(detail)
    }
}

enum BundledShortcut: String {
    case receipt = "迹账截屏记账"
    case location = "迹账记录位置"
    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "shortcut") }
    var title: String { self == .receipt ? "截屏记账" : "记录位置" }
}

struct SettingsActionLabel: View {
    @Environment(\.ledgerPalette) private var palette
    let title: String

    var body: some View {
        Text(title).font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(palette.chip, in: Capsule())
            .frame(minWidth: 60, minHeight: 48)
    }
}

private struct ShortcutRow: View {
    let kind: BundledShortcut
    @State private var preview: URL?
    @State private var missing = false

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: kind == .receipt ? "viewfinder" : "location.circle")
            Text(kind.title)
            Spacer(minLength: 0)
            Button {
                guard let url = kind.url else {
                    missing = true
                    return
                }
                Task {
                    if !(await UIApplication.shared.open(url)) { preview = url }
                }
            } label: {
                SettingsActionLabel(title: "导入")
            }
            .buttonStyle(Press()).layoutPriority(1)
            .accessibilityLabel(kind == .receipt ? "一键导入截屏记账" : "导入记录位置")
            .quickLookPreview($preview)
            .alert("未找到快捷指令文件", isPresented: $missing) {
                Button("好", role: .cancel) {}
            } message: {
                Text("当前版本缺少「\(kind.rawValue)」文件，请更新迹账后再试。")
            }
        }.frame(minHeight: settingsRowHeight)
    }
}

extension Secret {
    fileprivate var title: String { self == .deepSeek ? "DeepSeek" : "高德地图" }
    fileprivate var disclosure: String {
        switch self {
        case .deepSeek: "启用后，模型识别会发送账单文字、当前时间和提示词，不上传图片。"
        case .amap: "启用后，附近查询会发送坐标，查找商户时还会发送商户搜索词。"
        }
    }
    fileprivate var keyAddress: String {
        switch self {
        case .deepSeek: "platform.deepseek.com/api_keys"
        case .amap: "console.amap.com/dev/key/app"
        }
    }

    fileprivate var info: String {
        switch self {
        case .deepSeek:
            "使用 deepseek-flash 整理账单。启用后会发送账单文字、当前时间和对应提示词，原始图片留在本机。测试使用虚构消费和默认提示词。测试和识别都可能产生 API 费用。"
        case .amap:
            "使用高德 Web 服务密钥。查询附近地点时发送转换后的坐标，查找商户时还会发送商户名。常驻点在本机匹配。测试使用固定坐标。"
        }
    }
}

private struct ServicePanel: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    let kind: Secret
    @State private var input = ""
    @State private var configured = false
    @State private var failure: String?
    @State private var testTask: Task<Void, Never>?
    @State private var passed = false
    @State private var confirm = false
    @FocusState private var focused: Bool

    var body: some View {
        let layout =
            type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    title
                    Spacer(minLength: 0)
                    actions
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    actions
                }
            }
            Text(kind.disclosure).font(.footnote).foregroundStyle(Ink.sub)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            layout {
                SecureField(configured ? "输入新密钥" : "输入 API Key", text: $input)
                    .accessibilityLabel(kind.title + " 密钥")
                    .font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused).submitLabel(.done).onSubmit { save() }
                    .onChange(of: input) { _, _ in resetTest() }
                    .frame(minHeight: 44).padding(.horizontal, 12)
                    .background(palette.canvas, in: RoundedRectangle(cornerRadius: 10))
                Button(action: save) {
                    Text(configured ? "更新密钥" : "保存并启用")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(palette.chip, in: RoundedRectangle(cornerRadius: 10))
                }.fixedSize(horizontal: true, vertical: false)
                    .buttonStyle(Press()).disabled(input.trimmed.isEmpty)
                    .opacity(state.isolated || input.trimmed.isEmpty ? 0.55 : 1)
            }
            .disabled(state.isolated)
            if passed {
                Message(text: input.isEmpty ? "测试通过，服务可用。" : "测试通过，新密钥尚未保存。", symbol: "checkmark.circle")
                    .padding(.top, 4)
            }
            if let failure { Message(text: failure, warning: true).padding(.top, 4) }
            if let url = URL(string: "https://" + kind.keyAddress) {
                keyApplication(url).padding(.top, 4)
            }
        }
        .padding(.top, 4).padding(.bottom, 14)
        .onAppear { configured = !state.isolated && kind.read() != nil }
        .onDisappear { resetTest() }
    }

    private func keyApplication(_ url: URL) -> some View {
        let keyType = kind == .deepSeek ? "API Key" : "Web 服务 Key"
        let layout =
            type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Link(destination: url) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("申请 \(keyType)")
                        Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                    }
                    Text(verbatim: kind.keyAddress).font(.footnote).foregroundStyle(Ink.sub)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel("申请 \(kind.title) \(keyType)")
            .accessibilityValue(url.absoluteString)
            Button {
                UIPasteboard.general.string = url.absoluteString
                state.show("已复制 \(kind.title) 密钥申请网址")
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.on.doc").accessibilityHidden(true)
                    Text("复制网址")
                }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .layoutPriority(1).accessibilityLabel("复制 \(kind.title) 密钥申请网址")
        }
        .buttonStyle(Press()).font(.footnote.weight(.medium)).foregroundStyle(palette.accent)
    }

    private var title: some View {
        HStack(spacing: type.isAccessibilitySize ? 8 : 0) {
            Text(kind.title).font(.headline)
            SettingsInfo(label: kind.title + " 说明", explanation: kind.info)
        }
    }

    private var actions: some View {
        let canTest = !state.isolated && testTask == nil && (configured || !input.trimmed.isEmpty)
        return HStack(spacing: 8) {
            Text(configured ? "已启用" : "未启用").font(.footnote)
                .foregroundStyle(configured ? Ink.positive : Ink.sub)
            Button(action: test) {
                Text("测试").foregroundStyle(canTest ? palette.accent : Ink.sub.opacity(0.55))
                    .opacity(testTask == nil ? 1 : 0)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    .overlay { if testTask != nil { ProgressView().controlSize(.small) } }
            }
            .font(.subheadline).tint(palette.accent)
            .accessibilityLabel("测试 " + kind.title)
            .accessibilityValue(testTask == nil ? "" : "测试中")
            .accessibilityHint(input.isEmpty ? "使用已保存的密钥" : "使用输入的密钥，不会保存")
            .disabled(!canTest)
            if configured {
                Button("移除", role: .destructive) { confirm = true }
                    .font(.subheadline).foregroundStyle(Ink.red).frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("移除 " + kind.title + " 密钥")
                    .confirmationDialog(
                        "移除 \(kind.title) 密钥并关闭此服务？", isPresented: $confirm, titleVisibility: .visible
                    ) {
                        Button("移除", role: .destructive) { write("") }
                        Button("取消", role: .cancel) {}
                    }
            }
        }
    }

    private func resetTest() {
        testTask?.cancel()
        testTask = nil
        passed = false
        failure = nil
    }

    private func test() {
        guard !state.isolated, testTask == nil else { return }
        resetTest()
        focused = false
        guard let key = input.isEmpty ? kind.read() : input else {
            failure = "无法读取密钥，请解锁设备或重新输入。"
            return
        }
        testTask = Task {
            defer { if !Task.isCancelled { testTask = nil } }
            do {
                try await ServiceClient.live.test(kind, key: key)
                if !Task.isCancelled { passed = true }
            } catch {
                if !Task.isCancelled { failure = "测试失败。" + error.localizedDescription }
            }
        }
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
        resetTest()
        do {
            try kind.replace(with: value)
            focused = false
            configured = kind.read() != nil
            input = ""
        } catch { failure = "无法更新钥匙串，请解锁设备后重试。" }
    }
}
