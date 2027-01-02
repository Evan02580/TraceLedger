import Charts
import SwiftData
import SwiftUI

struct ReportContent: View {
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    @Query private var rows: [Bill]
    @State private var picked: Date?
    let period: ReportPeriod
    let date: Date
    let openMonth: (Date) -> Void

    init(period: ReportPeriod, date: Date, openMonth: @escaping (Date) -> Void) {
        self.period = period
        self.date = date
        self.openMonth = openMonth
        _rows = Query(period.bills(in: date))
    }

    private var title: String {
        if period.contains(.now, in: date) { return period == .month ? "本月支出" : "本年支出" }
        return date.label(period == .month ? "M月" : "yyyy年") + "支出"
    }

    private struct Part: Identifiable {
        var category: Category
        var rows: [Bill]
        var amount: Int
        var id: Category { category }
    }
    private func breakdown(_ rows: [Bill]) -> [Part] {
        let groups = Dictionary(grouping: rows, by: \.category)
        var parts = [Part]()
        for (key, values) in groups {
            let cents = values.reduce(0) { $0 + $1.cents }
            parts.append(Part(category: key, rows: values, amount: cents))
        }
        return parts.sorted { a, b in
            if a.amount == b.amount { return a.category.rawValue < b.category.rawValue }
            return a.amount > b.amount
        }
    }

    var body: some View {
        let parts = breakdown(rows)
        let sum = parts.reduce(0) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.subheadline).foregroundStyle(Ink.sub)
                    Spacer()
                    Text("\(rows.count) 笔").font(.footnote.weight(.medium)).foregroundStyle(Ink.sub)
                }
                Text(state.masked ? "¥ ••••" : "¥ " + Money.string(sum))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.48)
                if !rows.isEmpty && !state.masked {
                    chart(period.series(for: date, bills: rows))
                }
            }
            .padding(.bottom, 4)
            .overlay(alignment: .bottom) {
                if !parts.isEmpty { Divider() }
            }
            if parts.isEmpty {
                Empty(
                    symbol: "chart.bar", title: period == .month ? "这个月还没有支出" : "这一年还没有支出",
                    text: "记下第一笔后，就能看到分类和趋势。")
            } else {
                Text("分类支出").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(parts) { part in
                        Button {
                            state.open(.category(part.category, part.rows))
                        } label: {
                            categoryRow(part, sum: sum)
                        }.buttonStyle(Press())
                    }
                }
            }
        }
    }

    @ViewBuilder private func chart(_ values: [ReportValue]) -> some View {
        let monthly = period == .month
        ReportChart(period: period, values: values, picked: $picked)
        DisclosureGroup(monthly ? "每日明细" : "每月明细") {
            VStack(spacing: 0) {
                ForEach(values.filter { $0.cents > 0 }) { item in
                    Button {
                        if monthly {
                            state.day = item.id
                            state.tab = .ledger
                        } else {
                            openMonth(item.id)
                        }
                    } label: {
                        HStack {
                            Text(item.id.label(monthly ? "M月d日 EEE" : "M月"))
                            Spacer()
                            Text("¥" + Money.string(item.cents)).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(minHeight: 38).contentShape(Rectangle())
                    }
                }
            }
        }.font(.subheadline).frame(minHeight: 44)
    }

    private func categoryRow(_ part: Part, sum: Int) -> some View {
        let fraction = Double(part.amount) / Double(max(sum, 1))
        let layout =
            type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 7))
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                layout {
                    HStack(spacing: 8) {
                        Text(part.category.rawValue).font(.body.weight(.medium))
                        Text("\(part.rows.count) 笔").font(.caption).foregroundStyle(Ink.sub)
                        if !state.masked {
                            Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.caption)
                                .foregroundStyle(Ink.sub)
                        }
                    }
                    if type < .xxLarge { Spacer(minLength: 0) }
                    Text(state.masked ? "¥••••" : "¥" + Money.string(part.amount)).font(
                        .body.weight(.semibold).monospacedDigit())
                }
                if !state.masked {
                    GeometryReader { geo in
                        Capsule().fill(Ink.wash)
                        Capsule().fill(part.category.tint).frame(width: geo.size.width * fraction)
                    }.frame(height: 4)
                }
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Ink.sub)
        }.padding(.vertical, 6).frame(minHeight: 44).contentShape(Rectangle()).accessibilityElement(
            children: .combine)
    }
}

/// Keep selection changes inside the chart so taps never regroup an entire year of bills.
private struct ReportChart: View {
    @Environment(\.ledgerPalette) private var palette
    let period: ReportPeriod
    let values: [ReportValue]
    @Binding var picked: Date?

    var body: some View {
        let monthly = period == .month
        let format = monthly ? "M月d日" : "M月"
        let selected = picked.flatMap { tap in
            let calendar = Calendar.current
            return values.first { calendar.isDate($0.id, equalTo: tap, toGranularity: period.bucket) }
        }
        let focus = selected ?? values.max(by: { $0.cents < $1.cents })
        let ticks = (monthly ? [0, 6, 13, 20, 27] : [0, 2, 4, 6, 8, 10]).compactMap { index in
            values.indices.contains(index) ? values[index].id : nil
        }
        if let focus {
            HStack {
                Text(focus.id.label(format) + (selected == nil ? "支出最高" : "支出"))
                    .font(.footnote.weight(.medium))
                    .accessibilityIdentifier(monthly ? "reportDayFocus" : "reportMonthFocus")
                Spacer()
                Text("¥" + Money.string(focus.cents)).font(.footnote.bold().monospacedDigit())
            }.foregroundStyle(palette.accent).padding(.top, 6)
        }
        Chart(values) { point in
            BarMark(x: .value("日期", point.id, unit: period.bucket), y: .value("元", Double(point.cents) / 100))
                .foregroundStyle(point.id == focus?.id ? palette.accent : palette.accent.opacity(0.52))
                .cornerRadius(3).accessibilityLabel(point.id.label(format))
                .accessibilityValue(Money.string(point.cents) + " 元")
        }
        .chartXSelection(value: $picked)
        .chartGesture { proxy in
            // Keep horizontal pans available for switching the whole report.
            SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                if let date = value.as(Date.self) {
                    AxisValueLabel { Text(date.label(monthly ? "d日" : "M月")).foregroundStyle(Ink.sub) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                AxisValueLabel()
            }
        }.frame(height: 144)
    }
}
