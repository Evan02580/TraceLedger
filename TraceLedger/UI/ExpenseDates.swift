import SwiftData
import SwiftUI

struct JournalPage<Actions: View, Content: View>: View {
    let day: Date
    let slide: JournalSlide
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            JournalHeader(day: day, slide: slide, actions: actions)
                .pageHeadingMargins()
                .swipeRegion(.heading)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    JournalWeeks(day: day, slide: slide)
                        .swipeRegion(.week).padding(.bottom, 12)
                    content()
                }.screenMargins(top: 0)
            }
        }
    }
}

private struct JournalHeader<Actions: View>: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 30
    let day: Date
    let slide: JournalSlide
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        let layout =
            textSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button {
                state.open(.calendar)
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        RollingDate(day: day, slide: slide).font(.system(size: titleSize, weight: .bold))
                        RollingDate(day: day, slide: slide).font(.system(size: titleSize * 0.72, weight: .bold))
                    }
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold))
                }.frame(minHeight: 44)
            }
            .accessibilityLabel("\(day.label("yyyy年M月d日 EEEE"))，选择日期")
            .buttonStyle(Press())
            HStack(spacing: 2) {
                if Calendar.current.isDateInToday(day) || textSize >= .xxLarge { DemoTag() }
                Spacer(minLength: 0)
                if state.journalWeekOffset != 0 {
                    Button(day.sameDay(.now) ? "今天" : "返回") { state.journalWeekOffset = 0 }
                        .font(.subheadline.bold()).foregroundStyle(palette.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityHint("回到选中日期所在的周")
                } else if !Calendar.current.isDateInToday(day) {
                    Button("今天") { state.day = Date() }
                        .font(.subheadline.bold()).foregroundStyle(palette.accent).frame(
                            minWidth: 44, minHeight: 44)
                }
                actions()
            }
        }.padding(.bottom, 9)
    }
}

private struct RollingDate: View {
    let day: Date
    let slide: JournalSlide

    var body: some View {
        let calendar = Calendar(identifier: .gregorian)
        let destination = day.addingDays(slide.dayStep)
        HStack(spacing: 0) {
            number(calendar.component(.month, from: day), calendar.component(.month, from: destination))
            Text("月")
            number(calendar.component(.day, from: day), calendar.component(.day, from: destination))
            Text("日")
        }.monospacedDigit().fixedSize()
    }

    @ViewBuilder private func number(_ from: Int, _ to: Int) -> some View {
        digit(from < 10 ? "" : String(from / 10), to < 10 ? "" : String(to / 10))
        digit(String(from % 10), String(to % 10))
    }

    @ViewBuilder private func digit(_ from: String, _ to: String) -> some View {
        if from == to {
            Text(from)
        } else {
            // Use the direction of travel even for a carry, a borrow, or a rollover into January.
            DigitRoll(direction: CGFloat(slide.dayStep), animatableData: slide.dayProgress) {
                Text(from)
                Text(to)
            }.clipped()
        }
    }
}

/// A missing tens digit has zero width. Interpolating it moves the units and suffix along with the roll.
private struct DigitRoll: Layout {
    let direction: CGFloat
    var animatableData: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let from = subviews[0].sizeThatFits(.unspecified)
        let to = subviews[1].sizeThatFits(.unspecified)
        return CGSize(
            width: from.width + (to.width - from.width) * animatableData,
            height: max(from.height, to.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for index in subviews.indices {
            let offset = (CGFloat(index) - animatableData) * direction * bounds.height
            subviews[index].place(
                at: CGPoint(x: bounds.midX, y: bounds.midY + offset), anchor: .center,
                proposal: .unspecified)
        }
    }
}

private struct JournalWeeks: View {
    @Environment(AppState.self) private var state
    let day: Date
    let slide: JournalSlide

