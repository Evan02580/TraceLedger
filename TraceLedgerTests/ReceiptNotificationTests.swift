import UserNotifications
import XCTest

@testable import TraceLedger

final class ReceiptNotificationTests: XCTestCase {
    private let preferences = NotificationPreferences(storage: nil)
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

    @MainActor func testSavedReceiptShowsTimeCategoryNetAmountThenMerchant() throws {
        let box = try Ledger.container(memory: true)
        var draft = sample
        draft.place = nil
        let bill = try Ledger.save(draft, in: box.mainContext)
        let outcome = ShortcutRecorder.Outcome(saved: bill)
        let requests = ReceiptNotifications.requests(for: outcome, masked: false)
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(ReceiptRoute(notificationID: request.identifier), .bill(bill.id))
        XCTAssertTrue(preferences.allows(request.identifier))
        XCTAssertNil(request.trigger)
        XCTAssertEqual(request.content.title, "已自动记账")
        XCTAssertEqual(request.content.body, sample.time.label("HH:mm") + " · 餐饮 · ¥27.80 · 小巷咖啡")
        XCTAssertTrue(request.content.userInfo.isEmpty)
        XCTAssertTrue(request.content.attachments.isEmpty)
        let hidden = try XCTUnwrap(ReceiptNotifications.requests(for: outcome, masked: true).first)
        XCTAssertEqual(hidden.identifier, request.identifier)
        XCTAssertEqual(hidden.content.body, sample.time.label("HH:mm") + " · 餐饮 · 小巷咖啡")
        XCTAssertTrue(hidden.content.userInfo.isEmpty)
    }

    @MainActor func testInAppSavesKeepFeedbackInTheAppEvenWithLocationAndAutomaticRecordingEnabled() throws {
        let state = AppState()
        try XCTSkipUnless(state.isolated)
        let context = try XCTUnwrap(state.container?.mainContext)
        state.autoRecord = true
        let bill = try Ledger.save(sample, in: context)
        state.didSaveBill(bill, editing: false, previousVisitID: nil)
        XCTAssertEqual(state.toast, "账单已保存")
        try state.saveManualVisit(Place(name: "书店", observedAt: .now))
        XCTAssertEqual(state.toast, "已在本机记录位置")
        var draft = sample
        draft.place = nil
        let other = try Ledger.save(draft, in: context)
        try Ledger.save(sample, editing: other, in: context)
        state.didSaveBill(other, editing: true, previousVisitID: nil)
        XCTAssertEqual(state.toast, "账单已保存")
    }

    @MainActor func testBackgroundLocationFollowsItsReceiptAndUsesTheObservationTime() throws {
        let box = try Ledger.container(memory: true)
        var draft = sample
        let time = sample.time.addingTimeInterval(180)
        draft.place = Place(name: "  咖啡店北门  ", observedAt: time, device: Point(lng: 117.1, lat: 39.1))
        let bill = try Ledger.save(draft, in: box.mainContext)
        let visit = try XCTUnwrap(bill.visit)
        let requests = ReceiptNotifications.requests(for: .init(saved: bill), masked: false)
        XCTAssertEqual(requests.map(\.content.title), ["已自动记账", "已记录位置"])
        let first = try XCTUnwrap(requests.first)
        let second = try XCTUnwrap(requests.last)
        XCTAssertFalse(first.content.body.contains("北门"))
        XCTAssertNotEqual(first.identifier, second.identifier)
        XCTAssertNil(first.trigger)
        let trigger = try XCTUnwrap(second.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertGreaterThan(trigger.timeInterval, 0)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(second.content.body, time.label("HH:mm") + " · 咖啡店北门")
        XCTAssertEqual(second.identifier, "visit." + visit.id.uuidString)
        XCTAssertTrue(second.content.userInfo.isEmpty && second.content.attachments.isEmpty)
        XCTAssertTrue(preferences.allows(second.identifier))
        XCTAssertNil(ReceiptRoute(notificationID: second.identifier))
    }

    func testIndependentVisitWithOnlyCoordinatesDoesNotExposeThem() {
        let place = Place(name: "", observedAt: .now, device: Point(lng: 117.1, lat: 39.1))
        let request = ReceiptNotifications.visitRequest(id: UUID(), place: place)
        XCTAssertNil(request.trigger)
        XCTAssertEqual(request.content.body, place.observedAt.label("HH:mm") + " · 已记录坐标")
        XCTAssertTrue(preferences.allows(request.identifier))
        XCTAssertFalse(preferences.allows("visit.invalid"))
        XCTAssertNil(ReceiptRoute(notificationID: request.identifier))
    }

    func testUnverifiedReceiptNeverDisplaysRawReasonOrDraft() throws {
        let secret = "识别原文 私密地址 29.90"
        for (reason, expected) in [
            ("可能重复", "重复"), ("金额不明", "金额"), ("商户不明", "商户"), ("时间不明", "时间"),
            ("疑似多笔", "多笔"), ("请核对交易状态", "付款成功"), ("未识别", "补填"), ("快捷指令", "重新截屏"), ("", "未自动保存"),
        ] {
            let item = try PendingReceipt(Recognition(draft: sample), reason: reason + secret, received: .now)
            let requests = ReceiptNotifications.requests(for: .init(review: item, draft: sample), masked: false)
            XCTAssertEqual(requests.count, 1)
            let request = try XCTUnwrap(requests.first)
            let message = request.content
            XCTAssertEqual(ReceiptRoute(notificationID: request.identifier), .review(item.id))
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
