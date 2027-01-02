import SwiftUI

/// A tap opens the record. Once a hold has opened the menu, lifting the finger
/// must not also trigger the underlying button.
struct RecordMenuButton<Label: View>: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    var showsEdit = false
    let open: () -> Void
    let remove: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var presented = false
    @State private var holding = false

    var body: some View {
        let selection = showsEdit ? RecordSelection.resident : RecordSelection.journal
        let button = Button {
            if !presented && !holding { open() }
        } label: {
            label()
        }
        .buttonStyle(Press())
        Group {
            if showsEdit {
                button.gesture(ResidentHold(holding: $holding, presented: $presented, enabled: isEnabled))
            } else {
                button.simultaneousGesture(LongPressGesture().onEnded { _ in presented = true })
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: presented) { _, open in open }
        .background(presented ? palette.chip : .clear, in: selection)
        .background {
            RecordMenuAnchor(
                presented: $presented, selection: selection, edit: showsEdit ? open : nil, remove: remove
            ).allowsHitTesting(false).accessibilityHidden(true)
        }
        .contentShape([.interaction, .accessibility], Rectangle())
        .accessibilityAction(named: "删除", remove)
    }
}

/// Only the background extends into the margins. The button keeps its original content shape.
struct RecordSelection: Shape {
    static let journal = Self(horizontal: 9, vertical: 0)
    static let resident = Self(horizontal: 8, vertical: 3)
    let horizontal: CGFloat
    let vertical: CGFloat

    func path(in rect: CGRect) -> Path {
        let bounds = rect.insetBy(dx: -horizontal, dy: -vertical)
        return RoundedRectangle(cornerRadius: 12).path(in: bounds)
    }
}

/// List defers a competing long press until the reorder gesture ends. Observe
/// touches without claiming them so the menu can appear while the finger is down.
private struct ResidentHold: UIGestureRecognizerRepresentable {
    @Binding var holding: Bool
    @Binding var presented: Bool
    let enabled: Bool

    final class Observer: UIGestureRecognizer {
        var hold: ResidentHold?
        private var start: CGPoint?
        private var pending: Task<Void, Never>?

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard start == nil, touches.count == 1 else {
                cancel()
                return
            }
            start = touches.first?.location(in: nil)
            pending = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let hold = self?.hold, hold.enabled else { return }
                hold.holding = true
                hold.presented = true
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let start, let point = touches.first?.location(in: nil) else { return }
            if hypot(point.x - start.x, point.y - start.y) > 10 { cancel() }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            // Leave the menu up for a tap, but never compete for the list's drag.
            state = .failed
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { cancel() }

        private func cancel() {
            if hold?.holding == true { hold?.presented = false }
            state = .failed
        }

        override func reset() {
            pending?.cancel()
            pending = nil
            start = nil
            if hold?.holding == true { hold?.holding = false }
            super.reset()
        }
    }

    func makeUIGestureRecognizer(context: Context) -> Observer {
        let observer = Observer()
        observer.delaysTouchesEnded = false
        return observer
    }

    func updateUIGestureRecognizer(_ observer: Observer, context: Context) {
        observer.hold = self
        observer.isEnabled = enabled
    }
}

/// Anchor the system's horizontal edit menu to the row without offering clipboard actions.
private struct RecordMenuAnchor: UIViewRepresentable {
    @Binding var presented: Bool
    let selection: RecordSelection
    let edit: (() -> Void)?
    let remove: () -> Void

    final class Coordinator: NSObject, UIEditMenuInteractionDelegate {
        lazy var interaction = UIEditMenuInteraction(delegate: self)
        var menu: RecordMenuAnchor?

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard let menu else { return nil }
            var actions = [UIAction]()
            if let edit = menu.edit { actions.append(UIAction(title: "编辑") { _ in edit() }) }
            actions.append(UIAction(title: "删除", attributes: .destructive) { _ in menu.remove() })
            return UIMenu(children: actions)
        }

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration
        ) -> CGRect {
            guard let bounds = interaction.view?.bounds, let menu else { return .null }
            // The system adds its own gap above or below the target rect.
            return bounds.insetBy(dx: 0, dy: 9 - menu.selection.vertical)
        }

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
            animator: UIEditMenuInteractionAnimating
        ) {
            if menu?.presented == true { menu?.presented = false }
            menu = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.addInteraction(context.coordinator.interaction)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard presented else {
            if context.coordinator.menu != nil { context.coordinator.interaction.dismissMenu() }
            return
        }
        guard context.coordinator.menu == nil else { return }
        context.coordinator.menu = self
        let point = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let configuration = UIEditMenuConfiguration(identifier: nil, sourcePoint: point)
        configuration.preferredArrowDirection = .down
        context.coordinator.interaction.presentEditMenu(with: configuration)
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.interaction.dismissMenu()
    }
}