    var body: some View {
        let monday = state.journalWeekStart
        let destination = day.addingDays(slide.dayStep)
        let next =
            slide.browsingWeek
            ? monday.addingDays(slide.step) : Calendar.current.startOfDay(for: destination.week[0])
        let moving = slide.step != 0 && next != monday
        // Join Sunday and Monday without the gap between the two lists so the mask stays continuous.
        let width = slide.browsingWeek ? slide.width : slide.width - JournalSlide.pageSpacing
        let offset = moving && slide.width > 0 ? slide.translation * width / slide.width : 0
        ZStack {
            WeekStrip(monday: monday, selection: day, slide: slide)
                .id(monday)
                .offset(x: offset)
            if moving {
                WeekStrip(monday: next, selection: destination, slide: slide, incoming: true)
                    .id(next)
                    .offset(x: offset + (slide.step > 0 ? width : -width))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .clipped()
        .allowsHitTesting(!slide.settling)
    }
}

private struct WeekStrip: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Query private var bills: [Bill]
    @State private var tap: (from: Int, id: UUID)?
    let dates: [Date]
    let selected: Int?
    let slide: JournalSlide
    let incoming: Bool

    init(monday: Date, selection: Date, slide: JournalSlide, incoming: Bool = false) {
        let week = monday.week
        dates = week
        selected = week.firstIndex { $0.sameDay(selection) }
        self.slide = slide
        self.incoming = incoming
        _bills = Query(History.bills(from: monday, until: monday.addingDays(7)))
    }

    private func drop(in column: Int) -> WeekDrop? {
        guard let selected else { return nil }
        let step = slide.dayStep
        guard step != 0, state.journalWeekOffset == 0 else {
            return WeekDrop(from: tap?.from ?? selected, to: selected, column: column)
        }
        let start = incoming ? selected - step : selected
        return WeekDrop(from: start, to: start + step, column: column, slide: slide)
    }

    var body: some View {
        let amounts = SpendingCalendar.dailyTotals(bills)
        HStack(spacing: 0) {
            ForEach(dates.indices, id: \.self) { index in
                let date = dates[index]
                ExpenseDate(
                    date: date, selected: index == selected, showWeekday: true,
                    cents: amounts[date], drop: drop(in: index)
                ) {
                    if let selected, selected != index { tap = (selected, UUID()) }
                    state.day = date
                }
                .accessibilityIdentifier("journalWeek-" + date.label("yyyy-MM-dd"))
                .accessibilityAction(named: "上一周") { state.journalWeekOffset -= 1 }
                .accessibilityAction(named: "下一周") { state.journalWeekOffset += 1 }
            }
        }
        // The tabs share a selection. Only a tap on this strip should start its own animation.
        .animation(reduce ? nil : .smooth(duration: 0.34), value: tap?.id)
        .transaction(value: selected) { $0.animation = nil }
    }
}

/// Every date paints the same moving mask in local coordinates. The number stays legible
/// where the droplet crosses it, even when a tap jumps over intermediate days.
private struct WeekDrop: View {
    let from: Int
    let to: Int
    let column: Int
    var slide: JournalSlide?

    var body: some View {
        // Only invalidate the masks during a drag, not the seven labels and the spending totals.
        let progress = slide?.dayProgress ?? 1
        WeekDropShape(
            from: from, to: to, column: column, animatableData: CGFloat(from) + CGFloat(to - from) * progress)
    }
}

private struct WeekDropShape: Shape {
    let from: Int
    let to: Int
    let column: Int
    var animatableData: CGFloat

    func path(in rect: CGRect) -> Path {
        let progress = (animatableData - CGFloat(from)) / CGFloat(to == from ? 1 : to - from)
        let stretch = sin(.pi * min(1, max(0, progress)))
        let radius = min(rect.width, rect.height) / 2
        let direction: CGFloat = to >= from ? 1 : -1
        let x = rect.midX + (animatableData - CGFloat(column)) * rect.width + direction * stretch * radius * 0.5
        let tail = 1 + stretch * 1.12
        func point(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            CGPoint(x: x + dx * direction * radius, y: rect.midY + dy * radius * (1 - 0.1 * stretch))
        }
        var path = Path()
        let k: CGFloat = 0.552285
        path.move(to: point(0, -1))
        path.addCurve(to: point(1, 0), control1: point(k, -1), control2: point(1, -k))
        path.addCurve(to: point(0, 1), control1: point(1, k), control2: point(k, 1))
        path.addCurve(
            to: point(-tail, 0), control1: point(-k * tail, 1), control2: point(-tail, k * (1 - 0.6 * stretch)))
        path.addCurve(
            to: point(0, -1), control1: point(-tail, -k * (1 - 0.6 * stretch)), control2: point(-k * tail, -1))
        path.closeSubpath()
        return path
    }
}

private struct ExpenseDate: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    let date: Date
    let selected: Bool
    let showWeekday: Bool
    let cents: Int?
    var drop: WeekDrop? = nil
    let action: () -> Void

    private var amount: String {
        guard let cents else { return "—" }
        if state.masked { return "•••" }
        if cents >= 1_000_000 {
            let useYi = cents >= 10_000_000_000
            let value = Double(cents) / (useYi ? 10_000_000_000 : 1_000_000)
            return "¥" + value.formatted(.number.precision(.fractionLength(0...2))) + (useYi ? "亿" : "万")
        }
        return "¥" + Money.string(cents, grouped: false)
    }

    private var spokenAmount: String {
        guard let cents else { return "没有账单" }
        return state.masked ? "金额已隐藏" : "支出 " + Money.string(cents) + " 元"
    }

