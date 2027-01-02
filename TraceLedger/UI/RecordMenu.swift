import SwiftUI

/// A tap opens the record. Once a hold has opened the menu, lifting the finger
/// must not also trigger the underlying button.
struct RecordMenuButton<Label: View>: View {
    @Environment(\.ledgerPalette) private var palette
    var showsEdit = false
    let open: () -> Void
    let remove: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var presented = false
    @State private var holding = false

    var body: some View {
        let button = Button {
            if !presented && !holding { open() }
        } label: {
            label()
        }
        .buttonStyle(Press())
        Group {
            if showsEdit {
                button.gesture(ResidentHold(holding: $holding, presented: $presented))
            } else {
                button.simultaneousGesture(LongPressGesture().onEnded { _ in presented = true })
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: presented) { _, open in open }
        .background(presented ? palette.chip : .clear, in: RoundedRectangle(cornerRadius: 12))
        .background {
            RecordMenuAnchor(presented: $presented, edit: showsEdit ? open : nil, remove: remove)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .accessibilityAction(named: "删除", remove)
    }
}

/// Observe the hold alongside the list's native reorder gesture. Once the
/// finger moves, the list owns the drag even if it ends back on the same row.
private struct ResidentHold: UIGestureRecognizerRepresentable {
    @Binding var holding: Bool
    @Binding var presented: Bool

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGPoint?

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let point = press.location(in: press.view?.window)
        let coordinator = context.coordinator
        switch press.state {
        case .began:
            coordinator.start = point
            holding = true
            presented = true
        case .changed:
            if let start = coordinator.start, hypot(point.x - start.x, point.y - start.y) > 10 {
                coordinator.start = nil
                presented = false
            }
        default:
            presented = press.state == .ended && coordinator.start != nil
            coordinator.start = nil
            holding = false
        }
    }
}

/// Anchor the system's horizontal edit menu to the row without offering clipboard actions.
private struct RecordMenuAnchor: UIViewRepresentable {
    @Binding var presented: Bool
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
            interaction.view?.bounds ?? .null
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
