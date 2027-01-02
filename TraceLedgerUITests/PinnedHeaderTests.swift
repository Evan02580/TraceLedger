#if targetEnvironment(simulator)
import XCTest

@MainActor
final class PinnedHeaderTests: XCTestCase {
    private let app = XCUIApplication()

    func testScrollingKeepsJournalAndSettingsHeadingsInPlace() throws {
        continueAfterFailure = false
        app.launchArguments = [
            "-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["manual"].firstMatch.waitForExistence(timeout: 5))
        // Landscape gives even the short settings list enough content to scroll on iPhone.
        try XCTSkipIf(min(app.frame.width, app.frame.height) > 500, "需要手机横屏的可滚动设置列表")
        let original = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = original }
        XCUIDevice.shared.orientation = .landscapeLeft
        let date = app.buttons.matching(NSPredicate(format: "label ENDSWITH '，选择日期'")).firstMatch
        let search = app.buttons["搜索账单"].firstMatch
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        assertPinned([date, search], scrolling: app.buttons["更换账本封面"].firstMatch)
        let initialDate = date.label
        let start = date.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: -72, dy: 0)))
        let today = app.buttons["今天"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        XCTAssertEqual(date.label, initialDate)
        today.tap()

        app.buttons["足迹"].firstMatch.tap()
        assertPinned([date, app.buttons["一天回顾"].firstMatch], scrolling: app.buttons["展开地图"].firstMatch)

        app.buttons["设置"].firstMatch.tap()
        assertPinned([app.staticTexts["设置"].firstMatch], scrolling: app.buttons["外观"].firstMatch)
    }

    private func assertPinned(_ headings: [XCUIElement], scrolling item: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(item.waitForExistence(timeout: 5), line: line)
        let before = headings.map(\.frame)
        let initialY = item.frame.midY
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.59))
        start.press(
            forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -78)),
            withVelocity: .default, thenHoldForDuration: 0.2)
        XCTAssertLessThan(item.frame.midY, initialY - 12, line: line)
        for (heading, frame) in zip(headings, before) {
            XCTAssertEqual(heading.frame.minX, frame.minX, accuracy: 1, line: line)
            XCTAssertEqual(heading.frame.midY, frame.midY, accuracy: 1, line: line)
        }
    }
}
#endif
