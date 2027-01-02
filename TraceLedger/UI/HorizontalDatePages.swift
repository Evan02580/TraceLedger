import SwiftUI

/// Keep a complete swipe that starts during another page's landing. Resolve its
/// neighbors only when it reaches the front, after the selected date changes.
struct DatePageSwipes {
    struct Swipe {
        let id = UUID()
        var dx: CGFloat = 0
        var translation: CGFloat = 0
        var released = false
        var advance = false

        func target(previous: Date?, next: Date?) -> Date? {
            dx == 0 ? nil : dx > 0 ? previous : next
        }
    }

    private var pending: [Swipe] = []
    var current: Swipe? { pending.first }
    var releasedID: UUID? { current?.released == true ? current?.id : nil }

    mutating func pan(_ phase: UIGestureRecognizer.State, dx: CGFloat) {
        if phase == .began { pending.append(Swipe()) }
        guard let index = pending.indices.last, !pending[index].released else { return }
        if phase == .began || phase == .changed {
            // While queued, count finger travel toward the threshold only. Catching up
            // on that distance in one frame would make the next page jump.
            if index == 0 {
                let moved = pending[index].translation + (dx - pending[index].dx)
                pending[index].translation = min(max(0, dx), max(min(0, dx), moved))
            }
            pending[index].dx = dx
        } else {
            pending[index].released = true
            pending[index].advance = phase == .ended && abs(dx) >= 46 && dx.sign == pending[index].dx.sign
        }
    }

    mutating func finish(_ id: UUID) {
        guard id == releasedID else { return }
        pending.removeFirst()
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
    @State private var landing: CGFloat?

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
        let drag = swipes.current?.translation ?? 0
        let translation = preview == nil ? 0 : landing ?? min(width, max(-width, drag))
        return ZStack(alignment: .topLeading) {
            ForEach([selection, preview].compactMap { $0 }.sorted(), id: \.self) { date in
                let current = date == selection
                let origin: CGFloat = current ? 0 : date < selection ? -width : width
                page(date, current && swipes.current == nil)
                    .offset(x: origin + translation)
                    .allowsHitTesting(current && swipes.current == nil)
                    .accessibilityHidden(!current)
            }
        }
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
                landing = nil
            }
        }
        guard !reduceMotion, target != nil else {
            finish()
            return
        }
        // Move the two existing pages as one. Never animate the date binding, header or query.
        withAnimation(.easeOut(duration: destination == nil ? 0.16 : 0.21), completionCriteria: .removed) {
            landing = destination == nil ? 0 : swipe.dx > 0 ? width : -width
        } completion: {
            finish()
        }
    }

    private func reset() {
        swipes = DatePageSwipes()
        landing = nil
    }
}
