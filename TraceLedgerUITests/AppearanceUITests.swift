#if targetEnvironment(simulator)
import UIKit
import XCTest

@MainActor
final class AppearanceUITests: XCTestCase {
    private func launchSettings(_ page: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-settings", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        if let page { openPage(page, in: app) }
        return app
    }

    private func attachScreen(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openPage(_ page: String, in app: XCUIApplication) {
        let button = app.buttons[page].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.navigationBars[page].firstMatch.waitForExistence(timeout: 5))
    }

    func testSettingsSectionsAndVersionFooter() {
        let app = launchSettings()
        let sections: [(String, [XCUIElement])] = [
            ("通知", ["成功记账通知", "待确认账单通知", "位置记录通知"].map { app.switches[$0].firstMatch }),
            (
                "外观",
                [
                    app.buttons["账本封面"].firstMatch,
                    app.buttons["蓝色"].firstMatch,
                    app.switches["深色模式"].firstMatch,
                ]
            ),
            (
                "快捷指令",
                [
                    app.buttons["一键导入截屏记账"].firstMatch,
                    app.buttons["导入记录位置"].firstMatch,
                    app.switches["快捷指令自动入账"].firstMatch,
                    app.switches["记账时补充地点"].firstMatch,
                ]
            ),
            ("常驻地点", [app.buttons["添加常驻点"].firstMatch]),
            (
                "识别服务",
                [
                    app.secureTextFields["DeepSeek 密钥"].firstMatch,
                    app.buttons["识别提示词"].firstMatch,
                    app.secureTextFields["高德地图 密钥"].firstMatch,
                ]
            ),
            (
                "数据管理",
                [
                    app.buttons["导入账单和位置"].firstMatch,
                    app.buttons["导出账单和位置"].firstMatch,
                    app.buttons["批量删除记录"].firstMatch,
                ]
            ),
            ("使用教程", [app.staticTexts["手动记一笔"].firstMatch]),
            ("关于与隐私", ["隐私政策", "用户协议", "数据与权限说明", "第三方服务清单"].map { app.buttons[$0].firstMatch }),
        ]
        let version = app.staticTexts.matching(NSPredicate(format: "label MATCHES '迹账版本 [0-9]+[.][0-9]+[.][0-9]+'"))
            .firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["示例账本会在重启后重置。"].exists)
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '截图在本机识别'")).firstMatch.exists)
        var previousY = CGFloat.zero
        for (title, rows) in sections {
            let entry = app.buttons[title].firstMatch
            XCTAssertTrue(entry.isHittable)
            XCTAssertGreaterThan(entry.frame.minY, previousY)
            previousY = entry.frame.midY
            for row in rows { XCTAssertFalse(row.exists) }
        }
        XCTAssertGreaterThan(version.frame.minY, previousY)
        let rowSpacing = app.buttons["识别服务"].frame.midY - app.buttons["常驻地点"].frame.midY
        for (start, end) in [("外观", "快捷指令"), ("识别服务", "数据管理")] {
            XCTAssertGreaterThan(app.buttons[end].frame.midY - app.buttons[start].frame.midY, rowSpacing + 10)
        }
        attachScreen("设置首页")

