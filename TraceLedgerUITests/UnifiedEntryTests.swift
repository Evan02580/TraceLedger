#if targetEnvironment(simulator)
import XCTest

@MainActor
final class UnifiedEntryTests: XCTestCase {
    private let app = XCUIApplication()
    private func tap(_ item: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.waitForExistence(timeout: 6), file: file, line: line)
        item.tap()
    }

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let button = app.buttons["manual"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 6))
        XCTAssertEqual(button.label, "记一笔")
        XCTAssertFalse(app.buttons["capture"].exists)
        XCTAssertFalse(app.buttons["手动记账"].exists)
        tap(button)
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 6))
    }

    override func tearDown() async throws { app.terminate() }

    func testInitialLayoutAndSplitBillSavedWithoutEquals() {
        let save = app.buttons["save"].firstMatch
        let location = app.buttons["pickBillLocation"].firstMatch
        XCTAssertTrue(app.buttons["餐饮"].firstMatch.isSelected)
        XCTAssertFalse(app.staticTexts["常用商户"].exists)
        XCTAssertFalse(app.textFields["备注"].exists)
        XCTAssertEqual(app.textFields["receiptInput"].placeholderValue, "粘贴并识别")
        XCTAssertEqual(save.label, "保存")
        XCTAssertTrue(location.isHittable)
        XCTAssertLessThan(location.frame.maxY, save.frame.minY)
        let product = app.textFields["product"].firstMatch
        tap(product)
        product.typeText("Split")
        let field = app.textFields["amount"].firstMatch
        tap(field)
        field.typeText("100")
        tap(app.buttons["amountDivide"].firstMatch)
        field.typeText("3")
        let preview = app.staticTexts["amountResult"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertTrue(preview.label.contains("33.33"))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "分摊金额"
        shot.lifetime = .keepAlways
        add(shot)
        tap(save)
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Split' AND label CONTAINS '33.33'"))
            .firstMatch
        tap(saved)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "33.33")
        XCTAssertTrue(app.buttons["餐饮"].firstMatch.isSelected)
    }

    func testKeyboardPrecedencePrecisionAndInvalidSave() {
        let field = app.textFields["amount"].firstMatch
        tap(field)
        field.typeText("32.109")
        XCTAssertEqual(field.value as? String, "32.10")
        tap(app.buttons["amountSubtract"].firstMatch)
        field.typeText("3")
        tap(app.buttons["amountMultiply"].firstMatch)
        field.typeText("2")
        tap(app.buttons["amountAdd"].firstMatch)
        field.typeText("1")
        tap(app.buttons["amountEquals"].firstMatch)
        XCTAssertEqual(field.value as? String, "27.10")
        tap(app.buttons["amountDivide"].firstMatch)
        field.typeText("0")
        tap(app.buttons["save"].firstMatch)
        XCTAssertTrue(app.staticTexts["请填写有效的支出金额。"].waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, "27.10÷0")
    }
}
#endif
