import SwiftData
import SwiftUI

struct Report: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var period = ReportPeriod.month
    @State private var month = Date()
    @State private var year = Date()
    @State private var switching = false

    var body: some View {
        ReportPager(period: period, selection: period == .month ? $month : $year, switchPage: switchPage)
            .frame(maxWidth: 680)
            .allowsHitTesting(!switching)
    }

    private func switchPage(to destination: ReportPeriod, month detail: Date?) {
        guard !switching, destination != period else { return }
        if destination == .year {
            year = month
        } else if let detail {
            month = detail
        } else if !period.contains(month, in: year) {
            // A year chosen by swiping or in the picker carries a month with records.
            month = year
        }
        switching = true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.36)) {
            period = destination
        } completion: {
            switching = false
        }
    }
}

extension ReportPeriod {
    fileprivate var other: Self { self == .month ? .year : .month }
    fileprivate var titleFormat: String { self == .month ? "yyyy年M月" : "yyyy年" }
    fileprivate var returnLabel: String { self == .month ? "本月" : "本年" }
    fileprivate var switchLabel: String { self == .month ? "年视图" : "月视图" }

    fileprivate func pulledPastEdge(_ geometry: ScrollGeometry) -> Bool {
        let top = -geometry.contentInsets.top
        let bottom = max(
            top, geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height)
        let pull = self == .month ? geometry.contentOffset.y - bottom : top - geometry.contentOffset.y
        // The scroll view rubber-bands at roughly half the finger's travel.
        return pull >= 40
    }
}

private struct ReportPager: View {
    @Query private var earlier: [Bill]
    @Query private var later: [Bill]
    @Binding private var selection: Date
    let period: ReportPeriod
    let switchPage: (ReportPeriod, Date?) -> Void

    init(period: ReportPeriod, selection: Binding<Date>, switchPage: @escaping (ReportPeriod, Date?) -> Void) {
        self.period = period
        self.switchPage = switchPage
        _selection = selection
        _earlier = Query(SpendingCalendar.nearestBill(to: selection.wrappedValue, earlier: true, period: period))
        _later = Query(SpendingCalendar.nearestBill(to: selection.wrappedValue, earlier: false, period: period))
    }

    var body: some View {
        let previous = earlier.first?.occurredAt
        let next = later.first?.occurredAt
        HorizontalDatePages(
            selection: $selection, previous: previous, next: next, verticalPage: period == .month ? .top : .bottom
        ) {
            ReportHeader(period: period, selection: $selection, previous: previous, next: next) {
                switchPage(period.other, nil)
            }
            .pageHeadingMargins()
        } page: { date, active in
            ScrollView {
                ReportContent(period: period, date: date) { switchPage(.month, $0) }
                    .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 24)
            }
            .scrollBounceBehavior(.always, axes: .vertical)
            .onScrollPhaseChange { old, phase, context in
                // Only the user's pull can turn a page. Ignore momentum and layout changes.
                guard active, old == .interacting, phase == .decelerating || phase == .idle,
                    period.pulledPastEdge(context.geometry)
                else { return }
                switchPage(period.other, nil)
            }
        }
    }
}

private struct BillSearchField: View {
    @State private var input = ""
    @Binding var term: String
    var focus: FocusState<Bool>.Binding
    let largeLedger: Bool

    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.sub)
            TextField("商户、类别、地点或金额", text: $input).submitLabel(.search).focused(focus)
                .accessibilityLabel("搜索账单")
                .onSubmit { term = input }
            if !input.isEmpty {
                Button {
                    input = ""
                    term = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("清除搜索")
            }
        }.frame(minHeight: 46).padding(.horizontal, 14).panel(0)
            .task(id: input) {
                guard input != term else { return }
                // Coalesce rapid keystrokes before scanning a large history. Clearing and submitting are immediate.
                if largeLedger && !input.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                if !Task.isCancelled && term != input { term = input }
            }
    }
}

struct Browse: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Bill.occurredAt, order: .reverse) private var bills: [Bill]
    @State private var term = ""
    @FocusState private var searching: Bool
    @State private var edit: Bill?
    @State private var destination: (day: Date, billID: UUID)?
    var category: Category?
    var ids: Set<UUID>?
    var body: some View {
        let search = BillSearch(term)
        let filtered =
            term.isEmpty && ids == nil && category == nil
            ? bills
            : bills.filter { bill in
                (ids?.contains(bill.id) ?? true) && (category == nil || category == bill.category)
                    && search.matches(bill)
            }
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    BillSearchField(term: $term, focus: $searching, largeLedger: bills.count > 150)
                    if filtered.isEmpty {
                        Empty(symbol: "magnifyingglass", title: "没有找到账单", text: "试试其他关键词，或换个日期。")
                    } else {
                        Text("共 \(filtered.count) 笔").font(.footnote).foregroundStyle(Ink.sub).frame(
                            maxWidth: .infinity, alignment: .leading)
                        BillList(items: filtered, showDate: true) { bill in
                            searching = false
                            edit = bill
                        }
                    }
                }.screenMargins()
            }.scrollDismissesKeyboard(.interactively)
                .sheetStyle().navigationTitle(category.map { $0.rawValue + "明细" } ?? "搜索账单")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                .sheet(item: $edit, onDismiss: showDestination) { bill in
                    NavigationStack {
                        ExpenseForm(initial: bill.draft, editing: bill) {
                            destination = (bill.occurredAt, bill.id)
                            edit = nil
                        }
                    }
                }
        }
    }

    // Wait for the editor to close before dismissing the search or category sheet.
    private func showDestination() {
        guard let destination else { return }
        self.destination = nil
        state.day = destination.day
        state.billToReveal = destination.billID
        state.tab = .ledger
        dismiss()
    }
}

