import SwiftData
import UIKit
import WidgetKit

enum WidgetPublisher {
    static func snapshot(
        in context: ModelContext, now: Date, masked: Bool, theme: LedgerTheme, appearance: LedgerAppearance
    ) throws -> WidgetLedger {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var ledger = WidgetLedger(masked: masked, theme: theme, appearance: appearance)
        // Match the home card, including refunds, backdated edits and future-dated imports.
        let start = calendar.dateInterval(of: .month, for: today)?.start ?? today
        var descriptor = History.bills(from: start, until: .distantFuture)
        descriptor.sortBy = []
        descriptor.propertiesToFetch = [\.occurredAt, \.cents]
        for bill in try context.fetch(descriptor) {
            ledger.add(bill.cents, at: bill.occurredAt, from: today, calendar: calendar)
        }
        return ledger
    }

    static func refresh(in context: ModelContext) {
        guard context.container.configurations.contains(where: { !$0.isStoredInMemoryOnly }),
            let store = WidgetStore()
        else { return }
        let preferences = UserDefaults.standard
        guard
            let ledger = try? snapshot(
                in: context, now: .now, masked: preferences.bool(forKey: "hideAmounts"),
                theme: LedgerTheme(preferences: preferences), appearance: LedgerAppearance(preferences: preferences)
            ), ledger != store.ledger, let data = try? PropertyListEncoder().encode(ledger)
        else { return }
        if store.replace(.ledger, with: data) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetLedger.kind)
        }
    }

    @MainActor static func coverJPEG(_ choice: CoverChoice) -> Data? {
        let size = CGSize(width: 432, height: 432)
        let crop = choice.file.crop
        let overflow = crop.overflow(image: choice.image.size, card: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.78) { _ in
            choice.image.draw(
                in: CGRect(
                    x: -overflow.width * crop.horizontal, y: -overflow.height * crop.vertical,
                    width: size.width + overflow.width, height: size.height + overflow.height))
        }
    }

    @MainActor static func refreshCover(_ choice: CoverChoice?) {
        guard let store = WidgetStore() else { return }
        if store.replace(.cover, with: choice.flatMap(coverJPEG)) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetLedger.kind)
        }
    }
}
