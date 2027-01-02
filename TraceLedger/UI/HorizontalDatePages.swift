import SwiftUI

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
    @State private var preview: Date?
    @State private var translation: CGFloat = 0
    @State private var settling = false

    var body: some View {
        VStack(spacing: 0) {
            header()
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
                pan(phase, dx: dx, width: width, target: dx > 0 ? previous : next)
            }
        )
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: { size in
            reset()
            width = size
        }
        .onDisappear { reset() }
    }

    private var pages: some View {
        ZStack(alignment: .topLeading) {
            ForEach([selection, preview].compactMap { $0 }.sorted(), id: \.self) { date in
                let current = date == selection
                let origin: CGFloat = current ? 0 : date < selection ? -width : width
                page(date, current && preview == nil && !settling)
                    .offset(x: origin + translation)
                    .allowsHitTesting(current)
                    .accessibilityHidden(!current)
            }
        }
    }

    private func pan(_ phase: UIGestureRecognizer.State, dx: CGFloat, width: CGFloat, target: Date?) {
        guard !settling, width > 0 else { return }
        if phase == .began || phase == .changed {
            guard !reduceMotion else { return }
            if preview != target { preview = target }
            translation = target == nil ? 0 : min(width, max(-width, dx))
            return
        }
        let advance = phase == .ended && abs(dx) >= 46
        guard let preview else {
            if advance, let target { selection = target }
            return
        }
        let commit = advance && target == preview
        settling = true
        withAnimation(.easeOut(duration: commit ? 0.23 : 0.18)) {
            if commit {
                self.preview = selection
                selection = preview
            }
            translation = 0
        } completion: {
            reset()
        }
    }

    private func reset() {
        settling = false
        preview = nil
        translation = 0
    }
}
