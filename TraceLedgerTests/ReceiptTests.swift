import AppIntents
import CoreLocation
import SwiftData
import UIKit
import XCTest

@testable import TraceLedger

final class ReceiptTests: XCTestCase {
    func testMoneyRequiresCents() {
        XCTAssertEqual(Money.cents("￥1,209.05"), 120905)
        XCTAssertEqual(Money.cents("9.1"), 910)
        XCTAssertEqual(Money.cents("５.２０"), 520)
        for invalid in ["", "0", "-12", "12.001", "1,2", "12..3", "NaN", "1234567890", "1e9"] {
            XCTAssertNil(Money.cents(invalid), invalid)
        }
    }

    func testChineseReceipt() throws {
        let parsed = Receipt.local(
            "账单详情\n商户名称：星巴克\n支付时间 2026年8月15日 12:36:19\n订单金额 80.00\n优惠券 30.00\n实付金额 ￥50.00\n退款金额 10.00")
        XCTAssertEqual(parsed.draft.cents, 4000)
        XCTAssertEqual(parsed.draft.category, .food)
        XCTAssertEqual(parsed.draft.product, "星巴克")
        XCTAssertEqual(parsed.draft.time.label("yyyy/MM/dd HH:mm"), "2026/08/15 12:36")
        XCTAssertFalse(Receipt.local("支付失败\n支付金额 32.00").draft.valid)
        XCTAssertEqual(Receipt.local("商家 学校光盘行动\n-15.77").draft.product, "学校食堂")
        XCTAssertEqual(Receipt.local("商品名称 鸡蛋\n商户名称 盒马鲜生\n-33.68").draft.category, .market)
        XCTAssertFalse(Receipt.local("商家 面馆\n实付 23.00\n退款金额 23.00").draft.valid)
    }

    func testInvalidResponsesAndYearRollover() throws {
        let now = try XCTUnwrap(Receipt.parseDate("2026/01/01 00:30", now: .now))
        XCTAssertEqual(Receipt.parseDate("12-31 23:09", now: now)?.label("yyyy/MM/dd HH:mm"), "2025/12/31 23:09")
        XCTAssertNil(Receipt.parseDate("2025/02/30 09:15", now: now))
        let valid = "2025/12/30 11:21|交通|2.00|地铁"
        XCTAssertEqual(try Receipt.modelLine(valid, now: now).cents, 200)
        for s in [
            "未识别到账单", valid + "|多余", valid + "\n" + valid, "2035/06/12 14:03|交通|22|出行",
            "2025/12/30 11:21|杂费|2.00|地铁", "2025/12/30 11:21|交通|-2.00|地铁",
        ] {
            XCTAssertThrowsError(try Receipt.modelLine(s, now: now))
        }
    }

