import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ImportSheet: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var picker = false
    @State private var fileName = ""
    @State private var coordinates = CoordinateSystem.amap
    @State private var showCoordinates = false
    @State private var busy = false
    @State private var writing = false
    @State private var confirm = false
    @State private var errorText: String?
    @State private var tables: [ImportTable] = []
    @State private var plan: ImportPlan?
    @State private var work: Task<Void, Never>?
    @State private var showRows = false
    private let sample = Bundle.main.url(forResource: "导入样例", withExtension: "xlsx")
    private let types: [UTType] = [
        .commaSeparatedText, .tabSeparatedText, .plainText,
        UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if busy {
                        ProgressView(writing ? "正在写入 \(plan?.count ?? 0) 条记录…" : "正在检查表格…")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else if let plan {
                        summary(plan)
                        if showCoordinates {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("原始经纬度的坐标系").font(.headline)
                                Picker("坐标系", selection: $coordinates) {
                                    ForEach(CoordinateSystem.allCases) { type in Text(type.rawValue).tag(type) }
                                }.pickerStyle(.segmented)
                                Message(text: "原飞书模板选高德。GPS 采集或只复制了迹账位置表前四列时选设备。已标明坐标系的行按表格记录处理。")
                            }.panel()
                        }
                        preview(plan)
                        if !plan.ignored.isEmpty {
                            Message(text: "未识别的工作表已跳过 · " + plan.ignored.joined(separator: "、"), warning: true)
                        }
                        Button("重新选择文件") { picker = true }.frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        introduction
                    }
                    if let errorText { Message(text: errorText, symbol: "exclamationmark.circle", warning: true) }
                }.screenMargins()
            }
            .safeAreaInset(edge: .bottom) {
                if !busy, let plan, plan.count > 0 {
                    Button {
                        confirm = true
                    } label: {
                        ActionLabel(text: "导入 \(plan.count) 条记录", symbol: "square.and.arrow.down")
                    }
                    .buttonStyle(Press()).frame(maxWidth: 644).padding(.horizontal, 18).padding(.vertical, 8)
                    .background(.regularMaterial)
                }
            }
            .sheetStyle().navigationTitle(plan == nil ? "导入账单和位置" : "核对导入内容")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(writing) }
            }
            .interactiveDismissDisabled(writing)
            .fileImporter(isPresented: $picker, allowedContentTypes: types) { result in
                switch result {
                case .success(let url): prepare(url)
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled { errorText = "无法打开文件，请确认文件已下载。" }
                }
            }
            .alert(state.demo ? "导入示例账本？" : "导入到本机账本？", isPresented: $confirm) {
                Button("确认导入") { commit() }
                Button("返回核对", role: .cancel) {}
            } message: {
                Text("将写入 \(plan?.bills.count ?? 0) 笔账单和 \(plan?.visits.count ?? 0) 条位置记录。重复项和有错误的行会跳过。")
            }
            .onChange(of: coordinates) { _, _ in prepare(nil) }
            .onDisappear { if !writing { work?.cancel() } }
            .onAppear {
                #if DEBUG
                if state.demo, plan == nil, let sample, ProcessInfo.processInfo.arguments.contains("-previewImport")
                {
                    prepare(sample)
                }
                #endif
            }
        }
    }

    @ViewBuilder private var introduction: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("从表格导入", systemImage: "tablecells").font(.title2.bold())
            Text("支持 Excel（.xlsx）、CSV 和 TSV。账单与位置可以分表放在同一份工作簿里。")
                .font(.subheadline).foregroundStyle(Ink.sub).lineSpacing(3)
            Button {
                picker = true
            } label: {
                ActionLabel(text: "选择文件", symbol: "folder")
            }.buttonStyle(Press())
            if state.demo, let sample {
                Button {
                    prepare(sample)
                } label: {
                    ActionLabel(text: "试用示例工作簿", symbol: "doc.text", primary: false)
                }.buttonStyle(Press())
            }
        }.panel()
        VStack(alignment: .leading, spacing: 12) {
            Label("账单表", systemImage: "receipt").font(.headline)
            Text("时间、类型、金额、商户或商品").font(.subheadline)
            Text("time, type, amount, object").font(.system(.footnote, design: .monospaced)).foregroundStyle(
                Ink.sub)
            Text("支付和退款金额按元填写，导入时自动四舍五入到分。")
                .font(.footnote).foregroundStyle(Ink.sub)
            Divider()
            Label("位置表", systemImage: "mappin.and.ellipse").font(.headline)
            Text("时间、经度、纬度、地点名称").font(.subheadline)
            Text("time, lng, lat, poi").font(.system(.footnote, design: .monospaced)).foregroundStyle(Ink.sub)
            if let sample {
                Divider()
                ShareLink(item: sample) {
                    Label("保存示例表格", systemImage: "square.and.arrow.up").font(.subheadline.bold()).foregroundStyle(
                        palette.accent
                    )
                    .frame(minHeight: 44)
                }
            }
        }.panel()
        Message(text: "文件只在本机读取。Excel 可一次导入两张表。用 CSV 迁移时，先导入消费记录，再导入位置记录。", symbol: "lock.shield")
    }

    private func summary(_ plan: ImportPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(fileName, systemImage: "doc.text").font(.subheadline.bold()).lineLimit(2)
            Divider()
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible()), count: textSize.isAccessibilitySize ? 2 : 4),
                spacing: 12
            ) {
                count("\(plan.bills.count)", "账单", palette.accent)
                count("\(plan.visits.count)", "位置", Ink.positive)
                skipped(plan.duplicateRows, title: "重复", warning: false)
                skipped(plan.issues, title: "异常", warning: true)
            }
            if !plan.bills.isEmpty {
                let summary =
                    textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
                summary {
                    Text("导入净支出")
                    if !textSize.isAccessibilitySize { Spacer() }
                    Text(state.masked ? "¥••••" : "¥" + Money.string(plan.total)).lineLimit(1).minimumScaleFactor(
                        0.5)
                }.font(.subheadline.bold()).monospacedDigit().accessibilityElement(children: .combine)
            }
            if plan.count == 0 { Message(text: "没有新的有效记录，账本未改变。", symbol: "info.circle") }
            if plan.duplicates > 0 || !plan.issues.isEmpty {
                Text("重复和异常的行会跳过。点上方数字可查看原始记录。")
                    .font(.footnote).foregroundStyle(Ink.sub)
            }
        }.panel()
    }
    @ViewBuilder private func skipped(_ rows: [ImportIssue], title: String, warning: Bool) -> some View {
        if rows.isEmpty {
            count("0", title, Ink.sub)
        } else {
            NavigationLink {
                ImportIssueList(rows: rows, warning: warning)
            } label: {
                count("\(rows.count)", title, warning ? Ink.caution : palette.accent, linked: true)
            }
            .buttonStyle(Press())
            .accessibilityIdentifier(warning ? "importIssues" : "importDuplicates")
        }
    }

    private func count(_ value: String, _ title: String, _ color: Color, linked: Bool = false) -> some View {
        VStack(spacing: 5) {
            Text(value).font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(color)
                .minimumScaleFactor(0.55).lineLimit(1)
            HStack(spacing: 3) {
                Text(title).font(.footnote)
                if linked { Image(systemName: "chevron.right").font(.caption2.bold()).accessibilityHidden(true) }
            }.foregroundStyle(linked ? color : Ink.sub)
        }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()).accessibilityElement(
            children: .combine)
    }

    @ViewBuilder private func preview(_ plan: ImportPlan) -> some View {
        if plan.count > 0 {
            Text("待导入记录").font(.headline)
            LazyVStack(spacing: 0) {
                ForEach(plan.bills.prefix(showRows ? plan.bills.count : 3)) { row in
                    let layout =
                        textSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        CategoryIcon(category: row.draft.category, product: row.draft.product)
                        rowInfo(row.draft.product, row.draft.time, row.draft.category.rawValue)
                        Text(state.masked ? "¥••••" : "¥" + Money.string(row.draft.cents ?? 0))
                            .font(.body.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.55)
                    }.padding(.vertical, 10)
                }
                ForEach(plan.visits.prefix(showRows ? plan.visits.count : 3)) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "location.fill").foregroundStyle(Ink.positive)
                            .frame(width: 44, height: 44).background(Ink.positive.opacity(0.1), in: Circle())
                        rowInfo(item.place.displayName, item.place.observedAt, item.billID == nil ? "足迹" : "随账单")
                    }.padding(.vertical, 10)
                }
                if plan.bills.count > 3 || plan.visits.count > 3 {
                    Button(showRows ? "收起" : "查看所有记录") { showRows.toggle() }.frame(minHeight: 44)
                }
            }.padding(.horizontal, 14).panel(0)
        }
    }

    private func rowInfo(_ name: String, _ date: Date, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.body.weight(.medium)).lineLimit(2)
            Text(date.label("yyyy/M/d HH:mm") + " · " + detail).font(.caption).foregroundStyle(Ink.sub)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func prepare(_ url: URL?) {
        work?.cancel()
        busy = true
        errorText = nil
        plan = nil
        showRows = false
        if let url {
            fileName = url.lastPathComponent
            tables = []
        }
        let coordinateSystem = coordinates
        work = Task {
            defer { if !Task.isCancelled { busy = false } }
            do {
                if let url {
                    let read = try await TableFile.read(url)
                    try Task.checkCancellation()
                    tables = read
                    #if DEBUG && targetEnvironment(simulator)
                    if state.demo, url == sample, ProcessInfo.processInfo.arguments.contains("-previewIssues"),
                        let original = tables.first?.rows.dropFirst().first
                    {
                        // Exercise both skip paths without changing the bundled workbook.
                        tables[0].rows.append(
                            TableRow(number: 4, cells: ["2026/01/02 10:30", "餐饮", "19.80", "", "商户待补"]))
                        tables[0].rows.append(TableRow(number: 5, cells: original.cells))
                    }
                    #endif
                }
                let preview = try await ImportPlan.prepare(
                    tables, coordinates: coordinateSystem, in: context.container)
                try Task.checkCancellation()
                showCoordinates = preview.needsCoordinates
                plan = preview
            } catch {
                if !Task.isCancelled {
                    errorText = (error as? TableError)?.localizedDescription ?? "未能读取表格，请确认文件已下载且格式正确。"
                }
            }
        }
    }
    private func commit() {
        guard let plan, !busy else { return }
        writing = true
        busy = true
        errorText = nil
        work = Task {
            defer {
                busy = false
                writing = false
            }
            do {
                try await plan.write(in: context.container)
                if let latest = plan.bills.map(\.draft.time).max() {
                    state.day = latest
                    state.tab = .ledger
                } else if let latest = plan.visits.map(\.place.observedAt).max() {
                    state.day = latest
                    state.tab = .places
                }
                dismiss()
                state.show("已导入 \(plan.count) 条记录")
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? "导入未完成，账本未更改。请重新选择文件。"
            }
        }
    }
}

