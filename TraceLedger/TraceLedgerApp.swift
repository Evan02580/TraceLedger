import SwiftData
import SwiftUI

@main
struct TraceLedgerApp: App {
    @UIApplicationDelegateAdaptor(QuickActionDelegate.self) private var delegate
    @State private var state = AppState.shared
    init() {
        ReceiptNotifications.install { route in AppState.shared.receive(route) }
    }
    var body: some Scene {
        WindowGroup {
            if let container = state.container, let locations = state.locations {
                JournalHome()
                    .modelContainer(container)
                    .environment(state)
                    .environment(locations)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .environment(\.ledgerTheme, state.theme)
                    .tint(state.theme.palette.accent)
                    .foregroundStyle(Ink.main)
                    .preferredColorScheme(state.appearance.colorScheme)
            } else {
                ContentUnavailableView(
                    "本机账本暂时无法打开", systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("请检查可用空间并重新打开迹账。已有文件不会被覆盖。"))
            }
        }
    }
}

struct JournalHome: View {
    @Environment(AppState.self) private var state
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.scenePhase) var phase
    @Environment(\.horizontalSizeClass) private var contentWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG && targetEnvironment(simulator) && VERIFY_RECEIPT_NOTIFICATIONS
    @State private var sentSample = false
    #endif
    var body: some View {
        @Bindable var app = state
        TabView(selection: $app.tab) {
            ForEach(SectionTab.allCases, id: \.self) { tab in
                NavigationStack {
                    Group {
                        switch tab {
                        case .ledger: Daybook(day: state.day)
                        case .places: Footprints(day: state.day)
                        case .report: Report()
                        case .settings: Settings()
                        }
                    }
                    .background(palette.page.ignoresSafeArea())
                    .toolbar(.hidden, for: .navigationBar)
                    .overlay(alignment: .bottom) {
                        if tab == state.tab, state.modal == nil { UndoRecordBanner() }
                    }
                }
                .environment(\.horizontalSizeClass, contentWidth)
                .tag(tab)
                .tabItem { Image(systemName: tab.icon).accessibilityLabel(tab.rawValue) }
            }
        }
        // Keep the native icon-only bar at the bottom on iPad, without narrowing the page or its sheets.
        .environment(\.horizontalSizeClass, .compact)
        .onChange(of: state.tab) { previous, _ in
            guard previous == .settings, state.settingsPage != nil else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { state.settingsPage = nil }
        }
        .overlay(alignment: .top) {
            if let toast = state.toast {
                Text(toast).font(.subheadline.bold()).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .foregroundStyle(palette.panel).background(Ink.main, in: Capsule())
                    .padding(.top, 8).allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.toast)
        .sheet(item: $app.modal, onDismiss: { state.resumeNotifications() }) { modal in
            Group {
                switch modal.screen {
                case .tutorial:
                    TutorialView(firstLaunch: state.needsTutorial, finish: state.finishTutorial)
                case .information(let document):
                    AboutDocumentView(document: document)
                case .manual:
                    NavigationStack {
                        ExpenseForm(
                            initial: Draft(category: .food, time: state.day.sameDay(.now) ? .now : state.day))
                    }
                case .edit(let bill): NavigationStack { ExpenseForm(initial: bill.draft, editing: bill) }
                case .review(let item):
                    NavigationStack {
                        let draft = item.draft
                        ExpenseForm(
                            initial: draft,
                            recognition: Recognition(draft: draft, message: item.reason, usedModel: item.usedModel),
                            pending: item)
                    }
                case .calendar: DayPicker(selection: state.day)
                case .search: Browse()
                case .recap: DayReview()
                case .capture(let input): CaptureEntry(input: input)
                case .visit(let id): VisitDetail(id: id)
                case .resident(let place, let pending):
                    PlacePicker(resident: place, suggestedName: pending ?? "") { saved in
                        state.locations?.saveResident(saved, replacing: pending)
                    }
                case .recordPlace:
                    PlacePicker(initial: nil, independent: true) { point in
                        try state.saveManualVisit(point)
                    }
                case .prompts: ReceiptPromptEditor(initial: state.receiptPrompts)
                case .export: RecordsSheet(action: .export)
                case .cleanup: RecordsSheet(action: .cleanup)
                case .cover: CoverEditor()
                case .transfer: ImportSheet()
                case .category(let c, let rows): Browse(category: c, ids: Set(rows.map(\.id)))
                }
            }
            .tint(palette.accent).foregroundStyle(Ink.main)
            .preferredColorScheme(state.appearance.colorScheme)
            .overlay(alignment: .bottom) {
                switch modal.screen {
                case .search, .category, .recap: UndoRecordBanner()
                default: EmptyView()
                }
            }
        }
        .onOpenURL { url in
            if url == WidgetLedger.home { state.receiveHomeAction(.home) }
        }
        .onChange(of: state.busy) { _, busy in if !busy { state.resumeNotifications() } }
        .onChange(of: state.covers.choice, initial: true) { _, cover in
            if !state.isolated { WidgetPublisher.refreshCover(cover) }
        }
        .onChange(of: phase, initial: true) { _, new in
            if new == .active {
                state.dayChanged()
                state.presentTutorialIfNeeded()
            }
            #if DEBUG && targetEnvironment(simulator) && VERIFY_RECEIPT_NOTIFICATIONS
            // Exercise background shortcuts only after the demo has left the foreground.
            if new == .background, state.demo, state.autoRecord, !sentSample,
                ProcessInfo.processInfo.arguments.contains("-verifyBackgroundReceipt")
            {
                sentSample = true
                Task { try? await Samples.runTestShortcut() }
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in state.dayChanged() }
    }
}
