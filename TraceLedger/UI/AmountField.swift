import SwiftUI
import UIKit

struct AmountField<Field: Hashable>: View {
    @Environment(\.ledgerPalette) private var palette
    @Binding var text: String
    let focus: FocusState<Field?>.Binding
    let equals: Field

    var body: some View {
        let editing = Binding(
            get: { focus.wrappedValue == equals },
            set: { active in
                if active {
                    focus.wrappedValue = equals
                } else if focus.wrappedValue == equals {
                    focus.wrappedValue = nil
                }
            })
        HStack(spacing: 8) {
            Text("¥").font(.title.bold()).foregroundStyle(palette.accent).accessibilityHidden(true)
            AmountInput(text: $text, active: editing)
                .focused(focus, equals: equals)
                .frame(maxWidth: .infinity, minHeight: 50)
            if AmountExpression.hasOperation(text) {
                let value = AmountExpression.resolved(text)
                Text("= " + (value ?? "—"))
                    .font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(value == nil ? Ink.sub : palette.accent)
                    .lineLimit(1).minimumScaleFactor(0.55).frame(maxWidth: 142, alignment: .trailing)
                    .accessibilityLabel(value.map { "计算结果 " + $0 + " 元" } ?? "暂无结果")
                    .accessibilityIdentifier("amountResult")
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private struct AmountInput: UIViewRepresentable {
    @Environment(\.ledgerPalette) private var palette
    @Binding var text: String
    @Binding var active: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = "0.00"
        field.accessibilityLabel = "支出金额"
        field.accessibilityIdentifier = "amount"
        field.textColor = UIColor(Ink.main)
        field.tintColor = UIColor(palette.accent)
        let font = UIFont.monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        let face = UIFont(descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor, size: 34)
        field.font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: face, maximumPointSize: 40)
        field.adjustsFontForContentSizeCategory = true
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 18
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.keyboardType = .decimalPad
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.delegate = context.coordinator
        field.inputAccessoryView = context.coordinator.operators(for: field)
        return field
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 160, height: 50)
    }

    func updateUIView(_ field: UITextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if field.text != text { field.text = text }
        guard field.isFirstResponder != active else { return }
        DispatchQueue.main.async { [weak coordinator, weak field] in
            guard let coordinator, let field, field.window != nil else { return }
            if coordinator.parent.active { field.becomeFirstResponder() } else { field.resignFirstResponder() }
        }
    }

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: AmountInput

        init(_ parent: AmountInput) {
            self.parent = parent
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.active = true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            let raw = textField.text ?? ""
            if parent.text == raw, let amount = AmountExpression.resolved(raw) {
                parent.text = amount
            }
            parent.active = false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
        }

        func textField(
            _ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String
        ) -> Bool {
            if let edit = AmountExpression.edit(field.text ?? "", replacing: range, with: string) {
                apply(edit, to: field)
            }
            return false
        }

        private func apply(_ edit: AmountExpression.Edit, to field: UITextField) {
            field.text = edit.text
            if let point = field.position(from: field.beginningOfDocument, offset: edit.caret) {
                field.selectedTextRange = field.textRange(from: point, to: point)
            }
            parent.text = edit.text
        }

        private func insert(_ symbol: String, in field: UITextField) {
            let text = field.text ?? ""
            if symbol == "=" {
                guard let amount = AmountExpression.resolved(text) else { return }
                apply(.init(text: amount, caret: amount.utf16.count), to: field)
            } else if let selection = field.selectedTextRange {
                let range = NSRange(
                    location: field.offset(from: field.beginningOfDocument, to: selection.start),
                    length: field.offset(from: selection.start, to: selection.end))
                if let edit = AmountExpression.edit(text, replacing: range, with: symbol) {
                    apply(edit, to: field)
                }
            }
        }

        func operators(for field: UITextField) -> UIView {
            let palette = parent.palette
            let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 375, height: 52), inputViewStyle: .keyboard)
            bar.autoresizingMask = [.flexibleWidth]
            bar.backgroundColor = UIColor(palette.canvas)
            bar.isOpaque = true
            let stack = UIStackView()
            stack.distribution = .fillEqually
            stack.spacing = 8
            stack.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(stack)
            let width = stack.widthAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.widthAnchor, constant: -24)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                stack.heightAnchor.constraint(equalToConstant: 44),
                stack.widthAnchor.constraint(lessThanOrEqualToConstant: 560), width,
            ])
            let keys = [
                ("+", "plus", "加", "amountAdd"), ("−", "minus", "减", "amountSubtract"),
                ("×", "multiply", "乘", "amountMultiply"), ("÷", "divide", "除", "amountDivide"),
                ("=", "equal", "等于", "amountEquals"),
            ]
            for (symbol, icon, spoken, id) in keys {
                var style = symbol == "=" ? UIButton.Configuration.filled() : .tinted()
                style.cornerStyle = .large
                style.baseBackgroundColor = UIColor(palette.button)
                style.baseForegroundColor = UIColor(symbol == "=" ? palette.buttonLabel : palette.accent)
                style.image = UIImage(
                    systemName: icon,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
                let button = UIButton(configuration: style)
                button.addAction(
                    UIAction { [weak self, weak field] _ in
                        guard let field else { return }
                        self?.insert(symbol, in: field)
                    }, for: .primaryActionTriggered)
                button.accessibilityLabel = spoken
                button.accessibilityIdentifier = id
                stack.addArrangedSubview(button)
            }
            return bar
        }
    }
}
