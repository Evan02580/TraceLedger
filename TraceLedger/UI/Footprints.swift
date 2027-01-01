import MapKit
import SwiftData
import SwiftUI

struct Footprints: View {
    @Environment(AppState.self) private var state
    @Environment(\.modelContext) private var context
    @Query private var items: [Visit]
    @State private var expanded = false
    @State private var slide = JournalSlide()

    init(day: Date) {
        _items = Query(History.visits(on: day))
    }

    var body: some View {
        let day = state.day
        let timeline = VisitTimeline(items)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                JournalHeader(day: day, slide: slide) {
                    IconButton("一天回顾", "clock") { state.open(.recap) }
                }
                VisitMap(pins: timeline.pins, open: { state.open(.visit($0)) })
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        Color.clear.frame(height: 50).allowsHitTesting(false)
                    }
                    .frame(height: 216)
                    .overlay(alignment: .topTrailing) {
                        if !timeline.pins.isEmpty {
                            IconButton("展开地图", "arrow.up.left.and.arrow.down.right", backed: true) {
                                expanded = true
                            }.padding(10)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        JournalAddButton(title: "记录位置") { state.open(.recordPlace) }
                            .accessibilityIdentifier("mark")
                            .padding(.trailing, 12).padding(.bottom, 8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                HStack {
                    Text("位置记录").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("\(items.count) 条记录").font(.subheadline).foregroundStyle(Ink.sub)
                        .opacity(slide.amountOpacity)
                }.frame(minHeight: 44).padding(.top, 8)
                SlidingJournalRows(slide: slide, day: day) { date, isCurrent in
                    if isCurrent {
                        VisitDayRows(timeline: timeline)
                    } else {
                        AdjacentVisits(day: date)
                    }
                }
            }.screenMargins()
        }
        .journalPaging(slide: slide, day: day, rows: items.map(\.id)) { id in
            guard let visit = items.first(where: { $0.id == id }) else { return }
            do { try state.recordUndo.delete(visit, in: context) } catch {
                state.show(error.localizedDescription)
            }
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                VisitMap(pins: timeline.pins, open: nil).ignoresSafeArea(edges: .bottom).navigationTitle("当天足迹")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { expanded = false } } }
            }
        }
    }
}

private struct AdjacentVisits: View {
    @Query private var items: [Visit]

    init(day: Date) {
        _items = Query(History.visits(on: day))
    }

    var body: some View { VisitDayRows(timeline: VisitTimeline(items)) }
}

struct VisitPin: Identifiable {
    let id: UUID
    let point: Point
    let number: Int?
    let label: String
    let isBill: Bool

    init?(_ visit: Visit, number: Int? = nil) {
        guard let point = visit.place.device, point.valid else { return nil }
        self.point = point
        self.number = number
        id = visit.id
        label = visit.observedAt.label("HH:mm") + " " + visit.place.displayName
        isBill = visit.bill != nil
    }
}

struct VisitTimeline {
    let visits: [Visit]
    private(set) var pins: [VisitPin] = []
    private(set) var numbers: [UUID: Int] = [:]

    init(_ items: [Visit]) {
        // Keep the newest record first in the list. Map numbers start with the first fix of the day.
        visits = items.sorted {
            $0.observedAt == $1.observedAt ? $0.id.uuidString > $1.id.uuidString : $0.observedAt > $1.observedAt
        }
        for visit in visits.reversed() {
            guard let pin = VisitPin(visit, number: pins.count + 1) else { continue }
            pins.append(pin)
            numbers[pin.id] = pin.number
        }
    }
}

private struct VisitDayRows: View {
    let timeline: VisitTimeline

