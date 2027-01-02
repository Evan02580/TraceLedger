#if targetEnvironment(simulator) && VERIFY_HOME_WIDGET
import XCTest

// Run only on a disposable simulator. These tests use the real Home Screen and a temporary ledger.
@MainActor
final class HomeScreenTests: XCTestCase {
    private let app = XCUIApplication()
    private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        if app.buttons["跳过"].waitForExistence(timeout: 2) { app.buttons["跳过"].tap() }
        XCTAssertTrue(app.buttons["manual"].firstMatch.waitForExistence(timeout: 7))
    }

    private func homeIcon() -> XCUIElement {
        XCUIDevice.shared.press(.home)
        let icon = system.icons["迹账"].firstMatch
        if !icon.wait(for: \.isHittable, toEqual: true, timeout: 2) { system.swipeLeft() }
        XCTAssertTrue(icon.wait(for: \.isHittable, toEqual: true, timeout: 4))
        return icon
    }

    func testWidget() {
        let bill = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Coffee'")).firstMatch
        if !bill.exists {
            app.buttons["manual"].firstMatch.tap()
            let input = app.textFields["receiptInput"].firstMatch
            XCTAssertTrue(input.waitForExistence(timeout: 4))
            input.tap()
            input.typeText("Coffee 27.80")
            app.buttons["recognizeText"].firstMatch.tap()
            let save = app.buttons["save"].firstMatch
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            save.tap()
            XCTAssertTrue(bill.waitForExistence(timeout: 6))
        }
        app.buttons["统计"].firstMatch.tap()
        let icon = homeIcon()
        if icon.frame.width < 120 {
            icon.press(forDuration: 1.0)
            let small = system.buttons.matching(NSPredicate(format: "label IN %@", ["小型小组件", "Small Widget"]))
                .firstMatch
            XCTAssertTrue(small.waitForExistence(timeout: 3))
            small.tap()
            let done = system.buttons["完成"].firstMatch
            if done.waitForExistence(timeout: 3) { done.tap() }
        }
        let total = system.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '1 笔' AND label CONTAINS '¥27.80' AND label CONTAINS '本月 ¥27.80'")
        ).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        capture("今日支出")
        total.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.buttons["manual"].firstMatch.waitForExistence(timeout: 4))
        verifyPhotoAndPrivacy()
    }

    private func capture(_ title: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = title
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func verifyPhotoAndPrivacy() {
        app.buttons["更换账本封面"].firstMatch.tap()
        app.buttons["从相册选择封面"].firstMatch.tap()
        let photo = app.images.matching(identifier: "PXGGridLayout-Info").element(boundBy: 2)
        XCTAssertTrue(photo.waitForExistence(timeout: 7))
        photo.tap()
        let save = app.buttons["saveCover"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        save.tap()
        XCTAssertTrue(app.staticTexts["封面已更新"].firstMatch.waitForExistence(timeout: 4))
        app.buttons["隐藏金额"].firstMatch.tap()
        XCTAssertTrue(app.buttons["显示金额"].firstMatch.waitForExistence(timeout: 4))
        let widget = homeIcon()
        let masked = system.staticTexts.matching(NSPredicate(format: "label CONTAINS '本月 ¥••••'")).firstMatch
        XCTAssertTrue(masked.waitForExistence(timeout: 12))
        capture("自选封面与金额隐藏")
        widget.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        app.buttons["显示金额"].firstMatch.tap()
        app.buttons["更换账本封面"].firstMatch.tap()
        app.buttons["恢复默认插画"].firstMatch.tap()
        save.tap()
        XCTAssertTrue(app.staticTexts["已恢复默认插画"].firstMatch.waitForExistence(timeout: 4))
    }

    func testQuickEntryFromBackgroundAndColdLaunch() {
        for cold in [false, true] {
            if cold {
                app.terminate()
            } else {
                app.buttons["统计"].firstMatch.tap()
            }
            homeIcon().press(forDuration: 1.0)
            let action = system.descendants(matching: .any).matching(NSPredicate(format: "label == '记一笔'"))
                .firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 4))
            action.tap()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 6))
            XCTAssertTrue(app.navigationBars["记一笔"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.textFields["receiptInput"].exists)
            app.buttons["取消"].firstMatch.tap()
            XCTAssertTrue(app.buttons["manual"].firstMatch.waitForExistence(timeout: 4))
        }
    }
}
#endif
