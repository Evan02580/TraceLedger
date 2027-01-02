import SwiftData
import SwiftUI

struct Daybook: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var textSize
    @Query private var bills: [Bill]
    @State private var slide = JournalSlide()
    @State private var filter: Category?

    init(day: Date) {
        _bills = Query(History.bills(inMonthOf: day))
    }

    var body: some View {
        ScrollViewReader { reader in
            journal
                .onChange(of: state.billToReveal, initial: true) { _, id in
                    if id != nil { filter = nil }
                }
                .onChange(of: filter == nil ? state.billToReveal : nil, initial: true) { _, id in
                    guard let id else { return }
                    reader.scrollTo(id)
                    state.billToReveal = nil
                }
        }
    }

    private var journal: some View {
        let day = state.day
        let summary = JournalBills(month: bills, day: day)
        let items = summary.items
        let visible = filter.map { category in items.filter { $0.category == category } } ?? items
        return JournalPage(day: day, slide: slide) {
            IconButton("搜索账单", "magnifyingglass") { state.open(.search) }
        } content: {
            TotalCard(
                day: day, total: summary.total, month: summary.monthTotal, count: items.count, slide: slide)
            PendingReceiptsRow()
            Group {
                let header =
                    textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
                header {
                    Text("账单明细").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    if !textSize.isAccessibilitySize { Spacer() }
                    Menu {
                        Picker("类别", selection: $filter) {
                            Text("全部类别").tag(nil as Category?)
                            ForEach(Category.allCases) { c in
                                Label(c.rawValue, systemImage: c.icon).tag(Optional(c))
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(filter?.rawValue ?? "全部类别")
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }
                        .font(.subheadline).foregroundStyle(filter == nil ? Ink.sub : palette.accent)
                        .frame(minHeight: 44)
                    }
                    .opacity(items.isEmpty ? 0 : 1)
                    .disabled(items.isEmpty)
                    .accessibilityHidden(items.isEmpty)
                }.frame(minHeight: 44).padding(.top, 8)
            }
            SlidingJournalRows(slide: slide, day: day) { date, isCurrent in
                if isCurrent || day.sameMonth(date) {
                    BillDayRows(
                        day: date, items: isCurrent ? visible : summary.neighbors(on: date),
                        filtered: isCurrent && filter != nil && !items.isEmpty, showImport: bills.isEmpty
                    ) { filter = nil }
                } else {
                    AdjacentMonthRows(day: date)
                }
            }
        }
        .onChange(of: state.day) { _, _ in filter = nil }
        .onChange(of: items.isEmpty) { _, empty in
            if empty { filter = nil }
        }
    }
}

/// The month query already contains the day's rows in display order. Keep the two
/// possible previews in the same pass, without subscribing to another query per page.
struct JournalBills {
    private(set) var items = [Bill]()
    private(set) var total = 0
    private(set) var monthTotal = 0
    private let start: Date
    private var previous = [Bill]()
    private var next = [Bill]()

    init(month: [Bill], day: Date) {
        start = Calendar.current.startOfDay(for: day)
        let first = start.addingDays(-1)
        let end = start.addingDays(1)
        let last = start.addingDays(2)
        for bill in month {
            let cents = bill.cents
            monthTotal += cents
            let time = bill.occurredAt
            guard time >= first, time < last else { continue }
            if time < start {
                previous.append(bill)
            } else if time >= end {
                next.append(bill)
            } else {
                items.append(bill)
                total += cents
            }
        }
    }

    func neighbors(on day: Date) -> [Bill] { day < start ? previous : next }
}

private struct AdjacentMonthRows: View {
    @Query private var items: [Bill]
    let day: Date

    init(day: Date) {
        self.day = day
        _items = Query(History.bills(on: day))
    }

    var body: some View {
        BillDayRows(day: day, items: items, filtered: false, showImport: false) {}
    }
}

