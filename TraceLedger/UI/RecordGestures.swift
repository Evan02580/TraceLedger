import SwiftData
import SwiftUI

/// Choose just one action from the initial touch, even if the finger later crosses a divider.
enum JournalTarget: Hashable {
    case heading, week
    case row(UUID)
    case day

    static func hit(_ start: CGPoint, bounds: [JournalTarget: CGRect]) -> Self {
        // A scrolled-off row may still report a frame underneath the fixed heading.
        for target in [Self.heading, .week] {
            if let frame = bounds[target], start.y >= frame.minY, start.y <= frame.maxY { return target }
        }
        for (region, frame) in bounds {
            guard case .row = region else { continue }
            // The strip around the separator belongs to day navigation, never deletion.
            if frame.insetBy(dx: 0, dy: min(9, max(0, (frame.height - 44) / 2))).contains(start) {
                return region
            }
        }
        return .day
    }

    func dayOffset(for delta: CGFloat) -> Int {
        guard delta != 0 else { return 0 }
        let direction = delta < 0 ? 1 : -1
        switch self {
        case .day: return direction
        case .heading, .week: return 7 * direction
        case .row: return delta > 0 ? -1 : 0
        }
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
    private var revision = 0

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
            step = direction
            translation = direction == 0 ? 0 : max(-width, min(width, distance))
        case .finish(let destination):
            if reduceMotion {
                guard destination != 0 else { return }
                commit(destination, from: day, state: state)
                return
            }
            guard step != 0 else { return }
            let advance = destination == step
            let landing: CGFloat = advance ? (step > 0 ? -width : width) : 0
            let token = revision
            settling = true
            withAnimation(.easeOut(duration: advance ? 0.23 : 0.18), completionCriteria: .logicallyComplete) {
                translation = landing
                if advance && !browsingWeek { amountOpacity = 0 }
            } completion: {
                guard self.settling, self.revision == token else { return }
                if advance, state.day == day { self.commit(destination, from: day, state: state) }
                self.reset(fadeIn: advance)
            }
        }
    }

    func reset(fadeIn: Bool = false) {
        revision &+= 1
        step = 0
        translation = 0
        settling = false
        withAnimation(fadeIn ? .easeOut(duration: 0.18) : nil) { amountOpacity = 1 }
    }
}

struct SlidingJournalRows<Rows: View>: View {
    let slide: JournalSlide
    let day: Date
    @ViewBuilder let rows: (Date, Bool) -> Rows

    var body: some View {
        ZStack(alignment: .topLeading) {
            rows(day, true)
                .id(day)
                .offset(x: slide.browsingWeek ? 0 : slide.translation)
            if !slide.browsingWeek && slide.step != 0 {
                rows(day.addingDays(slide.step), false)
                    .id(slide.step)
                    .offset(x: slide.translation + (slide.step > 0 ? slide.width : -slide.width))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(!slide.settling)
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

private struct JournalBounds: PreferenceKey {
    static let defaultValue: [JournalTarget: CGRect] = [:]
    static func reduce(value: inout [JournalTarget: CGRect], nextValue: () -> [JournalTarget: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Keep one reference in the journal environment. Only the active row observes each pan sample.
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
    func swipeRegion(_ target: JournalTarget) -> some View {
        background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: JournalBounds.self, value: [target: geo.frame(in: .named("journalSwipe"))])
            }
        }
    }

    func deletableRow(_ id: UUID) -> some View {
        modifier(RecordRow(id: id)).swipeRegion(.row(id))
    }

    func journalSwipes(rows: [UUID] = [], remove: @escaping (UUID) -> Void) -> some View {
        modifier(JournalSwipes(slide: nil, day: nil, rows: rows, remove: remove))
    }

    func journalPaging(
        slide: JournalSlide, day: Date, rows: [UUID], remove: @escaping (UUID) -> Void
    ) -> some View {
        modifier(JournalSwipes(slide: slide, day: day, rows: rows, remove: remove))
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

private struct JournalSwipes: ViewModifier {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var regions: [JournalTarget: CGRect] = [:]
    @State private var target: JournalTarget?
    @State private var reveal = RowReveal()
    let slide: JournalSlide?
    let day: Date?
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
            .onPreferenceChange(JournalBounds.self) { frames in
                let previousFrames = regions
                regions = frames
                guard let openID = reveal.id else { return }
                guard let frame = frames[.row(openID)] else {
                    close()
                    return
                }
                if target == nil, let old = previousFrames[.row(openID)], abs(frame.minY - old.minY) > 1 {
                    close()
                }
            }
            .contentShape(Rectangle())
            .gesture(HorizontalPan(moved: move))
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating { cancel() }
            }
            .onChange(of: day) { _, _ in cancel() }
            .onChange(of: rows) { _, _ in cancel() }
            .onDisappear { cancel() }
    }

    private func close() {
        reveal.close()
        target = nil
    }

    private func cancel() {
        close()
        if let slide, slide.settling || slide.step != 0 { slide.reset() }
    }

    private func pageDrag(_ drag: JournalPageDrag) {
        guard let slide, let day else { return }
        slide.move(drag, from: day, state: state, reduceMotion: reduce)
    }

    private func delete(_ id: UUID) {
        close()
        remove(id)
    }

    private func move(_ phase: UIGestureRecognizer.State, _ start: CGPoint, _ dx: CGFloat) {
        switch phase {
        case .began:
            guard slide?.settling != true else { return }
            let hit = JournalTarget.hit(start, bounds: regions)
            target = hit
            // A row owns only leftward pans on day pages. Other lists use right swipes to close.
            if case .row(let id) = hit, slide == nil || dx < 0 {
                reveal.begin(id, dx: dx)
            } else {
                reveal.close()
                pageDrag(.moving(step: hit.dayOffset(for: dx), translation: dx))
            }
        case .changed:
            if let openID = reveal.id, target == .row(openID) {
                reveal.move(dx)
            } else if let target {
                pageDrag(.moving(step: target.dayOffset(for: dx), translation: dx))
            }
        case .ended:
            guard let target else { return }
            self.target = nil
            if let id = reveal.id, target == .row(id) {
                let threshold = min(225, max(116, (regions[target]?.width ?? 360) * 0.48))
                if -dx >= threshold {
                    delete(id)
                } else {
                    withAnimation(animation) { reveal.settle(dx) }
                }
            } else {
                pageDrag(.finish(step: abs(dx) >= 46 ? target.dayOffset(for: dx) : 0))
            }
        default:
            if target != nil && reveal.id == nil { pageDrag(.finish(step: 0)) }
            withAnimation(animation) { close() }
        }
    }
}

struct UndoRecordBanner: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(AppState.self) private var state
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var failure: String?

    var body: some View {
        Group {
            if let message = state.recordUndo.message {
                HStack(spacing: 16) {
                    Text(message).font(.subheadline.weight(.medium))
                    Button {
                        do {
                            try state.recordUndo.undo(in: context)
                        } catch { failure = error.localizedDescription }
                    } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward").font(.subheadline.bold())
                            .frame(minHeight: 46).contentShape(Rectangle())
                    }.foregroundStyle(palette.panel).accessibilityLabel("撤销")
                }
                .foregroundStyle(palette.panel)
                .padding(.horizontal, 20)
                .background(Ink.main, in: Capsule())
                .shadow(color: .black.opacity(0.13), radius: 7, y: 3)
                .padding(.bottom, 10)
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
