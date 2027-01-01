import SwiftData
import SwiftUI

struct DayReview: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Editor?

    private enum Editor: Identifiable {
        case bill(Bill)
        case visit(UUID)

        var id: UUID {
            switch self {
            case .bill(let bill): bill.id
            case .visit(let id): id
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    HStack {
                        IconButton("前一天", "chevron.left") { state.day = state.day.addingDays(-1) }
                        Spacer(minLength: 4)
                        Button {
                            state.day = .now
                        } label: {
                            Text(state.day.label("yyyy年M月d日 EEE")).font(.headline).multilineTextAlignment(.center)
                                .frame(minHeight: 44)
                        }.accessibilityHint("回到今天")
                        Spacer(minLength: 4)
                        IconButton("后一天", "chevron.right") { state.day = state.day.addingDays(1) }
                    }
                    DayEvents(day: state.day) { event in
                        switch event {
                        case .purchase(let bill): editing = .bill(bill)
                        case .location(let visit): editing = .visit(visit.id)
                        }
                    }
                }.screenMargins()
            }.sheetStyle().navigationTitle("一天回顾")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                .sheet(item: $editing) { event in
                    switch event {
                    case .bill(let bill):
                        NavigationStack { ExpenseForm(initial: bill.draft, editing: bill) }
                    case .visit(let id):
                        VisitDetail(id: id)
                    }
                }
        }
    }
}

private struct DayEvents: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    @Query private var bills: [Bill]
    @Query private var visits: [Visit]
    let open: (DayEvent) -> Void

    init(day: Date, open: @escaping (DayEvent) -> Void) {
        _bills = Query(History.bills(on: day))
        _visits = Query(History.visits(on: day))
        self.open = open
    }

    var body: some View {
        let events = DayEvent.timeline(bills: bills, visits: visits)
        if events.isEmpty {
            Empty(symbol: "calendar", title: "这一天还没有记录", text: "记下消费或位置后，就能在这里回顾当天的经历。").panel()
        } else {
            let summary =
                type >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 10))
            summary {
                VStack(alignment: .leading, spacing: 5) {
                    Text("净支出").font(.footnote.weight(.medium)).foregroundStyle(Ink.sub)
                    Text(state.masked ? "¥ ••••" : "¥ " + Money.string(bills.reduce(0) { $0 + $1.cents }))
                        .font(.system(.title2, design: .rounded, weight: .bold)).lineLimit(1).minimumScaleFactor(
                            0.5)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(bills.count) 笔账单", systemImage: "receipt").foregroundStyle(palette.accent)
                    Label("\(visits.count) 条位置", systemImage: "location.fill").foregroundStyle(Ink.positive)
                }.font(.subheadline.weight(.medium))
            }.panel()
            LazyVStack(spacing: 0) {
                ForEach(events) { event in
                    Button {
                        open(event)
                    } label: {
                        DayEventRow(
                            event: event, first: event.id == events.first?.id, last: event.id == events.last?.id)
                    }.buttonStyle(Press())
                }
            }.padding(.vertical, 5).padding(.horizontal, 14).panel(0)
            Message(text: "按消费和定位各自的时间排列。同一分钟内随账单保存的地点会合并显示。")
        }
    }
}

private struct DayEventRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var type
    let event: DayEvent
    let first: Bool
    let last: Bool

    private var detail: String {
        switch event {
        case .purchase(let bill):
            var parts = [bill.kind]
            if bill.refunded > 0 { parts.append(bill.cents == 0 ? "已全退" : "部分退款") }
            if let visit = bill.visit {
                if DayEvent.together(bill, visit) {
                    parts.append((visit.candidate ? "候选地点 " : "") + visit.place.displayName)
                } else {
                    parts.append("另于 " + visit.observedAt.label("M/d HH:mm") + " 定位")
                }
            }
            return parts.joined(separator: " · ")
        case .location(let visit):
            if let bill = visit.bill {
                return "关联 " + bill.occurredAt.label("M/d HH:mm") + " 的" + bill.product
            }
            return visit.origin + "记录" + (visit.reusedName ? " · 沿用名称" : visit.matchedPreset ? " · 预设地点" : "")
        }
    }

    var body: some View {
        let layout =
            type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 9))
        HStack(spacing: 9) {
            VStack(spacing: 0) {
                Rectangle().fill(first ? Color.clear : Ink.line).frame(width: 2)
                switch event {
                case .purchase(let bill):
                    badge(bill.category.icon(for: bill.product), bill.category.tint, bill.category.fill)
                case .location:
                    badge("location.fill", Ink.positive, Ink.positive.opacity(0.12))
                }
                Rectangle().fill(last ? Color.clear : Ink.line).frame(width: 2)
            }
            layout {
                Text(event.time.label("HH:mm")).font(.subheadline.weight(.semibold))
                    .monospacedDigit().foregroundStyle(Ink.sub).layoutPriority(1)
                VStack(alignment: .leading, spacing: 4) {
                    switch event {
                    case .purchase(let bill): Text(bill.product).font(.body.weight(.semibold))
                    case .location(let visit):
                        Text((visit.candidate ? "候选地点 " : "") + visit.place.displayName).font(
                            .body.weight(.semibold))
                    }
                    Text(detail).font(.caption).foregroundStyle(Ink.sub)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if case .purchase(let bill) = event {
                    Text(state.masked ? "¥••••" : "¥" + Money.string(bill.cents))
                        .font(.subheadline.bold().monospacedDigit()).minimumScaleFactor(0.65).layoutPriority(1)
                }
            }.lineLimit(1).truncationMode(.tail).padding(.vertical, 14)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Ink.sub)
        }.multilineTextAlignment(.leading).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    func badge(_ symbol: String, _ color: Color, _ background: Color) -> some View {
        Image(systemName: symbol).font(.footnote.bold()).dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(color).frame(width: 32, height: 32).background(background, in: Circle())
            .accessibilityHidden(true)
    }
}
