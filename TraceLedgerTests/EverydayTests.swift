import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

private final class OfflineService: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if request.value(forHTTPHeaderField: "Authorization") == "Bearer offline" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let api = request.url?.host == "api.deepseek.com"
        let code = request.value(forHTTPHeaderField: "Authorization") == "Bearer busy" ? 429 : 200
        let content: String
        switch request.value(forHTTPHeaderField: "Authorization") {
        case "Bearer transfer": content = "2026/01/09 11:22|转账|20.00|聚会分摊"
        case "Bearer total": content = "2026/01/09 11:22|转账|80.00|群收款"
        case "Bearer declined": content = "未识别到账单"
        default: content = "2026/01/09 11:22|餐饮|20.00|山野面包房"
        }
        let reply =
            api
            ? #"{"choices":[{"message":{"content":"\#(content)"}}]}"#
            : #"{"status":"0","info":"CUQPS_HAS_EXCEEDED_THE_LIMIT","infocode":"10021"}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class EverydayTests: XCTestCase {
    func testShortcutLibraryIsNotSentToTheModel() async throws {
        for text in [
            "13:31\n<迹账\n所有快捷指令\n编辑\n迹账记录位置\n迹账截屏记账",
            "所有 快捷 指令\n编辑",
            "All Shortcuts\nEdit",
            "迹账记录位置\n迹账截屏记账",
        ] {
            do {
                _ = try await client().recognize(text, key: "simulated")
                XCTFail("应拦截快捷指令列表截图")
            } catch LedgerError.shortcutScreen {}
        }
        XCTAssertFalse(Receipt.isShortcutLibrary("返回所有快捷指令\n商户名称 面包房\n实付金额 15.80"))
    }

    func testUnpaidOrRefundOnlyNeverBecomesAnExpense() async throws {
        let api = client()
        for text in [
            "支付成功\n商家 测试餐厅\n实付金额 ¥0.00\n订单金额 32.80",
            "交易已关闭\n商户名称 咖啡店\n付款金额 36",
            "收款成功\n交易金额 ¥100.00",
            "退款详情\n退款成功\n退款金额 ¥8.00\n订单金额 ¥20.00",
            "实付 ¥20.00\n已退款 ¥20.00",
        ] {
            let result = try await api.recognize(text, key: "simulated")
            XCTAssertTrue(result.skipModel)
            XCTAssertFalse(result.usedModel)
            XCTAssertNil(result.draft.cents)
            XCTAssertNotNil(result.message)
        }
    }

    func testSignedShortcutsAreBundled() throws {
        for kind in [BundledShortcut.receipt, .location] {
            let url = try XCTUnwrap(kind.url)
            let data = try Data(contentsOf: url)
            XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "AEA1")
        }
    }

    @MainActor func testBackdatingAndDuplicateAfterRefund() throws {
        let container = try Ledger.container(memory: true)
        let context = container.mainContext
        let purchase = Date().addingDays(-2)
        let original = Draft(
            product: "Manner Coffee", category: .food, amount: "22.00", time: purchase,
            place: Place(name: "店内", observedAt: .now), refund: "6")
        let bill = try Ledger.save(original, in: context)
        XCTAssertEqual(bill.visit?.observedAt, purchase)
        let reimport = Draft(
            product: "  manner coffee ", category: .food, amount: "22", time: purchase, source: .screenshot)
        XCTAssertTrue(Ledger.duplicate(reimport, in: [bill], except: nil))
        XCTAssertFalse(
            Ledger.duplicate(.init(product: "Manner Coffee", amount: "16", time: purchase), in: [bill], except: nil)
        )
        var correction = bill.draft
        correction.time = purchase.addingDays(-1)
        try Ledger.save(correction, editing: bill, in: context)
        XCTAssertEqual(bill.visit?.observedAt, correction.time)
        let fix = Date()
        correction.place = Place(name: "GPS", observedAt: fix, device: .init(lng: 117.1, lat: 39.1))
        try Ledger.save(correction, editing: bill, in: context)
        XCTAssertEqual(bill.visit?.observedAt, fix)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 1)
    }

    private func client() -> ServiceClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OfflineService.self]
        return ServiceClient(session: URLSession(configuration: configuration))
    }

    func testTypedExpenseUsesSubmissionTimeWithoutOverridingReceiptTime() async throws {
        let now = try XCTUnwrap(Receipt.parseDate("2026/01/10 18:45", now: .now))
        let api = client()
        let typed = try await api.recognize("山野面包房 20", key: "simulated", source: .text, now: now)
        XCTAssertTrue(typed.usedModel)
        XCTAssertEqual(typed.draft.time, now)
        XCTAssertEqual(typed.draft.source, .text)
        XCTAssertEqual(typed.draft.cents, 2000)
        let image = try await api.recognize("商户名称 山野面包房\n实付金额 20", key: "simulated", source: .image, now: now)
        XCTAssertTrue(image.usedModel)
        XCTAssertEqual(image.draft.time, now)
        XCTAssertEqual(image.draft.source, .screenshot)
        let input = "16:18\n商户名称 山野面包房\n实付金额 20\n预计送达时间 2026/01/10 19:22"
        let delivery = try await api.recognize(input, key: "simulated", source: .image, now: now)
        XCTAssertEqual(delivery.draft.time, now)
        XCTAssertNil(AutomaticReview.reason(for: delivery, text: input, now: now))
        let dated = input + "\n下单时间 2026/01/09 11:22"
        let order = try await api.recognize(dated, key: "simulated", source: .image, now: now)
        XCTAssertEqual(order.draft.time, Receipt.parseDate("2026/01/09 11:22", now: now))
        XCTAssertNil(AutomaticReview.reason(for: order, text: dated, now: now))
    }

    func testNoKeyOfflineAndRateLimitKeepTheDraft() async throws {
        let input = "商户名称 山野面包房\n订单金额 ¥28.00\n交易时间 2026/01/09 11:22\n实付金额 25.00\n退款金额 5.00"
        let api = client()
        let now = try XCTUnwrap(Receipt.parseDate("2026/01/09 12:22", now: .now))
        for key in [nil, "offline", "busy", "simulated"] as [String?] {
            let result = try await api.recognize(input, key: key, now: now)
            XCTAssertEqual(result.usedModel, key == "simulated")
            XCTAssertEqual(result.draft.amount, "25.00")
            XCTAssertEqual(result.draft.refund, "5.00")
            XCTAssertEqual(result.draft.cents, 2000)
            XCTAssertEqual(result.draft.category, .food)
            if key == "busy" || key == "offline" { XCTAssertNotNil(result.message) }
        }
        do {
            _ = try await api.lookup(
                .init(center: .init(lng: 117, lat: 39), keyword: nil, radius: 200, limit: 1), key: "simulated")
            XCTFail("限流不能被当成正常空结果")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("频繁"))
        }
    }

    @MainActor func testBackgroundModelResultsRequireConsistentAmounts() async throws {
        let input = "商户名称 山野面包房\n交易时间 2026/01/09 11:22\n实付金额 25.00\n退款金额 5.00"
        let now = try XCTUnwrap(Receipt.parseDate("2026/01/09 12:22", now: .now))
        let api = client()
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        for (key, receipt) in [
            ("offline", input), ("busy", input),
            ("simulated", input.replacingOccurrences(of: "25.00", with: "35.00")),
        ] {
            let outcome = try await ShortcutRecorder.process(
                .text(receipt), in: context, locations: nil, key: key, now: now, service: api)
            guard case .review = outcome.route else { return XCTFail("Unverified model result") }
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingReceipt>()), 3)
        let success = try await ShortcutRecorder.process(
            .text(input), in: context, locations: nil, key: "simulated", now: now, service: api)
        guard case .bill = success.route else { return XCTFail(success.reason ?? "Missing bill") }
        let bill = try XCTUnwrap(context.fetch(FetchDescriptor<Bill>()).first)
        XCTAssertEqual(bill.cents, 2000)
        XCTAssertEqual(bill.refunded, 500)
    }

    @MainActor func testTransferModelCanInterpretDirectionButCannotUseGroupTotal() async throws {
        let box = try Ledger.container(memory: true)
        let api = client()
        let now = Date()
        let group = "群收款\n共¥80.00\n聚会分摊\n已支付¥20.00\n2人未支付\n小松\n待支付¥20.00"
        let result = try await api.recognize(group, key: "transfer", now: now)
        XCTAssertTrue(result.usedModel)
        XCTAssertEqual(result.draft.product, "聚会分摊")
        XCTAssertNil(AutomaticReview.reason(for: result, text: group, now: now))
        for wording in [
            "转账凭证\n聚会分摊\n款项已汇出 ¥20.00",
            "群收款\n共¥80.00\n聚会分摊\n本人已结清 ¥20.00\n2人未支付\n待支付¥20.00",
        ] {
            XCTAssertFalse(Receipt.local(wording).draft.valid)
            let interpreted = try await api.recognize(wording, key: "transfer", now: now)
            XCTAssertNil(AutomaticReview.reason(for: interpreted, text: wording, now: now), wording)
        }
        for key in ["total", "declined"] {
            let outcome = try await ShortcutRecorder.process(
                .text(group), in: box.mainContext, locations: nil, key: key, now: now, service: api)
            guard case .review = outcome.route else { return XCTFail(key) }
        }
        XCTAssertTrue(try ShortcutRecorder.confirmOverdue(in: box.mainContext, now: now.addingDays(1)).isEmpty)
        let offline = try await ShortcutRecorder.process(
            .text(group), in: box.mainContext, locations: nil, key: "offline", now: now, service: api)
        XCTAssertNil(offline.reason)
        XCTAssertEqual(offline.draft.cents, 2000)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Bill>()), 1)
    }

    @MainActor func testClearOrderCanUseLocalRecognitionWhileOffline() async throws {
        let box = try Ledger.container(memory: true)
        let input = "订单信息\n配送服务 美团快送\n商品费用\n河畔咖啡（东街…＞进商家粉丝群\n共1件\n合计¥18"
        let now = Date()
        let result = try await ShortcutRecorder.process(
            .text(input), in: box.mainContext, locations: nil, key: "offline", now: now, service: client())
        XCTAssertNil(result.reason)
        XCTAssertEqual(result.draft.time, now)
        XCTAssertEqual(result.draft.product, "河畔咖啡")
        XCTAssertEqual(result.draft.cents, 1800)
        let unpaid = try await ShortcutRecorder.process(
            .text("当前状态 已取消\n" + input), in: box.mainContext, locations: nil, key: "offline",
            now: now, service: client())
        XCTAssertNotNil(unpaid.reason)
        XCTAssertTrue(try ShortcutRecorder.confirmOverdue(in: box.mainContext, now: now.addingDays(1)).isEmpty)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Bill>()), 1)
    }

    @MainActor func testRefundNetAndCSV() throws {
        let box = try Ledger.container(memory: true)
        let point = Point(lng: 117.333, lat: 39.222)
        var draft = Draft(
            product: "=示例,商户", category: .food, amount: "24.80", note: "第二行\n\"换行\"",
            place: Place(name: "测试地点", observedAt: .now, device: point), refund: "30")
        XCTAssertThrowsError(try Ledger.save(draft, in: box.mainContext))
        draft.refund = "4.80"
        let bill = try Ledger.save(draft, in: box.mainContext)
        XCTAssertEqual(bill.cents, 2000)
        XCTAssertEqual(bill.refunded, 480)
        XCTAssertEqual(bill.draft.amount, "24.80")
        let file = String(decoding: JournalCSV(bills: [bill], places: false).data, as: UTF8.self)
        XCTAssertTrue(file.contains("24.80,4.80,20.00"))
        XCTAssertTrue(file.contains("\"'=示例,商户\""))
        XCTAssertTrue(file.contains("\"\"换行\"\""))
        XCTAssertFalse(file.contains("测试地点"))
        let places = String(decoding: JournalCSV(bills: [bill], places: true).data, as: UTF8.self)
        XCTAssertTrue(places.contains("测试地点"))
        XCTAssertFalse(places.contains("117.333"))
        draft.refund = "24.80"
        try Ledger.save(draft, editing: bill, in: box.mainContext)
        XCTAssertEqual(bill.cents, 0)
        XCTAssertEqual(bill.draft.amount, "24.80")
        XCTAssertEqual(bill.refunded, 2480)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Visit>()), 1)
    }

    @MainActor func testPersistsAfterReopening() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: file) }
        let schema = Schema([Bill.self, Visit.self])
        let config = ModelConfiguration(
            schema: schema, url: file.appendingPathComponent("test.store"), cloudKitDatabase: .none)
        do {
            let initial = try ModelContainer(for: schema, configurations: [config])
            try Ledger.save(
                .init(product: "本地验证", amount: "19.25", place: Place(name: "位置", observedAt: .now)),
                in: initial.mainContext)
            try Ledger.addVisit(Place(name: "定时打点", observedAt: .now), source: .automatic, in: initial.mainContext)
        }
        let reopened = try ModelContainer(for: schema, configurations: [config])
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<Bill>()).first?.cents, 1925)
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<Bill>()).first?.visit?.title, "位置")
        XCTAssertEqual(try reopened.mainContext.fetchCount(FetchDescriptor<Visit>()), 2)
    }
}
