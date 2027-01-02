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
            .image(Data()), .text(""), .text("商户名称 便利店"),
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

    func testMidnightUsesReceiptDayAndPreservesTheActualPurchase() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let midnight = Calendar.current.startOfDay(for: .now)
        let purchase = midnight.addingDays(-6)
        let text = "商户名称 小巷面馆\n交易时间 \(purchase.label("yyyy/MM/dd HH:mm"))\n实付 25.00\n退款金额 3.00"
        let received = midnight.addingTimeInterval(-1)
        let outcome = try await ShortcutRecorder.process(
            .text(text), in: context, locations: nil, key: nil, now: received)
        XCTAssertEqual(outcome.reason, AutomaticReview.distantTime)
        guard case .review(let id) = outcome.route else { return XCTFail("应先待确认") }
        XCTAssertTrue(try ShortcutRecorder.confirmOverdue(in: context, now: received).isEmpty)
        _ = try await ShortcutRecorder.process(
            .text(text.replacingOccurrences(of: "小巷面馆", with: "山野面包房")),
            in: context, locations: nil, key: nil, now: midnight)
        XCTAssertEqual(try ShortcutRecorder.confirmOverdue(in: context, now: midnight), [id])
        XCTAssertTrue(try ShortcutRecorder.confirmOverdue(in: context, now: midnight).isEmpty)
        let other = ModelContext(box)
        let bills = try other.fetch(FetchDescriptor<Bill>())
        XCTAssertEqual(bills.count, 1)
        let bill = try XCTUnwrap(bills.first)
        XCTAssertEqual(bill.product, "小巷面馆")
        XCTAssertEqual(bill.occurredAt, purchase)
        XCTAssertEqual(bill.cents, 2200)
        XCTAssertEqual(bill.refunded, 300)
        XCTAssertEqual(bill.origin, Source.shortcut.rawValue)
        XCTAssertEqual(try other.fetch(FetchDescriptor<PendingReceipt>()).map(\.draft.product), ["山野面包房"])
    }

    func testOvernightSkipsUnsafeChargesAndRechecksDuplicates() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let now = Date()
        let stamp = now.addingDays(-7).label("yyyy/MM/dd HH:mm")
        let order = "商户名称 山野面包房\n交易时间 \(stamp)\n实付金额 25.00"
        let inputs = [
            order, order, order.replacingOccurrences(of: "山野面包房", with: "已手动补记"),
            "未支付\n" + order, "收款成功\n" + order, "订单已取消\n" + order, "交易类型 收入\n" + order,
            order + "\n实付金额 13.00", order + "\n退款金额 25.00", "商户名称 便利店",
        ]
        for text in inputs {
            let outcome = try await ShortcutRecorder.process(
                .text(text), in: context, locations: nil, key: nil, now: now)
            guard case .review = outcome.route else { return XCTFail("应保留待确认") }
        }
        try Ledger.save(Draft(product: "已手动补记", amount: "25", time: now.addingDays(-7)), in: context)
        let later = now.addingDays(2)
        XCTAssertEqual(try ShortcutRecorder.confirmOverdue(in: context, now: later).count, 1)
        XCTAssertTrue(try ShortcutRecorder.confirmOverdue(in: context, now: later).isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 2)
        let pending = try context.fetch(FetchDescriptor<PendingReceipt>())
        XCTAssertEqual(pending.count, inputs.count - 1)
        XCTAssertEqual(pending.filter { $0.reason == ShortcutRecorder.duplicateReason }.count, 2)
    }

    func testReactivationDefersOpenEditorAndDropsObsoleteNotification() throws {
        let state = AppState()
        try XCTSkipUnless(state.isolated)
        let context = try XCTUnwrap(state.container?.mainContext)
        let received = Date().addingDays(-1)
        let draft = Draft(product: "面包房", amount: "18", time: received, source: .shortcut)
        let item = try PendingReceipt(
            Recognition(draft: draft), reason: AutomaticReview.distantTime, received: received, allowOvernight: true
        )
        context.insert(item)
        try Ledger.commit(context)
        state.open(.review(item))
        state.receive(.review(item.id))
        state.dayChanged()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingReceipt>()), 1)
        state.modal = nil
        state.resumeNotifications()
        XCTAssertNil(state.modal)
        XCTAssertNil(state.toast)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingReceipt>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 1)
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
        let text = "商户名称：星巴克\n支付时间：\(Date().label("yyyy/MM/dd HH:mm"))\n实付金额：¥31.00"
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
                .text("商户名称 便利店\n实付 10.00\n交易时间 \(Date().addingDays(-4).label("yyyy/MM/dd HH:mm"))"),
                in: upgraded.mainContext, locations: nil, key: nil)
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
