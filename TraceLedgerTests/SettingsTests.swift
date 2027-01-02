import CoreLocation
import SwiftData
import UserNotifications
import XCTest

@testable import TraceLedger

final class SettingsTests: XCTestCase {
    #if targetEnvironment(simulator) && VERIFY_RECEIPT_NOTIFICATIONS
    @MainActor func testScreenshotShortcutFixtureGeneratesSuccessRequest() async throws {
        let container = try Ledger.container(memory: true)
        let outcome = try await ShortcutRecorder.process(
            .image(Samples.receiptImage()), in: container.mainContext, locations: nil, key: nil)
        XCTAssertNil(outcome.reason)
        XCTAssertEqual(outcome.draft.cents, 2780)
        let requests = ReceiptNotifications.requests(for: outcome, masked: false)
        XCTAssertEqual(requests.map(\.content.title), ["已自动记账"])
    }

    @MainActor func testBackgroundDeliveryHonorsEachMutedKind() async throws {
        let state = AppState()
        try XCTSkipUnless(state.isolated)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        try XCTSkipUnless(ReceiptNotifications.available(settings))
        let context = try XCTUnwrap(state.container?.mainContext)
        let place = Place(name: "示例地点", observedAt: .now)
        let draft = Draft(product: "咖啡", category: .food, amount: "22", place: place)
        let saved = try Ledger.save(draft, in: context)
        let item = try PendingReceipt(Recognition(draft: draft), reason: "疑似重复", received: .now)
        let requests =
            ReceiptNotifications.requests(for: .init(saved: saved), masked: false)
            + ReceiptNotifications.requests(for: .init(review: item, draft: draft), masked: false)
            + [ReceiptNotifications.visitRequest(id: UUID(), place: place)]
        // Delay all four deliveries so we can inspect the system queue without relying on banner timing.
        let queued = requests.map {
            UNNotificationRequest(
                identifier: $0.identifier, content: $0.content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 120, repeats: false))
        }
        let ids = Set(queued.map(\.identifier))
        XCTAssertEqual(ids.count, 4)
        for muted in NotificationKind.allCases {
            state.setNotification(muted, enabled: false)
            defer {
                center.removePendingNotificationRequests(withIdentifiers: Array(ids))
                state.setNotification(muted, enabled: true)
            }
            await state.notify(queued)
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            XCTAssertEqual(ids.intersection(pending), ids.filter { NotificationKind(identifier: $0) != muted })
            XCTAssertFalse(state.notificationUnavailable)
        }
    }

    /// Run on a dedicated simulator after authorizing notifications from the foreground UI test.
    @MainActor func testSystemClearsOnlyTheMutedKindIncludingScheduledRequests() async throws {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        try XCTSkipUnless(ReceiptNotifications.available(settings))
        let location = Place(name: "示例地点", observedAt: .now)
        let visit = ReceiptNotifications.visitRequest(id: UUID(), place: location)
        let scheduled = ReceiptNotifications.visitRequest(id: UUID(), place: location)
        let later = UNTimeIntervalNotificationTrigger(timeInterval: 120, repeats: false)
        let review = ReceiptRoute.review(UUID()).notificationID
        let bill = ReceiptRoute.bill(UUID()).notificationID
        let ids = [visit.identifier, scheduled.identifier, review, bill]
        defer {
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
        try await center.add(visit)
        try await center.add(UNNotificationRequest(identifier: bill, content: visit.content, trigger: nil))
        for id in [scheduled.identifier, review] {
            try await center.add(UNNotificationRequest(identifier: id, content: visit.content, trigger: later))
        }
        func contains(_ expected: Set<String>) async throws -> Bool {
            for _ in 0..<20 {
                let delivered = await center.deliveredNotifications().map(\.request.identifier)
                let pending = await center.pendingNotificationRequests().map(\.identifier)
                if Set(delivered + pending).intersection(ids) == expected { return true }
                try await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
        let received = try await contains(Set(ids))
        XCTAssertTrue(received)
        await ReceiptNotifications.clear(kind: .visit)
        let preserved = try await contains([review, bill])
        XCTAssertTrue(preserved)
    }
    #endif

    func testOnboardingDistinguishesExistingLedgerFromInterruptedFirstLaunch() throws {
        for existing in [true, false] {
            let name = UUID().uuidString
            let storage = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { storage.removePersistentDomain(forName: name) }
            XCTAssertEqual(TutorialProgress.shouldPresent(in: storage, existingLedger: existing), !existing)
            let reopened = try XCTUnwrap(UserDefaults(suiteName: name))
            XCTAssertEqual(TutorialProgress.shouldPresent(in: reopened, existingLedger: true), !existing)
            TutorialProgress.finish(in: reopened)
            XCTAssertFalse(TutorialProgress.shouldPresent(in: storage, existingLedger: true))
        }
    }

    func testEachNotificationChoiceSurvivesRelaunchAndLeavesOldSettingsAlone() throws {
        let name = UUID().uuidString
        let storage = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { storage.removePersistentDomain(forName: name) }
        storage.set(true, forKey: "autoRecord")
        storage.set(true, forKey: "attach")
        storage.set(["text": "旧提示词"], forKey: "receiptPrompts")
        var choices = NotificationPreferences(storage: storage)
        XCTAssertTrue(NotificationKind.allCases.allSatisfy { choices[$0] })
        for kind in NotificationKind.allCases {
            choices[kind] = false
            choices.store(kind, in: storage)
            let reopened = NotificationPreferences(storage: try XCTUnwrap(UserDefaults(suiteName: name)))
            for other in NotificationKind.allCases { XCTAssertEqual(reopened[other], other != kind) }
            choices[kind] = true
            choices.store(kind, in: storage)
            XCTAssertEqual(NotificationPreferences(storage: storage), choices)
        }
        XCTAssertTrue(storage.bool(forKey: "autoRecord"))
        XCTAssertTrue(storage.bool(forKey: "attach"))
        XCTAssertEqual(ReceiptPrompts(preferences: storage)[.text], "旧提示词")
    }

    @MainActor func testAllSwitchCombinationsFilterBothKindsOfLocationIndependently() throws {
        let container = try Ledger.container(memory: true)
        let place = Place(name: "咖啡店", observedAt: .now)
        let draft = Draft(product: "咖啡", category: .food, amount: "22", place: place)
        let saved = try Ledger.save(draft, in: container.mainContext)
        let pending = try PendingReceipt(Recognition(draft: draft), reason: "疑似重复", received: .now)
        let pair = ReceiptNotifications.requests(for: .init(saved: saved), masked: false)
        let review = ReceiptNotifications.requests(for: .init(review: pending, draft: draft), masked: false)
        let separate = ReceiptNotifications.visitRequest(id: UUID(), place: place)
        let ids = (pair + review + [separate]).map(\.identifier)
        let kinds: [NotificationKind] = [.bill, .visit, .review, .visit]
        XCTAssertEqual(ids.compactMap(NotificationKind.init(identifier:)), kinds)
        for mask in 0..<8 {
            var preferences = NotificationPreferences(storage: nil)
            preferences[.bill] = mask & 1 != 0
            preferences[.review] = mask & 2 != 0
            preferences[.visit] = mask & 4 != 0
            XCTAssertEqual(ids.map(preferences.allows), kinds.map { preferences[$0] })
            XCTAssertFalse(preferences.allows("visit.invalid"))
            XCTAssertFalse(preferences.allows("unrelated"))
        }
    }

    @MainActor func testDisabledNotificationsDoNotBlockBackgroundWritesOrChangeTheLedger() async throws {
        let state = AppState()
        try XCTSkipUnless(state.isolated)
        let context = try XCTUnwrap(state.container?.mainContext)
        for kind in NotificationKind.allCases { state.setNotification(kind, enabled: false) }
        try await state.recordInBackground(.text(Samples.receipt()))
        try await state.recordInBackground(.text(Samples.receipt()))
        let locations = try XCTUnwrap(state.locations)
        let visit = try await locations.recordShortcut(CLLocation(latitude: 0, longitude: 0), name: "海边")
        await state.notify([ReceiptNotifications.visitRequest(id: visit.id, place: visit.place)])
        XCTAssertFalse(state.notificationUnavailable)
        state.open(.tutorial)
        state.finishTutorial()
        XCTAssertNil(state.modal)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 1)
        let pending = try context.fetch(FetchDescriptor<PendingReceipt>())
        XCTAssertEqual(pending.map(\.reason), [ShortcutRecorder.duplicateReason])
    }

    func testPrivacyManifestAndOfflineDocumentsAreBundled() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        let reasons = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertTrue(
            reasons.contains {
                $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults"
                    && ($0["NSPrivacyAccessedAPITypeReasons"] as? [String])?.contains("CA92.1") == true
            })
        for document in AboutDocument.allCases {
            XCTAssertFalse(document.sections.isEmpty)
            for section in document.sections {
                XCTAssertFalse(section.text.trimmed.isEmpty)
                if let url = section.policy { XCTAssertEqual(url.scheme, "https") }
            }
        }
        XCTAssertEqual(AboutDocument.services.sections.compactMap(\.policy).count, 3)
    }
}
