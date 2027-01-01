import SwiftUI

extension Color {
    init(_ hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, opacity: 1)
    }
    static func themed(_ day: UInt32, _ night: UInt32) -> Self {
        Color(
            uiColor: UIColor { traits in
                let rgb = traits.userInterfaceStyle == .dark ? night : day
                return UIColor(
                    red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
            })
    }
}

enum Ink {
    static let wash = Color.themed(0xEBF0FA, 0x24314A)
    static let main = Color.themed(0x112341, 0xF3F6FF)
    static let sub = Color.themed(0x596981, 0xACBDD8)
    static let line = Color.themed(0xE4E9F2, 0x33435B)
    static let positive = Color.themed(0x08765D, 0x66DEBA)
    static let caution = Color.themed(0x995110, 0xF6C06A)
    static let red = Color.themed(0xBD3235, 0xFF9198)
    static let destructiveFill = Color.themed(0xC92930, 0xCE3238)
}

extension Category {
    var tint: Color {
        switch self {
        case .food: .themed(0xC25516, 0xFFB47D)
        case .market: .themed(0x08795C, 0x63DBB4)
        case .online: .themed(0xB33875, 0xFF9FCC)
        case .transit: .themed(0x2B60C8, 0x99BAFF)
        case .leisure: .themed(0x754CC5, 0xC4ABFF)
        case .living: .themed(0x9D6801, 0xF2C160)
        case .health: .themed(0xBA4545, 0xFF9D9C)
        case .transfer: .themed(0x08778B, 0x74D1ED)
        case .other: .themed(0x566680, 0xBBCAE6)
        }
    }
    var fill: Color {
        switch self {
        case .food: .themed(0xFFF0E1, 0x492D23)
        case .market: .themed(0xDBF6ED, 0x153F39)
        case .online: .themed(0xFCE7F4, 0x4C2942)
        case .transit: .themed(0xE2EDFF, 0x223C67)
        case .leisure: .themed(0xF0E9FF, 0x392E5A)
        case .living: .themed(0xFFF3CC, 0x423519)
        case .health: .themed(0xFFE9E8, 0x44262C)
        case .transfer: .themed(0xD7F3FE, 0x143746)
        case .other: Ink.wash
        }
    }
}

struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.66 : 1)
            .animation(reduce ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

struct ActionLabel: View {
    @Environment(\.ledgerPalette) private var palette
    let text: String
    var symbol: String?
    var primary = true
    var loading = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 8) {
            if loading {
                ProgressView().tint(primary ? palette.buttonLabel : palette.accent)
            } else if let symbol {
                Image(systemName: symbol).imageScale(.medium).accessibilityHidden(true)
            }
            Text(text).multilineTextAlignment(.center)
        }
        .font(.body.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 52)
        .foregroundStyle(primary ? palette.buttonLabel : palette.accent)
        .background(
            primary ? palette.button : palette.chip, in: RoundedRectangle(cornerRadius: 17, style: .continuous)
        )
        .opacity(enabled || loading ? 1 : 0.55)
    }
}

struct IconButton: View {
    @Environment(\.ledgerPalette) private var palette
    var label: String
    var icon: String
    var accent = false
    var backed = false
    var action: () -> Void
    init(_ label: String, _ icon: String, accent: Bool = false, backed: Bool = false, action: @escaping () -> Void)
    {
        self.label = label
        self.icon = icon
        self.accent = accent
        self.backed = backed
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.body.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(accent ? palette.accent : Ink.main)
                .frame(width: 44, height: 44)
                .background(accent ? palette.chip : (backed ? palette.panel : .clear), in: Circle())
                .contentShape(Rectangle())
        }.accessibilityLabel(label).buttonStyle(Press())
    }
}

struct CategoryIcon: View {
    let category: Category
    var product: String = ""
    var body: some View {
        Image(systemName: category.icon(for: product))
            .font(.system(size: 17, weight: .medium)).foregroundStyle(category.tint)
            .frame(width: 38, height: 38).background(category.fill, in: Circle()).accessibilityHidden(true)
    }
}

struct Panel: ViewModifier {
    @Environment(\.ledgerPalette) private var palette
    var padding: CGFloat
    func body(content: Content) -> some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension View {
    func panel(_ padding: CGFloat = 16) -> some View { modifier(Panel(padding: padding)) }
    func screenMargins() -> some View {
        self.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 24)
            .frame(maxWidth: 680).frame(maxWidth: .infinity)
    }
    func sheetStyle() -> some View { modifier(SheetStyle()) }
}

private struct SheetStyle: ViewModifier {
    @Environment(\.ledgerPalette) private var palette
    func body(content: Content) -> some View {
        content.background(palette.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(palette.canvas, for: .navigationBar)
            .presentationDragIndicator(.visible)
    }
}

struct Message: View {
    var text: String
    var symbol: String = "info.circle"
    var warning = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }.font(.footnote).foregroundStyle(warning ? Ink.caution : Ink.sub).lineSpacing(2)
            .accessibilityElement(children: .combine)
    }
}

struct Empty: View {
    @Environment(\.ledgerPalette) private var palette
    let symbol: String
    let title: String
    let text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(palette.accent)
                .frame(height: 48).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(Ink.sub).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 20).padding(.horizontal, 8)
    }
}

struct Header<Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    let title: String
    @ViewBuilder var actions: Actions
    init(_ title: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.actions = actions()
    }
    var body: some View {
        let layout =
            type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                actions
            }
        }
    }
}

struct DemoTag: View {
    @Environment(AppState.self) var state
    var body: some View {
        if state.demo {
            Text("示例").font(.caption).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(Ink.sub).accessibilityLabel("示例账本")
        }
    }
}

struct JournalAddButton: View {
    @Environment(\.ledgerPalette) private var palette
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.footnote.bold())
                Text(title).font(.subheadline.bold())
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(palette.buttonLabel).padding(.horizontal, 14).frame(minHeight: 36)
            .background(palette.button, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(Press()).accessibilityLabel(title)
    }
}
