import SwiftData
import SwiftUI

/// Choose just one action from the initial touch, even if the finger later crosses a divider.
enum JournalTarget: Hashable {
    case heading, week, day

    static func hit(_ start: CGPoint, bounds: [JournalTarget: CGRect]) -> Self {
        for target in [Self.heading, .week] {
            if let frame = bounds[target], start.y >= frame.minY, start.y <= frame.maxY { return target }
        }
        return .day
    }

    func dayOffset(for delta: CGFloat) -> Int {
        guard delta != 0 else { return 0 }
        let direction = delta < 0 ? 1 : -1
        return self == .day ? direction : 7 * direction
    }
}

enum JournalPageDrag {
    case moving(step: Int, translation: CGFloat)
    case finish(step: Int)
}

/// A week swipe moves only the date strip. Day swipes move the rows and fade the two totals.
@MainActor @Observable
final class JournalSlide {
    static let pageSpacing: CGFloat = 18
    private(set) var width: CGFloat = 0
    private(set) var step = 0
    private(set) var translation: CGFloat = 0
    private(set) var settling = false
    private(set) var amountOpacity = 1.0
    @ObservationIgnored private(set) var source: Date?
    @ObservationIgnored private var destination = 0
    @ObservationIgnored private var revision = 0

    var browsingWeek: Bool { abs(step) == 7 }
    var dayStep: Int { browsingWeek ? 0 : step }
    var dayProgress: CGFloat {
        guard dayStep != 0, width > 0 else { return 0 }
        return min(1, abs(translation) / width)
    }

    func resize(to pageWidth: CGFloat) {
        // Adding the adjacent list can change the measured width by a fraction of a pixel.
        guard abs(pageWidth - width) >= 0.5 else { return }
        reset()
        width = pageWidth
    }

    private func commit(_ offset: Int, from day: Date, state: AppState) {
        if abs(offset) == 7 {
            state.journalWeekOffset += offset / 7
        } else {
            state.day = day.addingDays(offset)
        }
    }

    func move(_ drag: JournalPageDrag, from day: Date, state: AppState, reduceMotion: Bool) {
        guard !settling, width > 0 else { return }
        switch drag {
        case .moving(let direction, let distance):
            guard !reduceMotion else { return }
            source = day
            if step != direction { step = direction }
            translation = direction == 0 ? 0 : max(-width, min(width, distance))
        case .finish(let destination):
            if reduceMotion {
                guard destination != 0 else { return }
                commit(destination, from: day, state: state)
                return
            }
            guard step != 0 else { return }
            let advance = destination == step
            self.destination = advance ? destination : 0
            let landing: CGFloat = advance ? (step > 0 ? -width : width) : 0
            let token = revision
            settling = true
            withAnimation(.easeOut(duration: advance ? 0.20 : 0.16), completionCriteria: .logicallyComplete) {
                translation = landing
                if advance && !browsingWeek { amountOpacity = 0 }
            } completion: {
                guard self.revision == token else { return }
                self.finishLanding(in: state)
            }
        }
    }

    // A second pan can start before the previous animation completes. Resolve the
    // old selection once, so the new drag is relative to the page the user reached.
    func finishLanding(in state: AppState, interrupted: Bool = false) {
        guard settling else { return }
        let advance = destination != 0 && source == state.day
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = interrupted
        withTransaction(transaction) {
            if advance { commit(destination, from: state.day, state: state) }
            reset(fadeIn: advance && !interrupted)
        }
    }

    func reset(fadeIn: Bool = false) {
        revision &+= 1
        source = nil
        destination = 0
        step = 0
        translation = 0
        settling = false
        withAnimation(fadeIn ? .easeOut(duration: 0.18) : nil) { amountOpacity = 1 }
    }
}

struct JournalAmountFade: ViewModifier {
    let slide: JournalSlide?
    func body(content: Content) -> some View {
        content.opacity(slide?.amountOpacity ?? 1)
    }
}

private struct JournalRowOffset: ViewModifier {
    let slide: JournalSlide
    func body(content: Content) -> some View {
        content.offset(x: slide.dayStep == 0 ? 0 : slide.translation)
            .allowsHitTesting(!slide.settling)
    }
}

struct SlidingJournalRows<Rows: View>: View {
    let slide: JournalSlide
    let day: Date
    @ViewBuilder let rows: (Date, Bool) -> Rows

