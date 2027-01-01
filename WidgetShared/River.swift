import SwiftUI

extension LedgerTheme {
    /// Map the original blue tones onto a three-stop gradient, keeping the depth of the skyline.
    func coverColor(_ rgb: UInt32) -> Color {
        let gradient: (shadow: Color, midtone: Color, highlight: Color)
        switch self {
        case .blue: return Color(rgb)
        case .green: gradient = (Color(0x02110F), Color(0x229477), Color(0xF7FFFC))
        case .yellow: gradient = (Color(0x160E05), Color(0xB77C0A), Color(0xFFFDEF))
        case .pink: gradient = (Color(0x190914), Color(0xBD5A89), Color(0xFFFAFC))
        case .gray: gradient = (Color(0x080A0D), Color(0x76808C), Color(0xFFFFFF))
        }
        let r = Double(rgb >> 16 & 255)
        let g = Double(rgb >> 8 & 255)
        let b = Double(rgb & 255)
        let tone = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
        return tone < 0.5
            ? gradient.shadow.mix(with: gradient.midtone, by: tone * 2)
            : gradient.midtone.mix(with: gradient.highlight, by: tone * 2 - 1)
    }
}

/// An original riverfront for the daily total. The backdrop never encodes real locations.
struct River: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ledgerTheme) private var theme
    var body: some View {
        let night = scheme == .dark
        Canvas { [theme] context, size in
            func paint(_ light: UInt32, _ dark: UInt32) -> Color { Color(night ? dark : light) }
            func shade(_ light: UInt32, _ dark: UInt32) -> Color { theme.coverColor(night ? dark : light) }
            let sky = shade(0xE6F1FF, 0x192E5B)
            let zenith = shade(0xB9DBFF, 0x243370)
            let cloud = shade(0xFFFFFF, 0x8DA6E3)
            let mist = shade(0xF3FAFF, 0x303D76)
            let far = shade(0xB1D4FC, 0x3D548C)
            let medium = shade(0x7FB2ED, 0x344974)
            let near = shade(0x578DD2, 0x172F59)
            let deep = shade(0x21529D, 0x0B1D41)
            let trim = shade(0x386AB1, 0x748FD1)
            let light = paint(0xFFFFFF, 0xFFCC87)
            // Extend the sky on wide screens without stretching the wheel or the boat.
            let scale = size.height / 182
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(sky))
            context.translateBy(x: size.width - 360 * scale, y: 0)
            context.scaleBy(x: scale, y: scale)
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Color, _ r: Double = 0) {
                context.fill(
                    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r), with: .color(c))
            }
            func oval(_ x: Double, _ y: Double, _ r: Double, _ c: Color) {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(c))
            }
            func line(_ a: [CGPoint], _ c: Color, _ w: Double = 1) {
                var path = Path()
                path.addLines(a)
                context.stroke(
                    path, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
            }
            func solid(_ a: [CGPoint], _ c: Color) {
                var path = Path()
                path.addLines(a)
                path.closeSubpath()
                context.fill(path, with: .color(c))
            }
            func gradient(_ y: Double, _ h: Double, _ colors: [Color]) {
                context.fill(
                    Path(CGRect(x: 0, y: y, width: 360, height: h)),
                    with: .linearGradient(Gradient(colors: colors), startPoint: p(290, y), endPoint: p(290, y + h)))
            }
            gradient(0, 182, [zenith, sky, mist])
            oval(232, 62, 20, paint(theme == .yellow ? 0xFFB34F : 0xFFDC9C, 0xFFEAAC))
            if night {
                oval(226, 56, 17, theme.coverColor(0x222F60))
                for i in 0..<25 {
                    oval(
                        150 + Double((i * 63) % 209), 6 + Double((i * 23) % 70), i % 5 == 0 ? 0.85 : 0.4,
                        light.opacity(0.8))
                }
            }
            for (x, y, w) in [
                (167.0, 50.0, 43.0), (308, 28, 54), (219, 73, 53), (166, 90, 41), (259, 35, 23), (330, 66, 34),
            ] {
                rect(x, y, w, 2, cloud.opacity(night ? 0.1 : 0.72), 1)
                rect(x + w * 0.25, y - 3, w * 0.45, 3.8, cloud.opacity(night ? 0.08 : 0.65), 2)
            }
            for (x, y) in [(206.0, 33.0), (190, 40), (218, 27)] {
                var bird = Path()
                bird.move(to: p(x - 4, y - 1.5))
                bird.addQuadCurve(to: p(x, y + 1), control: p(x - 1, y - 1.4))
                bird.addQuadCurve(to: p(x + 4.4, y - 2), control: p(x + 1, y - 1.6))
                context.stroke(
                    bird, with: .color(trim.opacity(0.8)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            }
            var farBank = Path()
            farBank.move(to: p(0, 140))
            farBank.addLine(to: p(75, 121))
            farBank.addCurve(to: p(212, 99), control1: p(120, 115), control2: p(135, 97))
            farBank.addCurve(to: p(360, 75), control1: p(272, 105), control2: p(328, 74))
            farBank.addLine(to: p(360, 144))
            farBank.closeSubpath()
            context.fill(farBank, with: .color(far.opacity(0.65)))
            func tower(_ x: Double, _ y: Double, _ w: Double, _ c: Color, _ i: Int) {
                let h = 138 - y
                rect(x, y, w, h, c)
                rect(x, y, w * 0.34, h, deep.opacity(0.13))
                if i % 3 == 0 { rect(x + 2, y - 3, w - 4, 3, c) }
                if i % 5 == 0 { line([p(x + w / 2, y - 11), p(x + w / 2, y)], c, 0.7) }
                for k in 1..<max(2, Int(h / 4)) {
                    if (k + i) % 3 != 0 {
                        rect(x + w * 0.46, y + Double(k) * 4, w * 0.34, 1, light.opacity(night ? 0.68 : 0.4))
                    }
                }
            }
            for i in 0..<26 {
                let x = 97 + Double(i) * 10.5
                let y = 114 - Double((i * 13) % 27) + (x < 195 ? 19 : 0)
                tower(x, y, 12, far, i)
            }
            tower(198, 77, 12, medium, 10)
            solid([p(198, 77), p(210, 70), p(210, 77)], medium)
            tower(216, 95, 16, medium, 2)
            tower(320, 88, 19, medium, 10)
            tower(341, 72, 16, near, 9)
            for i in 0..<20 {
                let x = 128 + Double(i) * 12.6
                tower(x, 118 - Double((i * 19) % 17) + (i < 5 ? 14 : 0), 14, medium, i)
            }
            for i in 0..<56 {
                let x = 26 + Double(i) * 6.3
                oval(x, 135 - Double((i * 11) % 5), Double(i % 6) + 3, near.opacity(0.86))
            }
            // Cables and gondolas of the wheel.
            let cx = 289.0
            let cy = 79.0
            let r = 45.0
            func wheel(_ theta: Double, _ radius: Double) -> CGPoint {
                p(cx + radius * cos(theta) * 0.83, cy + radius * sin(theta) + radius * cos(theta) * 0.08)
            }
            for radius in [r - 2.4, r] {
                let a = (0...100).map { wheel(2 * Double.pi * Double($0) / 100, radius) }
                line(a, trim, radius == r ? 1.4 : 0.8)
            }
            let cabin = night ? Color(0xFFD289) : theme.coverColor(0x3B69AE)
            for i in 0..<28 {
                let angle = 2 * Double.pi * Double(i) / 28
                let end = wheel(angle, r - 2.4)
                line([p(cx - 3, cy), end, p(cx + 3, cy)], trim.opacity(0.56), 0.55)
                let gondola = wheel(angle, r + 1.35)
                rect(gondola.x - 1.9, gondola.y - 1.4, 3.8, 3.1, cabin, 1.1)
            }
            for x in [268.0, 305.0, 258.5, 314.5] {
                line([p(x, 137), p(cx, cy)], deep, 2.9)
                line([p(x - 0.8, 137), p(cx - 0.8, cy)], light.opacity(0.7), 0.8)
            }
            oval(cx, cy, 4.1, deep)
            oval(cx, cy, 1.7, light)
            gradient(136, 46, [shade(0xA7D7FD, 0x354D80), shade(0x76AAEB, 0x1B3365)])
            for i in 0..<39 {
                let x = Double((i * 73) % 359)
                let y = 139 + Double((i * 13) % 40)
                rect(
                    x, y, Double(6 + (i * 17) % 32), 0.9,
                    (i % 2 == 0 ? cloud : deep).opacity(i % 2 == 0 ? 0.43 : 0.12))
            }
            for i in 0..<13 {
                rect(
                    222 + Double((i * 13) % 18), 138 + Double(i) * 2.6, Double((i * 17) % 21 + 4), 1.3,
                    paint(0xFFF3D5, 0xFFDC9A).opacity(0.6))
            }
            for x in stride(from: 119.0, through: 350.0, by: 33) {
                var arch = Path()
                arch.move(to: p(x, 141))
                arch.addQuadCurve(to: p(x + 33, 141), control: p(x + 16.5, 125))
                context.stroke(arch, with: .color(deep), lineWidth: 3)
                rect(x - 2, 135, 4, 9, deep)
            }
            rect(119, 130, 245, 4, deep)
            for x in stride(from: 132.0, through: 360.0, by: 7) { rect(x, 127, 0.85, 4, deep) }
            rect(119, 127, 248, 0.9, trim)
            for x in stride(from: 151.0, through: 360.0, by: 35) {
                rect(x, 122, 0.9, 9, deep)
                oval(x + 0.5, 122, 1.3, light)
            }
            // A small passenger boat and its wake.
            line([p(245, 166), p(295, 166)], light.opacity(0.7), 1.1)
            solid([p(258, 160), p(297, 160), p(291, 165), p(262, 165)], deep)
            rect(262, 155, 25, 5, light, 1.4)
            rect(265, 153, 16, 2, paint(0xE77843, 0xFBAC61))
            for x in stride(from: 265.0, through: 283.0, by: 4) { rect(x, 156, 2.5, 2, near) }
            solid(
                [p(0, 134), p(153, 130), p(188, 136), p(153, 141), p(86, 143), p(142, 159), p(40, 166), p(0, 179)],
                medium)
            solid([p(0, 138), p(107, 153), p(100, 157), p(156, 169), p(183, 182), p(0, 182)], near)
            for i in 0..<18 {
                let x = 358 - Double(i) * 3.3
                let y = 158 + Double(i) * 1.5
                oval(x, y, Double((i * 7) % 9 + 5), deep.opacity(0.9))
            }
            solid([p(294, 182), p(360, 154), p(360, 182)], deep)
            context.fill(
                Path(CGRect(x: -1, y: 0, width: 361, height: 182)),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: sky, location: 0), .init(color: sky.opacity(0.99), location: 0.48),
                        .init(color: sky.opacity(0.65), location: 0.73), .init(color: sky.opacity(0), location: 1),
                    ]),
                    startPoint: p(85, 65), endPoint: p(221, 153)))
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
