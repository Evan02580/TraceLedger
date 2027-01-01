import SwiftData
import SwiftUI

struct CaptureEntry: View {
    let input: ReceiptInput

    var body: some View {
        NavigationStack {
            ExpenseForm(initial: Draft(category: .food), input: input)
        }
    }
}

struct ExpenseForm: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.modelContext) private var context
    @Environment(Locations.self) private var locations
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    private let initial: Draft
    private let editing: Bill?
    private let pending: PendingReceipt?
    private let input: ReceiptInput
    @State private var recognition: Recognition?
    @State private var rawText = ""
    @State private var receiptText = ""
    @State private var showingSource = false
    @State private var started = false
    @State private var processing = false
    @State private var loadingPhoto = false
    @State private var recognitionTask: Task<Void, Never>?
    @FocusState private var receiptInputFocused: Bool
    @State private var draft: Draft
    @State private var failure: String?
    @State private var locationError: String?
    @State private var locating = false
    @State private var locationTask: Task<Void, Never>?
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var confirmDuplicate = false
    @State private var placeName: String
    @State private var pickingPlace = false
    @State private var pickedOnMap = false
    @State private var submitted = false
    @State private var addingRefund = false
    @FocusState private var focus: Field?
    enum Field { case price, product, place, refund }

    init(
        initial: Draft, editing: Bill? = nil, recognition: Recognition? = nil,
        pending: PendingReceipt? = nil, input: ReceiptInput = .select
    ) {
        self.initial = initial
        self.editing = editing
        self.pending = pending
        self.input = input
        _recognition = State(initialValue: recognition)
        _draft = State(initialValue: initial)
        _placeName = State(initialValue: initial.place?.name ?? "")
        _pickedOnMap = State(
            initialValue: initial.source == .manual && initial.place?.device != nil
                && initial.place?.observedAt == initial.time)
    }

    private var isNew: Bool { editing == nil && pending == nil }
    private var busy: Bool { processing || loadingPhoto }
    private var changed: Bool {
        draft != initial || placeName != (initial.place?.name ?? "") || !receiptText.trimmed.isEmpty
    }
    private var title: String { editing != nil ? "编辑账单" : pending != nil ? "确认账单" : "记一笔" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if isNew {
                    ReceiptInputBar(
                        text: $receiptText, focused: $receiptInputFocused, isBusy: processing || locating,
                        loading: $loadingPhoto, demo: state.demo,
                        onInput: { recognize($0) }, onError: { failure = $0 })
                }
                if let recognition {
                    if draft.source == .demo && !state.demo {
                        Message(text: "这是示例数据。点击保存会将这笔账写入本机。", warning: true)
                    }
                    if let message = recognition.message {
                        Message(text: message, symbol: "exclamationmark.circle", warning: true)
                    }
                }
                Group {
                    price
                    categories
                    details
                }.disabled(busy)
                if let editing {
                    Message(
                        text: "\(editing.origin) · 录入于 \(editing.recordedAt.label("yyyy年M月d日 HH:mm"))",
                        symbol: "clock")
                    Button(role: .destructive) {
                        remove()
                    } label: {
                        Label("删除账单", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 48)
                    }.foregroundStyle(Ink.red)
                }
                if pending != nil {
                    Button("忽略这笔账单", role: .destructive) { confirmDelete = true }
                        .frame(maxWidth: .infinity, minHeight: 48).foregroundStyle(Ink.red)
                }
            }.padding(.horizontal, 18).padding(.vertical, 8)
                .frame(maxWidth: 680).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 6) {
                    if let failure { Message(text: failure, symbol: "exclamationmark.circle", warning: true) }
                    HStack(spacing: 12) {
                        if focus != nil || receiptInputFocused {
                            IconButton("收起键盘", "keyboard.chevron.compact.down", accent: true) {
                                focus = nil
                                receiptInputFocused = false
                            }
                        }
                        Button {
                            validateAndSave()
                        } label: {
                            ActionLabel(
                                text: "保存", symbol: "checkmark",
                                loading: locating)
                        }.buttonStyle(Press()).disabled(submitted || locating || busy).accessibilityIdentifier(
                            "save")
                    }
                }.frame(maxWidth: 644).padding(.horizontal, 18).padding(.vertical, 8).background(.regularMaterial)
            }
            .sheetStyle().navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        focus = nil
                        receiptInputFocused = false
                        if changed { confirmDiscard = true } else { dismiss() }
                    }
                }
                if !rawText.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            showingSource = true
                        } label: {
                            Image(systemName: "doc.text.magnifyingglass")
                        }.accessibilityLabel("查看识别原文")
                    }
                }
            }
            .sheet(isPresented: $showingSource) {
                NavigationStack {
                    ScrollView {
                        Text(rawText).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled).screenMargins()
                    }.sheetStyle().navigationTitle("识别原文")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { showingSource = false }
                            }
                        }
                }
            }
            .interactiveDismissDisabled(changed)
            .onChange(of: receiptText) { _, _ in failure = nil }
            .onChange(of: draft) { _, _ in failure = nil }
            .alert("放弃未保存的修改？", isPresented: $confirmDiscard) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .alert("移除这笔待确认账单？已入账的记录会保留。", isPresented: $confirmDelete) {
                Button("确认忽略", role: .destructive) { remove() }
                Button("取消", role: .cancel) {}
            }
            .alert("可能重复记账", isPresented: $confirmDuplicate) {
                Button("返回核对", role: .cancel) {}
                Button("仍然保存") { save() }
            } message: {
                Text("同一分钟已有商户和原支付金额相同的记录。确定是另一笔消费吗？")
            }
            .onAppear {
                guard !started else { return }
                started = true
                if case .select = input { return }
                recognize(input, external: true)
            }
            .sheet(isPresented: $pickingPlace) {
                PlacePicker(initial: initialLocation, independent: false) { point in
                    var choice = point
                    choice.candidate = false
                    choice.reusedName = false
                    choice.observedAt = draft.time
                    draft.place = choice
                    pickedOnMap = true
                    placeName = choice.name
                    locationError = nil
                }
            }
            .onChange(of: draft.time) { _, time in
                if pickedOnMap { draft.place?.observedAt = time }
            }
            .onDisappear {
                locationTask?.cancel()
                locating = false
                recognitionTask?.cancel()
            }
    }

    private func recognize(_ source: ReceiptInput, external: Bool = false) {
        guard !busy, !submitted else { return }
        focus = nil
        receiptInputFocused = false
        failure = nil
        processing = true
        recognitionTask = Task {
            defer { processing = false }
            do {
                let value: String
                let origin: Source
                switch source {
                case .image(let data):
                    value = try await TextReader.recognize(image: data)
                    origin = external ? .shortcut : .screenshot
                case .text(let text):
                    value = text
                    origin = external ? .shortcut : .text
                case .example:
                    value = Samples.receipt()
                    origin = .demo
                case .select: return
                }
                try Task.checkCancellation()
                let key = state.isolated || origin == .demo ? nil : Secret.deepSeek.read()
                var result = try await ServiceClient.live.recognize(
                    value, key: key, source: source.promptSource, prompts: state.receiptPrompts)
                try Task.checkCancellation()
                let hasEntries = !draft.amount.isEmpty || !draft.product.trimmed.isEmpty
                guard !result.skipModel, !result.draft.amount.isEmpty || !result.draft.product.isEmpty,
                    result.draft.valid || !hasEntries
                else {
                    failure = result.message ?? LedgerError.unrecognized.localizedDescription
                    return
                }
                // A new scan replaces the previous bill, but respects a location chosen by hand.
                let keepPlace = pickedOnMap || (!placeName.trimmed.isEmpty && placeName != draft.place?.name)
                if keepPlace {
                    result.draft.place = draft.place
                    if pickedOnMap { result.draft.place?.observedAt = result.draft.time }
                } else {
                    placeName = ""
                }
                result.draft.source = origin
                recognition = result
                draft = result.draft
                rawText = source.promptSource == .image ? value : ""
                receiptText = source.promptSource == .text ? value : ""
                addingRefund = false
                locationError = nil
                if !keepPlace && origin != .demo && locations.attach && draft.category.supportsNearbySearch
                    && abs(draft.time.timeIntervalSinceNow) < 15 * 60 && !draft.product.trimmed.isEmpty
                {
                    locate()
                }
            } catch {
                guard !Task.isCancelled else { return }
                failure =
                    (error as? LedgerError)?.localizedDescription ?? LedgerError.unrecognized.localizedDescription
            }
        }
    }

    private var price: some View {
        VStack(alignment: .leading, spacing: 0) {
            let hasRefund = addingRefund || !draft.refund.isEmpty
            if hasRefund {
                HStack {
                    Text("原支付金额").font(.subheadline).foregroundStyle(Ink.sub)
                    Spacer()
                    Button("移除退款") {
                        addingRefund = false
                        draft.refund = ""
                        focus = nil
                    }.font(.subheadline.weight(.medium)).foregroundStyle(palette.accent).frame(minHeight: 44)
                }
            }
            HStack(spacing: 8) {
                AmountField(text: $draft.amount, focus: $focus, equals: .price)
                if editing != nil && !hasRefund && !AmountExpression.hasOperation(draft.amount) {
                    Button("添加退款") {
                        addingRefund = true
                        focus = .refund
                    }
                    .font(.subheadline.weight(.medium)).foregroundStyle(palette.accent)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge).fixedSize()
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            if hasRefund {
                HStack {
                    Text("已退款").foregroundStyle(Ink.sub)
                    TextField("0.00", text: $draft.refund).multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad).focused($focus, equals: .refund)
                        .accessibilityLabel("已退款金额").accessibilityIdentifier("refund")
                }.frame(minHeight: 44)
                if let net = calculatedDraft?.cents {
                    Text(net == 0 ? "全额退款 · 净支出 ¥0.00" : "净支出 ¥" + Money.string(net))
                        .font(.subheadline.bold()).foregroundStyle(Ink.positive)
                } else if !draft.refund.isEmpty {
                    Message(text: "退款金额应大于零，且不能超过原支付金额。", warning: true)
                }
            }
            Divider()
            TextField("商户或商品名称", text: $draft.product).font(.headline)
                .focused($focus, equals: .product).frame(minHeight: 44).accessibilityIdentifier("product")
                .accessibilityLabel("商户或商品名称")
                .submitLabel(.done)
        }.padding(.horizontal, 14).padding(.vertical, 6).panel(0)
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("消费类型").font(.headline)
            let count = type.isAccessibilitySize ? 2 : (type >= .xxLarge ? 3 : 5)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 8) {
                ForEach(Category.allCases) { c in
                    let chosen = draft.category == c
                    Button {
                        draft.category = c
                        focus = nil
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: c.icon).font(.body.weight(.semibold)).dynamicTypeSize(
                                ...DynamicTypeSize.xxLarge
                            )
                            .frame(width: 34, height: 34)
                            .background(chosen ? palette.button : c.fill, in: Circle())
                            .foregroundStyle(chosen ? palette.buttonLabel : c.tint)
                            .accessibilityHidden(true)
                            HStack(spacing: 1) {
                                if chosen { Image(systemName: "checkmark").font(.caption2.bold()) }
                                Text(c.rawValue)
                            }.font(.caption.weight(chosen ? .bold : .regular)).foregroundStyle(
                                chosen ? palette.accent : Ink.main)
                        }.frame(maxWidth: .infinity, minHeight: 54).contentShape(Rectangle())
                    }.buttonStyle(Press()).accessibilityLabel(c.rawValue).accessibilityAddTraits(
                        chosen ? .isSelected : [])
                }
            }
        }.panel(12)
    }

    private var initialLocation: Place? {
        if var place = draft.place {
            place.name = placeName.trimmed
            return place
        }
        return placeName.trimmed.isEmpty ? nil : Place(name: placeName.trimmed, observedAt: draft.time)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            let dateStack =
                type >= .xLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
            dateStack {
                Label("消费时间", systemImage: "clock").font(.subheadline).fixedSize()
                Spacer(minLength: 0)
                DatePicker("消费时间", selection: $draft.time, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden().dynamicTypeSize(...DynamicTypeSize.large).frame(minHeight: 44)
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "mappin.and.ellipse").dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(
                    palette.accent)
                TextField("地点（选填）", text: $placeName)
                    .accessibilityLabel("消费地点").focused($focus, equals: .place).lineLimit(1).submitLabel(.done)
                if draft.place != nil || !placeName.isEmpty {
                    Button {
                        locationTask?.cancel()
                        draft.place = nil
                        pickedOnMap = false
                        placeName = ""
                        locating = false
                        locationError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.sub).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("清除地点")
                }
                Button {
                    focus = nil
                    locationTask?.cancel()
                    locating = false
                    pickingPlace = true
                } label: {
                    Label("选点", systemImage: "map")
                        .font(.subheadline.weight(.medium)).foregroundStyle(palette.accent)
                        .padding(.horizontal, 10).frame(minHeight: 44)
                        .contentShape(Rectangle())
                }.fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("地图选点").accessibilityIdentifier("pickBillLocation")
            }.frame(minHeight: 44)
            if locating {
                Button("跳过定位") {
                    locationTask?.cancel()
                    locating = false
                }.frame(minHeight: 44)
            }
            if let locationError { Message(text: locationError, warning: true) }
            if let place = draft.place, place.device != nil {
                Message(
                    text: (place.candidate ? "候选商户，保存前请核对。" : "") + "定位于 " + place.observedAt.label("M月d日 HH:mm"),
                    symbol: "location.circle")
            }
        }.padding(.horizontal, 14).padding(.vertical, 6).panel(0)
    }

    private func locate() {
        focus = nil
        locationTask?.cancel()
        locating = true
        locationError = nil
        let seed = draft
        let initialName = placeName
        locationTask = Task {
            defer { if !Task.isCancelled { locating = false } }
            do {
                var place = try await locations.capture(bill: seed)
                try Task.checkCancellation()
                guard seed.product == draft.product, seed.category == draft.category, seed.time == draft.time,
                    initialName == placeName
                else {
                    locationError = "账单信息已改动，未覆盖当前地点。需要时可重新定位。"
                    return
                }
                if place.name.isEmpty { place.name = placeName.trimmed }
                draft.place = place
                placeName = place.name
            } catch {
                if !Task.isCancelled {
                    locationError = (error as? LedgerError)?.localizedDescription ?? "查询地点失败，可手动填写。"
                }
            }
        }
    }

    private var calculatedDraft: Draft? {
        guard let amount = AmountExpression.resolved(draft.amount) else { return nil }
        var copy = draft
        copy.amount = amount
        return copy
    }

    private func validateAndSave() {
        guard !busy, !locating, !submitted else { return }
        receiptInputFocused = false
        failure = nil
        guard let calculatedDraft else {
            failure = "请填写有效的支出金额。"
            focus = .price
            return
        }
        if !calculatedDraft.valid {
            if calculatedDraft.cents == nil {
                failure = "请检查退款金额。"
                focus = .refund
            } else {
                failure = draft.product.count > 120 ? "商户或商品名称不能超过 120 字。" : "请填写商户或商品名称。"
                focus = .product
            }
            return
        }
        focus = nil
        draft = calculatedDraft
        do {
            if try Ledger.duplicate(draft, in: context, except: editing?.id) {
                confirmDuplicate = true
                return
            }
        } catch {
            failure = "无法核对已有账单，请重试。"
            return
        }
        save()
    }
    private func save() {
        guard !submitted else { return }
        locationTask?.cancel()
        submitted = true
        if var place = draft.place {
            if place.name != placeName.trimmed { place.candidate = false }
            place.name = placeName.trimmed
            draft.place = place.name.isEmpty && place.device == nil ? nil : place
        } else if !placeName.trimmed.isEmpty {
            draft.place = Place(name: placeName.trimmed, observedAt: draft.time)
        }
        do {
            if let pending {
                let route = ReceiptRoute.review(pending.id)
                try pending.confirm(draft, in: context)
                ReceiptNotifications.clear(route)
            } else {
                try Ledger.save(draft, editing: editing, in: context)
                if let editing { ReceiptNotifications.clear(.bill(editing.id)) }
            }
            state.day = draft.time
            dismiss()
            state.show("账单已保存")
        } catch {
            submitted = false
            locating = false
            failure = error.localizedDescription
        }
    }
    private func remove() {
        do {
            if let pending {
                let route = ReceiptRoute.review(pending.id)
                context.delete(pending)
                try Ledger.commit(context)
                ReceiptNotifications.clear(route)
                state.show("已忽略，未记入账本")
            } else if let editing {
                try state.recordUndo.delete(editing, in: context)
            } else {
                return
            }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
