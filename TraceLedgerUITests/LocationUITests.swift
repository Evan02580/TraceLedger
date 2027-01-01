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
        let button = springboard.buttons.matching(NSPredicate(format: "label MATCHES[c] %@", prompt)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
    }

    func testManualLocationAndPreferredPlaces() {
        app.buttons["mark"].firstMatch.tap()
        respond(to: ".*(使用.*期间|使用.*时允许|While Using|Allow Once|允许一次).*")
        XCTAssertTrue(app.staticTexts["pickedCoordinate"].waitForExistence(timeout: 24))
        app.buttons["confirmPlace"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 条记录"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label CONTAINS '手动记录'")).firstMatch.tap()
        let title = app.textViews["placeTitle"].firstMatch
        let field = title.exists ? title : app.textFields["placeTitle"].firstMatch
        field.tap()
        field.typeText("Riverside")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Riverside'")).firstMatch.waitForExistence(
                timeout: 6))
        app.buttons["设置"].firstMatch.tap()
        app.buttons["服务配置"].firstMatch.tap()
        let preferred = app.buttons["优先匹配的地点"].firstMatch
        XCTAssertTrue(preferred.waitForExistence(timeout: 5))
        preferred.tap()
        let heading = app.navigationBars["优先匹配的地点"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["自动记录位置"].exists)
        XCTAssertFalse(app.staticTexts["记录间隔"].exists)
        let preset = app.textViews["预设地点"].firstMatch
        let places = preset.exists ? preset : app.textFields["预设地点"].firstMatch
        places.tap()
        places.typeText("Riverside")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 5))
        preferred.tap()
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(places.value as? String, "Riverside")
        app.buttons["完成"].firstMatch.tap()
        app.buttons["足迹"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 条记录"].waitForExistence(timeout: 5))
    }

    func testCompactShortcutImports() {
        app.buttons["设置"].firstMatch.tap()
        app.buttons["快捷指令配置"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["快捷指令配置"].firstMatch.waitForExistence(timeout: 5))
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