    var body: some View {
        let step = slide.dayStep
        let dates = step == 0 ? [day] : [day, day.addingDays(step)].sorted()
        ZStack(alignment: .topLeading) {
            ForEach(dates, id: \.self) { date in
                let current = date == day
                rows(date, current)
                    .offset(x: current ? 0 : step > 0 ? slide.width : -slide.width)
                    .allowsHitTesting(current)
                    .accessibilityHidden(!current)
            }
        }
        .modifier(JournalRowOffset(slide: slide))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // Let the selection extend into the margins without changing row or page width.
        .padding(.horizontal, RecordSelection.journal.horizontal)
        .clipped()
        .padding(.horizontal, -RecordSelection.journal.horizontal)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: { width in
            slide.resize(to: width + JournalSlide.pageSpacing)
        }
    }
}

struct HorizontalPan: UIGestureRecognizerRepresentable {
    let moved: (UIGestureRecognizer.State, CGPoint, CGFloat) -> Void

    final class Direction: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > 1.45 * abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Direction { Direction() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let gesture = UIPanGestureRecognizer()
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = context.coordinator
        return gesture
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let delta = pan.translation(in: pan.view)
        let point = context.converter.localLocation
        // UIKit may begin a pan with zero translation but an established horizontal velocity.
        let dx: CGFloat =
            pan.state == .began && delta.x == 0 ? (pan.velocity(in: pan.view).x < 0 ? -1 : 1) : delta.x
        moved(pan.state, CGPoint(x: point.x - delta.x, y: point.y - delta.y), dx)
    }
}

private struct SwipeBounds<Target: Hashable>: PreferenceKey {
    static var defaultValue: [Target: CGRect] { [:] }
    static func reduce(value: inout [Target: CGRect], nextValue: () -> [Target: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    fileprivate func trackBounds<Target: Hashable>(_ target: Target) -> some View {
        background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: SwipeBounds<Target>.self, value: [target: geo.frame(in: .named("journalSwipe"))])
            }
        }
    }

    func swipeRegion(_ target: JournalTarget) -> some View { trackBounds(target) }

    func journalPaging(slide: JournalSlide, day: Date) -> some View {
        modifier(JournalPaging(slide: slide, day: day))
    }
}

private struct JournalPaging: ViewModifier {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var regions: [JournalTarget: CGRect] = [:]
    @State private var target: JournalTarget?
    let slide: JournalSlide
    let day: Date

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: "journalSwipe")
            .onPreferenceChange(SwipeBounds<JournalTarget>.self) { regions = $0 }
            .contentShape(Rectangle())
            .gesture(HorizontalPan(moved: move))
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating { cancel() }
            }
            .onChange(of: day) { _, value in
                if slide.source != value { cancel() }
            }
            .onDisappear { cancel() }
    }

    private func cancel() {
        target = nil
        if slide.settling || slide.step != 0 { slide.reset() }
    }

    private func move(_ phase: UIGestureRecognizer.State, _ start: CGPoint, _ dx: CGFloat) {
        if phase == .began {
            slide.finishLanding(in: state, interrupted: true)
            target = JournalTarget.hit(start, bounds: regions)
        }
        guard let target else { return }
        let step = target.dayOffset(for: dx)
        let drag: JournalPageDrag
        if phase == .began || phase == .changed {
            drag = .moving(step: step, translation: dx)
        } else {
            self.target = nil
            drag = .finish(step: phase == .ended && abs(dx) >= 46 ? step : 0)
        }
        slide.move(drag, from: state.day, state: state, reduceMotion: reduce)
    }
}

/// Only search and category results use swipe actions. Only the active row observes each pan sample.
@MainActor @Observable
final class RowReveal {
    static let diameter: CGFloat = 44
    static let distance: CGFloat = diameter + 16
    private(set) var id: UUID?
    private var width: CGFloat = 0
    @ObservationIgnored private var previous: CGFloat = 0

    func width(for row: UUID) -> CGFloat {
        row == id ? width : 0
    }

    func begin(_ row: UUID, dx: CGFloat) {
        previous = width(for: row)
        if row != id { id = row }
        move(dx)
    }

    func move(_ dx: CGFloat) {
        width = max(0, previous - dx)
    }

    func settle(_ dx: CGFloat) {
        if previous - dx > Self.distance / 2 {
            width = Self.distance
        } else {
            close()
        }
    }

    func close() {
        id = nil
        width = 0
        previous = 0
    }
}

private struct RowActions {
    var remove: (UUID) -> Void = { _ in }
    var close: () -> Void = {}
}

extension EnvironmentValues {
    @Entry fileprivate var rowActions = RowActions()
}

extension View {
    func swipeToDeleteRow(_ id: UUID) -> some View { modifier(RecordRow(id: id)).trackBounds(id) }

