import SwiftUI

enum LedgerAppearance: String, Codable {
    case system, light, dark

    private static let key = "ledgerAppearance"

    init(preferences: UserDefaults?) {
        self = preferences?.string(forKey: Self.key).flatMap(Self.init(rawValue:)) ?? .system
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    func store(in preferences: UserDefaults?) {
        if self == .system {
            preferences?.removeObject(forKey: Self.key)
        } else {
            preferences?.set(rawValue, forKey: Self.key)
        }
    }
}

enum LedgerTheme: String, CaseIterable, Codable {
    case blue, green, yellow, pink, gray

    private static let key = "ledgerTheme"

    init(preferences: UserDefaults?) {
        self = preferences?.string(forKey: Self.key).flatMap(Self.init(rawValue:)) ?? .blue
    }

    func store(in preferences: UserDefaults?) {
        preferences?.set(rawValue, forKey: Self.key)
    }

    var title: String {
        switch self {
        case .blue: "蓝色"
        case .green: "绿色"
        case .yellow: "黄色"
        case .pink: "粉色"
        case .gray: "灰色"
        }
    }

    var palette: LedgerPalette {
        switch self {
        case .blue: .blue
        case .green: .green
        case .yellow: .yellow
        case .pink: .pink
        case .gray: .gray
        }
    }
}

extension EnvironmentValues {
    @Entry var ledgerTheme = LedgerTheme.blue
    var ledgerPalette: LedgerPalette { ledgerTheme.palette }
}

// Text on a pale chip and text on a solid button need different contrast in both appearances.
struct LedgerPalette {
    let accent: Color
    let button: Color
    var buttonLabel: Color = .white
    let chip: Color
    let canvas: Color
    let panel: Color
    let page: Color

    // Standalone locations and bill pins must remain distinguishable in the green theme.
    var visitPin = Color(0x08765D)
    var visitAccent = Ink.positive

    static let blue = LedgerPalette(
        accent: .themed(0x2455D8, 0x98B9FF), button: .themed(0x265AE4, 0x305EE1),
        chip: .themed(0xE7EEFF, 0x233A68), canvas: .themed(0xF5F7FB, 0x0E1421),
        panel: .themed(0xFFFFFF, 0x192337), page: .themed(0xFFFFFF, 0x10141B))
    static let green = LedgerPalette(
        accent: .themed(0x116837, 0x82E4A1), button: .themed(0x12804A, 0x127749),
        chip: .themed(0xDCF6E7, 0x174632), canvas: .themed(0xF3F8F5, 0x0D1813),
        panel: .themed(0xFFFFFF, 0x182B22), page: .themed(0xFFFFFF, 0x101B15),
        visitPin: blue.button, visitAccent: blue.accent)
    static let yellow = LedgerPalette(
        accent: .themed(0x815400, 0xFFDA6B), button: .themed(0xFFCB39, 0xF6C542),
        buttonLabel: Color(0x392600),
        chip: .themed(0xFFF1C4, 0x49391A), canvas: .themed(0xFAF8F1, 0x19160E),
        panel: .themed(0xFFFFFF, 0x2C281D), page: .themed(0xFFFFFF, 0x1B1812))
    static let pink = LedgerPalette(
        accent: .themed(0xAC275F, 0xFFA7CD), button: .themed(0xC43672, 0xC0316D),
        chip: .themed(0xFDE8F1, 0x53233B), canvas: .themed(0xFBF5F8, 0x1D1219),
        panel: .themed(0xFFFFFF, 0x31202A), page: .themed(0xFFFFFF, 0x1C151A))
    static let gray = LedgerPalette(
        accent: .themed(0x4B5563, 0xD0D5DD), button: .themed(0x596270, 0x616B79),
        chip: .themed(0xEBEDF1, 0x353B43), canvas: .themed(0xF5F6F7, 0x131416),
        panel: .themed(0xFFFFFF, 0x242629), page: .themed(0xFFFFFF, 0x151719))
}
