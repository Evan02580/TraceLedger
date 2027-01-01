#if targetEnvironment(simulator)
import XCTest

/// The demo ledger is in memory. Both new entries would disappear on a cold start.
@MainActor
final class ContinuousTests: XCTestCase {
    func testOneSessionAcrossTabsAndBackground() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
            let element = app.buttons[name].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 6), name, file: file, line: line)
            element.tap()
        }
        func item(_ merchant: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", merchant)).firstMatch
        }
        tap("manual")
        let receipt = app.textFields["receiptInput"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        receipt.tap()
        receipt.typeText("Oak Coffee 27.80")
        tap("recognizeText")
        let amount = app.textFields.matching(NSPredicate(format: "identifier == 'amount' AND value == '27.80'"))
        XCTAssertTrue(amount.firstMatch.waitForExistence(timeout: 5))
        tap("save")
        XCTAssertTrue(item("Oak Coffee").waitForExistence(timeout: 5))
        tap("足迹")
        tap("mark")
        tap("confirmPlace")
        XCTAssertTrue(app.staticTexts["已添加示例足迹"].waitForExistence(timeout: 4))
        tap("统计")
        XCTAssertTrue(app.staticTexts["分类支出"].waitForExistence(timeout: 5))
        tap("账本")
        tap("更换账本封面")
        tap("取消")
        tap("设置")
        tap("服务配置")
        tap("优先匹配的地点")
        XCTAssertTrue(app.navigationBars["优先匹配的地点"].waitForExistence(timeout: 5))
        tap("完成")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        tap("数据与记录")
        tap("导入账单和位置")
        tap("试用示例工作簿")
        tap("导入 3 条记录")
        tap("确认导入")
        XCTAssertTrue(item("山野 & 面包房").waitForExistence(timeout: 6))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        XCTAssertTrue(item("山野 & 面包房").waitForExistence(timeout: 5))
        tap("足迹")
        tap("统计")
        tap("设置")
        tap("账本")
        tap("搜索账单")
        let search = app.textFields["搜索账单"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("27.80")
        XCTAssertTrue(item("Oak Coffee").waitForExistence(timeout: 4))
        XCTAssertTrue(item("山野 & 面包房").waitForExistence(timeout: 4))
        XCTAssertEqual(app.state, .runningForeground)
    }
}
#endif
