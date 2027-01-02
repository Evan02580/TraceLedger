#if targetEnvironment(simulator)
import XCTest

@MainActor
final class DateNavigationTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    }

    private var journalHeader: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH '，选择日期'")).firstMatch
    }

    private func drag(at y: CGFloat, right: Bool) {
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: y / app.frame.height))
        let rightEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: y / app.frame.height))
        let start = right ? left : rightEdge
        let end = right ? rightEdge : left
        start.press(forDuration: 0.055, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.04)
    }

    private func dragVertically(from y: CGFloat, by dy: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: y))
        start.press(
            forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
            withVelocity: .default, thenHoldForDuration: 0.06)
    }

    func testSwitchByButtonAndBrowseYears() {
        app.launchArguments.append("-report")
        app.launch()
        let month = app.buttons["reportMonth"].firstMatch
        let year = app.buttons["reportYear"].firstMatch
        let showYear = app.buttons["年视图"].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["上个月"].exists)
        XCTAssertFalse(app.buttons["下个月"].exists)
        XCTAssertLessThan(month.frame.midX, showYear.frame.midX)
        let originalMonth = month.label
        let currentYear = Calendar.current.component(.year, from: Date())
        showYear.tap()
        XCTAssertTrue(year.waitForExistence(timeout: 4))
        XCTAssertTrue(year.label.contains("\(currentYear)年"))
        let focus = app.staticTexts["reportMonthFocus"].firstMatch
        XCTAssertTrue(focus.waitForExistence(timeout: 4))
        XCTAssertFalse(month.exists)
        XCTAssertTrue(app.buttons["每月明细"].exists)
        let y = focus.frame.maxY + 65
        drag(at: y, right: true)
        XCTAssertTrue(app.buttons["本年"].waitForExistence(timeout: 4))
        XCTAssertTrue(year.label.contains("\(currentYear - 1)年"))
        drag(at: y, right: false)
        XCTAssertTrue(year.wait(for: \.label, toEqual: "\(currentYear)年", timeout: 3))
        year.tap()
        let prior = app.buttons["\(currentYear - 1)年"].firstMatch
        XCTAssertTrue(prior.waitForExistence(timeout: 4))
        prior.tap()
        XCTAssertTrue(app.buttons["本年"].waitForExistence(timeout: 4))
        app.buttons["本年"].tap()
        XCTAssertTrue(year.label.contains("\(currentYear)年"))
        app.buttons["月视图"].tap()
        XCTAssertTrue(month.waitForExistence(timeout: 4))
        XCTAssertEqual(month.label, originalMonth)
    }

    func testVerticalThresholdAndLandingAtTop() {
        app.launchArguments.append("-report")
        app.launch()
        let dayFocus = app.staticTexts["reportDayFocus"].firstMatch
        let monthFocus = app.staticTexts["reportMonthFocus"].firstMatch
        XCTAssertTrue(dayFocus.waitForExistence(timeout: 5))
        let original = dayFocus.frame.minY
        dragVertically(from: 0.57, by: -28)
        XCTAssertTrue(dayFocus.exists)
        XCTAssertFalse(monthFocus.exists)
        dragVertically(from: 0.74, by: -app.frame.height * 0.5)
        XCTAssertTrue(monthFocus.waitForExistence(timeout: 4))
        XCTAssertEqual(monthFocus.frame.minY, original, accuracy: 2)
        XCTAssertFalse(dayFocus.exists)
        dragVertically(from: 0.27, by: app.frame.height * 0.46)
        XCTAssertTrue(dayFocus.waitForExistence(timeout: 4))
        XCTAssertEqual(dayFocus.frame.minY, original, accuracy: 2)
        XCTAssertFalse(monthFocus.exists)
    }

    func testHistoricalReportKeepsHeaderAndBothButtonsInPlace() {
        app.launchArguments.append("-report")
        app.launch()
        let month = app.buttons["reportMonth"].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        month.tap()
        let year = Calendar.current.component(.year, from: Date()) - 1
        app.buttons["\(year)年6月"].firstMatch.tap()
        let reset = app.buttons["本月"].firstMatch
        let toggle = app.buttons["年视图"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        let frames = [month, reset, toggle].map(\.frame)

        func checkHeader(_ identifiers: [String], line: UInt = #line) {
            for (index, identifier) in identifiers.enumerated() {
                let item = app.buttons[identifier].firstMatch
                XCTAssertTrue(item.waitForExistence(timeout: 3), line: line)
                XCTAssertEqual(item.frame.minX, frames[index].minX, accuracy: 1, line: line)
                XCTAssertEqual(item.frame.midY, frames[index].midY, accuracy: 1, line: line)
                if index > 0 { XCTAssertEqual(item.frame.width, frames[index].width, accuracy: 1, line: line) }
            }
        }

        dragVertically(from: 0.73, by: -app.frame.height * 0.45)
        checkHeader(["reportYear", "本年", "月视图"])
        XCTAssertEqual(app.buttons["reportYear"].firstMatch.label, "\(year)年")
        app.buttons["月视图"].firstMatch.tap()
        checkHeader(["reportMonth", "本月", "年视图"])
        XCTAssertEqual(month.label, "\(year)年6月")
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 4))
        XCTAssertEqual(toggle.frame.midX, frames[2].midX, accuracy: 1)
    }

    func testExpandedDailyDetailsScrollBeforeChangingPage() {
        app.launchArguments.append("-report")
        app.launch()
        let month = app.buttons["reportMonth"].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        drag(at: app.frame.height * 0.35, right: true)
        XCTAssertTrue(app.buttons["本月"].waitForExistence(timeout: 4))
        let original = month.label
        let daily = app.buttons["每日明细"].firstMatch
        let firstY = daily.frame.midY
        daily.tap()
        dragVertically(from: 0.74, by: -155)
        XCTAssertTrue(month.exists)
        XCTAssertLessThan(daily.frame.midY, firstY - 80)
        let annual = app.buttons["reportYear"].firstMatch
        for _ in 0..<6 where !annual.exists {
            dragVertically(from: 0.75, by: -app.frame.height * 0.50)
        }
        XCTAssertTrue(annual.waitForExistence(timeout: 4))
        XCTAssertTrue(original.hasPrefix(annual.label))
        dragVertically(from: 0.30, by: app.frame.height * 0.44)
        XCTAssertTrue(month.waitForExistence(timeout: 4))
        XCTAssertEqual(month.label, original)
        XCTAssertEqual(daily.frame.midY, firstY, accuracy: 2)
    }

    func testEmptyReportsStillPageInBothDirections() {
        app.launchArguments = ["-isolated", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["统计"].firstMatch.tap()
        let emptyMonth = app.staticTexts["这个月还没有支出"].firstMatch
        XCTAssertTrue(emptyMonth.waitForExistence(timeout: 4))
        dragVertically(from: 0.72, by: -app.frame.height * 0.42)
        XCTAssertTrue(app.staticTexts["这一年还没有支出"].firstMatch.waitForExistence(timeout: 4))
        dragVertically(from: 0.27, by: app.frame.height * 0.42)
        XCTAssertTrue(emptyMonth.waitForExistence(timeout: 4))
    }

    func testMonthDetailOpensMatchingReportAndDay() {
        app.launchArguments.append("-report")
        app.launch()
        let year = Calendar.current.component(.year, from: Date()) - 1
        let showYear = app.buttons["年视图"]
        XCTAssertTrue(showYear.waitForExistence(timeout: 5))
        showYear.tap()
        XCTAssertTrue(app.buttons["每月明细"].waitForExistence(timeout: 5))
        drag(at: app.frame.height * 0.36, right: true)
        app.buttons["每月明细"].tap()
        let june = app.buttons.matching(NSPredicate(format: "label CONTAINS '6月' AND label CONTAINS '12.00'"))
            .firstMatch
        XCTAssertTrue(june.waitForExistence(timeout: 4))
        june.tap()
        let month = app.buttons["reportMonth"].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 4))
        XCTAssertTrue(month.label.contains("\(year)年6月"))
        app.buttons["每日明细"].tap()
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '6月15日'")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 4))
        day.tap()
        XCTAssertTrue(journalHeader.waitForExistence(timeout: 4))
        XCTAssertTrue(journalHeader.label.contains("\(year)年6月15日"))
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
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: chartY / app.frame.height))
        center.tap()
        XCTAssertFalse(focus.label.contains("最高"))
        let picked = focus.label
        center.press(forDuration: 0.055, thenDragTo: center.withOffset(CGVector(dx: 32, dy: 0)))
        XCTAssertEqual(focus.label, picked)
        XCTAssertEqual(selector.label, current)
        drag(at: chartY, right: true)
        let jump = app.buttons["本月"].firstMatch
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

    func testRepeatedSwipesAtCurrentMonthAndYear() throws {
        app.launchArguments.append("-report")
        app.launch()
        let calendar = Calendar(identifier: .gregorian)
        let previous = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: .now))
        let priorMonth = "\(calendar.component(.month, from: previous))月"
        let priorMonthLabel = "\(calendar.component(.year, from: previous))年" + priorMonth
        let priorYear = "\(calendar.component(.year, from: .now) - 1)年"
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.36))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.36))

        func swipe(older: Bool) {
            let start = older ? left : right
            start.press(
                forDuration: 0.04, thenDragTo: older ? right : left, withVelocity: .fast, thenHoldForDuration: 0)
        }

        func check(_ id: String, current: String, earlier: String, title: String) {
            let header = app.buttons[id].firstMatch
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            let original = header.label
            let summary = app.staticTexts[current + "支出"].firstMatch
            let x = summary.frame.minX
            swipe(older: true)
            if id == "reportMonth" {
                // The demo has at least three recorded months, but only two years.
                swipe(older: true)
                swipe(older: false)
                XCTAssertTrue(header.wait(for: \.label, toEqual: earlier, timeout: 3))
            }
            swipe(older: false)
            XCTAssertTrue(header.wait(for: \.label, toEqual: original, timeout: 3))
            XCTAssertFalse(app.buttons[current].exists)
            XCTAssertEqual(summary.frame.minX, x, accuracy: 1)

            // Push against the newest page and reverse without waiting between gestures.
            swipe(older: false)
            swipe(older: true)
            XCTAssertTrue(header.wait(for: \.label, toEqual: earlier, timeout: 3))
            XCTAssertEqual(app.staticTexts[title + "支出"].firstMatch.frame.minX, x, accuracy: 1)
            XCTAssertFalse(summary.exists)
            swipe(older: false)
            XCTAssertTrue(header.wait(for: \.label, toEqual: original, timeout: 3))
            XCTAssertEqual(summary.frame.minX, x, accuracy: 1)
        }

        check("reportMonth", current: "本月", earlier: priorMonthLabel, title: priorMonth)
        app.buttons["年视图"].firstMatch.tap()
        check("reportYear", current: "本年", earlier: priorYear, title: priorYear)
    }

    func testReportMonthAndJournalDateAreIndependent() {
        app.launchArguments.append("-report")
        app.launch()
        let selector = app.buttons["reportMonth"].firstMatch
        let jump = app.buttons["本月"].firstMatch
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        drag(at: app.frame.height * 0.35, right: true)
        XCTAssertTrue(jump.waitForExistence(timeout: 4))
        let previousMonth = selector.label

        app.buttons["账本"].firstMatch.tap()
        let today = app.buttons.matching(NSPredicate(format: "label ENDSWITH '，今天'")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        XCTAssertTrue(today.isSelected)
        journalHeader.tap()
        XCTAssertTrue(app.navigationBars["选择日期"].waitForExistence(timeout: 4))
        app.buttons["下个月"].firstMatch.tap()
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.buttons["今天"].firstMatch.waitForExistence(timeout: 4))
        let header = journalHeader
        let selectedDay = header.label

        app.buttons["统计"].firstMatch.tap()
        XCTAssertTrue(selector.waitForExistence(timeout: 4))
        XCTAssertEqual(selector.label, previousMonth)
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 4))
        app.buttons["账本"].firstMatch.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 4))
        XCTAssertEqual(header.label, selectedDay)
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
        XCTAssertTrue(app.buttons["本月"].waitForExistence(timeout: 5))
        let y = app.frame.height * 0.78
        drag(at: y, right: true)
        XCTAssertTrue(selector.label.contains(historical))
        drag(at: y, right: false)
        let next = cal.date(byAdding: .day, value: -48, to: .now)!
        let expected = "\(cal.component(.year, from: next))年\(cal.component(.month, from: next))月"
        XCTAssertTrue(selector.wait(for: \.label, toEqual: expected, timeout: 3))
    }

    func testSelectRecordedMonthThenReturn() {
        app.launchArguments += ["-report", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        let selector = app.buttons["reportMonth"].firstMatch
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        let current = selector.label
        let jump = app.buttons["本月"].firstMatch
        XCTAssertFalse(jump.exists)
        selector.tap()
        let lastYear = Calendar(identifier: .gregorian).component(.year, from: .now) - 1
        let historical = "\(lastYear)年6月"
        let target = app.buttons[historical].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        XCTAssertLessThan(target.frame.midY, app.frame.height * 0.60)
        XCTAssertLessThan(target.frame.midX, app.frame.width * 0.50)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "月份浮窗"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(app.buttons["\(lastYear - 1)年6月"].firstMatch.exists)
        target.tap()
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        XCTAssertTrue(selector.label.contains(historical))
        let food = app.buttons.matching(NSPredicate(format: "label CONTAINS '餐饮'")).firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 4))
        XCTAssertLessThan(food.frame.height, 50)
        app.buttons["每日明细"].firstMatch.tap()
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '6月15日'")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 4))
        XCTAssertLessThan(day.frame.height, 44)
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 4))
        XCTAssertEqual(selector.label, current)
    }

    func testWeeklyAndMonthlyNetSharePrivacy() {
        app.launch()
        let date = app.buttons.matching(NSPredicate(format: "label ENDSWITH '，今天'")).firstMatch
        let calendar = journalHeader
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
