import Foundation
import SwiftData

// A review is never a Bill. It cannot affect totals, duplicate detection or exports.
@Model
final class PendingReceipt {
    @Attribute(.unique) var id: UUID
    var received: Date
    var reason: String
    var usedModel: Bool
    // Older drafts lack the source text needed to verify payment status. Keep them for manual review.
    var allowOvernight: Bool = false
    private var payload: Data

    init(_ result: Recognition, reason: String, received: Date, allowOvernight: Bool = false) throws {
        id = UUID()
        self.received = received
        self.reason = reason
        self.allowOvernight = allowOvernight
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

    // Use the day of capture, not the transaction day. A backdated bill still gets today for review.
    static func confirmOverdue(
        in context: ModelContext, now: Date = .now, excluding editing: UUID? = nil
    ) throws -> Set<UUID> {
        let today = Calendar.current.startOfDay(for: now)
        let query = FetchDescriptor<PendingReceipt>(
            predicate: #Predicate { $0.allowOvernight && $0.received < today }, sortBy: [SortDescriptor(\.received)]
        )
        let pending = try context.fetch(query)
        var confirmed = Set<UUID>()
        var foundDuplicate = false
        do {
            for item in pending where item.id != editing {
                let draft = item.draft
                guard draft.valid, draft.time <= now, let net = draft.cents, net > 0 else { continue }
                // A manual save or an earlier item in this batch may have recorded it already.
                if try Ledger.duplicate(draft, in: context, except: nil) {
                    item.reason = duplicateReason
                    item.allowOvernight = false
                    foundDuplicate = true
                    continue
                }
                _ = try Ledger.stage(draft, in: context)
                confirmed.insert(item.id)
                context.delete(item)
            }
        } catch {
            context.rollback()
            throw error
        }
        if !confirmed.isEmpty || foundDuplicate { try Ledger.commit(context) }
        return confirmed
    }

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
        var review: AutomaticReview.Review?
        do {
            let text: String
            switch input {
            case .image(let image): text = try await TextReader.recognize(image: image)
            case .text(let value): text = value
            case .select: throw LedgerError.unrecognized
            }
            result = try await service.recognize(
                text, key: key, source: input.promptSource, prompts: prompts, now: now, timeout: 9)
            review = AutomaticReview.review(for: result, text: text, now: now)
        } catch {
            try Task.checkCancellation()
            result = Recognition(draft: Draft(time: now, source: .shortcut))
            if case LedgerError.shortcutScreen = error {
                review = .init(reason: LedgerError.shortcutScreen.localizedDescription)
            } else {
                review = .init(reason: "未能识别付款内容，请手动填写，或在付款详情页重新截屏。")
            }
        }
        result.draft.source = .shortcut
        if review == nil, let locations, locations.authorized || locations.demo,
            result.draft.shouldAttachLocation(enabled: locations.attach, now: now)
        {
            // Never request authorization or depend on GPS for a background payment.
            result.draft.place = await locations.shortcutPlace(for: result.draft)
        }
        try Task.checkCancellation()
        return try commit(result, review: review, in: context, now: now)
    }

    // No suspension point between duplicate detection and saving, even for simultaneous shortcut runs.
    private static func commit(
        _ result: Recognition, review initial: AutomaticReview.Review?, in context: ModelContext, now: Date
    ) throws -> Outcome {
        let draft = result.draft
        var review = initial
        if !draft.valid {
            review = review ?? .init(reason: "账单信息不完整，请补全后再保存。")
        } else if review == nil || review?.allowOvernight == true,
            try Ledger.duplicate(draft, in: context, except: nil)
        {
            review = .init(reason: duplicateReason)
        }
        if let review {
            let item = try PendingReceipt(
                result, reason: review.reason, received: now, allowOvernight: review.allowOvernight)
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