    var body: some View {
        let items = timeline.visits
        if items.isEmpty {
            Empty(
                symbol: "mappin.and.ellipse", title: "当天还没有足迹",
                text: "点「记录位置」在地图上选点，或从「设置 → 快捷指令配置」导入记录位置指令。")
        } else {
            LazyVStack(spacing: 0) {
                ForEach(items) { visit in
                    VisitRow(
                        visit: visit, number: timeline.numbers[visit.id],
                        first: visit.id == items.first?.id, last: visit.id == items.last?.id)
                }
                if !timeline.pins.isEmpty
                    && (timeline.pins.count < items.count || items.contains(where: \.candidate))
                {
                    Message(text: "地图只标出有坐标的地点。请核对候选商户，仅填写名称的地点会显示在列表中。", symbol: "map")
                        .padding(.top, 12)
                }
            }.padding(.vertical, 5)
        }
    }
}

private struct VisitMap: View {
    @Environment(Locations.self) private var locations
    let pins: [VisitPin]
    let open: ((UUID) -> Void)?
    @State private var camera: MapCameraPosition = .automatic
    @State private var offsets: [Point: CGFloat] = [:]

    var body: some View {
        let groups = Dictionary(grouping: pins, by: \.point)
        MapReader { proxy in
            Map(position: $camera, interactionModes: open == nil ? .all : []) {
                ForEach(pins) { pin in
                    if let group = groups[pin.point], group.first?.id == pin.id {
                        Annotation(
                            pin.label, coordinate: locations.mapDatum.coordinate(for: pin.point), anchor: .bottom
                        ) {
                            marker(pin, group: group)
                        }.annotationTitles(.hidden)
                    }
                }
            }
            .mapStyle(
                .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false)
            )
            .mapControls {
                if open == nil {
                    MapScaleView()
                    MapCompass()
                }
            }
            .onMapCameraChange(frequency: .onEnd) { _ in
                arrange(groups, proxy: proxy)
            }
            .onChange(of: pins.map(\.point)) { _, _ in arrange(groups, proxy: proxy) }
        }
        .accessibilityLabel("当天地点地图，共 \(pins.count) 个定位点")
        .onChange(of: pins.map(\.point), initial: true) { _, _ in fit() }
        .onChange(of: locations.mapDatum) { _, _ in fit() }
    }

    // Move only the numbered heads of close pins. Each tip stays anchored to the fix.
    private func arrange(_ groups: [Point: [VisitPin]], proxy: MapProxy) {
        let projected = groups.keys.compactMap { point -> (Point, CGPoint)? in
            guard let xy = proxy.convert(locations.mapDatum.coordinate(for: point), to: .local)
            else { return nil }
            return (point, xy)
        }.sorted { a, b in a.1.x == b.1.x ? a.1.y < b.1.y : a.1.x < b.1.x }
        var shifts = [Point: CGFloat]()
        for (i, left) in projected.enumerated() {
            for right in projected.dropFirst(i + 1) {
                let gap = right.1.x - left.1.x
                guard gap < 34 else { break }
                guard abs(right.1.y - left.1.y) < 32 else { continue }
                let shift = (34 - gap) / 2
                shifts[left.0] = -shift
                shifts[right.0] = shift
                break
            }
        }
        if offsets != shifts { offsets = shifts }
    }

    private func fit() {
        if let first = pins.first, pins.allSatisfy({ $0.point == first.point }) {
            camera = .region(
                .init(
                    center: locations.mapDatum.coordinate(for: first.point),
                    span: .init(latitudeDelta: 0.008, longitudeDelta: 0.008)))
        } else {
            camera = .automatic
        }
    }

    @ViewBuilder private func marker(_ pin: VisitPin, group: [VisitPin]) -> some View {
        let numbers = group.compactMap(\.number).map(String.init)
        let label =
            numbers.count > 3
            ? numbers.prefix(2).joined(separator: "·") + " +\(numbers.count - 2)" : numbers.joined(separator: "·")
        let badge = PinBadge(text: label, isBill: pin.isBill, shift: offsets[pin.point] ?? 0)
        if let open {
            if group.count == 1 {
                Button {
                    open(pin.id)
                } label: {
                    badge
                }
                .buttonStyle(Press()).accessibilityLabel("地图标记 \(label)，\(pin.label)")
            } else {
                Menu {
                    ForEach(group) { item in
                        Button("\(item.number ?? 0) · \(item.label)") { open(item.id) }
                    }
                } label: {
                    badge
                }
                .accessibilityLabel("同一地点，标记 " + numbers.joined(separator: "、"))
            }
        } else {
            badge.accessibilityElement(children: .ignore)
                .accessibilityLabel(numbers.joined(separator: "、") + " " + pin.label)
        }
    }
}

