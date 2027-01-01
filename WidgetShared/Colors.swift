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