private struct ReportHeader: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 30
    @State private var expanded = false
    let period: ReportPeriod
    @Binding var selection: Date
    let previous: Date?
    let next: Date?
    let switchPage: () -> Void

    var body: some View {
        let current = period.contains(.now, in: selection)
        let layout =
            textSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button {
                expanded = true
            } label: {
                ViewThatFits(in: .horizontal) {
                    dateTitle(size: titleSize)
                    dateTitle(size: titleSize * 0.82)
                    dateTitle(size: titleSize * 0.65)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(Press())
            .accessibilityLabel(selection.label(period.titleFormat))
            .accessibilityIdentifier(period == .month ? "reportMonth" : "reportYear")
            .accessibilityHint(period == .month ? "选择有账单的月份" : "选择有账单的年份")
            .accessibilityActions {
                if let previous {
                    Button(period == .month ? "上个月" : "上一年") { selection = previous }
                }
                if let next {
                    Button(period == .month ? "下个月" : "下一年") { selection = next }
                }
            }
            .popover(isPresented: $expanded, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                ReportPeriodPicker(period: period, selection: $selection)
                    .presentationCompactAdaptation(.popover)
            }
            HStack(spacing: 10) {
                ZStack(alignment: .trailing) {
                    if current {
                        DemoTag().frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Button {
                            selection = .now
                        } label: {
                            HStack(spacing: 0) {
                                Text("本")
                                periodGlyph(period)
                            }
                            .fixedSize().frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel(period.returnLabel)
                        .transition(.opacity)
                    }
                }
                .frame(minWidth: 44, maxWidth: .infinity, alignment: .trailing)
                Button(action: switchPage) {
                    HStack(spacing: 0) {
                        periodGlyph(period.other)
                        Text("视图")
                    }
                    .fixedSize()
                    .padding(.horizontal, 14).frame(minHeight: 34)
                    .background(palette.chip, in: Capsule())
                    .frame(minHeight: 44)
                }
                .buttonStyle(Press())
                .accessibilityLabel(period.switchLabel)
                .accessibilityHint(period == .month ? "也可以在月报底部上滑" : "也可以在年报顶部下滑")
            }
            .font(.subheadline.bold()).foregroundStyle(palette.accent)
            .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 18).onEnded { drag in
                let dy = drag.translation.height
                guard abs(dy) > abs(drag.translation.width) * 1.45 else { return }
                if period == .month ? dy < -80 : dy > 80 { switchPage() }
            })
    }

    private func dateTitle(size: CGFloat) -> some View {
        // Reserve the full title width so that neither the year nor the buttons resize as the month folds.
        let monthly = period == .month
        return HStack(spacing: 0) {
            Text(selection.label("yyyy年"))
            Text(selection.label("M月"))
                .mask { Rectangle().scaleEffect(x: monthly ? 1 : 0, anchor: .leading) }
                .opacity(monthly ? 1 : 0)
                .padding(.trailing, 22)
                .overlay(alignment: monthly ? .trailing : .leading) {
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold))
                        .frame(width: 14).padding(.leading, 8)
                }
        }
        .font(.system(size: size, weight: .bold)).monospacedDigit().fixedSize()
    }

    private func periodGlyph(_ value: ReportPeriod) -> some View {
        ZStack {
            Text("年").opacity(value == .year ? 1 : 0)
            Text("月").opacity(value == .month ? 1 : 0)
        }
    }
}

private struct ReportPeriodPicker: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    let period: ReportPeriod
    @Binding var selection: Date
    @Query(SpendingCalendar.reportDates()) private var bills: [Bill]
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 46
    @ScaledMetric(relativeTo: .body) private var menuWidth: CGFloat = 182

    var body: some View {
        let dates = SpendingCalendar.recordedPeriods(bills, period: period)
        let height = max(44, rowHeight)
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if dates.isEmpty {
                        Text("暂无账单").foregroundStyle(Ink.sub).frame(height: height)
                    }
                    ForEach(dates, id: \.start) { entry in
                        let date = entry.start
                        let selected = period.contains(selection, in: date)
                        Button {
                            if !selected { selection = entry.selection }
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Text(date.label(period.titleFormat)).lineLimit(1).minimumScaleFactor(0.72)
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
                            .id(date)
                    }
                }.padding(7)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(
                width: min(max(174, menuWidth), 290),
                height: min(350, CGFloat(max(1, dates.count)) * height + 14)
            )
            .onAppear {
                reader.scrollTo(period.start(of: selection), anchor: .center)
            }
        }
    }
}
