#if targetEnvironment(simulator) && VERIFY_RECEIPT_NOTIFICATIONS
import XCTest

/// Only for a dedicated test simulator with permission to present local notifications.
@MainActor
final class AutomaticRecordingUITests: XCTestCase {
    private let app = XCUIApplication()
    private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func attachScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func sendReceipt(incomplete: Bool) {
        continueAfterFailure = false
        app.launchArguments = [
            "-demo", "-shortcuts", "-verifyBackgroundReceipt", "-AppleLanguages", "(zh-Hans)", "-AppleLocale",
            "zh_CN",
        ]
        if incomplete { app.launchArguments.append("-incompleteReceipt") }
        app.launch()
        let toggle = app.switches["自动记账"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let allow = system.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许"])).firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertFalse(app.links["前往通知设置"].exists)
        attachScreen("自动记账设置")
        XCUIDevice.shared.press(.home)
        let expected = incomplete ? "账单待确认" : "已自动记账"
        let notification = system.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", expected)
        ).firstMatch
        let visible = notification.waitForExistence(timeout: 4)
        attachScreen(expected)
        XCTAssertNotEqual(app.state, .runningForeground)
        XCTAssertTrue(visible)
        notification.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testTapSuccessAndEdit() {
        sendReceipt(incomplete: false)
        XCTAssertTrue(app.navigationBars["编辑账单"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["amount"].value as? String, "27.80")
        XCTAssertEqual(app.textFields["product"].value as? String, "山野面包房")
        app.buttons["超市"].firstMatch.tap()
        app.buttons["save"].firstMatch.tap()
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS '山野面包房'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 6))
        item.tap()
        XCTAssertTrue(app.buttons["超市"].firstMatch.isSelected)
    }

    func testPendingCanBeReopenedAndSaved() {
        sendReceipt(incomplete: true)
        XCTAssertTrue(app.navigationBars["确认账单"].waitForExistence(timeout: 5))
        attachScreen("核对缺失时间")
        app.buttons["取消"].firstMatch.tap()
        let review = app.buttons["pendingReceipt"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 4))
        attachScreen("账本待确认")
        review.tap()
        app.buttons["save"].firstMatch.tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS '山野面包房'")).firstMatch.waitForExistence(
                timeout: 6))
    }
}
#endif