    var body: some View {
        let today = Calendar.current.isDateInToday(date)
        Button(action: action) {
            VStack(spacing: 2) {
                if showWeekday {
                    Text(date.label("EEEEE")).font(.caption).foregroundStyle(selected ? palette.accent : Ink.sub)
                }
                let number = Text(date.label("d")).font(.body.weight(.semibold)).monospacedDigit()
                    .padding(3).frame(minWidth: 30, minHeight: 30)
                    .frame(maxWidth: .infinity)
                let fixedSelection = selected && !showWeekday
                number.foregroundStyle(fixedSelection ? palette.buttonLabel : today ? palette.accent : Ink.main)
                    .background(fixedSelection ? palette.button : today ? palette.chip : .clear, in: Circle())
                    .overlay {
                        if let drop {
                            number.foregroundStyle(palette.buttonLabel).background(palette.button)
                                .mask(drop).clipped().accessibilityHidden(true)
                        }
                    }
                Text(amount).font(.caption2.weight(.medium)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal, 2)
                    .foregroundStyle(cents == nil ? Ink.sub.opacity(0.55) : selected ? palette.accent : Ink.sub)
                    .frame(minWidth: 0, maxWidth: .infinity)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }.buttonStyle(Press())
            .accessibilityLabel(date.label("yyyy年M月d日 EEEE") + (today ? "，今天" : ""))
            .accessibilityValue(spokenAmount)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DayPicker: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State var selection: Date
    @State private var showingWheel = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            monthButton
                            Spacer(minLength: 0)
                            controls.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading) {
                            monthButton
                            controls
                        }
                    }
                    if showingWheel {
                        DatePicker("选择日期", selection: $selection, displayedComponents: [.date])
                            .datePickerStyle(.wheel).labelsHidden()
                    } else {
                        HorizontalDatePages(selection: $selection, previous: month(-1), next: month(1)) {
                            EmptyView()
                        } page: { date, _ in
                            VStack(spacing: 10) {
                                ExpenseMonthGrid(selection: date) { selection = $0 }
                            }
                        }
                    }
                }.panel(12).frame(maxWidth: 560).padding(16)
            }.sheetStyle().navigationTitle("选择日期")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            state.day = selection
                            dismiss()
                        }
                    }
                }
        }.presentationDetents([.height(560), .large])
    }

    private var monthButton: some View {
        Button {
            showingWheel.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(selection.label("yyyy年M月")).font(.headline)
                Image(systemName: showingWheel ? "chevron.up" : "chevron.down").font(.caption.bold())
                    .foregroundStyle(palette.accent)
            }.fixedSize(horizontal: true, vertical: false).frame(minHeight: 44)
        }.buttonStyle(Press()).accessibilityHint(showingWheel ? "查看当月日历" : "快速选择年月")
    }

    private var controls: some View {
        HStack(spacing: 2) {
            Button("回到今天") {
                state.day = .now
                dismiss()
            }.font(.subheadline.weight(.medium)).foregroundStyle(palette.accent)
                .frame(minHeight: 44)
            IconButton("上个月", "chevron.left", accent: true) { shift(-1) }
            IconButton("下个月", "chevron.right", accent: true) { shift(1) }
        }
    }

    private func month(_ offset: Int) -> Date? {
        Calendar.current.date(byAdding: .month, value: offset, to: selection)
    }

    private func shift(_ offset: Int) {
        if let date = month(offset) { selection = date }
    }
}

private struct ExpenseMonthGrid: View {
    @Environment(AppState.self) private var state
    let selection: Date
    let select: (Date) -> Void
    @Query private var bills: [Bill]

    init(selection: Date, select: @escaping (Date) -> Void) {
        self.selection = selection
        self.select = select
        _bills = Query(History.bills(inMonthOf: selection))
    }

    var body: some View {
        let amounts = SpendingCalendar.dailyTotals(bills)
        let cells = SpendingCalendar.monthCells(containing: selection)
        let selectedAmount = amounts[Calendar.current.startOfDay(for: selection)] ?? 0
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 6) {
            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { day in
                Text(day).font(.caption).foregroundStyle(Ink.sub)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge).accessibilityHidden(true)
            }
            ForEach(cells.indices, id: \.self) { index in
                if let date = cells[index] {
                    ExpenseDate(
                        date: date, selected: date.sameDay(selection), showWeekday: false, cents: amounts[date]
                    ) {
                        select(date)
                    }
                } else {
                    Color.clear.accessibilityHidden(true)
                }
            }
        }
        Divider()
        HStack {
            Text(selection.label("M月d日") + "支出").foregroundStyle(Ink.sub)
            Spacer()
            Text(state.masked ? "¥••••" : "¥" + Money.string(selectedAmount))
                .monospacedDigit().fontWeight(.semibold)
        }.font(.subheadline)
    }
}
