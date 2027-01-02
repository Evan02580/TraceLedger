import Foundation

extension Draft {
    // Receipts and older records may include a refund. Only the final expense is editable.
    var amountForEditing: String {
        guard !refund.isEmpty else { return amount }
        return cents.map { Money.string($0, grouped: false) } ?? ""
    }

    func resolvingAmount(_ input: String) -> Draft? {
        // A fully refunded record can still have its merchant or category corrected.
        if input == "0.00", cents == 0 { return self }
        guard let value = AmountExpression.resolved(input) else { return nil }
        if value == amountForEditing { return self }
        var result = self
        result.amount = value
        result.refund = ""
        return result
    }
}

/// Editable amounts can end in a decimal separator or an operator. Only complete,
/// positive expressions that fit a ledger payment may be committed.
enum AmountExpression {
    struct Edit: Equatable {
        let text: String
        let caret: Int
    }

    static func edit(_ text: String, replacing range: NSRange, with insertion: String) -> Edit? {
        guard let bounds = Range(range, in: text), insertion.utf8.count <= 512 else { return nil }
        var before = text[..<bounds.lowerBound]
        let after = text[bounds.upperBound...]
        let input = insertion == "," ? "." : canonical(insertion)
        if input.count == 1, let next = input.first, operators.contains(next),
            let previous = before.last, operators.contains(previous), after.isEmpty, range.length == 0
        {
            before = before.dropLast()
        }
        let proposed = String(before) + input + String(after)
        guard let value = normalized(proposed) else { return nil }
        return Edit(text: value, caret: max(0, value.utf16.count - after.utf16.count))
    }

    static func hasOperation(_ text: String) -> Bool {
        text.contains(where: operators.contains)
    }

    static func resolved(_ text: String) -> String? {
        guard let expression = normalized(text), expression.last?.isNumber == true else { return nil }
        var sum = Fraction()
        var term = Fraction()
        var operation: Character = "+"
        var start = expression.startIndex
        while start < expression.endIndex {
            let end = expression[start...].firstIndex(where: operators.contains) ?? expression.endIndex
            guard let number = Decimal(string: String(expression[start..<end]), locale: posix) else { return nil }
            switch operation {
            case "+", "−":
                guard sum.add(term) else { return nil }
                term = Fraction(numerator: operation == "+" ? number : -number)
            case "×":
                guard multiply(&term.numerator, by: number) else { return nil }
            case "÷":
                guard number != 0, multiply(&term.denominator, by: number) else { return nil }
            default: return nil
            }
            if end == expression.endIndex { break }
            operation = expression[end]
            start = expression.index(after: end)
        }
        guard sum.add(term), sum.numerator > 0 else { return nil }
        var result = sum.numerator / sum.denominator
        guard !result.isNaN else { return nil }
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &result, 2, .plain)
        guard rounded > 0, rounded < 1_000_000_000 else { return nil }
        let cents = NSDecimalNumber(decimal: rounded * 100).intValue
        return Money.string(cents, grouped: false)
    }

    private static let operators = "+−×÷"
    private static let posix = Locale(identifier: "en_US_POSIX")

    private static func canonical(_ text: String) -> String {
        let half = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        return half.replacingOccurrences(of: "乘以", with: "×").replacingOccurrences(of: "除以", with: "÷")
            .replacingOccurrences(of: "乘", with: "×").replacingOccurrences(of: "除", with: "÷")
            .replacingOccurrences(of: "加", with: "+").replacingOccurrences(of: "减", with: "−")
            .replacingOccurrences(of: "*", with: "×").replacingOccurrences(of: "/", with: "÷")
            .replacingOccurrences(of: "-", with: "−")
    }

    /// Reject malformed pastes as a whole. Removing unknown characters could change the amount.
    private static func normalized(_ text: String) -> String? {
        guard text.utf8.count <= 512 else { return nil }
        let raw = canonical(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.contains(",") || raw.first == "¥" {
            guard let cents = Money.cents(raw) else { return nil }
            return Money.string(cents, grouped: false)
        }
        var output = ""
        var integer = 0
        var decimals: Int?
        var space = false
        for ch in raw {
            if ch.isWhitespace {
                space = true
                continue
            }
            if operators.contains(ch) {
                guard integer > 0, decimals != 0 else { return nil }
                integer = 0
                decimals = nil
            } else {
                guard !space || integer == 0 else { return nil }
                if ch == "." {
                    guard decimals == nil else { return nil }
                    if integer == 0 {
                        output.append("0")
                        integer = 1
                    }
                    decimals = 0
                } else if ch.isASCII, ch.isNumber {
                    if let count = decimals {
                        guard count < 2 else { return nil }
                        decimals = count + 1
                    } else {
                        guard integer < 9 else { return nil }
                        integer += 1
                    }
                } else {
                    return nil
                }
            }
            space = false
            output.append(ch)
        }
        return output.count <= 120 ? output : nil
    }

    // Keep division exact across terms. For example, 0.01/3 + 0.01/6 is exactly half a cent.
    private struct Fraction {
        var numerator = Decimal.zero
        var denominator = Decimal(1)

        mutating func add(_ term: Fraction) -> Bool {
            var other = term.numerator
            if denominator != term.denominator {
                guard multiply(&numerator, by: term.denominator),
                    multiply(&other, by: denominator),
                    multiply(&denominator, by: term.denominator)
                else { return false }
            }
            var current = numerator
            return NSDecimalAdd(&numerator, &current, &other, .plain) == .noError
        }
    }

    private static func multiply(_ value: inout Decimal, by factor: Decimal) -> Bool {
        var lhs = value
        var rhs = factor
        return NSDecimalMultiply(&value, &lhs, &rhs, .plain) == .noError
    }
}
