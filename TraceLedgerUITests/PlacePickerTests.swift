#if targetEnvironment(simulator)
import XCTest

@MainActor
final class PlacePickerTests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    }
    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.buttons[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 6), id, file: file, line: line)
        element.tap()
    }
    private func waitForPicker() {
        XCTAssertTrue(app.navigationBars["选择位置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["pickedCoordinate"].firstMatch.waitForExistence(timeout: 5))
    }
    private func screenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    func testRecordAtSelectedTime() {
        app.launchArguments.append("-map")
        app.launch()
        let add = app.buttons["mark"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        XCTAssertTrue(add.isHittable)
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        XCTAssertGreaterThan(add.frame.midX, app.frame.midX)
        XCTAssertLessThan(add.frame.midY, app.staticTexts["位置记录"].firstMatch.frame.minY)
        XCTAssertFalse(app.buttons["优先地点"].exists)
        screenshot("足迹首页")
        add.tap()
        waitForPicker()
        let time = app.datePickers.firstMatch
        XCTAssertTrue(time.waitForExistence(timeout: 4))
        screenshot("选择记录时间")
        time.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.5)).tap()
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 4))
        let hour = wheels.element(boundBy: 0)
        let minute = wheels.element(boundBy: 1)
        hour.adjust(toPickerWheelValue: "11")
        minute.adjust(toPickerWheelValue: "26")
        app.navigationBars["选择位置"].firstMatch.tap()
        tap("confirmPlace")
        XCTAssertTrue(app.staticTexts["8 条记录"].waitForExistence(timeout: 5))
        let inserted = app.buttons.matching(NSPredicate(format: "label CONTAINS '11:26' AND label CONTAINS '手动'"))
            .firstMatch
        if !inserted.exists { app.swipeUp() }
        XCTAssertTrue(inserted.waitForExistence(timeout: 4))
        let detail = app.navigationBars["位置详情"].firstMatch
        for action in ["取消", "保存"] {
            inserted.tap()
            XCTAssertTrue(detail.waitForExistence(timeout: 4))
            XCTAssertTrue(time.waitForExistence(timeout: 4))
            time.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.5)).tap()
            XCTAssertTrue(minute.waitForExistence(timeout: 4))
            minute.adjust(toPickerWheelValue: "28")
            detail.tap()
            tap(action)
            XCTAssertTrue(detail.waitForNonExistence(timeout: 4))
            if action == "取消" { XCTAssertTrue(inserted.waitForExistence(timeout: 4)) }
        }
        let edited = app.buttons.matching(NSPredicate(format: "label CONTAINS '11:28' AND label CONTAINS '手动'"))
            .firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 4))
        XCTAssertFalse(inserted.exists)
    }

    func testCancelThenDragAndConfirmIndependentVisit() {
        app.launchArguments.append("-map")
        app.launch()
        tap("mark")
        waitForPicker()
        tap("取消")
        XCTAssertTrue(app.staticTexts["7 条记录"].waitForExistence(timeout: 5))
        tap("mark")
        waitForPicker()
        screenshot("选择足迹")
        let coordinate = app.staticTexts["pickedCoordinate"].firstMatch
        let old = coordinate.label
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.47, dy: 0.42))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 110, dy: 88)))
        XCTAssertNotEqual(coordinate.label, old)
        let name = app.textFields["pickedPlaceName"].firstMatch
        name.tap()
        let longPlace = "West Park North Garden Visitor Centre Main Entrance"
        name.typeText(longPlace)
        tap("收起键盘")
        tap("confirmPlace")
        XCTAssertTrue(app.staticTexts["8 条记录"].waitForExistence(timeout: 5))
        let saved = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS '手动'", longPlace)
        )
        .firstMatch
        let regular = app.buttons.matching(NSPredicate(format: "label CONTAINS '盒马鲜生'")).firstMatch
        let rowHeight = regular.frame.height
        // A visit saved before 08:09 sorts below all seven daytime demo entries.
        if !saved.exists || !saved.isHittable { app.swipeUp() }
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertEqual(saved.frame.height, rowHeight, accuracy: 1)
        screenshot("长位置")
        saved.tap()
        XCTAssertTrue(app.navigationBars["位置详情"].waitForExistence(timeout: 5))
    }

    func testChooseCoordinatesOnManualBillAndSave() {
        app.launch()
        tap("manual")
        let longName = "Evergreen Market Downtown North Street Shopping Center"
        let name = app.textFields["product"]
        name.tap()
        name.typeText(longName)
        let amount = app.textFields["amount"]
        amount.tap()
        amount.typeText("25")
        tap("收起键盘")
        tap("pickBillLocation")
        waitForPicker()
        XCTAssertFalse(app.datePickers["visitTime"].exists)
        let search = app.textFields["searchPlace"]
        search.tap()
        search.typeText("117.159200,39.142000")
        let point = app.buttons.matching(NSPredicate(format: "label CONTAINS '使用此坐标'")).firstMatch
        XCTAssertTrue(point.waitForExistence(timeout: 5))
        point.tap()
        let coordinate = app.staticTexts["pickedCoordinate"].firstMatch
        XCTAssertTrue(coordinate.waitForExistence(timeout: 5))
        XCTAssertTrue(coordinate.label.contains("117.159200"))
        let field = app.textFields["pickedPlaceName"].firstMatch
        field.tap()
        field.typeText("North Street")
        tap("收起键盘")
        screenshot("手动账单选点")
        tap("confirmPlace")
        tap("save")
        let saved = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS 'North Street'", longName)
        ).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        let other = app.buttons.matching(NSPredicate(format: "label CONTAINS '盒马鲜生'")).firstMatch
        XCTAssertEqual(saved.frame.height, other.frame.height, accuracy: 1)
        screenshot("长账单")
        saved.tap()
        tap("pickBillLocation")
        waitForPicker()
        XCTAssertTrue(coordinate.label.contains("117.159200"))
        XCTAssertEqual(field.value as? String, "North Street")
    }
}
#endif
