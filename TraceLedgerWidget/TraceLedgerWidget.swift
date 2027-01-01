import SwiftUI
import WidgetKit

private struct TodayEntry: TimelineEntry {
    let date: Date
    let summary: WidgetLedger.Summary?
    let theme: LedgerTheme
    let appearance: ColorScheme?
    let photo: UIImage?
}

private struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(
            date: .now, summary: .init(count: 3, today: 5680, month: 126920),
            theme: .blue, appearance: nil, photo: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let entry = entries()[0]
        completion(context.isPreview && entry.summary == nil ? placeholder(in: context) : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let timeline = entries()
        // Schedule the midnight rollover in advance, even if the app stays closed.
        let reload =
            timeline[0].summary == nil
            ? Date.now.addingTimeInterval(15 * 60) : timeline[1].date.addingTimeInterval(60)
        completion(Timeline(entries: timeline, policy: .after(reload)))
    }

    private func entries() -> [TodayEntry] {
        let store = WidgetStore()
        let ledger = store?.ledger
        let photo = store?.read(.cover).flatMap { UIImage(data: $0) }
        let now = Date()
        let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(86400)
        return [now, midnight].map { date in
            TodayEntry(
                date: date, summary: ledger?.summary(at: date),
                theme: ledger?.theme ?? .blue, appearance: ledger?.appearance.colorScheme, photo: photo)
        }
    }
}

private struct TodayCard: View {
    let entry: TodayEntry
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("今日支出").font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 3)
                if let summary = entry.summary {
                    Text("\(summary.count) 笔")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(entry.theme.palette.accent)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(entry.theme.palette.panel.opacity(0.8), in: Capsule())
                }
            }
            Spacer(minLength: 0)
            if let summary = entry.summary {
                Text("¥" + amount(summary.today))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.35)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .privacySensitive()
                Spacer(minLength: 2)
                Text("本月 ¥" + amount(summary.month))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit().privacySensitive()
            } else {
                Text("打开迹账同步").font(.subheadline.bold())
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .foregroundStyle(Ink.main)
        .padding(15)
        .containerBackground(for: .widget) {
            if mode == .fullColor {
                let tint = entry.theme.coverColor((entry.appearance ?? scheme) == .dark ? 0x122443 : 0xEAF3FF)
                ZStack {
                    if let photo = entry.photo {
                        Image(uiImage: photo).resizable().scaledToFill().privacySensitive()
                    } else {
                        River().environment(\.ledgerTheme, entry.theme)
                    }
                    LinearGradient(
                        colors: [tint.opacity(0.9), tint.opacity(0.57), tint.opacity(0.09)],
                        startPoint: .leading, endPoint: .trailing)
                    LinearGradient(
                        colors: [tint.opacity(0.64), tint.opacity(0.1), tint.opacity(0.9)],
                        startPoint: .top, endPoint: .bottom)
                }.environment(\.colorScheme, entry.appearance ?? scheme)
            }
        }
        .environment(\.colorScheme, entry.appearance ?? scheme)
        .accessibilityElement(children: .combine)
        .widgetURL(WidgetLedger.home)
    }

    private func amount(_ cents: Int?) -> String {
        cents.map { Money.string($0) } ?? "••••"
    }
}

@main
struct TraceLedgerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLedger.kind, provider: TodayProvider()) { entry in
            TodayCard(entry: entry)
        }
        .configurationDisplayName("今日支出")
        .description("查看今天的支出、笔数和本月支出，轻点打开账本。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
