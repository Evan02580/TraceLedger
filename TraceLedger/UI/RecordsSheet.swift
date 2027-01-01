import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ExportSelection: Equatable {
    enum Format { case excel, csv }
    enum Table: String, CaseIterable {
        case bills = "消费记录"
        case visits = "位置记录"
    }
    private(set) var format = Format.excel
    private var sheets = Set(Table.allCases)
    private var csv = Table.bills
    var includePlaces = false

    var selected: Set<Table> { format == .excel ? sheets : [csv] }
    var scope: RecordCleanup.Scope? {
        if selected.count == 2 { return .all }
        if selected.contains(.bills) { return .bills }
        if selected.contains(.visits) { return .positions }
        return nil
    }

    mutating func setFormat(_ value: Format) {
        if value == .csv, sheets.count == 1, let only = sheets.first { csv = only }
        format = value
    }

    mutating func toggle(_ table: Table) {
        if format == .csv {
            csv = table
        } else if sheets.contains(table) {
            sheets.remove(table)
        } else {
            sheets.insert(table)
        }
    }
}

/// Export and cleanup resolve year boundaries and linked locations through the same query.
struct RecordsSheet: View {
    @Environment(\.ledgerPalette) private var palette
    enum Action { case export, cleanup }
    private enum Period { case year, month, all, older, days }
    private struct Filter: Equatable {
        let range: RecordCleanup.Range
        let scope: RecordCleanup.Scope
    }
    private struct Output {
        let file: JournalDocument
        let name: String
        let type: UTType
        let archive: RecordCleanup.Archive?
    }

    let action: Action
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var type
    @State private var period = Period.year
    @State private var year = RecordCleanup.previousYear()
    @State private var month = Date()
    @State private var scope = RecordCleanup.Scope.all
    @State private var selection = ExportSelection()
    @State private var start = Date().addingDays(-29)
    @State private var end = Date()
    @State private var preview: RecordCleanup.Preview?
    @State private var failure: String?
    @State private var confirming = false
    @State private var working = false
    @State private var exporting = false
    @State private var pending: Output?
    @State private var saved: RecordCleanup.Archive?

    private var filter: Filter {
        let range: RecordCleanup.Range =
            switch period {
            case .year: .year(year)
            case .month: .month(month)
            case .all: .all
            case .older: .before(RecordCleanup.oneYearAgo())
            case .days: .days(start, end)
            }
        return Filter(range: range, scope: scope)
    }

    private var current: RecordCleanup.Preview? {
        guard preview?.range == filter.range, preview?.scope == scope else { return nil }
        return preview
    }

    private var dateSummary: String {
        switch filter.range {
        case .before(let day): "仅选中 \(day.label("yyyy年M月d日")) 之前的记录，保留当天。"
        case .days(let first, let last): "\(first.label("yyyy/M/d")) 至 \(last.label("yyyy/M/d"))，含首尾两天。"
        case .month(let day): day.label("yyyy年M月")
        case .all: "包括本机的全部月份。"
        }
    }

    private var hasSelection: Bool {
        guard let current else { return false }
        return (selection.selected.contains(.bills) && current.billCount > 0)
            || (selection.selected.contains(.visits) && current.independentCount + current.linkedCount > 0)
    }

    private var exportTitle: String {
        let rangeName: String =
            switch period {
            case .year: "\(year) 年"
            case .month: month.label("yyyy 年 M 月")
            default: "全部"
            }
        return period == .all ? "导出全部记录" : "导出 \(rangeName)记录"
    }

    var body: some View {
        NavigationStack {
            Form {
                dates
                if action == .export {
                    exportOptions
                } else {
                    cleanupOptions
                }
                if let failure {
                    Section {
                        Text(failure).foregroundStyle(Ink.caution)
                        Button("重新核对") { refresh() }.foregroundStyle(palette.accent)
                    }
                }
                actions
            }
            .navigationTitle(action == .cleanup ? "批量删除记录" : "导出数据").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .disabled(working).interactiveDismissDisabled(working)
            .fileExporter(
                isPresented: $exporting, document: pending?.file,
                contentTypes: [pending?.type ?? JournalDocument.excel],
                defaultFilename: pending?.name, onCompletion: finishExport, onCancellation: { pending = nil }
            )
            .onAppear { month = state.day }
            .onChange(of: selection) { _, _ in saved = nil }
            .task(id: filter) {
                preview = nil
                failure = nil
                saved = nil
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                refresh()
            }
        }
    }

