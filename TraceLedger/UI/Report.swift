import Charts
import SwiftData
import SwiftUI

struct Report: View {
    @State private var selectedMonth = Date()

    var body: some View {
        MonthPager(month: $selectedMonth)
    }
}

private struct MonthPager: View {
    @Query private var earlier: [Bill]
    @Query private var later: [Bill]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var selectedMonth: Date
    @State private var preview: Date?
    @State private var translation: CGFloat = 0
    @State private var settling = false

    init(month: Binding<Date>) {
        _selectedMonth = month
        _earlier = Query(SpendingCalendar.nearestBill(to: month.wrappedValue, earlier: true))
        _later = Query(SpendingCalendar.nearestBill(to: month.wrappedValue, earlier: false))
    }

    var body: some View {
        let previous = earlier.first?.occurredAt
        let next = later.first?.occurredAt
        GeometryReader { proxy in
            let width = proxy.size.width
            VStack(spacing: 0) {
                ReportHeader(
                    month: $selectedMonth.animation(reduceMotion ? nil : .easeOut(duration: 0.18)),
                    previous: previous, next: next
                ).padding(.horizontal, 18).padding(.top, 8)
                ZStack(alignment: .topLeading) {
                    // Keep the incoming page alive at the end of a swipe, including its chart and scroll view.
                    ForEach([selectedMonth, preview].compactMap { $0 }.sorted(), id: \.self) { month in
                        let current = month == selectedMonth
                        let origin: CGFloat = current ? 0 : month < selectedMonth ? -width : width
                        MonthPage(month: month)
                            .offset(x: origin + translation)
                            .allowsHitTesting(current)
                            .accessibilityHidden(!current)
                    }
                }.clipped()
            }
            .contentShape(Rectangle())
            .gesture(
                HorizontalPan { phase, _, dx in
                    pan(phase, dx: dx, width: width, target: dx > 0 ? previous : next)
                }
            )
            .allowsHitTesting(!settling)
            .onChange(of: width) { reset() }
            .onDisappear { reset() }
        }.frame(maxWidth: 680)
    }

    private func pan(_ phase: UIGestureRecognizer.State, dx: CGFloat, width: CGFloat, target: Date?) {
        guard !settling else { return }
        if phase == .began || phase == .changed {
            guard !reduceMotion else { return }
            if preview != target { preview = target }
            translation = target == nil ? 0 : min(width, max(-width, dx))
            return
        }
        let advance = phase == .ended && abs(dx) >= 46
        guard let preview else {
            if advance, let target { selectedMonth = target }
            return
        }
        let commit = advance && target == preview
        settling = true
        withAnimation(.easeOut(duration: commit ? 0.23 : 0.18)) {
            if commit {
                self.preview = selectedMonth
                selectedMonth = preview
            }
            translation = 0
        } completion: {
            reset()
        }
    }

    private func reset() {
        settling = false
        preview = nil
        translation = 0
    }
}

// The page only depends on its month. Dragging moves it without rebuilding the SwiftData query and chart.
private struct MonthPage: View {
    let month: Date

    var body: some View {
        ScrollView {
            MonthReport(month: month)
                .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
        }
    }
}