private struct BillDayRows: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var textSize
    let day: Date
    let items: [Bill]
    let filtered: Bool
    let showImport: Bool
    let clearFilter: () -> Void

    var body: some View {
        if items.isEmpty {
            VStack(spacing: 0) {
                Text(filtered ? "当天没有这类消费" : (day.sameDay(.now) ? "今天还没有账单" : "当天没有账单"))
                    .font(.body).foregroundStyle(Ink.sub)
                if filtered {
                    Button("查看全部类别", action: clearFilter).frame(minHeight: 44)
                } else {
                    let actions =
                        textSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 18))
                    actions {
                        if showImport && day.sameDay(.now) {
                            Button("导入已有记录") { state.open(.transfer) }
                                .frame(minHeight: 44).accessibilityHint("导入账单和位置")
                        }
                        Button("立刻记一笔") { state.open(.manual) }.frame(minHeight: 44)
                    }
                }
            }.font(.subheadline).foregroundStyle(palette.accent)
                .frame(maxWidth: .infinity).padding(.vertical, 48)
        } else {
            BillList(items: items, grouped: false)
        }

    }
}

private struct PendingReceiptsRow: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Query(sort: \PendingReceipt.received, order: .reverse) private var items: [PendingReceipt]

    var body: some View {
        if let item = items.first {
            Group {
                if items.count == 1 {
                    Button {
                        state.open(.review(item))
                    } label: {
                        HStack {
                            title
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("pendingReceipt")
                } else {
                    DisclosureGroup {
                        ForEach(items) { item in
                            Divider()
                            Button {
                                state.open(.review(item))
                            } label: {
                                HStack {
                                    let name = item.draft.product.trimmed
                                    Text(name.isEmpty ? "未识别商户" : name).lineLimit(1)
                                    Spacer()
                                    Text(item.received.label("M月d日 HH:mm"))
                                        .font(.footnote).foregroundStyle(Ink.sub)
                                    Image(systemName: "chevron.right").font(.caption.bold())
                                }.frame(minHeight: 46).contentShape(Rectangle())
                            }
                        }
                    } label: {
                        title.frame(minHeight: 48)
                    }
                }
            }
            .font(.subheadline).foregroundStyle(palette.accent)
            .buttonStyle(Press()).padding(.horizontal, 14)
            .background(palette.panel, in: RoundedRectangle(cornerRadius: 14))
            .padding(.top, 10)
        }
    }

    private var title: some View {
        Label("\(items.count) 笔账单待确认", systemImage: "tray").fontWeight(.medium)
    }
}

struct TotalCard: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var widthClass
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 40
    let day: Date
    let total: Int
    let month: Int
    let count: Int
    var slide: JournalSlide?
    var editingCover = false
    var preview: CoverChoice? = nil

    var body: some View {
        let today = Calendar.current.isDateInToday(day)
        let cover = editingCover ? preview : state.covers.choice
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(today ? "今日支出" : "当日支出").font(.subheadline.weight(.medium))
                Button {
                    state.masked.toggle()
                } label: {
                    Image(systemName: state.masked ? "eye.slash" : "eye").dynamicTypeSize(
                        ...DynamicTypeSize.xxLarge
                    )
                    .font(.subheadline.weight(.medium)).frame(width: 44, height: 44)
                }.accessibilityLabel(state.masked ? "显示金额" : "隐藏金额")
            }.foregroundStyle(Ink.main.opacity(0.83))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("¥").font(.system(size: size * 0.61, weight: .semibold, design: .rounded))
                Text(state.masked ? "••••" : Money.string(total))
                    .font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
                    .tracking(-1.4)
            }.lineLimit(1).minimumScaleFactor(0.45)
                .frame(maxWidth: type >= .xxLarge ? .infinity : 216, alignment: .leading)
                .accessibilityElement(children: .combine)
                .modifier(JournalAmountFade(slide: slide))
            let summary =
                type >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7)) : AnyLayout(HStackLayout(spacing: 9))
            summary {
                Text("\(count) 笔").fixedSize()
                if type < .xxLarge { Capsule().fill(Ink.sub.opacity(0.5)).frame(width: 1, height: 12) }
                Text(
                    (Calendar.current.isDate(day, equalTo: .now, toGranularity: .month) ? "本月" : day.label("M月"))
                        + " ¥" + (state.masked ? "••••" : Money.string(month)))
            }.font(.footnote.weight(.medium)).foregroundStyle(Ink.main.opacity(0.85))
                .padding(.top, 5).monospacedDigit().modifier(JournalAmountFade(slide: slide))
                .padding(.trailing, editingCover || type >= .xxLarge ? 0 : 96)
            if !editingCover && type >= .xxLarge {
                addBill.frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 8)
            }
        }
        .padding(.horizontal, 18).padding(.top, 2).padding(.bottom, 20)
        .frame(maxWidth: .infinity, minHeight: widthClass == .regular ? 176 : 138, alignment: .topLeading)
        .background {
            if let cover { PhotoBackdrop(choice: cover) } else if type < .xxLarge { River() } else { palette.chip }
        }
        .overlay(alignment: .topTrailing) {
            if !editingCover {
                Button {
                    state.open(.cover)
                } label: {
                    Image(systemName: "photo").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Ink.main).frame(width: 29, height: 29).background(
                            .regularMaterial, in: Circle()
                        )
                        .padding(8)
                        .contentShape(Rectangle())
                }.buttonStyle(Press()).accessibilityLabel("更换账本封面")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !editingCover && type < .xxLarge {
                addBill.padding(.trailing, 12).padding(.bottom, 8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var addBill: some View {
        JournalAddButton(title: "记一笔") { state.open(.manual) }
            .accessibilityIdentifier("manual")
    }
}

struct BillList: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    let items: [Bill]
    var grouped = true
    var showDate = false
    var open: ((Bill) -> Void)?
    var body: some View {
        if grouped {
            list.billListSwipes(rows: items.map(\.id)) { id in
                if let bill = items.first(where: { $0.id == id }) { state.deleteRecord(bill) }
            }
        } else {
            list
        }
    }
    private var list: some View {
        // A short day's list should be available to VoiceOver immediately after switching days.
        // Keep search results virtualized without nesting lazy stacks.
        Group {
            if items.count <= 30 {
                VStack(spacing: 0) { rows }
            } else {
                LazyVStack(spacing: 0) { rows }
            }
        }.padding(.horizontal, grouped ? 15 : 0)
            .background(grouped ? palette.panel : .clear, in: RoundedRectangle(cornerRadius: 18))
    }

    private var rows: some View {
        ForEach(items) { bill in
            let label = BillRow(bill: bill, showDate: showDate)
            let spoken = Text(spokenDescription(bill))
            Group {
                if grouped {
                    Button {
                        if let open { open(bill) } else { state.open(.edit(bill)) }
                    } label: {
                        label
                    }.buttonStyle(Press())
                        .accessibilityLabel(spoken).accessibilityHint("编辑账单")
                        .swipeToDeleteRow(bill.id)
                } else {
                    RecordMenuButton(open: { state.open(.edit(bill)) }, remove: { state.deleteRecord(bill) }) {
                        label
                    }.accessibilityLabel(spoken).accessibilityHint("轻点编辑，长按删除")
                }
            }
            .overlay(alignment: .bottom) {
                if bill.id != items.last?.id {
                    Divider().padding(.leading, 51)
                }
            }
        }
    }

    private func spokenDescription(_ bill: Bill) -> String {
        var parts = [bill.product, bill.occurredAt.label(showDate ? "M月d日 HH:mm" : "HH:mm"), bill.kind]
        if let place = bill.visit {
            parts.append((place.candidate ? "候选地点 " : "") + place.place.displayName)
        }
        parts.append(state.masked ? "金额已隐藏" : "¥" + Money.string(bill.cents))
        return parts.joined(separator: "，")
    }
}

struct BillRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var size
    let bill: Bill
    let showDate: Bool
    var body: some View {
        let layout =
            size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        HStack(spacing: 13) {
            CategoryIcon(category: bill.category, product: bill.product)
            layout {
                VStack(alignment: .leading, spacing: 6) {
                    Text(bill.product).font(.body.weight(.medium)).lineLimit(1).truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 4) {
                        Text(bill.occurredAt.label(showDate ? "M/d HH:mm" : "HH:mm")).monospacedDigit().lineLimit(1)
                            .layoutPriority(1)
                        if let spot = bill.visit {
                            Label(
                                (spot.candidate ? "候选 · " : "") + spot.place.displayName,
                                systemImage: "mappin.and.ellipse"
                            ).lineLimit(1).truncationMode(.tail)
                        }
                    }.font(.caption).foregroundStyle(Ink.sub).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 5) {
                    Text(state.masked ? "¥••••" : "¥" + Money.string(bill.cents))
                        .font(.body.weight(.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65)
                    Text(bill.kind).font(.caption).foregroundStyle(Ink.sub)
                }.layoutPriority(1)
            }
        }.padding(.vertical, 10).frame(minHeight: 66).contentShape(Rectangle()).accessibilityElement(
            children: .combine)
    }
}
