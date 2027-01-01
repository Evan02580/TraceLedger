import Foundation
import SwiftUI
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
        XCTAssertEqual(first.appearance, .dark)
        XCTAssertEqual(AppState().appearance, .system)
    }
}