        for (title, rows) in sections {
            if title == "使用教程" {
                app.buttons[title].firstMatch.tap()
                XCTAssertTrue(rows[0].waitForExistence(timeout: 5))
                app.buttons["关闭"].firstMatch.tap()
                XCTAssertTrue(version.waitForExistence(timeout: 4))
                continue
            }
            openPage(title, in: app)
            for row in rows { XCTAssertTrue(row.exists) }
            XCTAssertFalse(version.exists)
            if title == "数据管理" {
                XCTAssertEqual(rowSpacing, rows[1].frame.midY - rows[0].frame.midY, accuracy: 1)
            }
            attachScreen(title)
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(version.waitForExistence(timeout: 4))
        }
    }

    func testSettingsBackGestureAndTabReset() {
        let app = launchSettings()
        let root = app.staticTexts["设置"].firstMatch
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        openPage("快捷指令", in: app)
        let detail = app.navigationBars["快捷指令"].firstMatch
        let back = detail.buttons.firstMatch
        let initialFrame = back.frame
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.52))
        edge.press(
            forDuration: 0.06, thenDragTo: edge.withOffset(CGVector(dx: 52, dy: 0)),
            withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(back.frame.minX, initialFrame.minX, accuracy: 1)
        XCTAssertEqual(back.frame.midY, initialFrame.midY, accuracy: 1)
        edge.press(
            forDuration: 0.06, thenDragTo: edge.withOffset(CGVector(dx: app.frame.width * 0.8, dy: 0)),
            withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertTrue(root.waitForExistence(timeout: 4))
        openPage("快捷指令", in: app)
        app.buttons["账本"].firstMatch.tap()
        XCTAssertTrue(app.buttons["manual"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["设置"].firstMatch.tap()
        XCTAssertTrue(root.waitForExistence(timeout: 4))
        XCTAssertFalse(detail.exists)
        XCTAssertTrue(app.buttons["识别服务"].firstMatch.isHittable)
    }

    func testThemeSelectionSurvivesAppearanceAndTabChanges() {
        let app = launchSettings("外观")
        let themes = ["蓝色", "绿色", "黄色", "粉色", "灰色"].map { app.buttons[$0].firstMatch }
        XCTAssertTrue(themes[0].waitForExistence(timeout: 5))
        XCTAssertTrue(themes[0].isSelected)
        for (index, theme) in themes.enumerated().dropFirst() {
            XCTAssertTrue(theme.isHittable)
            theme.tap()
            XCTAssertTrue(theme.wait(for: \.isSelected, toEqual: true, timeout: 3))
            XCTAssertFalse(themes[index - 1].isSelected)
        }
        let toggle = app.switches["深色模式"].firstMatch
        toggle.tap()
        XCTAssertTrue(themes[4].isSelected)
        themes[2].tap()
        XCTAssertTrue(themes[2].isSelected)
        attachScreen("黄色主题")
        app.buttons["账本"].firstMatch.tap()
        XCTAssertTrue(app.buttons["manual"].firstMatch.waitForExistence(timeout: 5))
        attachScreen("黄色主题账本")
        app.buttons["设置"].firstMatch.tap()
        openPage("外观", in: app)
        XCTAssertTrue(themes[2].wait(for: \.isSelected, toEqual: true, timeout: 3))
        themes[0].tap()
        XCTAssertTrue(themes[0].isSelected)
        XCTAssertFalse(themes[2].isSelected)
    }

    func testInfoPopoversLeaveSwitchesUnchanged() throws {
        let app = launchSettings("快捷指令")
        for (title, prefix) in [
            ("快捷指令自动入账", "快捷指令在后台记账"),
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
            if title == "快捷指令自动入账" { attachScreen("开关说明") }
            let outside = explanation.frame.midY < app.frame.midY ? 0.80 : 0.14
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: outside)).tap()
            XCTAssertTrue(explanation.waitForNonExistence(timeout: 4))
            XCTAssertEqual(toggle.value as? String, initial)
        }
    }

    func testAmountPrivacyFromLedgerOnly() {
        let app = launchSettings("外观")
        XCTAssertTrue(app.switches["深色模式"].firstMatch.waitForExistence(timeout: 5))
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
        app.buttons["年视图"].firstMatch.tap()
        XCTAssertTrue(app.buttons["reportYear"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["¥ ••••"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["reportMonthFocus"].firstMatch.exists)
        XCTAssertFalse(app.buttons["每月明细"].exists)
        XCTAssertFalse(breakdown.exists)
        app.buttons["月视图"].firstMatch.tap()
        XCTAssertTrue(app.buttons["reportMonth"].firstMatch.waitForExistence(timeout: 4))
        ledger.tap()
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()
        XCTAssertTrue(expense.label.contains("63.80"))
        report.tap()
        XCTAssertTrue(visibleChart.waitForExistence(timeout: 5))
        XCTAssertTrue(breakdown.exists)
        XCTAssertFalse(app.staticTexts["¥ ••••"].firstMatch.exists)
    }

    func testServiceKeyLinksAndCopyFeedback() {
        let app = launchSettings("识别服务")
        for (name, keyType, url) in [
            ("DeepSeek", "API Key", "https://platform.deepseek.com/api_keys"),
            ("高德地图", "Web 服务 Key", "https://console.amap.com/dev/key/app"),
        ] {
            let link = app.descendants(matching: .any).matching(identifier: "申请 \(name) \(keyType)").firstMatch
            let copy = app.buttons["复制 \(name) 密钥申请网址"].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 4))
            XCTAssertEqual(link.value as? String, url)
            XCTAssertTrue(copy.waitForExistence(timeout: 4))
            XCTAssertGreaterThanOrEqual(link.frame.height, 44)
            XCTAssertGreaterThanOrEqual(copy.frame.height, 44)
            XCTAssertGreaterThanOrEqual(copy.frame.width, 44)
            XCTAssertFalse(link.frame.intersects(copy.frame))
            if !copy.isHittable { app.swipeUp() }
            copy.tap()
            XCTAssertTrue(app.staticTexts["已复制 \(name) 密钥申请网址"].firstMatch.waitForExistence(timeout: 3))
            XCTAssertTrue(app.navigationBars["识别服务"].exists)
        }
    }

    func testServiceHelpAndSecureFields() {
        let app = launchSettings("识别服务")
        let entries = [("DeepSeek", "deepseek-flash"), ("高德地图", "Web 服务密钥")]
        for (title, detail) in entries {
            let key = app.secureTextFields[title + " 密钥"].firstMatch
            XCTAssertTrue(key.waitForExistence(timeout: 4))
            XCTAssertFalse(key.isEnabled)
            let test = app.buttons["测试 " + title].firstMatch
            XCTAssertTrue(test.exists)
            XCTAssertFalse(test.isEnabled)
            XCTAssertLessThanOrEqual(key.frame.maxY, app.frame.maxY)
            XCTAssertTrue(app.buttons[title + " 说明"].firstMatch.isHittable)
            XCTAssertFalse(
                app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", detail)).firstMatch.exists)
        }
        let prompt = app.buttons["识别提示词"].firstMatch
        XCTAssertLessThan(app.secureTextFields["DeepSeek 密钥"].frame.maxY, prompt.frame.midY)
        XCTAssertLessThan(prompt.frame.midY, app.secureTextFields["高德地图 密钥"].frame.minY)
        XCTAssertFalse(app.buttons["常驻地点"].exists)
        XCTAssertFalse(app.buttons["优先匹配的地点"].exists)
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
        let app = launchSettings("外观")
        let toggle = app.switches["深色模式"].firstMatch
        let follow = app.buttons["跟随系统"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertFalse(follow.exists)
        let original = try XCTUnwrap(toggle.value as? String)
        let targetValue = original == "1" ? "0" : "1"
        toggle.tap()
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, targetValue)
        app.buttons["账本封面"].firstMatch.tap()
        let bar = app.navigationBars["账本封面"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertEqual(try isDark(bar.screenshot()), targetValue == "1")
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        follow.tap()
        XCTAssertTrue(follow.waitForNonExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, original)
        app.buttons["账本封面"].firstMatch.tap()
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
