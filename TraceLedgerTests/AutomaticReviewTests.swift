import XCTest

@testable import TraceLedger

final class AutomaticReviewTests: XCTestCase {
    private let now = Receipt.parseDate("2027/01/02 12:00", now: .now)!
    private let stamp = "2027/01/01 11:33"
    private var sample: String { "商户名称 星巴克\n支付时间 \(stamp)\n订单金额 35.00\n实付金额 ¥31.00" }

    func testDateAndTimeJoinedByVision() {
        let text = "商户名称 山野面包房\n交易时间 2027/01/0115:01\n订单金额 ￥32.80\n优惠券 ￥5.00\n实付金额 ￥27.80"
        let result = Receipt.local(text, now: now)
        XCTAssertEqual(result.draft.time.label("yyyy/MM/dd HH:mm"), "2027/01/01 15:01")
        XCTAssertEqual(result.draft.cents, 2780)
        XCTAssertNil(AutomaticReview.reason(for: result, text: text, now: now))
        for stamp in ["2027/01/115:01", "2027/01/0135:01", "2027/02/3015:01"] {
            let invalid = text.replacingOccurrences(of: "2027/01/0115:01", with: stamp)
            XCTAssertNotNil(AutomaticReview.reason(for: Receipt.local(invalid, now: now), text: invalid, now: now))
        }
    }

    func testAcceptsOrdinaryReceiptsWithoutRequiringStatusOrCategory() {
        let demo = Samples.receipt()
        XCTAssertNil(AutomaticReview.reason(for: Receipt.local(demo), text: demo))
        for text in [
            sample, "\(stamp)|其他|31.00|南门打印店",
            "微信支付\n账单详情\n山野面包房\n-23.00\n当前状态\n已支付\n支付时间\n2027年1月1日 11:23:34\n支付方式\n零钱",
            "支付宝\n交易成功\n收款方\n大川面馆\n-17.65\n付款时间 12-31 17:53",
            "商家 学校光盘行动\n-15.77\n交易时间 \(stamp)\n创建时间 2027/01/01 11:30",
            "商户名称 山野面包房\n订单金额 ¥28.00\n交易时间 \(stamp)\n实付金额 25.00\n退款金额 5.00",
            "商户名称 山野面包房\n交易金额 28.00\n优惠 3.00\n交易时间 \(stamp)\n实付 25.00",
        ] {
            let result = Receipt.local(text, now: now)
            XCTAssertNil(AutomaticReview.reason(for: result, text: text, now: now), text)
        }
    }

    func testNoTimestampUsesCaptureTimeAndIgnoresUnrelatedClocks() {
        let captured = now.addingTimeInterval(41)
        let bill = "商户名称 小巷面馆\n实付金额 ¥19.00"
        for text in [
            bill, "11:57\n12:10-12:45预计送达\n" + bill, "预计送达时间 2027/01/02 13:20\n" + bill,
            "2027/01/02 12:15-12:30预计送达\n" + bill,
        ] {
            let result = Receipt.local(text, now: captured)
            XCTAssertNil(result.message)
            XCTAssertEqual(result.draft.time, captured)
            XCTAssertNil(AutomaticReview.reason(for: result, text: text, now: captured))
        }
        let clock = bill + "\n支付时间 11:48:53"
        let result = Receipt.local(clock, now: captured)
        XCTAssertEqual(result.draft.time.label("yyyy/MM/dd HH:mm"), "2027/01/02 11:48")
        XCTAssertNil(AutomaticReview.reason(for: result, text: clock, now: captured))
        let yesterday = bill + "\n付款时间 昨天 19:35\n下单时间 2027/01/01 19:30"
        let paid = Receipt.local(yesterday, now: captured)
        XCTAssertEqual(paid.draft.time.label("yyyy/MM/dd HH:mm"), "2027/01/01 19:35")
        XCTAssertNil(AutomaticReview.reason(for: paid, text: yesterday, now: captured))
    }

    func testThreeDayThresholdIsElapsedTimeOnBothSidesAndAlsoAppliesToStructuredInput() {
        for minutes in [-4321, -4320, -4319, 0, 370, 4319, 4320, 4321] {
            let stamp = now.addingTimeInterval(Double(minutes * 60)).label("yyyy/MM/dd HH:mm")
            let bill = "商户名称 小巷面馆\n实付金额 ¥19.00\n下单时间 \(stamp)"
            for text in [bill, "\(stamp)|餐饮|19.00|小巷面馆"] {
                let result = Receipt.local(text, now: now)
                XCTAssertEqual(result.draft.time.label("yyyy/MM/dd HH:mm"), stamp)
                XCTAssertEqual(
                    AutomaticReview.reason(for: result, text: text, now: now),
                    abs(minutes) >= 4320 ? AutomaticReview.distantTime : nil, text)
            }
        }
    }

    func testModelMustAgreeWithSourceButCanReadSingleLineOCR() {
        var parsed = Receipt.local(sample, now: now)
        parsed.usedModel = true
        let single = "账单详情 商户名称：星巴克 付款时间：\(stamp):56 实付金额 ￥31.00"
        XCTAssertNil(AutomaticReview.reason(for: parsed, text: single, now: now))
        for text in [
            "商户名称 星巴克\n实付金额 ¥31.00",
            "商户名称 星巴克\n交易时间 \(stamp)",
            "商户名称 星巴克\n交易时间 2027-01-01 11:33\n账户余额 ¥31.00",
            "支付金额 ¥31.00\n交易时间 \(stamp)",
            "商户名称 星巴克\n支付时间 2027/01/01 11:35\n支付金额 ¥31.00",
            "商户名称 星巴克\n支付时间 \(stamp)\n支付金额 ¥32.00",
        ] {
            XCTAssertNotNil(AutomaticReview.reason(for: parsed, text: text, now: now), text)
        }
        parsed.draft.amount = "35.00"
        XCTAssertNotNil(AutomaticReview.reason(for: parsed, text: sample, now: now))
        parsed = Receipt.local(sample, now: now)
        parsed.message = "模型暂时不可用。已改用本机识别，请核对后保存。"
        XCTAssertNotNil(AutomaticReview.reason(for: parsed, text: sample, now: now))
    }

    func testAmbiguityRefundAndNonPaymentsNeedReview() {
        for text in [
            "未支付\n" + sample, "收款成功\n" + sample, "支付失败\n" + sample, "交易关闭\n" + sample,
            "商户名称 面馆\n当前状态 已取消\n实付金额 18.00", "商户名称 面馆\n交易状态：失败\n实付金额 18.00",
            "商户名称 面馆\n账户余额\n¥31.00", "商户名称 面馆\n原价\n¥31.00",
            "商户名称\n实付 31.00\n交易时间 \(stamp)", "\(stamp)|其他|31.00|未知商户",
            "交易类型 收入\n" + sample, sample + "\n已全额退款", sample + "\n退款金额 31.00",
            sample + "\n" + sample, sample + "\n实付金额 17.20", sample + "\n交易时间 2027/01/01 11:35",
            "商户名称 星巴克\n订单金额 35.00\n-31.00\n交易时间 \(stamp)",
            "商户名称 星巴克\n实付金额 ¥31.00\n付款时间 2035/01/01 11:35",
            "商户名称 星巴克\n实付金额 ¥31.00\n付款时间 2026/02/30 11:35",
        ] {
            let result = Receipt.local(text, now: now)
            XCTAssertNotNil(AutomaticReview.reason(for: result, text: text, now: now), text)
        }
    }
}