    private var dates: some View {
        Section {
            Picker("日期范围", selection: $period) {
                Text("按年").tag(Period.year)
                if action == .export {
                    Text("按月").tag(Period.month)
                    Text("全部").tag(Period.all)
                } else {
                    Text("保留近一年").tag(Period.older)
                    Text("自选时段").tag(Period.days)
                }
            }.recordPicker(type)
            switch period {
            case .year, .month:
                let annual = period == .year
                HStack {
                    IconButton(annual ? "前一年" : "前一个月", "chevron.left", accent: true) { shift(-1) }
                        .disabled(annual && year <= 1)
                    Spacer()
                    Text(annual ? String(year) + " 年" : month.label("yyyy 年 M 月"))
                        .font(.title3.weight(.semibold)).monospacedDigit()
                    Spacer()
                    IconButton(annual ? "后一年" : "后一个月", "chevron.right", accent: true) { shift(1) }
                        .disabled(annual && year > RecordCleanup.previousYear())
                }.buttonStyle(.borderless)
            case .older, .all: EmptyView()
            case .days:
                DatePicker("开始日期", selection: $start, in: ...end, displayedComponents: .date)
                DatePicker("结束日期", selection: $end, in: start...Date.now, displayedComponents: .date)
            }
        } header: {
            Text(action == .cleanup ? "删除范围" : "导出范围")
        } footer: {
            if period != .month { Text(dateSummary) }
        }
    }

    private func shift(_ offset: Int) {
        if period == .year {
            year += offset
        } else {
            month = Calendar(identifier: .gregorian).date(byAdding: .month, value: offset, to: month) ?? month
        }
    }

    @ViewBuilder private var exportOptions: some View {
        let excel = selection.format == .excel
        Section {
            Picker("文件格式", selection: Binding(get: { selection.format }, set: { selection.setFormat($0) })) {
                Text("Excel (.xlsx)").tag(ExportSelection.Format.excel)
                Text("CSV").tag(ExportSelection.Format.csv)
            }.recordPicker(type)
            ForEach(ExportSelection.Table.allCases, id: \.self) { table in
                tableRow(table, excel: excel)
            }
            if !excel && selection.scope == .bills {
                Toggle("附带账单地点名称和时间", isOn: $selection.includePlaces).tint(palette.button)
            }
        } header: {
            Text("文件格式与内容")
        } footer: {
            if selection.selected.isEmpty {
                Text("请至少勾选一张表。")
            } else if excel {
                Text(selection.selected.count == 2 ? "两张工作表将保存在同一个 Excel 文件中。" : "只导出勾选的工作表。")
            } else {
                Text("CSV 每次只能导出一张表。")
            }
        }
    }

