#if targetEnvironment(simulator)
import XCTest

@MainActor
final class JournalSwipeTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    }
    private func match(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func assertDay(_ step: Int, line: UInt = #line) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        let today = Date()
        let day = Calendar.current.date(byAdding: .day, value: step, to: today)!
        let prefix = formatter.string(from: day)
        let header = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH '选择日期'", prefix)
        ).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 3), prefix, line: line)
        XCTAssertFalse(app.buttons["撤销"].exists, line: line)
    }

    private func weekday(_ offset: Int) -> XCUIElement {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
        return app.buttons["journalWeek-" + formatter.string(from: day)].firstMatch
    }

    private func drag(_ element: XCUIElement, from x: CGFloat, to endX: CGFloat, y: CGFloat = 0.5) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        let end = element.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: y))
        start.press(forDuration: 0.055, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.04)
    }
    private func screenshot(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func assertNoDeleteAction(line: UInt = #line) {
        XCTAssertFalse(app.buttons["删除"].exists, line: line)
        XCTAssertFalse(app.menuItems["删除"].exists, line: line)
    }

    private func deleteByLongPress(
        _ row: XCUIElement, at x: CGFloat = 0.5, screenshot name: String? = nil, line: UInt = #line
    ) -> XCUIElement {
        let original = row.frame
        row.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).press(forDuration: 1)
        let action = app.menuItems["删除"].firstMatch
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 3), line: line)
        XCTAssertFalse(app.navigationBars["编辑账单"].exists, line: line)
        XCTAssertFalse(app.navigationBars["位置详情"].exists, line: line)
        let selected = row.frame
        XCTAssertEqual(selected.minX, original.minX, accuracy: 1, line: line)
        XCTAssertEqual(selected.minY, original.minY, accuracy: 1, line: line)
        XCTAssertEqual(selected.width, original.width, accuracy: 1, line: line)
        XCTAssertEqual(selected.height, original.height, accuracy: 1, line: line)
        let menu = action.frame
        XCTAssertLessThan(menu.width, 125, line: line)
        // The system can place the menu on either side of the row vertically.
        let gap = max(selected.minY - menu.maxY, menu.minY - selected.maxY)
        XCTAssertGreaterThanOrEqual(gap, 0, line: line)
        XCTAssertLessThanOrEqual(gap, 9, line: line)
        if let name { screenshot(name) }
        action.tap()
        let undo = app.buttons["撤销"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3), line: line)
        let message = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '已删除'")).firstMatch
        XCTAssertTrue(message.exists, line: line)
        let text = message.frame
        let button = undo.frame
        XCTAssertEqual(button.height, 44, accuracy: 1, line: line)
        XCTAssertEqual(text.midY, button.midY, accuracy: 1, line: line)
        XCTAssertLessThan(text.maxX, button.minX, line: line)
        XCTAssertEqual(text.minX, app.frame.maxX - button.maxX, accuracy: 1, line: line)
        XCTAssertFalse(app.alerts.firstMatch.exists, line: line)
        XCTAssertFalse(row.exists, line: line)
        return undo
    }

    func testBillLongPressDeleteUndoAndExpiry() {
        app.launch()
        let first = match("盒马鲜生")
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        let second = match("Manner Coffee")
        XCTAssertTrue(second.exists)
        XCTAssertEqual(first.frame.height, second.frame.height, accuracy: 1)
        let undo = deleteByLongPress(first, screenshot: "账单长按删除")
        XCTAssertTrue(second.exists)
        screenshot("账单撤销")
        undo.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
        let nextUndo = deleteByLongPress(first, at: 0.92)
        XCTAssertTrue(nextUndo.waitForNonExistence(timeout: 7))
        XCTAssertFalse(first.exists)
        XCTAssertTrue(second.exists)
    }

    func testDismissMenuKeepsBillAndAllowsNormalTap() {
        app.launch()
        let row = match("盒马鲜生")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        let action = app.menuItems["删除"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        app.staticTexts["账单明细"].firstMatch.tap()
        XCTAssertTrue(action.waitForNonExistence(timeout: 3))
        assertDay(0)
        row.tap()
        XCTAssertTrue(app.navigationBars["编辑账单"].waitForExistence(timeout: 4))
    }

    func testDeleteFromVisitDetailAndUndo() {
        app.launchArguments.append("-map")
        app.launch()
        let first = match("盒马鲜生")
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        first.tap()
        XCTAssertTrue(app.navigationBars["位置详情"].waitForExistence(timeout: 6))
        let remove = app.buttons["删除地点"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        if !remove.isHittable { app.swipeUp() }
        XCTAssertTrue(remove.isHittable)
        XCTAssertGreaterThanOrEqual(remove.frame.height, 44)
        screenshot("位置详情删除")
        remove.tap()
        let undo = app.buttons["撤销"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertFalse(first.exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        undo.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 4))
    }

    func testVisitLongPressDeleteAndRestoreBillLink() {
        app.launchArguments.append("-map")
        app.launch()
        let first = match("盒马鲜生")
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(first.label.contains("标记 7"))
        XCTAssertEqual(first.frame.height, match("定时记录").frame.height, accuracy: 1)
        let undo = deleteByLongPress(first, at: 0.04, screenshot: "位置长按删除")
        screenshot("位置撤销")
        undo.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
        app.buttons["账本"].firstMatch.tap()
        XCTAssertTrue(match("盒马鲜生").waitForExistence(timeout: 4))
        XCTAssertTrue(match("盒马鲜生").label.contains("天津大悦城"))
    }

    func testVisitDayWeekAndMap() {
        app.launchArguments.append("-map")
        app.launch()
        let row = match("盒马鲜生")
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        let strip = app.buttons.matching(NSPredicate(format: "label ENDSWITH '，今天'")).firstMatch
        XCTAssertEqual(strip.value as? String, "支出 126.60 元")
        screenshot("足迹编号")
        app.buttons["展开地图"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["当天足迹"].waitForExistence(timeout: 5))
        screenshot("展开足迹")
        app.buttons["完成"].firstMatch.tap()
        drag(row, from: 0.16, to: 0.83)
        assertDay(-1)
        drag(app, from: 0.82, to: 0.16, y: 0.34)
        assertDay(0)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        drag(row, from: 0.85, to: 0.16, y: 0.96)
        assertDay(1)
        app.buttons["今天"].firstMatch.tap()
        assertDay(0)
        let header = match("选择日期")
        drag(header, from: 0.1, to: 0.92)
        XCTAssertTrue(weekday(-7).waitForExistence(timeout: 4))
        assertDay(0)
        XCTAssertTrue(row.exists)
        XCTAssertTrue(app.staticTexts["7 条记录"].exists)
        XCTAssertFalse(weekday(-7).isSelected)
        XCTAssertTrue((weekday(-7).value as? String)?.contains("支出") == true)
        weekday(-7).tap()
        assertDay(-7)
        XCTAssertTrue(weekday(-7).isSelected)
        app.buttons["账本"].firstMatch.tap()
        assertDay(-7)
    }

    func testWeekSelectionStaysInSyncWhenSwitchingTabs() {
        app.launch()
        assertDay(0)
        app.buttons["足迹"].firstMatch.tap()
        assertDay(0)
        app.buttons["账本"].firstMatch.tap()
        let step = Calendar.current.component(.weekday, from: Date()) == 2 ? 1 : -1
        weekday(step).tap()
        assertDay(step)
        app.buttons["足迹"].firstMatch.tap()
        assertDay(step)
        XCTAssertTrue(weekday(step).isSelected)
        drag(app, from: step == 1 ? 0.15 : 0.85, to: step == 1 ? 0.85 : 0.15, y: 0.34)
        assertDay(0)
        app.buttons["账本"].firstMatch.tap()
        assertDay(0)
        XCTAssertTrue(weekday(0).isSelected)
        XCTAssertFalse(weekday(step).isSelected)
    }

    func testSwipeCalendarFromLedgerAndVisits() {
        app.launch()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月"
        let current = Calendar.current.dateInterval(of: .month, for: Date())!.start
        let previous = Calendar.current.date(byAdding: .month, value: -1, to: current)!
        let lastMonth = formatter.string(from: previous)
        let thisMonth = formatter.string(from: current)

        for tab in ["账本", "足迹"] {
            app.buttons[tab].firstMatch.tap()
            let header = match("选择日期")
            XCTAssertTrue(header.waitForExistence(timeout: 4))
            XCTAssertFalse(app.buttons["日历"].exists)
            header.tap()
            XCTAssertTrue(app.navigationBars["选择日期"].waitForExistence(timeout: 4))
            let middle = match(thisMonth + "15日")
            XCTAssertTrue(middle.waitForExistence(timeout: 4))
            drag(app, from: 0.24, to: 0.76, y: middle.frame.midY / app.frame.height)
            let earlier = match(lastMonth + "15日")
            XCTAssertTrue(earlier.waitForExistence(timeout: 4))
            drag(app, from: 0.76, to: 0.24, y: earlier.frame.midY / app.frame.height)
            XCTAssertTrue(middle.waitForExistence(timeout: 4))
            middle.tap()
            app.buttons["完成"].firstMatch.tap()
            XCTAssertTrue(header.waitForExistence(timeout: 4))
            XCTAssertTrue(header.label.hasPrefix(thisMonth + "15日"))
        }
    }

    func testMonthBoundaryKeepsTitleAndWeekInSync() {
        app.launch()
        let calendar = Calendar(identifier: .gregorian)
        let first = 1 - calendar.component(.day, from: Date())
        let label = DateFormatter()
        label.locale = Locale(identifier: "zh_CN")
        label.dateFormat = "yyyy年M月1日"
        match("选择日期").tap()
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label.string(from: .now)))
            .firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        start.tap()
        app.buttons["完成"].firstMatch.tap()
        assertDay(first)
        drag(app, from: 0.15, to: 0.72, y: 0.34)
        assertDay(first - 1)
        XCTAssertTrue(weekday(first - 1).isSelected)
        app.buttons["足迹"].firstMatch.tap()
        XCTAssertTrue(app.buttons["一天回顾"].firstMatch.waitForExistence(timeout: 5))
        drag(app, from: 0.83, to: 0.22, y: 0.34)
        assertDay(first)
        XCTAssertTrue(weekday(first).isSelected)
    }

    func testBrowseSeveralWeeksThenChangeDay() {
        app.launch()
        let row = match("盒马鲜生")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        for offset in [-7, -14, -21, -28, -35] {
            let source = weekday(offset + 7)
            XCTAssertTrue(source.waitForExistence(timeout: 5))
            drag(app, from: 0.18, to: 0.82, y: source.frame.midY / app.frame.height)
            XCTAssertTrue(weekday(offset).waitForExistence(timeout: 4))
            assertDay(0)
            XCTAssertTrue(row.exists)
        }
        XCTAssertTrue((weekday(-35).value as? String)?.contains("支出") == true)
        drag(row, from: 0.14, to: 0.81)
        assertDay(-1)
        XCTAssertTrue(weekday(-1).waitForExistence(timeout: 4))
        XCTAssertTrue(weekday(-1).isSelected)
        XCTAssertFalse(weekday(-35).exists)
    }

    func testRowSwipesOnlyChangeDayAcrossEntireWidth() {
        app.launch()
        for tab in ["账本", "足迹"] {
            app.buttons[tab].firstMatch.tap()
            let row = match("盒马鲜生")
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5))
            start.press(forDuration: 0.055, thenDragTo: start.withOffset(CGVector(dx: -36, dy: 0)))
            assertDay(0)
            assertNoDeleteAction()
            XCTAssertTrue(row.isHittable)
            for (x, endX): (CGFloat, CGFloat) in [(0.90, 0.66), (0.92, 0.12), (0.59, 0.04)] {
                drag(row, from: x, to: endX)
                assertDay(1)
                assertNoDeleteAction()
                drag(app, from: 0.18, to: 0.79, y: 0.34)
                assertDay(0)
                XCTAssertTrue(row.waitForExistence(timeout: 4))
            }
            drag(row, from: 0.70, to: 0.95)
            assertDay(-1)
            app.buttons["今天"].firstMatch.tap()
            assertDay(0)
            XCTAssertTrue(row.waitForExistence(timeout: 4))
        }
    }

    func testDateStripDayAndDividerAreIndependent() {
        app.launch()
        let first = match("盒马鲜生")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        assertDay(0)
        drag(app, from: 0.62, to: 0.55, y: 0.32)
        assertDay(0)
        XCTAssertTrue(first.isHittable)
        drag(first, from: 0.18, to: 0.83)
        assertDay(-1)
        XCTAssertTrue(match("滴滴出行").waitForExistence(timeout: 3))
        drag(app, from: 0.83, to: 0.18, y: 0.32)
        assertDay(0)
        drag(first, from: 0.85, to: 0.2, y: 0.96)
        assertDay(1)
        drag(app, from: 0.15, to: 0.75, y: 0.32)
        assertDay(0)
        let strip = app.buttons.matching(NSPredicate(format: "label ENDSWITH '，今天'")).firstMatch
        let start = app.coordinate(
            withNormalizedOffset: CGVector(dx: 0.86, dy: strip.frame.midY / app.frame.height))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -185, dy: 0)))
        XCTAssertTrue(weekday(7).waitForExistence(timeout: 4))
        assertDay(0)
        XCTAssertTrue(first.exists)
        XCTAssertFalse(weekday(7).isSelected)
        screenshot("浏览下一周")
        let header = match("选择日期")
        drag(header, from: 0.1, to: 0.92)
        XCTAssertTrue(weekday(0).waitForExistence(timeout: 4))
        assertDay(0)
        XCTAssertTrue(weekday(0).isSelected)
        XCTAssertTrue(first.exists)
    }
}
#endif
