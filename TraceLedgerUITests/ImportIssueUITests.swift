#if targetEnvironment(simulator)
import XCTest

@MainActor
final class ImportIssueUITests: XCTestCase {
    func testInspectSkippedRowsAndReturnToPreview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "-previewImport", "-previewIssues", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launch()
        defer { app.terminate() }
        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
            let element = app.buttons[id].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 5), id, file: file, line: line)
            element.tap()
        }
        func back() {
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
        }
        tap("importIssues")
        tap("importProblem-账单 · 第 4 行")
        XCTAssertTrue(app.navigationBars["记录详情"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["商户或商品名称为空"].exists)
        XCTAssertTrue(app.staticTexts["空白"].exists)
        XCTAssertTrue(app.staticTexts["19.80"].exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "导入详情"
        shot.lifetime = .keepAlways
        add(shot)
        back()
        back()
        tap("importDuplicates")
        tap("importProblem-账单 · 第 5 行")
        XCTAssertTrue(app.navigationBars["记录详情"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["山野 & 面包房"].exists)
        back()
        back()
        XCTAssertTrue(app.buttons["导入 3 条记录"].waitForExistence(timeout: 5))
        tap("取消")
    }
}
#endif