    private func tableRow(_ table: ExportSelection.Table, excel: Bool) -> some View {
        let selected = selection.selected.contains(table)
        let symbol =
            excel
            ? (selected ? "checkmark.square.fill" : "square") : (selected ? "largecircle.fill.circle" : "circle")
        return Button {
            selection.toggle(table)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3).foregroundStyle(selected ? palette.accent : Ink.sub)
                Text(table.rawValue)
                Spacer(minLength: 4)
                if let current {
                    Text(
                        table == .bills
                            ? "\(current.billCount) 笔" : "\(current.linkedCount + current.independentCount) 条"
                    )
                    .font(.subheadline).foregroundStyle(Ink.sub).monospacedDigit()
                }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(Press()).accessibilityLabel(table.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var cleanupOptions: some View {
        Section {
            Picker("记录类型", selection: $scope) {
                Text("全部类型").tag(RecordCleanup.Scope.all)
                Text("账单").tag(RecordCleanup.Scope.bills)
                Text("独立位置").tag(RecordCleanup.Scope.visits)
            }.recordPicker(type)
        } header: {
            Text("记录类型")
        } footer: {
            Text(scope == .visits ? "只处理独立位置，保留账单和关联地点。" : "关联地点按账单的消费日期一同处理。")
        }
        if let current {
            Section("待删除记录") {
                if current.isEmpty {
                    Text("所选范围内没有记录").foregroundStyle(Ink.sub)
                } else {
                    if scope != .visits {
                        LabeledContent("账单", value: "\(current.billCount) 笔")
                        LabeledContent("关联地点", value: "\(current.linkedCount) 条")
                    }
                    if scope != .bills {
                        LabeledContent("独立位置", value: "\(current.independentCount) 条")
                    }
                }
            }
        }
    }

    private var actions: some View {
        Section {
            if saved != nil {
                Label("Excel 已保存，本机记录已保留", systemImage: "checkmark.circle").foregroundStyle(Ink.positive)
            }
            if action == .export || (period == .year && scope == .all) {
                Button {
                    prepareExport()
                } label: {
                    Label(action == .export ? exportTitle : "先备份为双表 Excel", systemImage: "square.and.arrow.up")
                        .foregroundStyle(hasSelection ? palette.accent : Ink.sub)
                }.disabled(!hasSelection)
            }
            if action == .cleanup || saved != nil {
                Button(role: .destructive) {
                    confirming = true
                } label: {
                    Label(saved == nil ? "删除所选记录" : "删除已导出的记录", systemImage: "trash")
                        .foregroundStyle(current?.isEmpty == false ? Ink.red : Ink.sub)
                }
                .disabled(current?.isEmpty != false)
                .alert("确定从本机永久删除？", isPresented: $confirming, presenting: current) { plan in
                    Button("取消", role: .cancel) {}
                    Button("确认删除", role: .destructive) { remove(plan) }
                } message: { plan in
                    Text("\(dateSummary)\n\(plan.counts)。\n请确认已备份，删除后无法撤销。")
                }
            }
            if working { ProgressView("正在处理") }
        } footer: {
            if saved != nil {
                Text("核对工作簿后再决定是否删除。删除后无法撤销。")
            } else if action == .cleanup {
                Text("删除后无法撤销。请先导出并核对所选记录。")
            } else if current != nil && !hasSelection && !selection.selected.isEmpty {
                Text("所选范围内没有对应记录，请更改日期或工作表。")
            } else if selection.selected.contains(.visits) {
                Text("位置记录含精确坐标。账单地点随消费日期归档，独立位置按定位日期归档。")
            } else {
                Text("导出后仍会保留本机记录。")
            }
        }
    }

    private func refresh() {
        failure = nil
        do { preview = try RecordCleanup.preview(filter.range, scope: scope, in: context) } catch {
            showError(error)
        }
    }

    private func prepareExport() {
        guard let plan = current, let scope = selection.scope, hasSelection, !working else { return }
        working = true
        Task { @MainActor in
            await Task.yield()
            defer { working = false }
            do {
                let target = scope == .all ? plan : try RecordCleanup.preview(plan.range, scope: scope, in: context)
                let excel = selection.format == .excel
                let data: Data
                var archive: RecordCleanup.Archive?
                if excel {
                    data = try RecordCleanup.workbook(target, in: context)
                    if scope == .all && period == .year { archive = try RecordCleanup.archive(plan, in: context) }
                } else {
                    let csv = try RecordCleanup.archive(target, in: context, includePlaces: selection.includePlaces)
                    data = scope == .bills ? csv.bills.data : csv.visits.data
                }
                let title = scope == .all ? "年度记录" : (scope == .bills ? "消费记录" : "位置记录")
                let periodName = period == .year ? String(year) : (period == .month ? month.label("yyyy-MM") : "全部")
                let prefix = state.demo ? "示例迹账-" : "迹账-"
                let kind = scope == .all && period != .year ? "账单和位置" : title
                pending = Output(
                    file: JournalDocument(data), name: prefix + kind + "-" + periodName,
                    type: excel ? JournalDocument.excel : .commaSeparatedText, archive: archive)
                exporting = true
            } catch { showError(error) }
        }
    }

    private func finishExport(_ result: Result<URL, Error>) {
        defer { pending = nil }
        guard let pending else { return }
        switch result {
        case .success:
            if let archive = pending.archive {
                saved = archive
            } else {
                dismiss()
                state.show("导出成功，本机记录已保留")
            }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { showError(error) }
        }
    }

    private func remove(_ plan: RecordCleanup.Preview) {
        guard !working, !plan.isEmpty else { return }
        working = true
        Task { @MainActor in
            await Task.yield()
            defer { working = false }
            do {
                guard plan.range == filter.range, plan.scope == scope, saved != nil || action == .cleanup
                else { throw RecordCleanup.Failure.changed }
                try RecordCleanup.delete(plan, in: context, matching: saved)
                dismiss()
                state.show("已删除 " + plan.counts)
            } catch { showError(error) }
        }
    }

    private func showError(_ error: Error) {
        preview = nil
        saved = nil
        failure =
            (error as? RecordCleanup.Failure)?.localizedDescription
            ?? (error as? LedgerError)?.localizedDescription ?? "无法完成操作。记录已保留，请重新核对后再试。"
    }
}

extension RecordCleanup.Preview {
    fileprivate var counts: String {
        var parts: [String] = []
        if billCount > 0 { parts.append("\(billCount) 笔账单") }
        if linkedCount > 0 { parts.append("\(linkedCount) 条关联地点") }
        if independentCount > 0 { parts.append("\(independentCount) 条独立位置") }
        return parts.joined(separator: "、")
    }
}

extension View {
    @ViewBuilder fileprivate func recordPicker(_ type: DynamicTypeSize) -> some View {
        if type >= .xxLarge { pickerStyle(.menu) } else { pickerStyle(.segmented) }
    }
}
