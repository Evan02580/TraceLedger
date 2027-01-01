import AppIntents
import CoreLocation
import Foundation
import UIKit
import UniformTypeIdentifiers

@available(*, deprecated)
extension ScreenshotIntent: ForegroundContinuableIntent {}
@available(*, deprecated)
extension ReceiptTextIntent: ForegroundContinuableIntent {}

extension AppIntent {
    @MainActor fileprivate func processReceipt(_ input: ReceiptInput) async throws {
        let state = AppState.shared
        if state.autoRecord {
            try await state.recordInBackground(input)
            return
        }
        switch input {
        case .image(let data) where data.isEmpty || data.count >= 36_000_000: throw LedgerError.unrecognized
        case .text(let text) where text.trimmed.isEmpty: throw LedgerError.unrecognized
        default: break
        }
        if !state.isolated && UIApplication.shared.applicationState != .active {
            if #available(iOS 26.0, *) {
                try await continueInForeground(alwaysConfirm: false)
            } else if let legacy = self as? any ForegroundContinuableIntent {
                try await legacy.requestToContinueInForeground()
            }
        }
        try state.importReceipt(input)
    }
}

struct ScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "从截图记账"
    static let description = IntentDescription("识别付款截图。开启自动记账后，信息完整的账单会在后台保存。")
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *) static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }
    @Parameter(
        title: "付款截图", supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var image: IntentFile
    static var parameterSummary: some ParameterSummary { Summary("从\(\.$image)记账") }

    @MainActor func perform() async throws -> some IntentResult {
        try await processReceipt(.image(image.data))
        return .result()
    }
}

struct ReceiptTextIntent: AppIntent {
    static let title: LocalizedStringResource = "从账单文字记账"
    static let description = IntentDescription("识别账单文字。开启自动记账后，信息完整的账单会在后台保存。")
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *) static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }
    @Parameter(title: "账单文字", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String
    static var parameterSummary: some ParameterSummary { Summary("用\(\.$text)生成账单") }

    @MainActor func perform() async throws -> some IntentResult {
        try await processReceipt(.text(text))
        return .result()
    }
}

struct MarkPlaceIntent: AppIntent {
    static let title: LocalizedStringResource = "记录当前位置"
    static let description = IntentDescription("接收「获取当前位置」的结果，在后台保存到迹账的本机足迹。")
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *) static var supportedModes: IntentModes { .background }
    @Parameter(title: "当前位置", inputConnectionBehavior: .connectToPreviousIntentResult)
    var location: CLPlacemark?
    static var parameterSummary: some ParameterSummary { Summary("记录\(\.$location)") }

    @MainActor func perform() async throws -> some IntentResult {
        guard let locations = AppState.shared.locations else { throw LedgerError.storage }
        if let location, location.location == nil { throw LedgerError.timedOut }
        try await locations.recordShortcut(location?.location, name: location?.name)
        return .result()
    }
}

struct JournalShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ScreenshotIntent(), phrases: ["用\(.applicationName)识别截图"], shortTitle: "从截图记账",
            systemImageName: "text.viewfinder")
        AppShortcut(
            intent: MarkPlaceIntent(), phrases: ["用\(.applicationName)记录位置"], shortTitle: "记录当前位置",
            systemImageName: "mappin.and.ellipse")
    }
}

#if DEBUG && targetEnvironment(simulator) && VERIFY_RECEIPT_NOTIFICATIONS
extension Samples {
    @MainActor static func sendShortcutReceipt() async throws {
        if ProcessInfo.processInfo.arguments.contains("-incompleteReceipt") {
            let intent = ReceiptTextIntent()
            intent.text = "商户名称 山野面包房\n实付 27.80"
            _ = try await intent.perform()
            return
        }
        let intent = ScreenshotIntent()
        intent.image = IntentFile(data: receiptImage(), filename: "demo.png", type: .png)
        _ = try await intent.perform()
    }

    @MainActor static func receiptImage() -> Data {
        let size = CGSize(width: 520, height: 700)
        return UIGraphicsImageRenderer(size: size).pngData { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for (i, line) in receipt().components(separatedBy: .newlines).enumerated() {
                line.draw(
                    at: CGPoint(x: 26, y: 70 + i * 75),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.black])
            }
        }
    }
}
#endif
