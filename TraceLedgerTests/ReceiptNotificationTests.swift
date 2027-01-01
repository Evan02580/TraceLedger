import UserNotifications
import XCTest

@testable import TraceLedger

final class ReceiptNotificationTests: XCTestCase {
    private let sample = Draft(
        product: "小巷咖啡", category: .food, amount: "29.90", note: "个人备注",
        place: Place(name: "私密地址", observedAt: .now), refund: "2.10")

    func testRouteSurvivesColdLaunchAndRejectsUnknownIdentifiers() {
        let id = UUID()
        XCTAssertNotEqual(ReceiptRoute.bill(id).notificationID, ReceiptRoute.review(id).notificationID)
        XCTAssertEqual(ReceiptRoute(notificationID: "receipt.bill." + id.uuidString), .bill(id))
        XCTAssertEqual(ReceiptRoute(notificationID: "receipt.review." + id.uuidString), .review(id))
        for value in [
            "", "receipt.bill", "receipt.bill.invalid", "receipt.review.", "other.bill." + id.uuidString,
            "receipt.unknown." + id.uuidString, "receipt.bill." + id.uuidString + ".extra",
        ] {
            XCTAssertNil(ReceiptRoute(notificationID: value))
        }
    }

    func testSavedReceiptExposesOnlyMerchantNetAmountAndCategory() {
        let route = ReceiptRoute.bill(UUID())
        let request = ReceiptNotifications.request(route, draft: sample, reason: "识别原文", masked: false)
        XCTAssertEqual(ReceiptRoute(notificationID: request.identifier), route)
        XCTAssertNil(request.trigger)
        XCTAssertEqual(request.content.title, "已自动记账")
        XCTAssertEqual(request.content.body, sample.time.label("HH:mm") + " · 小巷咖啡 · ¥27.80 · 餐饮")
        XCTAssertTrue(request.content.userInfo.isEmpty)
        XCTAssertTrue(request.content.attachments.isEmpty)
        let hidden = ReceiptNotifications.request(route, draft: sample, reason: nil, masked: true)
        XCTAssertEqual(hidden.identifier, request.identifier)
        XCTAssertEqual(hidden.content.body, sample.time.label("HH:mm") + " · 小巷咖啡 · 餐饮")
        XCTAssertTrue(hidden.content.userInfo.isEmpty)
    }

    func testUnverifiedReceiptNeverDisplaysRawReasonOrDraft() {
        let route = ReceiptRoute.review(UUID())
        let secret = "识别原文 私密地址 29.90"
        for (reason, expected) in [
            ("可能重复", "重复"), ("金额不明", "金额"), ("商户不明", "商户"), ("时间不明", "时间"),
            ("疑似多笔", "多笔"), ("请核对交易状态", "付款成功"), ("未识别", "补填"), ("快捷指令", "重新截屏"), ("", "未自动保存"),
        ] {
            let request = ReceiptNotifications.request(route, draft: sample, reason: reason + secret, masked: false)
            let message = request.content
            XCTAssertEqual(ReceiptRoute(notificationID: request.identifier), route)
            XCTAssertEqual(message.title, "账单待确认")
            XCTAssertTrue(message.body.hasPrefix(sample.time.label("HH:mm") + " · "))
            XCTAssertTrue(message.attachments.isEmpty && message.userInfo.isEmpty)
            for value in ["识别原文", "私密地址", "29.90", "27.80", "个人备注", "小巷咖啡", "餐饮"] {
                XCTAssertFalse(message.body.contains(value))
            }
            XCTAssertTrue(message.body.contains(expected))
        }
    }

    func testAuthorizationStatesWithoutPromptingForSystemAccess() {
        XCTAssertTrue(ReceiptNotifications.authorized(.authorized))
        XCTAssertTrue(ReceiptNotifications.authorized(.provisional))
        XCTAssertTrue(ReceiptNotifications.authorized(.ephemeral))
        XCTAssertFalse(ReceiptNotifications.authorized(.denied))
        XCTAssertFalse(ReceiptNotifications.authorized(.notDetermined))
    }
}
