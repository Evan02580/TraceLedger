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

    private func runShortcut(expected: String, flag: String? = nil) {
        continueAfterFailure = false
        app.launchArguments = [
            "-demo", "-settings", "-verifyBackgroundReceipt", "-AppleLanguages", "(zh-Hans)", "-AppleLocale",
            "zh_CN",
        ]
        if let flag { app.launchArguments.append(flag) }
        app.launch()
        XCTAssertTrue(app.buttons["通知"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["通知"].firstMatch.tap()
        let request = app.buttons["允许通知"].firstMatch
        if request.waitForExistence(timeout: 3) {
            XCTAssertFalse(system.alerts.firstMatch.exists)
            request.tap()
            let allow = system.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许"])).firstMatch
            XCTAssertTrue(allow.waitForExistence(timeout: 8))
            allow.tap()
        }
        let allowed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '已允许'")).firstMatch
        XCTAssertTrue(allowed.waitForExistence(timeout: 5))
        app.navigationBars["通知"].buttons.firstMatch.tap()
        app.buttons["快捷指令"].firstMatch.tap()
        let toggle = app.switches["快捷指令自动入账"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertFalse(system.alerts.firstMatch.exists)
        XCTAssertTrue(toggle.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        attachScreen("自动记账设置")
        XCUIDevice.shared.press(.home)
        let notification = system.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", expected)
        ).firstMatch
        let visible = notification.waitForExistence(timeout: 8)
        attachScreen(expected)
        XCTAssertNotEqual(app.state, .runningForeground)
        XCTAssertTrue(visible)
        if flag == "-receiptWithLocation" {
            let visit = system.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS '已记录位置' AND label CONTAINS '成都道店'")
            ).firstMatch
            XCTAssertTrue(visit.waitForExistence(timeout: 8))
            attachScreen("随账单记录位置")
            visit.tap()
        } else {
            notification.tap()
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testTapSuccessDoesNotOpenAnEditor() {
        runShortcut(expected: "已自动记账")
        XCTAssertTrue(app.navigationBars["快捷指令"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["编辑账单"].exists)
        app.buttons["账本"].firstMatch.tap()
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS '山野面包房'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 6))
        item.tap()
        XCTAssertTrue(app.navigationBars["编辑账单"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["amount"].value as? String, "27.80")
    }

    func testTapLocationDoesNotOpenAnEditor() {
        runShortcut(expected: "已记录位置", flag: "-locationOnly")
        XCTAssertTrue(app.navigationBars["快捷指令"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["位置详情"].exists)
        app.buttons["足迹"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["8 条记录"].waitForExistence(timeout: 5))
    }

    func testReceiptNotificationIsFollowedByItsLocation() {
        runShortcut(expected: "已自动记账", flag: "-receiptWithLocation")
        XCTAssertTrue(app.navigationBars["快捷指令"].waitForExistence(timeout: 5))
        app.buttons["账本"].firstMatch.tap()
        let saved = app.buttons.matching(
            NSPredicate(format: "label CONTAINS '山野面包房' AND label CONTAINS '成都道店'"))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
    }

    func testPendingCanBeReopenedAndSaved() {
        runShortcut(expected: "账单待确认", flag: "-incompleteReceipt")
        XCTAssertTrue(app.navigationBars["确认账单"].waitForExistence(timeout: 5))
        attachScreen("核对较早的消费时间")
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
