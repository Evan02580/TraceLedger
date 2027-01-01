#if targetEnvironment(simulator)
import XCTest

@MainActor
final class DateNavigationTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    }

    private func drag(at y: CGFloat, right: Bool) {
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: y / app.frame.height))
        let rightEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: y / app.frame.height))
        let start = right ? left : rightEdge
        let end = right ? rightEdge : left
        start.press(forDuration: 0.055, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.04)
    }

    func testSwipeAcrossChartAndCategoryPreservesChartTaps() throws {
        app.launchArguments.append("-report")
        app.launch()
        let selector = app.buttons["reportMonth"].firstMatch
        let focus = app.staticTexts["reportDayFocus"].firstMatch
        XCTAssertTrue(focus.waitForExistence(timeout: 5))
        let current = selector.label
        let chartY = focus.frame.maxY + 62
        let cal = Calendar(identifier: .gregorian)
        let earlier = try XCTUnwrap(cal.date(byAdding: .month, value: -1, to: .now))
        let earlierLabel = "\(cal.component(.year, from: earlier))年\(cal.component(.month, from: earlier))月"
        XCTAssertTrue(focus.label.contains("支出最高"))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: chartY / app.frame.height)).tap()
        XCTAssertFalse(focus.label.contains("最高"))
        XCTAssertEqual(selector.label, current)
        drag(at: chartY, right: true)
        let jump = app.buttons["回到当月"].firstMatch
        XCTAssertTrue(jump.waitForExistence(timeout: 4))
        XCTAssertTrue(selector.label.contains(earlierLabel))
        XCTAssertTrue(focus.label.contains("支出最高"))
        let category = app.buttons.matching(NSPredicate(format: "label CONTAINS '餐饮'")).firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 4))
        drag(at: category.frame.midY, right: false)
        XCTAssertTrue(jump.waitForNonExistence(timeout: 4))
        XCTAssertEqual(selector.label, current)
        XCTAssertFalse(app.navigationBars["餐饮明细"].exists)
        // No newer records. A left swipe should have no effect.
        drag(at: chartY, right: false)
        XCTAssertEqual(selector.label, current)
    }

    func testSwipeAtOldestMonthAndAcrossGap() {
        app.launchArguments.append("-report")
        app.launch()
        let selector = app.buttons["reportMonth"].firstMatch
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        selector.tap()
        let cal = Calendar(identifier: .gregorian)
        let priorYear = cal.component(.year, from: .now) - 1
        let historical = "\(priorYear)年6月"
        let target = app.buttons[historical].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        target.tap()
        XCTAssertTrue(app.buttons["回到当月"].waitForExistence(timeout: 5))
        let y = app.frame.height * 0.78
        drag(at: y, right: true)
        XCTAssertTrue(selector.label.contains(historical))
        drag(at: y, right: false)
        let next = cal.date(byAdding: .day, value: -48, to: .now)!
        let expected = "\(cal.component(.year, from: next))年\(cal.component(.month, from: next))月"
        XCTAssertTrue(selector.label.contains(expected))
    }

    func testSelectRecordedMonthThenReturn() {
        app.launchArguments.append("-report")
        app.launch()
        let selector = app.buttons["reportMonth"].firstMatch
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        let current = selector.label
        let jump = app.buttons["回到当月"].firstMatch
        XCTAssertFalse(jump.exists)
        selector.tap()
        let lastYear = Calendar(identifier: .gregorian).component(.year, from: .now) - 1
        let historical = "\(lastYear)年6月"
        let target = app.buttons[historical].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        XCTAssertLessThan(target.frame.midY, app.frame.height * 0.60)
        XCTAssertGreaterThan(target.frame.midX, app.frame.width * 0.50)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "月份浮窗"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(app.buttons["\(lastYear - 1)年6月"].firstMatch.exists)
        target.tap()
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        XCTAssertTrue(selector.label.contains(historical))
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 4))
        XCTAssertEqual(selector.label, current)
    }

    func testWeeklyAndMonthlyNetSharePrivacy() {
        app.launch()
        let date = app.buttons.matching(NSPredicate(format: "label ENDSWITH '，今天'")).firstMatch
        let calendar = app.buttons["日历"].firstMatch
        for expected in ["支出 126.60 元", "金额已隐藏"] {
            XCTAssertTrue(date.waitForExistence(timeout: 5))
            XCTAssertEqual(date.value as? String, expected)
            calendar.tap()
            XCTAssertTrue(app.navigationBars["选择日期"].waitForExistence(timeout: 5))
            XCTAssertTrue(date.waitForExistence(timeout: 5))
            XCTAssertEqual(date.value as? String, expected)
            if expected == "支出 126.60 元" {
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "每日金额"
                shot.lifetime = .keepAlways
                add(shot)
            }
            app.buttons["取消"].firstMatch.tap()
            XCTAssertTrue(calendar.waitForExistence(timeout: 5))
            if expected == "支出 126.60 元" { app.buttons["隐藏金额"].firstMatch.tap() }
        }
    }
}
#endif