private struct PinBadge: View {
    @Environment(\.ledgerPalette) private var palette
    let text: String
    let isBill: Bool
    let shift: CGFloat
    var body: some View {
        let fill = isBill ? palette.button : palette.visitPin
        ZStack(alignment: .bottom) {
            Path { path in
                path.move(to: CGPoint(x: 17 + shift, y: 21))
                path.addLine(to: CGPoint(x: 22, y: 36))
                path.addLine(to: CGPoint(x: 27 + shift, y: 21))
                path.closeSubpath()
            }.fill(fill).frame(width: 44, height: 36)
            Group {
                if text.isEmpty {
                    Image(systemName: "location.fill")
                } else {
                    Text(text).monospacedDigit()
                }
            }
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(isBill ? palette.buttonLabel : .white).padding(.horizontal, 7)
            .frame(minWidth: 28, minHeight: 28)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(.white, lineWidth: 2))
            .padding(.bottom, 8)
            .offset(x: shift)
        }.shadow(color: .black.opacity(0.22), radius: 3, y: 1)
            .frame(minWidth: 44, minHeight: 44, alignment: .bottom)
            .contentShape(Rectangle().offset(x: shift))
            // Keep even a wide group label inside the annotation, without moving its tip.
            .padding(.horizontal, abs(shift))
    }
}

private struct VisitRow: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    let visit: Visit
    let number: Int?
    let first: Bool
    let last: Bool

    var body: some View {
        let time = visit.observedAt.label("HH:mm")
        let title = visit.place.displayName
        let detail =
            visit.bill?.product
            ?? (visit.origin + "记录"
                + (visit.reusedName ? " · 沿用名称" : visit.matchedPreset ? " · 预设地点" : ""))
        let text = (number.map { "标记 \($0)，" } ?? "") + time + "，" + title + "，" + detail
        Button {
            state.open(.visit(visit.id))
        } label: {
            HStack(spacing: 12) {
                Text(time).font(.subheadline.weight(.semibold)).monospacedDigit().layoutPriority(1)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(Ink.sub)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Ink.sub)
            }
            .lineLimit(1).truncationMode(.tail)
            .padding(.vertical, 11).frame(minHeight: 66)
            .contentShape(Rectangle())
        }.buttonStyle(Press())
            .accessibilityLabel(text)
            .deletableRow(visit.id)
            .padding(.leading, 42)
            .overlay(alignment: .leading) { rail }
            .swipeRegion(.row(visit.id))
    }

    // A delete drag moves the text, leaving the timeline aligned with the rows above and below.
    private var rail: some View {
        let color = visit.bill != nil ? palette.accent : palette.visitAccent
        return VStack(spacing: 0) {
            Rectangle().fill(first ? Color.clear : Ink.line).frame(width: 2)
            Group {
                if let number {
                    Text(String(number)).monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
                } else {
                    Image(systemName: visit.bill == nil ? "location.fill" : "receipt")
                }
            }.font(.subheadline.bold()).foregroundStyle(color).frame(width: 30, height: 30)
                .background(color.opacity(0.11), in: Circle())
            Rectangle().fill(last ? Color.clear : Ink.line).frame(width: 2)
        }.frame(width: 42, alignment: .leading)
            .contentShape(Rectangle()).onTapGesture { state.open(.visit(visit.id)) }
            .accessibilityHidden(true)
    }
}

