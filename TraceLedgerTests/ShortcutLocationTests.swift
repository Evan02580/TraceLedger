import AppIntents
import CoreLocation
import MapKit
import SwiftData
import XCTest

@testable import TraceLedger

@MainActor
final class ShortcutLocationTests: XCTestCase {
    func testFifteenHourlyFixesReuseFirstNameAndKeepOnlyEndpoints() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        locations.preferred = "晨光图书馆"
        let day = Calendar.current.startOfDay(for: Date())
        var requests = 0
        let service: PlaceMatcher.Lookup = { query in
            requests += 1
            XCTAssertEqual(query.keyword, "晨光图书馆")
            XCTAssertEqual(query.radius, 200)
            let data = Data(
                #"{"status":"1","pois":[{"name":"晨光图书馆","location":"117.12,39.01","distance":"50"}]}"#.utf8)
            return try JSONDecoder().decode(MapResponse.self, from: data)
        }
        for hour in 8...22 {
            let time = try XCTUnwrap(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day))
            let fix = CLLocation(latitude: 39 + Double(hour) * 0.00001, longitude: 117)
            try await locations.recordShortcut(fix, name: "系统地名", at: time, using: service)
        }
        let rows = try context.fetch(FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)]))
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(rows.map { $0.observedAt.label("HH:mm") }, ["08:00", "22:00"])
        XCTAssertEqual(rows.map(\.title), ["晨光图书馆", "晨光图书馆"])
        XCTAssertEqual(rows.map(\.reusedName), [false, true])
        XCTAssertNotEqual(rows.first?.place.device, rows.last?.place.device)
        XCTAssertTrue(rows.allSatisfy { $0.origin == Source.shortcut.rawValue })
    }

    func testOfflineKeepsSuppliedNameAndCoordinate() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let time = Date()
        let fix = CLLocation(latitude: 39.25, longitude: 117.02)
        try await locations.recordShortcut(fix, name: "河岸", at: time) { _ in throw LedgerError.network }
        let visit = try XCTUnwrap(context.fetch(FetchDescriptor<Visit>()).first)
        XCTAssertEqual(visit.place.device, Point(lng: 117.02, lat: 39.25))
        XCTAssertEqual(visit.title, "河岸")
        XCTAssertEqual(visit.observedAt, time)
        XCTAssertNil(visit.place.amap)
    }

    func testBackgroundIntentDoesNotChangeOpenScreen() async throws {
        let app = AppState.shared
        try XCTSkipUnless(app.isolated)
        let context = try XCTUnwrap(app.container?.mainContext)
        let previous = app.modal
        let originalDay = app.day
        let originalTab = app.tab
        let oldIDs = Set(try context.fetch(FetchDescriptor<Visit>()).map(\.id))
        defer {
            app.modal = previous
            for row in (try? context.fetch(FetchDescriptor<Visit>())) ?? [] where !oldIDs.contains(row.id) {
                context.delete(row)
            }
            try? Ledger.commit(context)
        }
        app.open(.manual)
        let openID = app.modal?.id
        XCTAssertFalse(MarkPlaceIntent.openAppWhenRun)
        let intent = MarkPlaceIntent()
        intent.location = MKPlacemark(coordinate: .init(latitude: 39.025, longitude: 117.1))
        _ = try await intent.perform()
        XCTAssertEqual(app.modal?.id, openID)
        XCTAssertEqual(app.tab, originalTab)
        XCTAssertEqual(app.day, originalDay)
        let newVisits = try context.fetch(FetchDescriptor<Visit>()).filter { !oldIDs.contains($0.id) }
        XCTAssertEqual(newVisits.count, 1)
        XCTAssertEqual(newVisits.first?.place.device, Point(lng: 117.1, lat: 39.025))
    }

    func testPresetsPersistIndependentlyOfLegacyTracking() throws {
        let name = UUID().uuidString
        let storage = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { storage.removePersistentDomain(forName: name) }
        storage.set("示例楼", forKey: "presets")
        storage.set(true, forKey: "auto")
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: storage)
        XCTAssertEqual(locations.preferred, "示例楼")
        locations.preferred = "示例楼、食堂"
        let reopened = Locations(context: box.mainContext, demo: false, storage: storage)
        XCTAssertEqual(reopened.preferred, "示例楼、食堂")
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Visit>()), 0)
    }
}
