import AppIntents
import SwiftData
import UIKit
import XCTest

@testable import TraceLedger

@MainActor
final class AutomaticRecordingTests: XCTestCase {
    #if DEBUG && targetEnvironment(simulator) && VERIFY_RECEIPT_NOTIFICATIONS
    func testDiscountedReceiptImage() async throws {
        let text = try await TextReader.recognize(image: Samples.receiptImage())
        let result = try await ServiceClient.live.recognize(text, key: nil)
        XCTAssertNil(AutomaticReview.reason(for: result, text: text), text)
        XCTAssertEqual(result.draft.product, "山野面包房", text)
        XCTAssertEqual(result.draft.cents, 2780, text)
    }
    #endif

    func testTwoSimultaneousReceiptsOnlyWriteOneBill() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let text = Samples.receipt()
        let first = Task { try await ShortcutRecorder.process(.text(text), in: context, locations: nil, key: nil) }
        let second = Task { try await ShortcutRecorder.process(.text(text), in: context, locations: nil, key: nil) }
        let results = try await [first.value, second.value]
        XCTAssertEqual(results.compactMap(\.reason), [ShortcutRecorder.duplicateReason])
        let bills = try context.fetch(FetchDescriptor<Bill>())
        let pending = try context.fetch(FetchDescriptor<PendingReceipt>())
        XCTAssertEqual(bills.count, 1)
        XCTAssertEqual(pending.count, 1)
        let bill = try XCTUnwrap(bills.first)
        let item = try XCTUnwrap(pending.first)
        XCTAssertEqual(Set(results.map(\.route)), [.bill(bill.id), .review(item.id)])
        XCTAssertEqual(bill.cents, 2780)
        XCTAssertEqual(bill.origin, Source.shortcut.rawValue)
        XCTAssertEqual(item.draft.product, bill.product)
        XCTAssertThrowsError(try item.confirm(Draft(), in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingReceipt>()), 1)
        var draft = item.draft
        draft.amount = "18.90"
        try item.confirm(draft, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingReceipt>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 2)
        XCTAssertThrowsError(try item.confirm(draft, in: context))
    }

    func testReviewableFailuresDoNotBecomeExpenses() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let inputs: [ReceiptInput] = [
            .image(Data()), .text(""), .text("商户名称 便利店\n实付金额 18.50"),
            .text("所有快捷指令\n迹账截屏记账\n迹账记录位置"), .text("交易已取消\n" + Samples.receipt()),
        ]
        for input in inputs {
            let result = try await ShortcutRecorder.process(input, in: context, locations: nil, key: nil)
            guard case .review = result.route else { return XCTFail("Unexpected expense") }
            XCTAssertNotNil(result.reason)
            XCTAssertEqual(result.draft.source, .shortcut)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingReceipt>()), inputs.count)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 0)
    }

    func testIntentsSaveWithoutChangingUIAndOnlyReviewsOpenAfterEditing() async throws {
        let state = AppState.shared
        let context = try XCTUnwrap(state.container?.mainContext)
        let previousTab = state.tab
        let previousDay = state.day
        let previousAuto = state.autoRecord
        let previousModal = state.modal
        XCTAssertTrue(state.isolated)
        let oldBills = Set(try context.fetch(FetchDescriptor<Bill>()).map(\.id))
        let oldItems = Set(try context.fetch(FetchDescriptor<PendingReceipt>()).map(\.id))
        defer {
            state.autoRecord = previousAuto
            state.tab = previousTab
            state.day = previousDay
            state.modal = previousModal
            state.busy = false
            for bill in (try? context.fetch(FetchDescriptor<Bill>())) ?? [] where !oldBills.contains(bill.id) {
                ReceiptNotifications.clear(.bill(bill.id))
                context.delete(bill)
            }
            for item in (try? context.fetch(FetchDescriptor<PendingReceipt>())) ?? []
            where !oldItems.contains(item.id) {
                ReceiptNotifications.clear(.review(item.id))
                context.delete(item)
            }
            try? Ledger.commit(context)
        }
        XCTAssertFalse(previousAuto)
        XCTAssertFalse(ScreenshotIntent.openAppWhenRun)
        XCTAssertFalse(ReceiptTextIntent.openAppWhenRun)
        state.autoRecord = true
        state.tab = .settings
        state.open(.manual)
        let original = state.modal?.id
        let text = "商户名称：星巴克\n支付时间：2026/06/12 11:33\n实付金额：¥31.00"
        let data = UIGraphicsImageRenderer(size: CGSize(width: 520, height: 700)).pngData { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 520, height: 700))
            for (index, line) in text.components(separatedBy: .newlines).enumerated() {
                line.draw(
                    at: CGPoint(x: 26, y: 80 + index * 76),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.black])
            }
        }
        let screenshot = ScreenshotIntent()
        screenshot.image = IntentFile(data: data, filename: "demo.png", type: .png)
        _ = try await screenshot.perform()
        let bill = try XCTUnwrap(try context.fetch(FetchDescriptor<Bill>()).first { !oldBills.contains($0.id) })
        XCTAssertEqual(bill.cents, 3100)
        let repeatIntent = ReceiptTextIntent()
        repeatIntent.text = text
        _ = try await repeatIntent.perform()
        XCTAssertEqual(state.tab, .settings)
        XCTAssertEqual(state.day, previousDay)
        XCTAssertEqual(state.modal?.id, original)
        let item = try XCTUnwrap(
            try context.fetch(FetchDescriptor<PendingReceipt>()).first { !oldItems.contains($0.id) })
        XCTAssertEqual(item.reason, ShortcutRecorder.duplicateReason)
        state.receive(.bill(bill.id))
        XCTAssertEqual(state.modal?.id, original)
        state.modal = nil
        state.resumeNotifications()
        XCTAssertNil(state.modal)
        XCTAssertEqual(state.tab, .settings)
        XCTAssertEqual(state.day, previousDay)
        state.busy = true
        state.receive(.review(item.id))
        XCTAssertNil(state.modal)
        state.busy = false
        state.resumeNotifications()
        guard case .review(let pending) = state.modal?.screen else { return XCTFail("Missing review") }
        XCTAssertEqual(pending.id, item.id)
        state.modal = nil
        state.receive(.bill(UUID()))
        XCTAssertNil(state.modal)
        XCTAssertNil(state.toast)
        state.receive(.review(UUID()))
        XCTAssertNil(state.modal)
        XCTAssertNotNil(state.toast)
    }

    func testUpgradeExistingStoreAndReopenPendingReceipts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func open(_ schema: Schema) throws -> ModelContainer {
            let config = ModelConfiguration(
                schema: schema, url: folder.appending(path: "Ledger.store"), cloudKitDatabase: .none)
            return try ModelContainer(for: schema, configurations: [config])
        }
        do {
            let old = try open(Schema([Bill.self, Visit.self]))
            try Ledger.save(
                Draft(product: "原有消费", amount: "15", place: Place(name: "原有地点", observedAt: .now)),
                in: old.mainContext)
        }
        let schema = Schema([Bill.self, Visit.self, PendingReceipt.self])
        let route: ReceiptRoute
        do {
            let upgraded = try open(schema)
            let result = try await ShortcutRecorder.process(
                .text("商户名称 便利店\n实付 10.00"), in: upgraded.mainContext, locations: nil, key: nil)
            route = result.route
        }
        let reopened = try open(schema)
        let context = reopened.mainContext
        let old = try XCTUnwrap(context.fetch(FetchDescriptor<Bill>()).first)
        XCTAssertEqual(old.product, "原有消费")
        XCTAssertEqual(old.visit?.place.name, "原有地点")
        let item = try XCTUnwrap(context.fetch(FetchDescriptor<PendingReceipt>()).first)
        XCTAssertEqual(route, .review(item.id))
        XCTAssertEqual(item.draft.product, "便利店")
        XCTAssertEqual(item.draft.cents, 1000)
        XCTAssertEqual(item.draft.source, .shortcut)
    }
}
