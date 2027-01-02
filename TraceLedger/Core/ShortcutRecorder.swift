import Foundation
import SwiftData

// A review is never a Bill. It cannot affect totals, duplicate detection or exports.
@Model
final class PendingReceipt {
    @Attribute(.unique) var id: UUID
    var received: Date
    var reason: String
    var usedModel: Bool
    private var payload: Data

    init(_ result: Recognition, reason: String, received: Date) throws {
        id = UUID()
        self.received = received
        self.reason = reason
        usedModel = result.usedModel
        // Keep the editable fields only. Neither the screenshot nor the full OCR text is persisted.
        payload = try PropertyListEncoder().encode(result.draft)
    }

    var draft: Draft {
        (try? PropertyListDecoder().decode(Draft.self, from: payload)) ?? Draft(time: received, source: .shortcut)
    }

    @discardableResult
    @MainActor func confirm(_ draft: Draft, in context: ModelContext) throws -> Bill {
        guard modelContext === context, !isDeleted else { throw LedgerError.missing }
        let bill = try Ledger.stage(draft, in: context)
        context.delete(self)
        try Ledger.commit(context)
        return bill
    }
}

@MainActor
enum ShortcutRecorder {
    static let duplicateReason = "同一分钟已有商户和金额相同的账单，请确认是否为另一笔消费。"

    struct Outcome {
        let route: ReceiptRoute
        let draft: Draft
        let reason: String?
        let visitID: UUID?

        init(saved bill: Bill) {
            route = .bill(bill.id)
            draft = bill.draft
            reason = nil
            visitID = bill.visit?.id
        }

        init(review item: PendingReceipt, draft: Draft) {
            route = .review(item.id)
            self.draft = draft
            reason = item.reason
            visitID = nil
        }
    }

    static func process(
        _ input: ReceiptInput, in context: ModelContext, locations: Locations?, key: String?,
        prompts: ReceiptPrompts = .init(), now: Date = .now, service: ServiceClient = .live
    ) async throws -> Outcome {
        var result: Recognition
        var reason: String?
        do {
            let text: String
            switch input {
            case .image(let image): text = try await TextReader.recognize(image: image)
            case .text(let value): text = value
            case .select: throw LedgerError.unrecognized
            }
            result = try await service.recognize(
                text, key: key, source: input.promptSource, prompts: prompts, now: now, timeout: 9)
            reason = AutomaticReview.reason(for: result, text: text, now: now)
        } catch {
            try Task.checkCancellation()
            result = Recognition(draft: Draft(time: now, source: .shortcut))
            if case LedgerError.shortcutScreen = error {
                reason = LedgerError.shortcutScreen.localizedDescription
            } else {
                reason = "未能识别付款内容，请手动填写，或在付款详情页重新截屏。"
            }
        }
        result.draft.source = .shortcut
        if reason == nil, let locations, locations.authorized || locations.demo,
            result.draft.shouldAttachLocation(enabled: locations.attach, now: now)
        {
            // Never request authorization or depend on GPS for a background payment.
            result.draft.place = await locations.shortcutPlace(for: result.draft)
        }
        try Task.checkCancellation()
        return try commit(result, reason: reason, in: context, now: now)
    }

    // No suspension point between duplicate detection and saving, even for simultaneous shortcut runs.
    private static func commit(
        _ result: Recognition, reason: String?, in context: ModelContext, now: Date
    ) throws -> Outcome {
        let draft = result.draft
        var review = reason
        if review == nil {
            if !draft.valid {
                review = "账单信息不完整，请补全后再保存。"
            } else if try Ledger.duplicate(draft, in: context, except: nil) {
                review = duplicateReason
            }
        }
        if let review {
            let item = try PendingReceipt(result, reason: review, received: now)
            context.insert(item)
            try Ledger.commit(context)
            return Outcome(review: item, draft: draft)
        }
        let bill = try Ledger.save(draft, in: context)
        return Outcome(saved: bill)
    }
}

extension Locations {
    fileprivate func shortcutPlace(for draft: Draft) async -> Place? {
        await withTaskGroup(of: Place?.self) { group in
            group.addTask { try? await self.capture(bill: draft) }
            group.addTask {
                try? await Task.sleep(for: .seconds(4))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
