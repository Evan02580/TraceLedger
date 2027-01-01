#if targetEnvironment(simulator)
import XCTest

@MainActor
final class ReceiptInputTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-demo", "-manual", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.textFields["receiptInput"].firstMatch.waitForExistence(timeout: 6))
    }

    override func tearDown() async throws {
        app.terminate()
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTextRecognitionFillsEditableFieldsBeforeSaving() {
        let input = app.textFields["receiptInput"].firstMatch
        let recognize = app.buttons["recognizeText"].firstMatch
        XCTAssertFalse(recognize.exists)
        input.tap()
        input.typeText("Cafe 28.50")
        XCTAssertTrue(recognize.waitForExistence(timeout: 4))
        XCTAssertNotEqual(app.textFields["amount"].firstMatch.value as? String, "28.50")
        recognize.tap()

        let populated = app.textFields.matching(
            NSPredicate(format: "identifier == 'product' AND value == 'Cafe'")
        ).firstMatch
        XCTAssertTrue(populated.waitForExistence(timeout: 6))
        XCTAssertEqual(app.textFields["amount"].firstMatch.value as? String, "28.50")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        screenshot("文字记账回填")

        let product = app.textFields["product"].firstMatch
        product.tap()
        product.typeText(" West")
        XCTAssertEqual(product.value as? String, "Cafe West")
        let save = app.buttons["save"].firstMatch
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        save.tap()
        let saved = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Cafe West' AND label CONTAINS '28.50'")
        ).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        saved.tap()
        XCTAssertTrue(app.textFields["product"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["product"].firstMatch.value as? String, "Cafe West")
        XCTAssertEqual(app.textFields["amount"].firstMatch.value as? String, "28.50")
    }

    private func tap(_ id: String, line: UInt = #line) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), id, line: line)
        button.tap()
    }

    private func enableLocation() {
        tap("取消")
        XCTAssertTrue(app.navigationBars["记一笔"].waitForNonExistence(timeout: 4))
        tap("设置")
        tap("快捷指令配置")
        let toggle = app.switches["记账时补充地点"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
    }

    func testRecognizedTextAttachesOnlyWhenSaved() {
        enableLocation()
        for save in [false, true] {
            tap("账本")
            tap("manual")
            let input = app.textFields["receiptInput"].firstMatch
            XCTAssertTrue(input.waitForExistence(timeout: 5))
            input.tap()
            input.typeText("Coffee 26.50")
            tap("recognizeText")
            let place = app.textFields.matching(NSPredicate(format: "value == '成都道店'")).firstMatch
            XCTAssertTrue(place.waitForExistence(timeout: 5))
            if save {
                tap("save")
            } else {
                tap("取消")
                tap("放弃修改")
            }
            tap("足迹")
            XCTAssertTrue(app.staticTexts[save ? "8 条记录" : "7 条记录"].firstMatch.waitForExistence(timeout: 5))
        }
        let visit = app.buttons.matching(
            NSPredicate(format: "label CONTAINS '成都道店' AND label CONTAINS 'Coffee'")
        ).firstMatch
        if !visit.exists { app.swipeUp() }
        XCTAssertTrue(visit.waitForExistence(timeout: 5))
    }

    #if VERIFY_RECEIPT_PHOTO
    /// A disposable simulator with a synthetic 青山咖啡 receipt from the last 15 minutes.
    func testPhotoLibraryToEditableBill() {
        enableLocation()
        tap("账本")
        tap("manual")
        tap("receiptPhoto")
        let choose = app.buttons["从相册选择"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 4))
        choose.tap()
        let cell = app.images["PXGGridLayout-Info"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 7))
        cell.tap()
        let amount = app.textFields.matching(NSPredicate(format: "identifier == 'amount' AND value == '34.00'"))
            .firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["product"].firstMatch.value as? String, "青山咖啡")
        XCTAssertTrue(app.buttons["餐饮"].firstMatch.isSelected)
        let place = app.textFields.matching(NSPredicate(format: "value == '成都道店'")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 5))
        screenshot("相册账单回填")
        app.buttons["查看识别原文"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["识别原文"].firstMatch.waitForExistence(timeout: 5))
    }
    #endif

    func testUnavailableCameraOffersPhotoLibrary() {
        app.buttons["receiptPhoto"].firstMatch.tap()
        let choose = app.buttons.matching(
            NSPredicate(format: "identifier == 'chooseReceiptPhoto' OR label == '从相册选择'")
        ).firstMatch
        let camera = app.buttons.matching(
            NSPredicate(format: "identifier == 'takeReceiptPhoto' OR label == '拍照'")
        ).firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        XCTAssertTrue(camera.waitForExistence(timeout: 5))
        screenshot("选择账单图片")
        camera.tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = system.alerts.buttons.matching(
            NSPredicate(format: "label MATCHES %@", ".*(不允许|不允許|Don.t Allow).*")
        ).firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }
        let alert = app.alerts["无法使用相机"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["取消"].exists)
        alert.buttons["从相册选择"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 4))

        // Match the system picker chrome, even on an empty simulator with no photos.
        let libraryLabels = [
            "照片", "图库", "相簿", "相册", "精选集", "选择照片", "搜索照片", "无照片", "没有照片或视频",
            "Photos", "Library", "Albums", "Collections", "Select Photos", "Search Photos", "No Photos",
            "No Photos or Videos",
        ]
        let searchField = NSNumber(value: XCUIElement.ElementType.searchField.rawValue)
        let library = app.descendants(matching: .any).matching(
            NSPredicate(format: "label IN %@ OR elementType == %@", libraryLabels, searchField)
        ).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 10), "应直接打开系统照片选择器")
    }
}
#endif
