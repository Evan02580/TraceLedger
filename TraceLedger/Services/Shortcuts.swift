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
    static let description = IntentDescription("识别付款截图。开启「快捷指令自动入账」后，信息完整的账单会在后台保存。")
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
    static let description = IntentDescription("识别账单文字。开启「快捷指令自动入账」后，信息完整的账单会在后台保存。")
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
        let state = AppState.shared
        guard let locations = state.locations else { throw LedgerError.storage }
        let fix = try location.map { placemark in
            guard let fix = placemark.location else { throw LedgerError.timedOut }
            return Self.deviceFix(from: fix, countryCode: placemark.isoCountryCode)
        }
        let visit = try await locations.recordShortcut(fix, name: location?.name)
        await state.notify([ReceiptNotifications.visitRequest(id: visit.id, place: visit.place)])
        return .result()
    }

    // In mainland China the system shortcut supplies a map placemark in GCJ-02.
    // Decode it before name reuse, POI lookup and storage, independently of the
    // current basemap. A shortcut with no placemark uses Core Location directly.
    static func deviceFix(from fix: CLLocation, countryCode: String?) -> CLLocation {
        if let countryCode, !countryCode.isEmpty, countryCode.uppercased() != "CN" { return fix }
        // The country code can be missing offline. fromAMap checks both ends
        // against the coverage polygon and leaves outside coordinates alone.
        let point = Point(lng: fix.coordinate.longitude, lat: fix.coordinate.latitude)
        let device = point.fromAMap
        guard device != point else { return fix }
        return CLLocation(
            coordinate: device.coordinate, altitude: fix.altitude, horizontalAccuracy: fix.horizontalAccuracy,
            verticalAccuracy: fix.verticalAccuracy, timestamp: fix.timestamp)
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
    @MainActor static func runTestShortcut() async throws {
        if ProcessInfo.processInfo.arguments.contains("-locationOnly") {
            _ = try await MarkPlaceIntent().perform()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-receiptWithLocation") {
            AppState.shared.locations?.attach = true
            let intent = ReceiptTextIntent()
            intent.text = receipt()
            _ = try await intent.perform()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-incompleteReceipt") {
            let intent = ReceiptTextIntent()
            intent.text = "商户名称 山野面包房\n实付 27.80\n支付时间 \(Date().addingDays(-4).label("yyyy/MM/dd HH:mm"))"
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
