#if targetEnvironment(simulator)
import UIKit
import XCTest

@MainActor
final class AppearanceUITests: XCTestCase {
    private func launchSettings() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-settings", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        return app
    }

    private func attachScreen(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testInfoPopoversLeaveSwitchesUnchanged() throws {
        let app = launchSettings()
        for (title, prefix) in [
            ("自动记账", "快捷指令在后台记账"),
            ("记账时补充地点", "识别账单时"),
        ] {
            let toggle = app.switches[title].firstMatch
            let info = app.buttons[title + "说明"].firstMatch
            let explanation = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
                .firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            let initial = try XCTUnwrap(toggle.value as? String)
            XCTAssertFalse(explanation.exists)
            XCTAssertEqual(info.frame.width, 44, accuracy: 0.01)
            XCTAssertEqual(info.frame.height, 44, accuracy: 0.01)
            XCTAssertEqual(info.frame.midY, toggle.frame.midY, accuracy: 1)
            info.tap()
            XCTAssertTrue(explanation.waitForExistence(timeout: 4))
            if title == "自动记账" { attachScreen("开关说明") }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.15)).tap()
            XCTAssertTrue(explanation.waitForNonExistence(timeout: 4))
            XCTAssertEqual(toggle.value as? String, initial)
        }
    }

    func testAmountPrivacyFromLedgerOnly() {
        let app = launchSettings()
        XCTAssertTrue(app.switches["自动记账"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["隐藏金额"].firstMatch.exists)
        XCTAssertFalse(app.switches["隐藏账本和统计中的金额"].firstMatch.exists)
        XCTAssertFalse(app.buttons["隐藏金额说明"].firstMatch.exists)
        let ledger = app.buttons["账本"].firstMatch
        let report = app.buttons["统计"].firstMatch
        let expense = app.buttons.matching(NSPredicate(format: "label CONTAINS '盒马鲜生'")).firstMatch
        let visibleChart = app.staticTexts["reportDayFocus"].firstMatch
        let breakdown = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "%")).firstMatch
        ledger.tap()
        XCTAssertTrue(expense.waitForExistence(timeout: 5))
        XCTAssertTrue(expense.label.contains("63.80"))
        app.buttons["隐藏金额"].firstMatch.tap()
        let reveal = app.buttons["显示金额"].firstMatch
        XCTAssertTrue(reveal.waitForExistence(timeout: 4))
        XCTAssertFalse(expense.label.contains("63.80"))
        XCTAssertTrue(expense.label.contains("金额已隐藏"))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '126.60'")).firstMatch.exists)
        report.tap()
        XCTAssertTrue(app.staticTexts["分类支出"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["¥ ••••"].firstMatch.exists)
        XCTAssertFalse(visibleChart.exists)
        XCTAssertFalse(breakdown.exists)
        ledger.tap()
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()
        XCTAssertTrue(expense.label.contains("63.80"))
        report.tap()
        XCTAssertTrue(visibleChart.waitForExistence(timeout: 5))
        XCTAssertTrue(breakdown.exists)
        XCTAssertFalse(app.staticTexts["¥ ••••"].firstMatch.exists)
    }

    func testServiceHelpAndSecureFields() {
        let app = launchSettings()
        let services = app.buttons["识别与地图服务"].firstMatch
        XCTAssertTrue(services.waitForExistence(timeout: 5))
        services.tap()
        XCTAssertTrue(app.navigationBars["识别与地图服务"].firstMatch.waitForExistence(timeout: 5))
        let entries = [("DeepSeek", "deepseek-flash"), ("高德地图", "Web 服务密钥")]
        for (title, detail) in entries {
            let key = app.secureTextFields[title + " 密钥"].firstMatch
            XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 4))
            XCTAssertTrue(key.exists)
            XCTAssertFalse(key.isEnabled)
            XCTAssertLessThanOrEqual(key.frame.maxY, app.frame.maxY)
            XCTAssertTrue(app.buttons[title + " 说明"].firstMatch.isHittable)
            XCTAssertFalse(
                app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", detail)).firstMatch.exists)
        }
        attachScreen("识别与地图服务")
        for (title, detail) in entries {
            let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", detail)).firstMatch
            app.buttons[title + " 说明"].firstMatch.tap()
            XCTAssertTrue(explanation.waitForExistence(timeout: 4))
            attachScreen(title + " 说明")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.84)).tap()
            XCTAssertTrue(explanation.waitForNonExistence(timeout: 4))
        }
    }

    func testDarkModeSwitchAndReturnToSystem() throws {
        let app = launchSettings()
        let toggle = app.switches["深色模式"].firstMatch
        let follow = app.buttons["跟随系统"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertFalse(follow.exists)
        let original = try XCTUnwrap(toggle.value as? String)
        let targetValue = original == "1" ? "0" : "1"
        toggle.tap()
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, targetValue)
        app.buttons["快捷指令"].firstMatch.tap()
        let bar = app.navigationBars["快捷指令"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertEqual(try isDark(bar.screenshot()), targetValue == "1")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        follow.tap()
        XCTAssertTrue(follow.waitForNonExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, original)
        app.buttons["快捷指令"].firstMatch.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertEqual(try isDark(bar.screenshot()), original == "1")
    }

    // Use the rendered sheet, independent of the test runner's own appearance.
    private func isDark(_ screenshot: XCUIScreenshot) throws -> Bool {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return try XCTUnwrap(context.data).load(as: UInt8.self) < 128
    }
}
#endif
