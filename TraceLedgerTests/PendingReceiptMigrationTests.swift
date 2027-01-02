import SwiftData
import XCTest

@testable import TraceLedger

// Only PendingReceipt changed since 0.4.7. Keep its persisted name and fields for the old store.
private enum PreviousLedger {
    @Model
    final class PendingReceipt {
        @Attribute(.unique) var id: UUID
        var received: Date
        var reason: String
        var usedModel: Bool
        private var payload: Data

        init(draft: Draft, reason: String) throws {
            id = UUID()
            received = draft.time
            self.reason = reason
            usedModel = false
            payload = try PropertyListEncoder().encode(draft)
        }
    }
}

final class PendingReceiptMigrationTests: XCTestCase {
    @MainActor func testExistingPendingReceiptStaysManualAfterUpgrade() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func open(_ schema: Schema) throws -> ModelContainer {
            let config = ModelConfiguration(
                schema: schema, url: folder.appending(path: "Ledger.store"), cloudKitDatabase: .none)
            return try ModelContainer(for: schema, configurations: [config])
        }

        let today = Calendar.current.startOfDay(for: .now)
        let draft = Draft(product: "河畔书店", amount: "19.00", time: today.addingTimeInterval(-60), source: .shortcut)
        let reason = "未识别出交易时间，暂用当前时间。"
        let pendingID: UUID
        let billID: UUID
        do {
            let old = try open(Schema([Bill.self, Visit.self, PreviousLedger.PendingReceipt.self]))
            let item = try PreviousLedger.PendingReceipt(draft: draft, reason: reason)
            pendingID = item.id
            old.mainContext.insert(item)
            let bill = try Ledger.save(
                Draft(product: "面馆", amount: "15.00", place: Place(name: "西门", observedAt: .now)),
                in: old.mainContext)
            billID = bill.id
        }

        let updated = try open(Schema([Bill.self, Visit.self, PendingReceipt.self]))
        let context = updated.mainContext
        XCTAssertTrue(try ShortcutRecorder.confirmOverdue(in: context, now: today).isEmpty)
        let items = try context.fetch(FetchDescriptor<PendingReceipt>())
        XCTAssertEqual(items.map(\.id), [pendingID])
        let item = try XCTUnwrap(items.first)
        XCTAssertFalse(item.allowOvernight)
        XCTAssertEqual(item.received, draft.time)
        XCTAssertEqual(item.reason, reason)
        XCTAssertEqual(item.draft, draft)
        let bills = try context.fetch(FetchDescriptor<Bill>())
        XCTAssertEqual(bills.map(\.id), [billID])
        XCTAssertEqual(bills.first?.cents, 1500)
        XCTAssertEqual(bills.first?.visit?.title, "西门")
    }
}
