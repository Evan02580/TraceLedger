import Foundation
import SwiftUI
import UIKit
import XCTest

@testable import TraceLedger

final class AppearanceTests: XCTestCase {
    func testAppearancePersistsEitherOverrideAndCanFollowSystemAgain() throws {
        let suiteName = "test.traceledger.appearance.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { store.removePersistentDomain(forName: suiteName) }
        XCTAssertNil(LedgerAppearance(preferences: store).colorScheme)
        for choice in [LedgerAppearance.dark, .light, .system] {
            choice.store(in: store)
            let reopened = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            XCTAssertEqual(LedgerAppearance(preferences: reopened), choice)
        }
        XCTAssertEqual(LedgerAppearance.dark.colorScheme, .dark)
        XCTAssertEqual(LedgerAppearance.light.colorScheme, .light)
        XCTAssertNil(LedgerAppearance(preferences: store).colorScheme)
    }

    @MainActor func testIsolatedAppAppearanceDoesNotPersist() throws {
        let first = AppState()
        try XCTSkipUnless(first.isolated)
        first.appearance = .dark
        first.theme = .pink
        XCTAssertEqual(first.appearance, .dark)
        XCTAssertEqual(first.theme, .pink)
        let reopened = AppState()
        XCTAssertEqual(reopened.appearance, .system)
        XCTAssertEqual(reopened.theme, .blue)
    }

    func testThemePersistsIndependentlyOfDarkModeAndDefaultsToBlue() throws {
        let suiteName = "test.traceledger.theme.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { store.removePersistentDomain(forName: suiteName) }
        XCTAssertEqual(LedgerTheme(preferences: store), .blue)
        store.set("unknown", forKey: "ledgerTheme")
        XCTAssertEqual(LedgerTheme(preferences: store), .blue)
        LedgerAppearance.dark.store(in: store)
        for choice in [LedgerTheme.green, .yellow, .pink, .gray, .blue] {
            choice.store(in: store)
            let reopened = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            XCTAssertEqual(LedgerTheme(preferences: reopened), choice)
            XCTAssertEqual(LedgerAppearance(preferences: reopened), .dark)
        }
    }

    @MainActor func testThemeTextContrastInLightAndDarkMode() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for theme in LedgerTheme.allCases {
                let p = theme.palette
                let pairs = [
                    ("chip", p.accent, p.chip), ("panel", p.accent, p.panel),
                    ("page", p.accent, p.page), ("canvas", p.accent, p.canvas),
                    ("button", p.buttonLabel, p.button),
                ]
                for (surface, text, background) in pairs {
                    let a = try luminance(text, traits)
                    let b = try luminance(background, traits)
                    let contrast = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                    XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(theme) \(style) \(surface)")
                }
            }
        }
    }

    @MainActor private func luminance(_ color: Color, _ traits: UITraitCollection) throws -> Double {
        let resolved = UIColor(color).resolvedColor(with: traits).cgColor
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let values = try XCTUnwrap(resolved.converted(to: rgb, intent: .defaultIntent, options: nil)?.components)
        func linear(_ value: CGFloat) -> Double {
            let c = Double(value)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(values[0]) + 0.7152 * linear(values[1]) + 0.0722 * linear(values[2])
    }
}