private struct ImportIssueList: View {
    @Environment(\.ledgerPalette) private var palette
    let rows: [ImportIssue]
    let warning: Bool

    var body: some View {
        List(rows) { issue in
            NavigationLink {
                ImportIssueDetail(issue: issue, warning: warning)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(issue.line).font(.body.weight(.medium))
                    Text(issue.reason).font(.subheadline).foregroundStyle(warning ? Ink.caution : Ink.sub)
                }.padding(.vertical, 5)
            }.listRowBackground(palette.panel)
                .accessibilityIdentifier("importProblem-\(issue.id)")
        }
        .scrollContentBackground(.hidden).sheetStyle()
        .navigationTitle(warning ? "无法导入的 \(rows.count) 行" : "重复的 \(rows.count) 行")
    }
}

private struct ImportIssueDetail: View {
    @Environment(AppState.self) private var state
    let issue: ImportIssue
    let warning: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(issue.line).font(.title3.bold())
                    Label(issue.reason, systemImage: warning ? "exclamationmark.circle" : "doc.on.doc")
                        .font(.subheadline).foregroundStyle(warning ? Ink.caution : Ink.sub)
                }.padding(.horizontal, 4)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(issue.cells(masked: state.masked)) { cell in
                        if cell.id > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(cell.letter).font(.footnote.monospaced())
                                Text(cell.header).font(.subheadline.weight(.medium))
                                if cell.flagged {
                                    Image(systemName: "exclamationmark.circle")
                                        .font(.footnote).accessibilityLabel("相关列")
                                }
                            }.foregroundStyle(cell.flagged ? Ink.caution : Ink.sub)
                            if cell.value.trimmed.isEmpty {
                                Text("空白").foregroundStyle(Ink.sub)
                            } else {
                                if let date = cell.formattedDate {
                                    Text(date).monospacedDigit()
                                }
                                Text(verbatim: cell.value)
                                    .font(cell.formattedDate == nil ? .body : .footnote)
                                    .foregroundStyle(cell.formattedDate == nil ? Ink.main : Ink.sub)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }.padding(.vertical, 12)
                    }
                }.padding(.horizontal, 16).panel(0)
            }.screenMargins()
        }.sheetStyle().navigationTitle("记录详情")
    }
}
