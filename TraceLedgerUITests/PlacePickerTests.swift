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
        XCTAssertFalse(app.buttons["常驻点配置"].exists)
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

    func testResidentPlaceEditorAndList() {
        app.launchArguments.append("-settings")
        app.launch()
        tap("常驻点配置")
        tap("添加常驻点")
        let coordinate = app.staticTexts["pickedCoordinate"].firstMatch
        let save = app.buttons["confirmPlace"].firstMatch
        XCTAssertTrue(coordinate.waitForExistence(timeout: 5))
        XCTAssertFalse(app.datePickers.firstMatch.exists)
        XCTAssertFalse(save.isEnabled)

        let search = app.textFields["searchPlace"].firstMatch
        search.tap()
        search.typeText("117.159200,39.142000")
        let point = app.buttons.matching(NSPredicate(format: "label CONTAINS '使用此坐标'")).firstMatch
        XCTAssertTrue(point.waitForExistence(timeout: 5))
        point.tap()
        XCTAssertTrue(coordinate.waitForExistence(timeout: 5))
        XCTAssertTrue(coordinate.label.contains("117.159200"))
        let name = app.textFields["pickedPlaceName"].firstMatch
        name.tap()
        name.typeText("Garden")
        tap("收起键盘")

        let old = coordinate.label
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.47, dy: 0.42))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 90, dy: 60)))
        XCTAssertNotEqual(coordinate.label, old)
        XCTAssertEqual(name.value as? String, "Garden")
        let radius = app.staticTexts["residentRadiusValue"].firstMatch
        XCTAssertTrue(radius.label.contains("100"))
        let initial = radius.label
        app.sliders["residentRadius"].firstMatch.adjust(toNormalizedSliderPosition: 0.6)
        let changed = radius.label
        XCTAssertNotEqual(changed, initial)
        let center = coordinate.label
        screenshot("常驻点范围")
        tap("confirmPlace")

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Garden'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(row.frame.height, 72)
        row.press(forDuration: 1)
        let edit = app.menuItems["编辑"].firstMatch
        let remove = app.menuItems["删除"].firstMatch
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 3))
        screenshot("常驻点长按菜单")
        XCTAssertEqual(edit.frame.midY, remove.frame.midY, accuracy: 2)
        XCTAssertLessThanOrEqual(edit.frame.maxX, remove.frame.minX)
        edit.tap()
        XCTAssertTrue(app.navigationBars["编辑常驻点"].waitForExistence(timeout: 5))
        XCTAssertEqual(coordinate.label, center)
        XCTAssertEqual(radius.label, changed)
        XCTAssertEqual(name.value as? String, "Garden")
        name.tap()
        name.typeText(" East")
        tap("收起键盘")
        tap("confirmPlace")
        let edited = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Garden East'")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 5))
        edited.press(forDuration: 1)
        XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 3))
        remove.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.buttons["删除常驻点"].waitForExistence(timeout: 4))
        alert.buttons["取消"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 3))
        XCTAssertTrue(edited.isHittable)
        edited.swipeLeft()
        tap("删除")
        tap("删除常驻点")
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        tap("足迹")
        XCTAssertTrue(app.staticTexts["7 条记录"].waitForExistence(timeout: 5))
    }

    func testResidentRadiusLimitsAndCancelInLandscape() {
        app.launchArguments.append("-automatic")
        app.launch()
        tap("添加常驻点")
        let coordinate = app.staticTexts["pickedCoordinate"].firstMatch
        XCTAssertTrue(coordinate.waitForExistence(timeout: 5))
        let center = coordinate.label
        let radius = app.staticTexts["residentRadiusValue"].firstMatch
        let slider = app.sliders["residentRadius"].firstMatch
        // The simulated percentage adjustment can stop short of the last tick.
        // Drag the thumb past both ends to exercise the real limits.
        let left = slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        let right = slider.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
        let travel = slider.frame.width - 40
        let start = left.withOffset(CGVector(dx: 20 + travel * 90 / 490, dy: 0))
        start.press(
            forDuration: 0.2, thenDragTo: left.withOffset(CGVector(dx: -50, dy: 0)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertEqual(radius.label, "半径 10 米")
        left.withOffset(CGVector(dx: 20, dy: 0)).press(
            forDuration: 0.2, thenDragTo: right.withOffset(CGVector(dx: 50, dy: 0)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertEqual(radius.label, "半径 500 米")
        XCTAssertEqual(coordinate.label, center)
        screenshot("最大常驻点半径")
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(slider.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(coordinate.label, center)
        XCTAssertTrue(app.textFields["searchPlace"].firstMatch.isHittable)
        XCTAssertTrue(app.textFields["pickedPlaceName"].firstMatch.isHittable)
        screenshot("横屏常驻点")
        tap("取消")
        XCTAssertTrue(app.staticTexts["标记常去的地方"].waitForExistence(timeout: 5))
    }

    func testResidentHoldAndDragToReorder() {
        app.launchArguments += ["-automatic", "-residentMenuTest"]
        app.launch()
        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        }
        let garden = row("Garden")
        let studio = row("Studio")
        let library = row("Library")
        let edit = app.menuItems["编辑"].firstMatch
        let remove = app.menuItems["删除"].firstMatch
        func checkMenu(holdingFor duration: TimeInterval = 1) {
            let original = garden.frame
            garden.press(forDuration: duration)
            XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 3))
            XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 3))
            XCTAssertEqual(garden.frame, original)
            XCTAssertEqual(edit.frame.midY, remove.frame.midY, accuracy: 2)
            XCTAssertLessThanOrEqual(edit.frame.maxX, remove.frame.minX)
        }

        XCTAssertTrue(garden.waitForExistence(timeout: 5))
        XCTAssertLessThan(garden.frame.midY, studio.frame.midY)
        XCTAssertLessThan(studio.frame.midY, library.frame.midY)
        checkMenu(holdingFor: 3)
        screenshot("多常驻点长按菜单")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 3))
        XCTAssertFalse(remove.exists)

        let start = garden.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = studio.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        start.press(forDuration: 0.8, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        screenshot("常驻点长按拖动排序")
        XCTAssertFalse(edit.exists)
        XCTAssertFalse(remove.exists)
        XCTAssertFalse(app.navigationBars["编辑常驻点"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertLessThan(studio.frame.midY, garden.frame.midY)
        XCTAssertLessThan(garden.frame.midY, library.frame.midY)

        // Drag back after the menu has had time to open on the lifted row.
        let back = studio.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        garden.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 1.5, thenDragTo: back, withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertFalse(edit.exists)
        XCTAssertFalse(remove.exists)
        XCTAssertLessThan(garden.frame.midY, studio.frame.midY)
        checkMenu()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 3))
        garden.tap()
        XCTAssertTrue(app.navigationBars["编辑常驻点"].waitForExistence(timeout: 5))
    }

    func testResidentOrderBreaksDistanceTie() {
        app.launchArguments.append("-automatic")
        app.launch()
        let name = app.textFields["pickedPlaceName"].firstMatch
        func row(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        for title in ["Park", "Lake"] {
            tap("添加常驻点")
            XCTAssertTrue(app.staticTexts["pickedCoordinate"].waitForExistence(timeout: 5))
            name.tap()
            name.typeText(title)
            tap("收起键盘")
            tap("confirmPlace")
            XCTAssertTrue(row(title).waitForExistence(timeout: 5))
        }
        XCTAssertLessThan(row("Park").frame.midY, row("Lake").frame.midY)
        tap("排序")
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 4))
        screenshot("常驻点排序")
        // Native list headers can also be exposed as cells. Anchor each drag to its named row.
        func handle(_ title: String) -> XCUICoordinate {
            let cell = app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", title))
                .firstMatch
            return cell.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                .withOffset(CGVector(dx: -32, dy: 0))
        }
        handle("Lake").press(
            forDuration: 0.4, thenDragTo: handle("Park").withOffset(CGVector(dx: 0, dy: -10)),
            withVelocity: .slow, thenHoldForDuration: 0.4)
        tap("完成")
        XCTAssertLessThan(row("Lake").frame.midY, row("Park").frame.midY)
        screenshot("常驻点列表")
        tap("足迹")
        tap("mark")
        waitForPicker()
        XCTAssertEqual(name.value as? String, "Lake")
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
