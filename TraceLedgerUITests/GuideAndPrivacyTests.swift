#if targetEnvironment(simulator)
import XCTest

@MainActor
final class GuideAndPrivacyTests: XCTestCase {
    private let app = XCUIApplication()
    private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let lessons = ["手动记一笔", "从图片或文字记账", "导入两个快捷指令", "自动入账和补充地点", "给常去的地方取名", "按需开启权限", "定期备份本机账本"]

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-isolated", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    }

    private func tap(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 6), name, file: file, line: line)
        if !button.isHittable { app.swipeUp() }
        button.tap()
    }

    private func attach(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    #if VERIFY_NEW_INSTALL
    /// Only on a blank, disposable simulator. Exercise real preferences without any ledger writes.
    func testCleanInstallAndDeniedNotificationAccessPersistAcrossLaunches() {
        app.launchArguments.removeAll { $0 == "-isolated" }
        app.launch()
        XCTAssertTrue(app.staticTexts[lessons[0]].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(system.alerts.firstMatch.exists)
        tap("跳过")
        tap("设置")
        tap("快捷指令")
        for name in ["快捷指令自动入账", "记账时补充地点"] {
            let control = app.switches[name].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            control.tap()
            XCTAssertEqual(control.value as? String, "1")
            XCTAssertFalse(system.alerts.firstMatch.exists)
            control.tap()
            XCTAssertEqual(control.value as? String, "0")
        }
        app.navigationBars["快捷指令"].buttons.firstMatch.tap()
        tap("通知")
        XCTAssertFalse(system.alerts.firstMatch.exists)
        tap("允许通知")
        let deny = system.buttons.matching(NSPredicate(format: "label MATCHES[c] %@", ".*(不允许|Don.t Allow).*"))
            .firstMatch
        XCTAssertTrue(deny.waitForExistence(timeout: 8))
        deny.tap()
        let denied = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '未允许'")).firstMatch
        XCTAssertTrue(denied.waitForExistence(timeout: 6))
        let review = app.switches["待确认账单通知"].firstMatch
        review.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertEqual(review.value as? String, "0")
        attach("通知权限未允许")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["立刻记一笔"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["跳过"].exists)
        tap("设置")
        tap("通知")
        XCTAssertTrue(denied.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["允许通知"].exists)
        XCTAssertFalse(system.alerts.firstMatch.exists)
        XCTAssertEqual(review.value as? String, "0")
        XCTAssertEqual(app.switches["成功记账通知"].firstMatch.value as? String, "1")
        XCTAssertEqual(app.switches["位置记录通知"].firstMatch.value as? String, "1")
        let link = app.descendants(matching: .any).matching(NSPredicate(format: "label == '前往系统设置'")).firstMatch
        XCTAssertTrue(link.isHittable)
        link.tap()
        XCTAssertTrue(
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 5))
    }
    #endif

    func testLargestTextAndLandscapeRetainTutorialControls() {
        let initial = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = initial }
        app.launchArguments += [
            "-showTutorial", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["跳过"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts[lessons[0]].firstMatch.isHittable)
        attach("大字号教程")
        XCUIDevice.shared.orientation = .landscapeLeft
        let next = app.buttons["下一步"].firstMatch
        XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 6))
        next.tap()
        XCTAssertTrue(app.buttons["上一步"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(next.isHittable)
        attach("横屏大字号教程")
        tap("跳过")
        XCTAssertTrue(app.buttons["manual"].firstMatch.waitForExistence(timeout: 6))
    }

    func testLongSettingsLabelsAndExplanationsAtAccessibilitySizes() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        tap("设置")
        tap("通知")
        let status = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '系统通知'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        attach("大字号通知")
        XCTAssertFalse(system.alerts.firstMatch.exists)
        app.navigationBars["通知"].buttons.firstMatch.tap()
        tap("快捷指令")
        let info = app.buttons["快捷指令自动入账说明"].firstMatch
        for _ in 0..<3 where !info.isHittable { app.swipeUp() }
        XCTAssertTrue(info.isHittable)
        XCTAssertTrue(app.switches["快捷指令自动入账"].firstMatch.isHittable)
        attach("大字号快捷指令")
        info.tap()
        let explanation = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '快捷指令在后台记账'"))
            .firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        attach("大字号开关说明")
    }

    func testFirstLaunchCanSkipAndReplayEveryPageWithoutCreatingRecords() {
        app.launchArguments.append("-showTutorial")
        app.launch()
        XCTAssertTrue(app.staticTexts[lessons[0]].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(system.alerts.firstMatch.exists)
        tap("跳过")
        XCTAssertTrue(app.buttons["立刻记一笔"].firstMatch.waitForExistence(timeout: 5))
        tap("设置")
        tap("使用教程")
        for (index, lesson) in lessons.enumerated() {
            if index > 0 { tap("下一步") }
            XCTAssertTrue(app.staticTexts[lesson].firstMatch.waitForExistence(timeout: 5), lesson)
            XCTAssertFalse(system.alerts.firstMatch.exists)
            attach(lesson)
        }
        tap("上一步")
        XCTAssertTrue(app.staticTexts[lessons[5]].firstMatch.waitForExistence(timeout: 5))
        tap("下一步")
        tap("完成")
        tap("账本")
        XCTAssertTrue(app.buttons["立刻记一笔"].firstMatch.waitForExistence(timeout: 5))
        tap("足迹")
        XCTAssertTrue(app.staticTexts["0 条记录"].firstMatch.waitForExistence(timeout: 5))
    }

    func testAboutDocumentsAreReadableAndTutorialReopensAtStart() {
        app.launch()
        tap("设置")
        tap("关于与隐私")
        let version = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '版本 '")).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        attach("关于与隐私")
        for title in ["隐私政策", "用户协议", "数据与权限说明", "第三方服务清单"] {
            tap(title)
            let bar = app.navigationBars[title].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            attach(title)
            let footer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '生效日期'")).firstMatch
            XCTAssertTrue(footer.waitForExistence(timeout: 5))
            for _ in 0..<8 where !footer.isHittable { app.swipeUp() }
            XCTAssertTrue(footer.isHittable)
            XCTAssertTrue(footer.label.contains("版本"))
            bar.buttons["完成"].tap()
            XCTAssertTrue(version.waitForExistence(timeout: 5))
        }
        tap("使用教程")
        XCTAssertTrue(app.staticTexts[lessons[0]].firstMatch.waitForExistence(timeout: 5))
        tap("关闭")
        XCTAssertTrue(version.waitForExistence(timeout: 5))
    }

    func testNotificationInfoButtonsMatchShortcutRowsWithoutChangingSwitches() {
        app.launch()
        tap("设置")
        tap("快捷指令")
        let first = app.switches["快捷指令自动入账"].firstMatch
        let last = app.switches["记账时补充地点"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        let rowSpacing = last.frame.midY - first.frame.midY
        XCTAssertEqual(rowSpacing, 52, accuracy: 1)
        app.navigationBars["快捷指令"].buttons.firstMatch.tap()
        tap("通知")
        let entries = [
            ("成功记账通知", "快捷指令在后台成功入账"),
            ("待确认账单通知", "识别不完整、疑似重复"),
            ("位置记录通知", "快捷指令随账单保存地点"),
        ]
        let summary = app.buttons["系统通知说明"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        attach("紧凑通知设置")
        let purpose = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '快捷指令的处理结果'")).firstMatch
        XCTAssertFalse(purpose.exists)
        summary.tap()
        XCTAssertTrue(purpose.waitForExistence(timeout: 4))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.8)).tap()
        XCTAssertTrue(purpose.waitForNonExistence(timeout: 4))
        XCTAssertFalse(system.alerts.firstMatch.exists)
        var previousY: CGFloat?
        for (title, prefix) in entries {
            let control = app.switches[title].firstMatch
            let info = app.buttons[title + "说明"].firstMatch
            XCTAssertTrue(info.isHittable)
            XCTAssertEqual(info.frame.height, 44, accuracy: 0.01)
            XCTAssertEqual(info.frame.midY, control.frame.midY, accuracy: 1)
            if title == "待确认账单通知" {
                // The seven-character label should use the spare horizontal space, even on the SE.
                XCTAssertGreaterThan(info.frame.midX, app.buttons["成功记账通知说明"].firstMatch.frame.midX + 10)
            }
            if let previousY { XCTAssertEqual(control.frame.midY - previousY, rowSpacing, accuracy: 1) }
            previousY = control.frame.midY
            let explanation = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
                .firstMatch
            XCTAssertFalse(explanation.exists)
            info.tap()
            XCTAssertTrue(explanation.waitForExistence(timeout: 5))
            XCTAssertTrue(explanation.label.contains("已送达和待发送"))
            if title == "待确认账单通知" { attach("待确认通知说明") }
            let outside = explanation.frame.midY < app.frame.midY ? 0.8 : 0.14
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: outside)).tap()
            XCTAssertTrue(explanation.waitForNonExistence(timeout: 4))
            XCTAssertEqual(control.value as? String, "1")
        }
        XCTAssertFalse(system.alerts.firstMatch.exists)
    }

    func testNotificationSwitchesAreIndependentAndShowReviewReminder() {
        app.launch()
        tap("设置")
        tap("通知")
        let controls = ["成功记账通知", "待确认账单通知", "位置记录通知"].map { app.switches[$0].firstMatch }
        for control in controls {
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            XCTAssertEqual(control.value as? String, "1")
        }
        XCTAssertFalse(system.alerts.firstMatch.exists)
        let reminder = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '需要自己打开'")).firstMatch
        XCTAssertFalse(reminder.exists)
        let centers = controls.map { $0.frame.midY }
        for index in [1, 0, 2] {
            let control = controls[index]
            if !control.isHittable { app.swipeUp() }
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            XCTAssertEqual(control.value as? String, "0")
            if index == 1 {
                XCTAssertTrue(reminder.waitForExistence(timeout: 5))
                XCTAssertGreaterThan(reminder.frame.minY, controls[2].frame.maxY)
                for (control, center) in zip(controls, centers) {
                    XCTAssertEqual(control.frame.midY, center, accuracy: 1)
                }
                XCTAssertEqual(controls[0].value as? String, "1")
                XCTAssertEqual(controls[2].value as? String, "1")
                attach("待确认账单提醒")
            }
        }
        XCTAssertFalse(system.alerts.firstMatch.exists)
        app.navigationBars["通知"].buttons.firstMatch.tap()
        tap("通知")
        for control in controls {
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            XCTAssertEqual(control.value as? String, "0")
        }
        controls[1].coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 4))
        XCTAssertFalse(system.alerts.firstMatch.exists)
    }
}
#endif
