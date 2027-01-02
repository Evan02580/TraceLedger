#if targetEnvironment(simulator) && VERIFY_SERVICE_PANEL
import XCTest

/// Run on a disposable simulator. Only placeholder strings are stored. No service request is needed.
@MainActor
final class ServicePanelTests: XCTestCase {
    func testInvalidInputsAreCheckedWithoutSaving() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        if app.buttons["跳过"].waitForExistence(timeout: 2) { app.buttons["跳过"].tap() }
        let settings = app.buttons["设置"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        settings.tap()
        app.buttons["识别服务"].firstMatch.tap()
        let fields = app.secureTextFields
        XCTAssertTrue(fields["DeepSeek 密钥"].waitForExistence(timeout: 5))
        try XCTSkipUnless(app.staticTexts.matching(identifier: "未启用").count == 2)
        let failures = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '不能含有空格'"))
        for (index, name) in ["DeepSeek", "高德地图"].enumerated() {
            let field = fields[name + " 密钥"]
            field.tap()
            field.typeText("bad key")
            app.buttons["测试 " + name].tap()
            XCTAssertTrue(failures.element(boundBy: index).waitForExistence(timeout: 4))
            XCTAssertEqual(app.staticTexts.matching(identifier: "未启用").count, 2)
        }
    }

    func testBothServicesFitAfterSaveUpdateAndRemoval() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        func openServices() {
            app.launch()
            if app.buttons["跳过"].waitForExistence(timeout: 2) { app.buttons["跳过"].tap() }
            let settings = app.buttons["设置"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 6))
            settings.tap()
            app.buttons["识别服务"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["识别服务"].waitForExistence(timeout: 5))
        }
        openServices()
        let names = ["DeepSeek", "高德地图"]
        let remove = names.map { app.buttons["移除 " + $0 + " 密钥"].firstMatch }
        let tests = names.map { app.buttons["测试 " + $0].firstMatch }
        let fields = names.map { app.secureTextFields[$0 + " 密钥"].firstMatch }
        try XCTSkipUnless(
            app.staticTexts.matching(identifier: "未启用").count == 2 && !remove.contains(where: { $0.exists }),
            "请使用无密钥的空白测试模拟器。")
        for index in names.indices {
            let field = fields[index]
            let save = app.buttons["保存并启用"].firstMatch
            XCTAssertFalse(save.isEnabled)
            XCTAssertFalse(tests[index].isEnabled)
            field.tap()
            field.typeText("sampleonly")
            XCTAssertTrue(save.isEnabled)
            XCTAssertTrue(tests[index].isEnabled)
            save.tap()
            XCTAssertTrue(remove[index].waitForExistence(timeout: 4))
        }
        app.terminate()
        openServices()
        for index in names.indices {
            XCTAssertTrue(remove[index].isHittable)
            XCTAssertTrue(fields[index].isHittable)
            XCTAssertTrue(tests[index].isHittable)
            XCTAssertTrue(tests[index].isEnabled)
            XCTAssertLessThanOrEqual(tests[index].frame.maxX, remove[index].frame.minX)
            XCTAssertLessThanOrEqual(
                abs(
                    fields[index].frame.midY
                        - app.buttons.matching(identifier: "更新密钥").element(boundBy: index).frame.midY), 1)
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "已启用服务"
        shot.lifetime = .keepAlways
        add(shot)
        fields[0].tap()
        fields[0].typeText("replacement")
        let update = app.buttons["更新密钥"].firstMatch
        XCTAssertTrue(update.isEnabled)
        update.tap()
        XCTAssertFalse(update.isEnabled)
        for button in remove {
            button.tap()
            app.buttons["移除"].firstMatch.tap()
            XCTAssertTrue(button.waitForNonExistence(timeout: 4))
        }
        XCTAssertEqual(app.staticTexts.matching(identifier: "未启用").count, 2)
        XCTAssertFalse(tests.contains { $0.isEnabled })
    }
}
#endif