private struct MonthReport: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    @Query private var rows: [Bill]
    @State private var picked: Date?
    let selectedMonth: Date

    init(month: Date) {
        selectedMonth = month
        _rows = Query(History.bills(inMonthOf: month))
    }

    private struct DayValue: Identifiable {
        var id: Date
        var cents: Int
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
        let sum = rows.reduce(0) { $0 + $1.cents }
        let parts = breakdown(rows)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(selectedMonth.sameMonth(.now) ? "本月支出" : selectedMonth.label("M月") + "支出").font(
                        .subheadline
                    ).foregroundStyle(Ink.sub)
                    Spacer()
                    Text("\(rows.count) 笔").font(.footnote.weight(.medium)).foregroundStyle(Ink.sub)
                }
                Text(state.masked ? "¥ ••••" : "¥ " + Money.string(sum))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.48)
                if !rows.isEmpty && !state.masked { dailyChart(rows) }
            }
            if parts.isEmpty {
                Empty(symbol: "chart.bar", title: "这个月还没有支出", text: "记下第一笔后，就能看到分类和趋势。")
            } else {
                Divider()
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

    @ViewBuilder private func dailyChart(_ rows: [Bill]) -> some View {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .month, for: selectedMonth)?.start ?? selectedMonth
        let count = cal.range(of: .day, in: .month, for: start)?.count ?? 30
        let byDay = SpendingCalendar.dailyTotals(rows)
        let daily = (0..<count).map { i in
            let date = start.addingDays(i)
            return DayValue(id: date, cents: byDay[date] ?? 0)
        }
        let focus = picked ?? daily.max(by: { $0.cents < $1.cents })?.id ?? start
        let value = daily.first(where: { $0.id.sameDay(focus) })
        HStack {
            Text(focus.label("M月d日") + (picked == nil ? "支出最高" : "支出")).font(.footnote.weight(.medium))
                .accessibilityIdentifier("reportDayFocus")
            Spacer()
            Text("¥" + Money.string(value?.cents ?? 0)).font(.footnote.bold().monospacedDigit())
        }.foregroundStyle(palette.accent).padding(.top, 6)
        Chart(daily) { point in
            BarMark(x: .value("日期", point.id, unit: .day), y: .value("元", Double(point.cents) / 100))
                .foregroundStyle(point.id.sameDay(focus) ? palette.accent : palette.accent.opacity(0.52))
                .cornerRadius(3).accessibilityLabel(point.id.label("M月d日")).accessibilityValue(
                    Money.string(point.cents) + " 元")
        }
        .chartXSelection(value: $picked)
        .chartGesture { proxy in
            // Taps inspect a day. Horizontal pans belong to the entire month page.
            SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
        }
        .chartXAxis {
            AxisMarks(values: [0, 6, 13, 20, 27].map { start.addingDays($0) }) { value in
                if let date = value.as(Date.self) {
                    AxisValueLabel { Text(date.label("d日")).foregroundStyle(Ink.sub) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                AxisValueLabel()
            }
        }.frame(height: 144)
        DisclosureGroup("每日明细") {
            VStack(spacing: 0) {
                ForEach(daily.filter { $0.cents > 0 }) { item in
                    Button {
                        state.day = item.id
                        state.tab = .ledger
                    } label: {
                        HStack {
                            Text(item.id.label("M月d日 EEE"))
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

struct Browse: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Bill.occurredAt, order: .reverse) private var bills: [Bill]
    @State private var term = ""
    @State private var edit: Bill?
    var category: Category?
    var ids: Set<UUID>?
    var body: some View {
        let search = BillSearch(term)
        let filtered = bills.filter { bill in
            (ids?.contains(bill.id) ?? true) && (category == nil || category == bill.category)
                && search.matches(bill)
        }
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.sub)
                        TextField("商户、类别、地点或金额", text: $term).submitLabel(.search)
                            .accessibilityLabel("搜索账单")
                        if !term.isEmpty {
                            Button {
                                term = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }.accessibilityLabel("清除搜索")
                        }
                    }.frame(minHeight: 46).padding(.horizontal, 14).panel(0)
                    if filtered.isEmpty {
                        Empty(symbol: "magnifyingglass", title: "没有找到账单", text: "试试其他关键词，或换个日期。")
                    } else {
                        Text("共 \(filtered.count) 笔").font(.footnote).foregroundStyle(Ink.sub).frame(
                            maxWidth: .infinity, alignment: .leading)
                        BillList(items: filtered, showDate: true, open: { edit = $0 })
                    }
                }.screenMargins()
            }.scrollDismissesKeyboard(.interactively)
                .sheetStyle().navigationTitle(category.map { $0.rawValue + "明细" } ?? "搜索账单")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                .sheet(item: $edit) { bill in NavigationStack { ExpenseForm(initial: bill.draft, editing: bill) } }
        }
    }
}

private struct ReportHeader: View {
    @Environment(\.ledgerPalette) private var palette
    @Binding var month: Date
    let previous: Date?
    let next: Date?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                title.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                navigation.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 6) {
                title
                navigation.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var title: some View {
        HStack(spacing: 10) {
            Text("统计").font(.title.bold()).accessibilityAddTraits(.isHeader)
            if !month.sameMonth(.now) {
                Button("回到当月") { month = .now }
                    .font(.subheadline.weight(.medium)).foregroundStyle(palette.accent)
                    .frame(minHeight: 44)
            } else {
                DemoTag()
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            IconButton("上个月", "chevron.left") {
                if let previous { month = previous }
            }
            .disabled(previous == nil).opacity(previous == nil ? 0.3 : 1)
            .accessibilityHint("上一个有账单的月份")
            ReportMonthButton(month: $month)
            IconButton("下个月", "chevron.right") {
                if let next { month = next }
            }
            .disabled(next == nil).opacity(next == nil ? 0.3 : 1)
            .accessibilityHint("下一个有账单的月份")
        }
    }
}

private struct ReportMonthButton: View {
    @Binding var month: Date
    @State private var expanded = false

    var body: some View {
        Button {
            expanded = true
        } label: {
            HStack(spacing: 5) {
                Text(month.label("yyyy年M月")).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.down").font(.caption.bold())
            }.font(.subheadline.bold()).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(Press()).accessibilityIdentifier("reportMonth")
        .accessibilityHint("选择有账单的月份")
        .popover(isPresented: $expanded, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            ReportMonthPicker(selection: $month)
                .presentationCompactAdaptation(.popover)
        }
    }
}

private struct ReportMonthPicker: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: Date
    @Query(SpendingCalendar.reportDates()) private var bills: [Bill]
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 46
    @ScaledMetric(relativeTo: .body) private var menuWidth: CGFloat = 182

    var body: some View {
        let months = SpendingCalendar.recordedMonths(bills)
        let height = max(44, rowHeight)
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if months.isEmpty {
                        Text("暂无账单").foregroundStyle(Ink.sub).frame(height: height)
                    }
                    ForEach(months, id: \.self) { month in
                        let selected = month.sameMonth(selection)
                        Button {
                            if !selected { selection = month }
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Text(month.label("yyyy年M月")).lineLimit(1).minimumScaleFactor(0.72)
                                Spacer(minLength: 0)
                                if selected {
                                    Image(systemName: "checkmark").font(.subheadline.bold()).accessibilityHidden(
                                        true)
                                }
                            }
                            .font(.body.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? palette.accent : Ink.main)
                            .padding(.horizontal, 14).frame(height: height)
                            .background(
                                selected ? palette.accent.opacity(0.09) : .clear,
                                in: RoundedRectangle(cornerRadius: 14)
                            )
                            .contentShape(Rectangle())
                        }.buttonStyle(Press()).accessibilityAddTraits(selected ? .isSelected : [])
                            .id(month)
                    }
                }.padding(7)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(
                width: min(max(174, menuWidth), 290),
                height: min(350, CGFloat(max(1, months.count)) * height + 14)
            )
            .onAppear {
                if let month = months.first(where: { $0.sameMonth(selection) }) {
                    reader.scrollTo(month, anchor: .center)
                }
            }
        }
    }
}
