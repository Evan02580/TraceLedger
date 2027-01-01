#if targetEnvironment(simulator) && VERIFY_FILES
import XCTest

/// Run only on a clean simulator. Exercises the two system document pickers with demo data.
@MainActor final class FilesUITests: XCTestCase {
    func testArchiveYearThroughFilesThenClean() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-export", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let year = Calendar(identifier: .gregorian).component(.year, from: Date()) - 1
        let export = app.buttons["导出 \(year) 年记录"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 6))
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertTrue(app.buttons["消费记录"].firstMatch.isSelected)
        XCTAssertTrue(app.buttons["位置记录"].firstMatch.isSelected)
        let remove = app.buttons["删除已导出的记录"].firstMatch
        XCTAssertFalse(remove.exists)
        export.tap()
        let save = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["保存", "Save", "完成", "Done", "移动", "Move"])
        ).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        save.tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Excel 已保存'")).firstMatch
                .waitForExistence(timeout: 9))
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        let dateText = "\(year)/1/1 至 \(year)/12/31"
        XCTAssertTrue(
            alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", dateText)).firstMatch.exists)
        alert.buttons["确认删除"].tap()
        XCTAssertTrue(app.buttons["批量删除记录"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["批量删除记录"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["所选范围内没有记录"].waitForExistence(timeout: 5))
    }

    func testSingleSheetsAndLocationCSV() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-export", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let purchases = app.buttons["消费记录"].firstMatch
        let locations = app.buttons["位置记录"].firstMatch
        let export = app.buttons["导出全部记录"].firstMatch
        for (index, label) in ["消费记录", "位置记录", "CSV"].enumerated() {
            if index > 0 {
                let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '导出账单和位置'")).firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 6))
                row.tap()
            }
            let all = app.buttons["全部"].firstMatch
            XCTAssertTrue(all.waitForExistence(timeout: 8))
            all.tap()
            XCTAssertTrue(export.waitForExistence(timeout: 5))
            if label == "CSV" {
                app.buttons["CSV"].firstMatch.tap()
                locations.tap()
            } else {
                XCTAssertTrue(purchases.isSelected && locations.isSelected)
                if index == 0 {
                    locations.tap()
                    purchases.tap()
                    XCTAssertFalse(export.isEnabled)
                    purchases.tap()
                } else {
                    purchases.tap()
                }
            }
            XCTAssertEqual(purchases.isSelected, index == 0)
            XCTAssertEqual(locations.isSelected, index != 0)
            XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            export.tap()
            let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["保存", "Save", "完成", "Done"]))
                .firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 12))
            save.tap()
            XCTAssertTrue(app.buttons["批量删除记录"].firstMatch.waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["删除已导出的记录"].exists)
        }
    }

    func testCSVThroughFiles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-export", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["全部"].firstMatch.tap()
        app.buttons["CSV"].firstMatch.tap()
        let purchases = app.buttons["消费记录"].firstMatch
        let locations = app.buttons["位置记录"].firstMatch
        XCTAssertTrue(purchases.isSelected)
        XCTAssertFalse(locations.isSelected)
        locations.tap()
        XCTAssertTrue(locations.isSelected)
        XCTAssertFalse(purchases.isSelected)
        purchases.tap()
        XCTAssertFalse(locations.isSelected)
        XCTAssertTrue(purchases.isSelected)
        let export = app.buttons.matching(NSPredicate(format: "label CONTAINS '导出全部记录'")).firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()
        let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["保存", "Save", "完成", "Done"])).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 14))
        done.tap()
        let overwrite = app.buttons.matching(NSPredicate(format: "label IN %@", ["替换", "Replace"])).firstMatch
        XCTAssertFalse(overwrite.waitForExistence(timeout: 2), "测试只使用空白模拟器，保留已有文件。")
        let fromFiles = app.buttons["导入账单和位置"].firstMatch
        XCTAssertTrue(fromFiles.waitForExistence(timeout: 6))
        fromFiles.tap()
        app.buttons["选择文件"].firstMatch.tap()
        let demo = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '示例迹账-消费记录-全部'"))
            .firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 8))
        demo.tap()
        let verified = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '没有新的有效记录'")).firstMatch
        XCTAssertTrue(verified.waitForExistence(timeout: 10))
    }
}
#endif
