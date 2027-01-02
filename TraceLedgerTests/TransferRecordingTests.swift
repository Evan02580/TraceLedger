import SwiftData
import XCTest

@testable import TraceLedger

@MainActor
final class TransferRecordingTests: XCTestCase {
    private let group = """
        19:32
        97
        小松发起的群收款
        共￥150.00，均摊为5份，每份金额￥30.00
        活动收款
        """
    private let members = """
        2人未支付，2人已支付
        小竹
        待支付 ￥30.00
        小兰
        待支付 ￥30.00
        小梅
        已支付 ￥30.00
        小菊
        已支付 ￥30.00
        """

    func testGroupPaymentRecordsOnlyMyShareAndChecksDuplicates() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let now = Date()
        let input = ReceiptInput.text("\(group)\n已支付￥30.00\n\(members)")
        let first = try await ShortcutRecorder.process(input, in: context, locations: nil, key: nil, now: now)
        let second = try await ShortcutRecorder.process(input, in: context, locations: nil, key: nil, now: now)
        let bills = try context.fetch(FetchDescriptor<Bill>())
        XCTAssertEqual(bills.count, 1)
        let bill = try XCTUnwrap(bills.first)
        XCTAssertEqual(first.route, .bill(bill.id))
        XCTAssertEqual(bill.cents, 3000)
        XCTAssertEqual(bill.category, .transfer)
        XCTAssertEqual(second.reason, ShortcutRecorder.duplicateReason)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingReceipt>()), 1)
    }

    func testSentRedPacketAndTransferAreExpenses() async throws {
        let box = try Ledger.container(memory: true)
        for (text, cents) in [
            ("红包已发出\n红包金额 ￥26.80", 2680), ("转账成功\n￥88.50\n收款方 小溪", 8850),
        ] {
            let result = try await ShortcutRecorder.process(
                .text(text), in: box.mainContext, locations: nil, key: nil)
            guard case .bill = result.route else { return XCTFail(text) }
            XCTAssertEqual(result.draft.cents, cents)
            XCTAssertEqual(result.draft.category, .transfer)
        }
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Bill>()), 2)
    }

    func testPaymentDetailsAndSplitOCRUseOnlyTheActualDebit() {
        let now = Date()
        for (text, cents) in [
            ("\(group)\n已 支 付\n￥\n60.00\n\(members)", 6000),
            ("群收款\n共\n¥90.00\n每份金额\n¥30.00\n已支付 ¥60.00", 6000),
            ("转账给小兰\n-35.00\n当前状态\n对方已收款", 3500),
            ("转账成功\n¥88.50\n已支付\n付款方式 余额", 8850),
            ("微信红包\n-26.80\n支付成功", 2680),
            ("你发出的红包\n45.00元\n已领取1/3个\n小松\n15.00元", 4500),
        ] {
            let result = Receipt.local(text, now: now)
            XCTAssertEqual(result.draft.cents, cents, text)
            XCTAssertEqual(result.draft.category, .transfer, text)
            XCTAssertNil(AutomaticReview.reason(for: result, text: text, now: now), text)
        }
        let shop = "商户名称 山谷面馆\n支付宝红包 -2元\n实付 28元"
        let result = Receipt.local(shop, now: now)
        XCTAssertEqual(result.draft.category, .food)
        XCTAssertEqual(result.draft.cents, 2800)
        XCTAssertNil(AutomaticReview.reason(for: result, text: shop, now: now))
    }

    func testOthersPaymentsIncomeAndReturnedTransfersStayPending() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let inputs = [
            "\(group)\n待支付￥30.00\n\(members)", "\(group)\n2人已支付\n小梅\n已支付￥30.00",
            "\(group)\n小梅 已支付¥30", "\(group)\n已支付¥30\n实付¥20\n\(members)",
            "\(group)\n已支付¥30\n已支付¥30", "97\n转账成功", "微信红包\n+26.80\n已领取",
            "收到红包 26.80元", "转账收入\n+88.50", "转账给小溪\n-88.50\n已退回",
        ]
        for text in inputs {
            let result = try await ShortcutRecorder.process(.text(text), in: context, locations: nil, key: nil)
            guard case .review = result.route else { return XCTFail(text) }
        }
        let pending = try context.fetch(FetchDescriptor<PendingReceipt>())
        XCTAssertEqual(pending.count, inputs.count)
        XCTAssertTrue(pending.allSatisfy { !$0.allowOvernight })
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 0)
    }
}
