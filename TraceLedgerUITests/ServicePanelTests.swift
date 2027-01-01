#if targetEnvironment(simulator) && VERIFY_SERVICE_PANEL
import XCTest

/// Run on a disposable simulator. Only placeholder strings are stored. No service request is needed.
@MainActor
final class ServicePanelTests: XCTestCase {
    func testBothServicesFitAfterSaveUpdateAndRemoval() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        func openServices() {
            app.launch()
            let settings = app.buttons["设置"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 6))
            settings.tap()
            app.buttons["识别与地图服务"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["识别与地图服务"].waitForExistence(timeout: 5))
        }
        openServices()
        let names = ["DeepSeek", "高德地图"]
        let remove = names.map { app.buttons["移除 " + $0 + " 密钥"].firstMatch }
        let fields = names.map { app.secureTextFields[$0 + " 密钥"].firstMatch }
        try XCTSkipUnless(
            app.staticTexts.matching(identifier: "未启用").count == 2 && !remove.contains(where: { $0.exists }),
            "请使用无密钥的空白测试模拟器。")
        for index in names.indices {
            let field = fields[index]
            let save = app.buttons["保存并启用"].firstMatch
            XCTAssertFalse(save.isEnabled)
            field.tap()
            field.typeText("sampleonly")
            XCTAssertTrue(save.isEnabled)
            save.tap()
            XCTAssertTrue(remove[index].waitForExistence(timeout: 4))
        }
        app.terminate()
        openServices()
        for index in names.indices {
            XCTAssertTrue(remove[index].isHittable)
            XCTAssertTrue(fields[index].isHittable)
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
    }
}
#endif