struct Sampling: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(Locations.self) private var locations
    @Environment(\.dismiss) var dismiss
    var body: some View {
        @Bindable var locations = locations
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("按优先顺序填写，用顿号或换行分隔。")
                        .font(.subheadline).foregroundStyle(Ink.sub)
                    TextField("示例公寓 9 号楼、示例园区 C 区", text: $locations.preferred, axis: .vertical)
                        .lineLimit(3...12).font(.body).padding(12)
                        .background(palette.canvas, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("预设地点")
                    Message(text: "配置高德后，先在 200 米内按顺序匹配这些地点，再查找最近地点。")
                }.panel().screenMargins()
            }.scrollDismissesKeyboard(.interactively)
                .sheetStyle().navigationTitle("优先匹配的地点")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
    }
}

struct VisitDetail: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var matches: [Visit]

    init(id: UUID) {
        _matches = Query(filter: #Predicate<Visit> { $0.id == id })
    }

    var body: some View {
        if let visit = matches.first {
            VisitEditor(visit: visit)
        } else {
            // A location update can remove the middle fix while its sheet is open.
            ContentUnavailableView {
                Label("位置记录已变更", systemImage: "location")
            } description: {
                Text("这条记录已合并或删除，请返回足迹查看。")
            } actions: {
                Button("关闭") { dismiss() }
            }
        }
    }
}

private struct VisitEditor: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var context
    @Environment(AppState.self) var state
    let visit: Visit
    @State private var title = ""
    @State private var failure: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let pin = VisitPin(visit) {
                        VisitMap(pins: [pin], open: nil).frame(height: 220).clipShape(
                            RoundedRectangle(cornerRadius: 22))
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("地点名称").font(.footnote).foregroundStyle(Ink.sub)
                        TextField("为地点取名", text: $title, axis: .vertical).font(.headline).frame(minHeight: 44)
                            .accessibilityIdentifier("placeTitle")
                        Divider()
                        LabeledContent("记录时间", value: visit.observedAt.label("yyyy/M/d HH:mm"))
                        LabeledContent("来源", value: visit.origin)
                        if let bill = visit.bill { LabeledContent("关联账单", value: bill.product) }
                        if let point = visit.place.device { LabeledContent("设备经纬度", value: point.pair) }
                        if let point = visit.place.amap {
                            LabeledContent("高德经纬度", value: point.pair)
                        }
                        if let accuracy = visit.accuracy { LabeledContent("定位精度", value: "约 \(Int(accuracy)) 米") }
                    }.font(.subheadline).panel()
                    if visit.candidate { Message(text: "这是附近的候选商户，若不准确可直接改名。") }
                    if visit.reusedName { Message(text: "与上一条独立足迹相距不足 100 米，已沿用地点名称。时间和坐标来自本次定位。") }
                    if let failure { Message(text: failure, warning: true) }
                    Button(role: .destructive) {
                        do {
                            try state.recordUndo.delete(visit, in: context)
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    } label: {
                        Label("删除地点", systemImage: "trash")
                            .foregroundStyle(Ink.red)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                    }.buttonStyle(Press()).accessibilityLabel("删除地点")
                }.screenMargins()
            }.sheetStyle().navigationTitle("位置详情")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            guard visit.modelContext != nil, !visit.isDeleted else { return }
                            if title.trimmed.isEmpty && visit.place.device == nil {
                                failure = "请填写地点名称。"
                                return
                            }
                            if title.trimmed != visit.title {
                                visit.title = title.trimmed
                                visit.candidate = false
                                visit.reusedName = false
                            }
                            commit()
                        }
                    }
                }
                .onAppear { title = visit.title }
                .interactiveDismissDisabled(visit.title != title)

        }
    }
    func commit() {
        do {
            try Ledger.commit(context)
            dismiss()
            state.show("位置记录已更新")
        } catch { failure = error.localizedDescription }
    }
}
