import SwiftData
import UIKit
import XCTest

@testable import TraceLedger

@MainActor
final class HomeScreenTests: XCTestCase {
    func testRegisteredShortcutAndWidgetOpenTodayWithoutReplacingAnEdit() throws {
        let shortcuts = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: "UIApplicationShortcutItems") as? [[String: String]])
        let shortcut = try XCTUnwrap(shortcuts.first { $0["UIApplicationShortcutItemTitle"] == "记一笔" })
        let action = try XCTUnwrap(
            HomeAction(
                shortcut: UIApplicationShortcutItem(
                    type: try XCTUnwrap(shortcut["UIApplicationShortcutItemType"]), localizedTitle: "记一笔")))
        XCTAssertNil(HomeAction(shortcut: UIApplicationShortcutItem(type: "unknown", localizedTitle: "记一笔")))
        let state = AppState()
        state.day = Date().addingDays(-15)
        state.tab = .report
        state.receiveHomeAction(action)
        guard case .manual = state.modal?.screen else { return XCTFail("未打开记一笔") }
        XCTAssertTrue(Calendar.current.isDateInToday(state.day))
        XCTAssertEqual(state.tab, .ledger)
        let first = state.modal?.id
        state.receiveHomeAction(action)
        XCTAssertEqual(state.modal?.id, first)
        state.day = Date().addingDays(-1)
        state.receiveHomeAction(.home)
        XCTAssertEqual(state.modal?.id, first)
        state.modal = nil
        state.resumeNotifications()
        XCTAssertTrue(Calendar.current.isDateInToday(state.day))
        XCTAssertNil(state.modal)
    }

    func testWidgetCountsRefundsMidnightFutureAndMaskedAmounts() throws {
        let container = try Ledger.container(memory: true)
        let context = container.mainContext
        let now = try XCTUnwrap(ImportDate().parse("2027/01/31 17:00"))
        let tomorrow = Calendar.current.startOfDay(for: now).addingDays(1)
        for (day, paid, refund) in [
            (now.addingDays(-31), "111", ""), (now.addingDays(-1), "20", ""),
            (now, "12.30", "2.40"), (now, "5", "5"), (tomorrow, "4", ""),
        ] {
            try Ledger.save(.init(product: "测试", amount: paid, time: day, refund: refund), in: context)
        }
        func snapshot(_ masked: Bool) throws -> WidgetLedger {
            try WidgetPublisher.snapshot(in: context, now: now, masked: masked, theme: .pink, appearance: .dark)
        }
        let data = try snapshot(false)
        XCTAssertEqual(data.summary(at: now), .init(count: 2, today: 990, month: 2990))
        XCTAssertEqual(data.summary(at: tomorrow), .init(count: 1, today: 400, month: 400))
        XCTAssertEqual(data.summary(at: tomorrow.addingDays(1)), .init(count: 0, today: 0, month: 400))
        XCTAssertEqual(data.theme, .pink)
        XCTAssertEqual(data.appearance, .dark)
        let masked = try snapshot(true)
        XCTAssertEqual(masked.summary(at: now), .init(count: 2, today: nil, month: nil))
        let original = try XCTUnwrap(context.fetch(History.bills(on: now)).first { $0.cents == 990 })
        try Ledger.save(.init(product: "修改", amount: "18", time: now), editing: original, in: context)
        XCTAssertEqual(try snapshot(false).summary(at: now), .init(count: 2, today: 1800, month: 3800))
        context.delete(original)
        try Ledger.commit(context)
        XCTAssertEqual(try snapshot(false).summary(at: now), .init(count: 1, today: 0, month: 2000))
    }

    #if targetEnvironment(simulator)
    func testSharedStoreRoundTripAndCoverReset() throws {
        let store = try XCTUnwrap(WidgetStore(service: "widget.test." + UUID().uuidString))
        defer {
            store.replace(.ledger, with: nil)
            store.replace(.cover, with: nil)
        }
        var ledger = WidgetLedger(masked: false, theme: .blue, appearance: .system)
        let now = Date()
        ledger.add(1800, at: now, from: Calendar.current.startOfDay(for: now), calendar: .current)
        let encoded = try PropertyListEncoder().encode(ledger)
        XCTAssertTrue(store.replace(.ledger, with: encoded))
        XCTAssertEqual(store.ledger, ledger)
        XCTAssertFalse(store.replace(.ledger, with: encoded))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 420, height: 260)).jpegData(
            withCompressionQuality: 0.85
        ) { painter in
            UIColor.systemPink.setFill()
            painter.fill(CGRect(x: 0, y: 0, width: 420, height: 260))
        }
        let choice = try XCTUnwrap(CoverChoice(jpeg: image))
        let cover = try XCTUnwrap(WidgetPublisher.coverJPEG(choice))
        XCTAssertTrue(store.replace(.cover, with: cover))
        XCTAssertEqual(UIImage(data: try XCTUnwrap(store.read(.cover)))?.size, CGSize(width: 432, height: 432))
        XCTAssertTrue(store.replace(.cover, with: nil))
        XCTAssertNil(store.read(.cover))
        XCTAssertEqual(store.ledger, ledger)
    }
    #endif
}
