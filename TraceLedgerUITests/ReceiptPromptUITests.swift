#if targetEnvironment(simulator)
import XCTest

@MainActor
final class ReceiptPromptUITests: XCTestCase {
    func testIndependentPromptDraftsSaveCancelAndRestore() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-settings", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["外部服务配置"].firstMatch.tap()
        let row = app.buttons["自定义提示词"].firstMatch
        let image = app.segmentedControls.buttons["图片记账"].firstMatch
        let text = app.segmentedControls.buttons["文字记账"].firstMatch
        let editor = app.textViews["receiptPrompt"].firstMatch
        let reset = app.buttons["恢复默认"].firstMatch
        let save = app.buttons["保存"].firstMatch

        func openEditor() {
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
        }

        openEditor()
        let originalImage = try XCTUnwrap(editor.value as? String)
        XCTAssertFalse(originalImage.isEmpty)
        XCTAssertFalse(reset.exists)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "自定义提示词"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        editor.tap()
        editor.typeText("314159")
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        text.tap()
        let originalText = try XCTUnwrap(editor.value as? String)
        XCTAssertNotEqual(originalText, originalImage)
        XCTAssertFalse(reset.exists)
        editor.tap()
        editor.typeText("271828")
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        openEditor()
        XCTAssertTrue(try XCTUnwrap(editor.value as? String).contains("314159"))
        reset.tap()
        XCTAssertEqual(editor.value as? String, originalImage)
        XCTAssertFalse(reset.exists)
        text.tap()
        let editedText = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(editedText.contains("271828"))
        XCTAssertFalse(editedText.contains("314159"))
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        openEditor()
        XCTAssertEqual(editor.value as? String, originalImage)
        text.tap()
        reset.tap()
        XCTAssertEqual(editor.value as? String, originalText)
        image.tap()
        XCTAssertEqual(editor.value as? String, originalImage)
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        openEditor()
        text.tap()
        XCTAssertEqual(editor.value as? String, editedText)
    }
}
#endif
