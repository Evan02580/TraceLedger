import SwiftUI

/// Keep a complete swipe that starts during another page's landing. Resolve its
/// neighbors only when it reaches the front, after the selected date changes.
@MainActor @Observable
final class DatePageSwipes {
    @MainActor @Observable
    final class Swipe {
        let id = UUID()
        @ObservationIgnored private(set) var dx: CGFloat = 0
        private var direction = 0
        var translation: CGFloat = 0
        var released = false
        var advance = false

        func move(to dx: CGFloat, visible: Bool) {
            // While queued, count finger travel toward the threshold only. Catching up
            // on that distance in one frame would make the next page jump.
            if visible {
                let moved = translation + (dx - self.dx)
                translation = min(max(0, dx), max(min(0, dx), moved))
            }
            self.dx = dx
            let sign = dx == 0 ? 0 : dx > 0 ? 1 : -1
            if sign != direction { direction = sign }
        }

        func target(previous: Date?, next: Date?) -> Date? {
            direction == 0 ? nil : direction > 0 ? previous : next
        }
    }

    private(set) var current: Swipe?
    @ObservationIgnored private var queued: [Swipe] = []
    var releasedID: UUID? { current?.released == true ? current?.id : nil }

    func pan(_ phase: UIGestureRecognizer.State, dx: CGFloat) {
        if phase == .began {
            if current == nil { current = Swipe() } else { queued.append(Swipe()) }
        }
        guard let swipe = queued.last ?? current, !swipe.released else { return }
        if phase == .began || phase == .changed {
            swipe.move(to: dx, visible: queued.isEmpty)
        } else {
            swipe.advance = phase == .ended && abs(dx) >= 46 && dx.sign == swipe.dx.sign
            swipe.released = true
        }
    }

    func finish(_ id: UUID) {
        guard id == releasedID else { return }
        current = queued.isEmpty ? nil : queued.removeFirst()
    }
}

/// Observe movement here so a pan sample only translates the existing pair of pages.
private struct DatePageOffset: ViewModifier {
    let swipe: DatePageSwipes.Swipe?
    let width: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: min(width, max(-width, swipe?.translation ?? 0)))
    }
}

/// Keep the incoming page alive across a horizontal swipe, including its chart or date grid.
struct HorizontalDatePages<Header: View, Page: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: Date
    let previous: Date?
    let next: Date?
    var verticalPage: VerticalEdge? = nil
    @ViewBuilder let header: () -> Header
    @ViewBuilder let page: (Date, Bool) -> Page

    @State private var width: CGFloat = 0
    @State private var swipes = DatePageSwipes()

    var body: some View {
        VStack(spacing: 0) {
            header().allowsHitTesting(swipes.current == nil)
            // Only the scrollable content changes identity. Keep the header and gesture surface in place.
            ZStack(alignment: .topLeading) {
                switch verticalPage {
                case .top: pages.transition(.move(edge: .top))
                case .bottom: pages.transition(.move(edge: .bottom))
                case nil: pages
                }
            }.clipped()
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(
            HorizontalPan { phase, _, dx in
                guard width > 0 else { return }
                swipes.pan(phase, dx: dx)
            }
        )
        .onChange(of: swipes.releasedID) { _, id in
            if let id { settle(id) }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: { size in
            guard abs(width - size) >= 0.5 else { return }
            reset()
            width = size
        }
        .onChange(of: verticalPage) { reset() }
        .onDisappear { reset() }
    }

    private var target: Date? {
        let date = swipes.current?.target(previous: previous, next: next)
        return date == selection ? nil : date
    }

    private var pages: some View {
        let preview = reduceMotion ? nil : target
        return ZStack(alignment: .topLeading) {
            ForEach([selection, preview].compactMap { $0 }.sorted(), id: \.self) { date in
                let current = date == selection
                let origin: CGFloat = current ? 0 : date < selection ? -width : width
                page(date, current && swipes.current == nil)
                    .offset(x: origin)
                    .allowsHitTesting(current && swipes.current == nil)
                    .accessibilityHidden(!current)
            }
        }
        .modifier(DatePageOffset(swipe: preview == nil ? nil : swipes.current, width: width))
    }

    private func settle(_ id: UUID) {
        guard let swipe = swipes.current, id == swipe.id else { return }
        let source = selection
        let destination = swipe.advance ? target : nil
        func finish() {
            // Resizing, leaving the tab or changing period invalidates the old animation.
            guard id == swipes.releasedID else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if selection == source, let destination { selection = destination }
                swipes.finish(id)
            }
        }
        guard !reduceMotion, target != nil else {
            finish()
            return
        }
        // Move the two existing pages as one. Never animate the date binding, header or query.
        withAnimation(.easeOut(duration: destination == nil ? 0.16 : 0.21), completionCriteria: .removed) {
            swipe.translation = destination == nil ? 0 : swipe.dx > 0 ? width : -width
        } completion: {
            finish()
        }
    }

    private func reset() {
        swipes = DatePageSwipes()
    }
}