    @MainActor func testTextAndPhotoNeedMerchantMatchBeforeAttachingLocation() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let fix = CLLocation(latitude: 39.12, longitude: 117.12)
        let now = fix.timestamp
        let text = "商户名称：星巴克\n实付金额：¥31.00"
        let ocr = try await TextReader.recognize(image: receiptImage(text))
        for (source, input) in [(ReceiptPromptSource.text, text), (.image, ocr)] {
            var draft = try await ServiceClient.live.recognize(input, key: nil, source: source, now: now).draft
            XCTAssertEqual(draft.source, source == .text ? .text : .screenshot)
            XCTAssertTrue(draft.shouldAttachLocation(enabled: true, now: now))
            let count = try context.fetchCount(FetchDescriptor<Visit>())
            draft.place = try? await locations.resolve(fix, bill: draft) { query in
                XCTAssertEqual(query.keyword, "星巴克")
                if source == .text { throw LedgerError.network }
                return MapResponse(status: "1", pois: [])
            }
            XCTAssertNil(draft.place)
            let unmatched = try Ledger.save(draft, in: context)
            XCTAssertNil(unmatched.visit)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), count)
            draft.place = try await locations.resolve(fix, bill: draft) { _ in
                let data = Data(#"{"status":"1","pois":[{"name":"星巴克","distance":25}]}"#.utf8)
                return try JSONDecoder().decode(MapResponse.self, from: data)
            }
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), count)
            XCTAssertFalse(draft.shouldAttachLocation(enabled: true, now: now))
            let bill = try Ledger.save(draft, in: context)
            let visit = try XCTUnwrap(bill.visit)
            XCTAssertEqual(visit.place.device, Point(lng: 117.12, lat: 39.12))
            XCTAssertEqual(visit.observedAt, now)
            XCTAssertTrue(visit.candidate)
            XCTAssertEqual(visit.origin, Source.expense.rawValue)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), count + 1)
        }
    }

    @MainActor func testNoAutomaticVisitWithoutLookupOrCoverage() async throws {
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: nil)
        var draft = Draft(product: "Coffee", category: .food, amount: "26", source: .shortcut)
        let fix = CLLocation(latitude: 39.12, longitude: 117.12)
        draft.place = try? await locations.capture(bill: draft)
        XCTAssertNil(draft.place)
        draft.place = try? await locations.resolve(fix, bill: draft)
        XCTAssertNil(draft.place)
        let outside = CLLocation(latitude: 37.75, longitude: -122.4)
        draft.place = try? await locations.resolve(outside, bill: draft) { _ in
            XCTFail("不应查询服务范围外的地点")
            return MapResponse(status: "1", pois: [])
        }
        XCTAssertNil(try Ledger.save(draft, in: box.mainContext).visit)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Visit>()), 0)
    }

    @MainActor func testReceiptLocationRespectsOptInTimeCategoryAndCancellation() async throws {
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: nil)
        let fix = CLLocation(latitude: 39.12, longitude: 117.12)
        let now = fix.timestamp
        var draft = Receipt.local("Coffee 28", now: now, source: .text).draft
        XCTAssertFalse(draft.shouldAttachLocation(enabled: locations.attach, now: now))
        locations.attach = true
        XCTAssertTrue(draft.shouldAttachLocation(enabled: locations.attach, now: now))
        XCTAssertFalse(draft.shouldAttachLocation(enabled: true, now: now.addingTimeInterval(900)))
        do {
            _ = try await locations.resolve(fix, bill: draft) { _ in throw CancellationError() }
            XCTFail("取消定位后不应再返回坐标")
        } catch is CancellationError {}
        draft.category = .online
        XCTAssertFalse(draft.shouldAttachLocation(enabled: true, now: now))
        draft.category = .food
        draft.product = " "
        XCTAssertFalse(draft.shouldAttachLocation(enabled: true, now: now))
    }

    @MainActor func testEditAndDeleteInLocalStore() throws {
        let container = try Ledger.container(memory: true)
        let context = container.mainContext
        let input = Draft(
            product: "示例饭馆", category: .food, amount: "16.80", time: .now,
            place: Place(name: "西门", observedAt: .now))
        let bill = try Ledger.save(input, in: context)
        XCTAssertEqual(bill.visit?.bill?.id, bill.id)
        XCTAssertTrue(Ledger.duplicate(input, in: [bill], except: nil))
        XCTAssertFalse(Ledger.duplicate(input, in: [bill], except: bill.id))
        var edit = bill.draft
        edit.amount = "30.25"
        edit.note = "晚饭"
        edit.place?.name = "北门"
        try Ledger.save(edit, editing: bill, in: context)
        let other = ModelContext(container)
        let rows = try other.fetch(FetchDescriptor<Bill>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.cents, 3025)
        XCTAssertEqual(rows.first?.note, "晚饭")
        XCTAssertEqual(rows.first?.visit?.title, "北门")
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<Visit>()), 1)
        try Ledger.addVisit(Place(name: "单独定位", observedAt: .now), source: .manual, in: context)
        context.delete(bill)
        try Ledger.commit(context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 0)
    }

    @MainActor func testDeleteOnlyLocation() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let item = try Ledger.save(
            .init(product: "商场", amount: "100", place: Place(name: "门店", observedAt: .now)), in: context)
        context.delete(try XCTUnwrap(item.visit))
        try Ledger.commit(context)
        XCTAssertNil(item.visit)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 1)
    }

    @MainActor private func receiptImage(_ text: String) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 520, height: 700)).pngData { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 520, height: 700))
            for (index, line) in text.components(separatedBy: .newlines).enumerated() {
                line.draw(
                    at: CGPoint(x: 26, y: 80 + index * 76),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.black])
            }
        }
    }

    @MainActor func testImageAndTextIntentsAndVision() async throws {
        let state = AppState.shared
        defer { state.modal = nil }
        let text = "商户名称：星巴克\n支付时间：2026/06/12 11:33\n实付金额：¥31.00"
        let intent = ReceiptTextIntent()
        intent.text = text
        _ = try await intent.perform()
        guard case .capture(.text(let pending))? = state.modal?.screen else { return XCTFail("No text passed") }
        XCTAssertEqual(pending, text)
        XCTAssertThrowsError(try state.importReceipt(.text("重复")))
        state.modal = nil
        let image = receiptImage(text)
        let imageIntent = ScreenshotIntent()
        imageIntent.image = IntentFile(data: image, filename: "demo.png", type: .png)
        _ = try await imageIntent.perform()
        guard case .capture(.image(let input))? = state.modal?.screen else { return XCTFail("No image passed") }
        let ocr = try await TextReader.recognize(image: input)
        let result = try await ServiceClient.live.recognize(ocr, key: nil)
        XCTAssertEqual(result.draft.cents, 3100, ocr)
        XCTAssertEqual(result.draft.product, "星巴克", ocr)
        XCTAssertEqual(result.draft.category, .food, ocr)
        XCTAssertEqual(result.draft.time.label("yyyy/MM/dd HH:mm"), "2026/06/12 11:33", ocr)
    }
}