    func billListSwipes(rows: [UUID], remove: @escaping (UUID) -> Void) -> some View {
        modifier(BillListSwipes(rows: rows, remove: remove))
    }
}

private struct RecordRow: ViewModifier {
    @Environment(RowReveal.self) private var reveal
    @Environment(\.rowActions) private var actions
    let id: UUID
    func body(content: Content) -> some View {
        let width = reveal.width(for: id)
        HStack(spacing: 0) {
            content
                .accessibilityAction(named: "删除") { actions.remove(id) }
                .overlay {
                    if width > 0 {
                        Color.clear.contentShape(Rectangle()).onTapGesture { actions.close() }
                    }
                }
            // Keep the amount and the row's tap target clear of the delete button.
            Spacer(minLength: 0).frame(width: min(width, RowReveal.distance))
        }
        .offset(x: -max(0, width - RowReveal.distance))
        .overlay(alignment: .trailing) {
            if reveal.id == id {
                Button(role: .destructive) {
                    actions.remove(id)
                } label: {
                    Image(systemName: "trash").font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: RowReveal.diameter, height: RowReveal.diameter)
                        .background(Ink.destructiveFill, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除")
                .accessibilityHidden(width == 0)
                .allowsHitTesting(width > 0)
                .offset(x: RowReveal.distance - width)
            }
        }
        .clipped()
    }
}

private struct BillListSwipes: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var regions: [UUID: CGRect] = [:]
    @State private var dragging = false
    @State private var reveal = RowReveal()
    let rows: [UUID]
    let remove: (UUID) -> Void
    private var animation: Animation? { reduce ? nil : .snappy(duration: 0.2) }

    func body(content: Content) -> some View {
        content
            .environment(reveal)
            .environment(
                \.rowActions,
                RowActions(
                    remove: delete,
                    close: {
                        withAnimation(animation) { close() }
                    })
            )
            .coordinateSpace(name: "journalSwipe")
            .onPreferenceChange(SwipeBounds<UUID>.self) { frames in
                let previousFrames = regions
                regions = frames
                guard let openID = reveal.id else { return }
                guard let frame = frames[openID] else {
                    close()
                    return
                }
                if !dragging, let old = previousFrames[openID], abs(frame.minY - old.minY) > 1 {
                    close()
                }
            }
            .contentShape(Rectangle())
            .gesture(HorizontalPan(moved: move))
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating { close() }
            }
            .onChange(of: rows) { _, _ in
                if reveal.id != nil { close() }
            }
            .onDisappear { close() }
    }

    private func close() {
        reveal.close()
        dragging = false
    }

    private func delete(_ id: UUID) {
        close()
        remove(id)
    }

    private func move(_ phase: UIGestureRecognizer.State, _ start: CGPoint, _ dx: CGFloat) {
        switch phase {
        case .began:
            guard
                let row = regions.first(where: { _, frame in
                    frame.insetBy(dx: 0, dy: min(9, max(0, (frame.height - 44) / 2))).contains(start)
                })
            else {
                close()
                return
            }
            dragging = true
            reveal.begin(row.key, dx: dx)
        case .changed:
            if dragging { reveal.move(dx) }
        case .ended:
            guard dragging, let id = reveal.id else { return }
            dragging = false
            let threshold = min(225, max(116, (regions[id]?.width ?? 360) * 0.48))
            if -dx >= threshold {
                delete(id)
            } else {
                withAnimation(animation) { reveal.settle(dx) }
            }
        default:
            withAnimation(animation) { close() }
        }
    }
}

struct UndoRecordBanner: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var failure: String?

    @ViewBuilder private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .circular)
        if #available(iOS 26.0, *), !reduceTransparency {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(palette.panel)
                .overlay(shape.strokeBorder(Ink.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
    }

    var body: some View {
        Group {
            if let message = state.recordUndo.message {
                let layout =
                    textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                layout {
                    Text(message).font(.subheadline.weight(.medium))
                        .foregroundStyle(Ink.main)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    Button {
                        do {
                            try state.recordUndo.undo(in: context)
                        } catch { failure = error.localizedDescription }
                    } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward").font(.subheadline.bold())
                            .foregroundStyle(Ink.red)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("撤销")
                }
                .padding(.horizontal, 20)
                // The four-tab bar has a fixed width on iPad and follows the phone's side margins.
                .frame(maxWidth: widthClass == .regular ? 336 : .infinity)
                .background { surface }
                .padding(.horizontal, 21).padding(.bottom, 10)
                .transition(.opacity)
            }
        }
        .animation(reduce ? nil : .easeInOut(duration: 0.15), value: state.recordUndo.message)
        .alert("无法撤销", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }
}
