import AppIntents
import CoreLocation
import MapKit
import SwiftData
import XCTest

@testable import TraceLedger

@MainActor
final class ShortcutLocationTests: XCTestCase {
    func testUnmatchedMerchantSkipsBillLocationButIndependentShortcutStillRecords() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let fix = CLLocation(latitude: 39.12, longitude: 117.12)
        let empty: PlaceMatcher.Lookup = { _ in MapResponse(status: "1", pois: []) }
        var draft = Draft(product: "咖啡", category: .food, amount: "18", source: .shortcut)
        draft.place = try? await locations.resolve(fix, bill: draft, using: empty)
        let bill = try Ledger.save(draft, in: context)
        XCTAssertNil(bill.visit)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 0)

        try await locations.recordShortcut(fix, name: "图书馆", at: fix.timestamp, using: empty)
        let visit = try XCTUnwrap(context.fetch(FetchDescriptor<Visit>()).first)
        XCTAssertNil(visit.bill)
        XCTAssertEqual(visit.place.device, Point(lng: 117.12, lat: 39.12))
        XCTAssertEqual(visit.title, "图书馆")
    }

    func testSameFixKeepsIdenticalCoordinatesAndPinsAcrossRecordingPaths() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let library = ResidentPlace(name: "晨光图书馆", center: Point(lng: 117.12, lat: 39.1203), radius: 50)
        locations.saveResident(library)
        let now = Date()
        let point = Point(lng: 117.12000012, lat: 39.12000034)
        let fix = CLLocation(
            coordinate: point.coordinate, altitude: 0, horizontalAccuracy: 12,
            verticalAccuracy: 0, timestamp: now)
        let lookup: PlaceMatcher.Lookup = { query in
            XCTAssertEqual(query.center, point.forAMap)
            XCTAssertEqual(query.keyword, "咖啡")
            XCTAssertEqual(query.radius, 500)
            let data = Data(
                #"{"status":"1","pois":[{"name":"湖畔咖啡","location":"117.127,39.122","distance":"105"}]}"#.utf8)
            return try JSONDecoder().decode(MapResponse.self, from: data)
        }
        let initial = Place(fix: fix, at: now, name: "")
        let manual = try await locations.resolve(fix, bill: nil, using: lookup, shortcutTime: now)
        XCTAssertEqual(initial.device, manual.device)
        let visit = try await locations.recordShortcut(fix, name: "系统地名", at: now, using: lookup)
        let notification = ReceiptNotifications.visitRequest(id: visit.id, place: visit.place)
        XCTAssertNil(notification.trigger)
        XCTAssertEqual(notification.content.body, now.label("HH:mm") + " · 晨光图书馆")
        try Ledger.addVisit(manual, source: .manual, in: context)
        var draft = Draft(product: "咖啡", category: .food, amount: "18", time: now, source: .shortcut)
        draft.place = try await locations.resolve(fix, bill: draft, using: lookup)
        try Ledger.save(draft, in: context)

        let reader = ModelContext(box)
        let rows = try reader.fetch(FetchDescriptor<Visit>())
        XCTAssertEqual(rows.count, 3)
        for row in rows where row.bill == nil {
            XCTAssertEqual(row.title, library.name)
            XCTAssertEqual(row.place.residentID, library.id)
            XCTAssertTrue(row.matchedPreset)
        }
        let merchant = try XCTUnwrap(rows.first { $0.bill != nil })
        XCTAssertEqual(merchant.title, "湖畔咖啡")
        XCTAssertTrue(merchant.candidate)
        XCTAssertNil(merchant.place.residentID)
        for row in rows {
            XCTAssertEqual(row.place.device, point)
            XCTAssertEqual(row.place.amap, point.forAMap)
            XCTAssertEqual(row.accuracy, 12)
        }
        let pins = VisitTimeline(rows).pins
        XCTAssertEqual(pins.count, 3)
        XCTAssertEqual(Set(pins.map(\.point)), [point])
        for datum in [MapDatum.wgs84, .gcj02] {
            let expected = datum == .gcj02 ? point.forAMap : point
            for pin in pins {
                let coordinate = datum.coordinate(for: pin.point)
                XCTAssertEqual(coordinate.longitude, expected.lng)
                XCTAssertEqual(coordinate.latitude, expected.lat)
            }
        }
    }

    func testShortcutChoosesClosestOverlappingResidentWithoutCallingAMap() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let campus = ResidentPlace(name: "晨光大学", center: Point(lng: 117.12, lat: 39.1215), radius: 500)
        let dorm = ResidentPlace(name: "西区公寓", center: Point(lng: 117.12, lat: 39.1203), radius: 50)
        locations.saveResident(campus)
        locations.saveResident(dorm)
        let now = Date()
        let manual = Place(
            name: "晨光大学图书馆", observedAt: now.addingTimeInterval(-60), device: Point(lng: 117.12, lat: 39.118))
        try Ledger.addVisit(manual, source: .manual, in: context)
        let point = Point(lng: 117.12, lat: 39.12)
        let next = Point(lng: 117.12, lat: 39.1202)
        for (index, fix) in [point, next].enumerated() {
            try await locations.recordShortcut(
                CLLocation(latitude: fix.lat, longitude: fix.lng), name: campus.name,
                at: now.addingTimeInterval(Double(index) * 60)
            ) { _ in
                XCTFail("常驻点匹配应在本机完成")
                throw LedgerError.network
            }
        }
        let rows = try context.fetch(FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)]))
        XCTAssertEqual(rows.map(\.title), [manual.name, dorm.name, dorm.name])
        XCTAssertEqual(rows.dropFirst().map(\.place.residentID), [dorm.id, dorm.id])
        XCTAssertEqual(rows.map(\.matchedPreset), [false, true, false])
        XCTAssertEqual(rows.map(\.reusedName), [false, false, true])
        XCTAssertEqual(rows.dropFirst().map(\.place.device), [point, next])
        XCTAssertEqual(rows.dropFirst().map(\.place.amap), [point.forAMap, next.forAMap])
    }

    func testFifteenHourlyFixesReuseFirstNameAndKeepOnlyEndpoints() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        locations.saveResident(ResidentPlace(name: "系统地名", center: Point(lng: 117, lat: 39.01), radius: 100))
        let day = Calendar.current.startOfDay(for: Date())
        var requests = 0
        let service: PlaceMatcher.Lookup = { query in
            requests += 1
            XCTAssertNil(query.keyword)
            XCTAssertEqual(query.limit, 1)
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

    func testFirstShortcutQueriesOriginalMapPointAndKeepsFixMetadata() async throws {
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: nil)
        let now = Date()
        let point = Point(lng: 117.12, lat: 39.12)
        let map = point.forAMap
        let supplied = CLLocation(
            coordinate: map.coordinate, altitude: 8, horizontalAccuracy: 100,
            verticalAccuracy: 15, timestamp: now.addingTimeInterval(-2))
        let fix = MarkPlaceIntent.deviceFix(from: supplied, countryCode: nil)
        XCTAssertEqual(fix.timestamp, supplied.timestamp)
        XCTAssertEqual(fix.altitude, supplied.altitude)
        XCTAssertEqual(fix.verticalAccuracy, supplied.verticalAccuracy)
        try await locations.recordShortcut(fix, at: now) { query in
            XCTAssertEqual(query.center.pair, map.pair)
            let data = Data(#"{"status":"1","pois":[{"name":"图书馆","distance":"12"}]}"#.utf8)
            return try JSONDecoder().decode(MapResponse.self, from: data)
        }
        let place = try XCTUnwrap(Ledger.previousIndependent(at: now, in: box.mainContext))
        XCTAssertEqual(place.name, "图书馆")
        XCTAssertEqual(place.device?.pair, point.pair)
        XCTAssertEqual(place.amap?.pair, map.pair)
        XCTAssertEqual(place.accuracy, 100)
        XCTAssertEqual(place.observedAt, now)
    }

    func testShortcutLeavesOtherRegionsAndDirectDeviceFixesAlone() async throws {
        let abroad = CLLocation(latitude: 37.566, longitude: 126.978)
        XCTAssertTrue(MarkPlaceIntent.deviceFix(from: abroad, countryCode: nil) === abroad)
        let raw = CLLocation(latitude: 39.12, longitude: 117.12)
        XCTAssertTrue(MarkPlaceIntent.deviceFix(from: raw, countryCode: "HK") === raw)

        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: true, storage: nil)
        let time = Date()
        let device = try await locations.current()
        try await locations.recordShortcut(nil, at: time)
        let place = try XCTUnwrap(Ledger.previousIndependent(at: time, in: box.mainContext))
        XCTAssertEqual(place.device, Point(lng: device.coordinate.longitude, lat: device.coordinate.latitude))
    }

    func testBackgroundIntentNormalizesMapPlacemarkWithoutChangingOpenScreen() async throws {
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
        // Same physical fix, two inputs. The system action supplied a map
        // placemark, while the in-app picker received raw device coordinates.
        let device = Point(lng: 117.12, lat: 39.12)
        let map = Point(lng: 117.12642767813, lat: 39.1211586145709)
        let manual = Place(
            fix: CLLocation(latitude: device.lat, longitude: device.lng),
            at: Date().addingTimeInterval(-1), name: "晨光图书馆")
        try Ledger.addVisit(manual, source: .manual, in: context)
        let intent = MarkPlaceIntent()
        intent.location = MKPlacemark(coordinate: map.coordinate, addressDictionary: ["CountryCode": "CN"])
        _ = try await intent.perform()
        XCTAssertEqual(app.modal?.id, openID)
        XCTAssertEqual(app.tab, originalTab)
        XCTAssertEqual(app.day, originalDay)
        let newVisits = try context.fetch(FetchDescriptor<Visit>()).filter { !oldIDs.contains($0.id) }
        XCTAssertEqual(newVisits.count, 2)
        let saved = try XCTUnwrap(newVisits.first { $0.origin == Source.shortcut.rawValue })
        XCTAssertTrue(saved.reusedName)
        XCTAssertEqual(saved.title, manual.name)
        let pins = VisitTimeline(newVisits).pins
        XCTAssertEqual(pins.count, 2)
        for pin in pins {
            XCTAssertEqual(pin.point.lng, device.lng, accuracy: 1e-8)
            XCTAssertEqual(pin.point.lat, device.lat, accuracy: 1e-8)
            let projected = MapDatum.gcj02.coordinate(for: pin.point)
            XCTAssertEqual(projected.longitude, map.lng, accuracy: 1e-8)
            XCTAssertEqual(projected.latitude, map.lat, accuracy: 1e-8)
        }
    }

    func testLegacyNamesRemainPendingUntilConfiguredOrDismissed() async throws {
        let name = UUID().uuidString
        let storage = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { storage.removePersistentDomain(forName: name) }
        storage.set(" 示例楼、 食堂，示例楼, \n北门\n", forKey: "presets")
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: storage)
        XCTAssertEqual(locations.pendingNames, ["示例楼", "食堂", "北门"])
        XCTAssertTrue(locations.residentPlaces.isEmpty)
        let fix = CLLocation(latitude: 39.12, longitude: 117.12)
        let lookup: PlaceMatcher.Lookup = { query in
            XCTAssertNil(query.keyword)
            return try JSONDecoder().decode(
                MapResponse.self, from: Data(#"{"status":"1","pois":[{"name":"公园","distance":20}]}"#.utf8))
        }
        let preview = try await locations.resolve(fix, bill: nil, using: lookup, fallbackName: "示例楼")
        XCTAssertEqual(preview.name, "公园")
        XCTAssertFalse(preview.matchedPreset)

        let place = ResidentPlace(name: "新楼", center: Point(lng: 117.12, lat: 39.12), radius: 150)
        locations.saveResident(place, replacing: "示例楼")
        locations.removePending("北门")
        let reopened = Locations(context: box.mainContext, demo: false, storage: storage)
        XCTAssertEqual(reopened.pendingNames, ["食堂"])
        XCTAssertEqual(reopened.residentPlaces, [place])
        reopened.removePending("食堂")
        XCTAssertTrue(Locations(context: box.mainContext, demo: false, storage: storage).pendingNames.isEmpty)
        XCTAssertEqual(try box.mainContext.fetchCount(FetchDescriptor<Visit>()), 0)
    }

    func testResidentEditsOrderAndDeletionPersistWithoutChangingHistory() throws {
        let name = UUID().uuidString
        let storage = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { storage.removePersistentDomain(forName: name) }
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: storage)
        let point = Point(lng: 117.1234567, lat: 39.1234567)
        let original = Place(name: "原地名", observedAt: .now, device: point)
        try Ledger.addVisit(original, source: .manual, in: box.mainContext)
        var park = ResidentPlace(name: "公园", center: point, radius: 100)
        let gate = ResidentPlace(name: "北门", center: point, radius: 10)
        locations.saveResident(park)
        locations.saveResident(gate)
        locations.moveResidents(from: IndexSet(integer: 1), to: 0)
        park.name = "滨河公园"
        park.center = Point(lng: 117.12, lat: 39.12)
        park.radius = 500
        locations.saveResident(park)
        let reopened = Locations(context: box.mainContext, demo: false, storage: storage)
        XCTAssertEqual(reopened.residentPlaces, [gate, park])
        reopened.removeResident(id: gate.id)
        let afterDeletion = Locations(context: box.mainContext, demo: false, storage: storage)
        XCTAssertEqual(afterDeletion.residentPlaces, [park])
        XCTAssertEqual(afterDeletion.residentPlace(at: point), park)
        XCTAssertEqual(try box.mainContext.fetch(FetchDescriptor<Visit>()).map(\.place), [original])
    }
}
