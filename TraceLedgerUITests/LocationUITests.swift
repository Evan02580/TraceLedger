#if targetEnvironment(simulator)
import CoreLocation
import XCTest

@MainActor
final class LocationUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var previous: XCUILocation?

    override func setUp() async throws {
        continueAfterFailure = false
        previous = XCUIDevice.shared.location
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 39.113, longitude: 117.1951))
        app.launchArguments = ["-isolated", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        app.buttons["足迹"].firstMatch.tap()
    }

    override func tearDown() async throws {
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = previous
    }

    private func respond(to prompt: String) {
        let locate = app.buttons["currentPlace"].firstMatch
        XCTAssertTrue(locate.waitForExistence(timeout: 6))
        XCTAssertFalse(springboard.alerts.firstMatch.exists)
        locate.tap()
        let primer = app.alerts["使用当前位置选点？"].firstMatch
        XCTAssertTrue(primer.waitForExistence(timeout: 5))
        primer.buttons["继续"].tap()
        let button = springboard.buttons.matching(NSPredicate(format: "label MATCHES[c] %@", prompt)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
    }

    func testManualLocationAndResidentPlace() {
        app.buttons["设置"].firstMatch.tap()
        let residents = app.buttons["常驻地点"].firstMatch
        XCTAssertTrue(residents.waitForExistence(timeout: 5))
        residents.tap()
        let heading = app.navigationBars["常驻地点"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["自动记录位置"].exists)
        XCTAssertFalse(app.staticTexts["记录间隔"].exists)
        app.buttons["添加常驻点"].firstMatch.tap()
        respond(to: ".*(使用.*期间|使用.*时允许|While Using|Allow Once|允许一次).*")
        XCTAssertTrue(app.staticTexts["pickedCoordinate"].waitForExistence(timeout: 24))
        let name = app.textFields["pickedPlaceName"].firstMatch
        name.tap()
        name.typeText("Garden")
        app.buttons["收起键盘"].firstMatch.tap()
        app.buttons["confirmPlace"].firstMatch.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Garden'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        heading.buttons.firstMatch.tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 5))
        residents.tap()
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        app.buttons["足迹"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["0 条记录"].waitForExistence(timeout: 5))
        app.buttons["mark"].firstMatch.tap()
        let suggested = app.textFields.matching(
            NSPredicate(format: "identifier == 'pickedPlaceName' AND value == 'Garden'"))
        XCTAssertTrue(suggested.firstMatch.waitForExistence(timeout: 24))
        app.buttons["confirmPlace"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 条记录"].waitForExistence(timeout: 5))
        let visit = app.buttons.matching(NSPredicate(format: "label CONTAINS '手动记录' AND label CONTAINS 'Garden'"))
        visit.firstMatch.tap()
        let title = app.textViews["placeTitle"].firstMatch
        let field = title.exists ? title : app.textFields["placeTitle"].firstMatch
        field.tap()
        field.typeText(" Riverside")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Riverside'")).firstMatch.waitForExistence(
                timeout: 6))
    }

    func testCompactShortcutImports() {
        app.buttons["设置"].firstMatch.tap()
        app.buttons["快捷指令"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["快捷指令"].firstMatch.waitForExistence(timeout: 5))
        let receipt = app.buttons["一键导入截屏记账"].firstMatch
        let location = app.buttons["导入记录位置"].firstMatch
        for button in [receipt, location] {
            XCTAssertTrue(button.waitForExistence(timeout: 4))
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertLessThan(button.frame.width, app.frame.width / 2)
        }
        XCTAssertLessThan(receipt.frame.midY, location.frame.midY)
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label CONTAINS '设置整点记录' OR label CONTAINS '手动配置'")).firstMatch
                .exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "快捷指令导入"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["账本"].firstMatch.tap()
        app.buttons["manual"].firstMatch.tap()
        XCTAssertTrue(app.buttons["receiptPhoto"].waitForExistence(timeout: 5))
        XCTAssertFalse(receipt.exists)
        XCTAssertFalse(location.exists)
    }

    func testDeniedLocationDoesNotBlockLedger() {
        app.buttons["mark"].firstMatch.tap()
        respond(to: ".*(不允许|不允許|Don.t Allow).*")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '定位权限未开启'")).firstMatch.waitForExistence(
                timeout: 6))
        XCTAssertTrue(app.navigationBars["选择位置"].exists)
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["0 条记录"].waitForExistence(timeout: 4))
        app.buttons["账本"].firstMatch.tap()
        app.buttons["manual"].firstMatch.tap()
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 4))
    }
}
#endif
