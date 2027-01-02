import Foundation
import XCTest

@testable import TraceLedger

final class AmountExpressionTests: XCTestCase {
    func testEditingUsesTheActualExpenseAndNeverDeductsTwice() throws {
        var draft = Receipt.local("商户名称 便利店\n实付金额 25.00\n退款金额 5.00").draft
        XCTAssertEqual(draft.amountForEditing, "20.00")
        draft.category = .market
        XCTAssertEqual(draft.resolvingAmount("20.00"), draft)
        XCTAssertEqual(draft.resolvingAmount("25-5"), draft)
        let updated = try XCTUnwrap(draft.resolvingAmount("20.00-2.50"))
        XCTAssertEqual(updated.cents, 1750)
        XCTAssertEqual(updated.amountForEditing, "17.50")
        XCTAssertEqual(updated.refund, "")
        XCTAssertEqual(updated.category, .market)
        XCTAssertNil(draft.resolvingAmount("20-"))
    }

    func testExistingZeroExpenseIsEditableWithoutAllowingNewZeroPayments() {
        let old = Draft(product: "测试", amount: "16.00", refund: "16.00")
        XCTAssertEqual(old.amountForEditing, "0.00")
        XCTAssertEqual(old.resolvingAmount("0.00"), old)
        XCTAssertEqual(old.resolvingAmount("8")?.cents, 800)
        XCTAssertNil(Draft(product: "测试").resolvingAmount("0.00"))
    }

    private func append(_ input: String, to text: String) -> AmountExpression.Edit? {
        AmountExpression.edit(text, replacing: NSRange(location: text.utf16.count, length: 0), with: input)
    }

    func testPrecedenceAliasesAndPaymentFormat() {
        let examples = [
            "7": "7.00", ".2": "0.20", "0.01": "0.01", "￥1,234.56": "1234.56",
            " 12 + 6 × 4 ÷ 3 − 1.50 ": "18.50", "12+6*4/3-1.5": "18.50",
            "８／４＊２": "4.00", "１．５加３乘以２减２除以４": "7.00",
            "1−3+4": "2.00", "999999999.99": "999999999.99",
        ]
        for (input, expected) in examples {
            let amount = AmountExpression.resolved(input)
            XCTAssertEqual(amount, expected, input)
            XCTAssertEqual(amount.flatMap(Money.cents), Money.cents(expected), input)
        }
    }

    func testRoundOnlyTheFinalResultToCents() {
        for (input, expected) in [
            "100÷3": "33.33", "50/3": "16.67", "100/3*3": "100.00",
            "1.99÷2": "1.00", "0.1+0.2": "0.30", "0.01/3+0.01/6": "0.01",
            "0.01/2+0.01/2": "0.01", "1/3+1/3+1/3": "1.00", "3.45/0.03": "115.00",
        ] {
            XCTAssertEqual(AmountExpression.resolved(input), expected, input)
        }
    }

    func testInvalidOrIncompleteInputIsNeverSaved() {
        for input in [
            "", " ", ".", "0.", "1.", "2+", "9÷", "4×.", "5++2", "+1", "1+-2", "-2", "9-10",
            "0", "0.00", "12−12", "0.01/3", "1/0", "1/0.00+50", "0/0+1", "123.456",
            "1+0.015", "1e3", "2.3.4", "12 34", "1元+2", "3,00", "NaN", "infinity", "1=2",
            "1000000000", "999999999.99+0.01", "999999999.99+0.01/2", "500000000×2",
            String(repeating: "9+", count: 80) + "1",
        ] {
            XCTAssertNil(AmountExpression.resolved(input), input)
        }
    }

    func testTypingDecimalBackspaceAndReplacingOperator() throws {
        let zero = try XCTUnwrap(append(".", to: ""))
        XCTAssertEqual(zero, .init(text: "0.", caret: 2))
        let subtotal = try XCTUnwrap(append("25", to: zero.text))
        XCTAssertEqual(subtotal.text, "0.25")
        XCTAssertNil(append(".", to: subtotal.text))
        XCTAssertNil(append("6", to: subtotal.text))
        let plus = try XCTUnwrap(append("+", to: subtotal.text))
        XCTAssertEqual(append("/", to: plus.text), .init(text: "0.25÷", caret: 5))
        XCTAssertEqual(append(".", to: plus.text), .init(text: "0.25+0.", caret: 7))
        XCTAssertEqual(
            AmountExpression.edit(plus.text, replacing: NSRange(location: 4, length: 1), with: ""), subtotal)
        XCTAssertEqual(
            AmountExpression.edit("1", replacing: NSRange(location: 0, length: 1), with: ""),
            .init(text: "", caret: 0))
    }

    func testSelectionAndPasteAreAtomic() {
        let amount = "12.34"
        let all = NSRange(location: 0, length: amount.utf16.count)
        XCTAssertEqual(AmountExpression.edit(amount, replacing: all, with: "６０ ／ ４"), .init(text: "60÷4", caret: 4))
        XCTAssertEqual(
            AmountExpression.edit("12+34", replacing: NSRange(location: 2, length: 1), with: "*"),
            .init(text: "12×34", caret: 3))
        for paste in ["123.456", "5abc6", "1+2×3.456", "2..0", "12 34", "300元", "1++3"] {
            XCTAssertNil(AmountExpression.edit(amount, replacing: all, with: paste), paste)
        }
        XCTAssertNil(AmountExpression.edit(amount, replacing: NSRange(location: 25, length: 1), with: "7"))
    }
}
