#if targetEnvironment(simulator) && VERIFY_SHORTCUT_IMPORT
import XCTest

/// Opens both system import previews on a simulator without adding to the user's library.
@MainActor
final class ShortcutImportTests: XCTestCase {
    func testOpenSignedFiles() {
        let app = XCUIApplication()
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        for (button, name) in [
            ("一键导入截屏记账", "迹账截屏记账"),
            ("导入记录位置", "迹账记录位置"),
        ] {
            app.launchArguments = ["-demo", "-shortcuts", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
            app.launch()
            XCTAssertTrue(app.buttons[button].firstMatch.waitForExistence(timeout: 6))
            app.buttons[button].firstMatch.tap()
            // On a fresh simulator Shortcuts can take several seconds to present the signed preview.
            let system = shortcuts.wait(for: .runningForeground, timeout: 20) ? shortcuts : app
            let add = system.buttons.matching(NSPredicate(format: "label IN %@", ["添加快捷指令", "Add Shortcut"]))
                .firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 20))
            XCTAssertTrue(system.staticTexts[name].firstMatch.waitForExistence(timeout: 6))
            let cancel = system.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"])).firstMatch
            if cancel.exists { cancel.tap() }
            app.terminate()
        }
    }
}
#endif
