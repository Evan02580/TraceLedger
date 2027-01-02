import XCTest

@testable import TraceLedger

final class ReceiptOrderTests: XCTestCase {
    private let now = Receipt.parseDate("2026/05/06 12:18", now: .now)!
    private let order = """
        12:18
        12:40-12:55预计送达
        订单信息
        餐具数量
        商家按餐量提供
        配送服务美团快送＞
        下单时间 2026-05-06 12:16:05
        支付方式 在线支付
        商品费用
        SUNTEA山谷・手打柠檬茶（河畔购物…＞日进商家粉丝群
        。共1件
        合计¥16
        费用明细～
        """

    func testDeliveryOrderUsesShopAboveTotalAndDropsClippedBranch() {
        let result = Receipt.local(order, now: now)
        XCTAssertEqual(result.draft.product, "SUNTEA山谷·手打柠檬茶")
        XCTAssertEqual(result.draft.category, .food)
        XCTAssertEqual(result.draft.cents, 1600)
        XCTAssertEqual(result.draft.time.label("HH:mm"), "12:16")
        XCTAssertNil(AutomaticReview.reason(for: result, text: order, now: now))
    }

    func testCompleteBranchAndSplitTotal() {
        for total in ["共2件 合计 ￥18.50", "共2件\n合 计\n￥\n18.50"] {
            let text = "商品费用\n山谷面馆（西门店） >\n进商家粉丝群\n\(total)"
            let result = Receipt.local(text, now: now)
            XCTAssertEqual(result.draft.product, "山谷面馆(西门店)")
            XCTAssertEqual(result.draft.cents, 1850)
            XCTAssertNil(AutomaticReview.reason(for: result, text: text, now: now))
        }
    }

    func testModelRecognizesBrandButCannotInventMissingBranch() {
        let local = Receipt.local(order, now: now)
        for brand in ["suntea 山谷•手打柠檬茶", "山谷", "山谷手打柠檬茶（河畔购物中心店）", "美团外卖", "未知商户"] {
            var draft = local.draft
            draft.product = brand
            local.reconcileOrderMerchant(in: &draft)
            XCTAssertEqual(draft.product, local.draft.product, brand)
            let result = Recognition(draft: draft, usedModel: true)
            XCTAssertNil(AutomaticReview.reason(for: result, text: order, now: now), brand)
        }
        var other = local.draft
        other.product = "另一家奶茶店"
        local.reconcileOrderMerchant(in: &other)
        let wrongShop = Recognition(draft: other, usedModel: true)
        XCTAssertNotNil(AutomaticReview.reason(for: wrongShop, text: order, now: now))
    }

    func testMissingShopCancelledOrderAndConflictingTotalsNeedReview() {
        let noShop = "配送服务\n美团快送\n商品费用\n进商家粉丝群\n共1件\n合计¥16"
        XCTAssertTrue(Receipt.local(noShop, now: now).draft.product.isEmpty)
        for text in [noShop, "订单已取消\n" + order, order + "\n合计¥18", order + "\n实付金额¥20"] {
            let result = Receipt.local(text, now: now)
            XCTAssertNotNil(AutomaticReview.reason(for: result, text: text, now: now))
        }
        let discounted = order + "\n已优惠¥2\n实付金额¥14"
        let result = Receipt.local(discounted, now: now)
        XCTAssertEqual(result.draft.cents, 1400)
        XCTAssertNil(AutomaticReview.reason(for: result, text: discounted, now: now))
    }
}
