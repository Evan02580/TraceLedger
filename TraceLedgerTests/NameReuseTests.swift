import CoreLocation
import SwiftData
import XCTest

@testable import TraceLedger

final class NameReuseTests: XCTestCase {
    private func localDate(year: Int = 2026, month: Int = 1, day: Int = 15, hour: Int = 12) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    @MainActor func testManualPinRespectsExplicitNameAndReusesOnlyForUnnamedNearbyPin() throws {
        let app = AppState()
        try XCTSkipUnless(app.isolated)
        let context = try XCTUnwrap(app.container?.mainContext)
        let now = try localDate()
        let pin = Point(lng: 117, lat: 39)
        let nearby = Point(lng: 117.0001, lat: 39)
        try app.saveManualVisit(Place(name: "北门", observedAt: now, device: pin))
        try app.saveManualVisit(Place(name: "", observedAt: now.addingTimeInterval(60), device: nearby))
        let second = try XCTUnwrap(Ledger.previousIndependent(at: now.addingTimeInterval(60), in: context))
        XCTAssertEqual(second.name, "北门")
        XCTAssertEqual(second.device, nearby)
        XCTAssertTrue(second.reusedName)
        try app.saveManualVisit(Place(name: "东门", observedAt: now.addingTimeInterval(120), device: nearby))
        let last = try XCTUnwrap(Ledger.previousIndependent(at: app.day, in: context))
        XCTAssertEqual(last.name, "东门")
        XCTAssertFalse(last.reusedName)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 2)
    }

    @MainActor func testBackdatedManualPinUsesItsSelectedDayAndEarlierName() throws {
        let state = AppState()
        try XCTSkipUnless(state.isolated)
        let context = try XCTUnwrap(state.container?.mainContext)
        let start = try localDate()
        let selected = start.addingTimeInterval(45 * 60)
        let nextDay = start.addingTimeInterval(86400)
        let pin = Point(lng: 117.0, lat: 39.0)
        try state.saveManualVisit(Place(name: "老店", observedAt: start, device: pin))
        try state.saveManualVisit(Place(name: "新店", observedAt: nextDay, device: pin))
        try state.saveManualVisit(Place(name: "", observedAt: selected, device: pin))
        XCTAssertEqual(state.day, selected)
        let saved = try XCTUnwrap(Ledger.previousIndependent(at: selected, in: context))
        XCTAssertEqual(saved.observedAt, selected)
        XCTAssertEqual(saved.name, "老店")
        XCTAssertEqual(try context.fetchCount(History.visits(on: selected)), 2)
        XCTAssertEqual(try context.fetchCount(History.visits(on: nextDay)), 1)
        XCTAssertEqual(try Ledger.previousIndependent(at: nextDay, in: context)?.name, "新店")
    }

    func testStrictThresholdAndMissingValues() throws {
        for distance in [0.0, 0.01, 99.99999] { XCTAssertTrue(PlaceMatcher.withinReuseRange(distance)) }
        for distance in [-1, 100, 100.000001, Double.nan, .infinity] {
            XCTAssertFalse(PlaceMatcher.withinReuseRange(distance))
        }
        let now = try localDate()
        let a = Place(name: "公园", observedAt: now, device: .init(lng: 117, lat: 39))
        let b = Place(name: "", observedAt: now, device: .init(lng: 117.0001, lat: 39))
        XCTAssertNotNil(PlaceMatcher.reusingName(from: a, for: b))
        XCTAssertNil(PlaceMatcher.reusingName(from: b, for: a))
        XCTAssertNil(PlaceMatcher.reusingName(from: nil, for: b))
        XCTAssertNil(PlaceMatcher.reusingName(from: Place(name: "未知", observedAt: now), for: b))
        XCTAssertNil(
            PlaceMatcher.reusingName(
                from: a, for: Place(name: "", observedAt: now, device: .init(lng: 117, lat: 39.001))))
    }

    @MainActor func testStepByStepReusesOnlyIndependentNameWithFreshFix() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let t = try localDate()
        let start = Place(
            name: "北门", observedAt: t, device: .init(lng: 117, lat: 39),
            amap: .init(lng: 117.001, lat: 39.002), accuracy: 18, matchedPreset: true)
        try Ledger.addVisit(start, source: .automatic, in: context)
        let merchant = Place(
            name: "附近餐馆", observedAt: t.addingTimeInterval(60), device: start.device, candidate: true)
        try Ledger.save(.init(product: "餐馆", category: .food, amount: "16", place: merchant), in: context)
        let noQuery: PlaceMatcher.Lookup = { _ in
            XCTFail("距离小于 100 米时不应查询高德")
            throw LedgerError.network
        }
        // Each step is about 67 m, but the third point is over 100 m from the first.
        for i in 1...2 {
            let fix = CLLocation(
                coordinate: .init(latitude: 39 + 0.0006 * Double(i), longitude: 117), altitude: 10,
                horizontalAccuracy: 12, verticalAccuracy: 10, timestamp: t.addingTimeInterval(300 * Double(i)))
            let result = try await locations.resolve(fix, bill: nil, using: noQuery)
            XCTAssertTrue(result.reusedName)
            XCTAssertEqual(result.name, "北门")
            XCTAssertEqual(result.observedAt, fix.timestamp)
            XCTAssertEqual(result.device?.lat, fix.coordinate.latitude)
            XCTAssertEqual(result.amap, result.device?.forAMap)
            XCTAssertNotEqual(result.amap, start.amap)
            XCTAssertFalse(result.matchedPreset)
            XCTAssertEqual(result.accuracy, 12)
            try Ledger.addVisit(result, source: i == 1 ? .shortcut : .automatic, in: context)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 4)
    }

    @MainActor func testStayKeepsFirstAndLatestFixEvenWithoutNames() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let t = try localDate()
        let order = FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)])
        let start = Place(name: "", observedAt: t, device: .init(lng: 117, lat: 39), accuracy: 18)
        try Ledger.addVisit(start, source: .manual, in: context)
        let firstID = try XCTUnwrap(context.fetch(order).first?.id)
        var previousID: UUID?
        let sources: [Source] = [.shortcut, .automatic, .manual, .shortcut, .automatic]
        for (i, source) in sources.enumerated() {
            let end = Place(
                name: "", observedAt: t.addingTimeInterval(Double(i + 1) * 300),
                device: .init(lng: 117.0001, lat: 39.0001 + Double(i) * 0.00005), accuracy: Double(i + 10))
            try Ledger.addVisit(end, source: source, in: context)
            let rows = try context.fetch(order)
            XCTAssertEqual(rows.map(\.place), [start, end])
            XCTAssertEqual(rows.first?.id, firstID)
            XCTAssertEqual(rows.last?.origin, source.rawValue)
            XCTAssertNotEqual(rows.last?.id, previousID)
            previousID = rows.last?.id
        }
    }

    @MainActor func testOvernightStayKeepsSeparateEndpointsAcrossDayMonthAndYear() async throws {
        let midnights = try [
            localDate(hour: 0), localDate(month: 2, day: 1, hour: 0), localDate(year: 2027, day: 1, hour: 0),
        ]
        for midnight in midnights {
            let box = try Ledger.container(memory: true)
            let context = box.mainContext
            let locations = Locations(context: context, demo: false, storage: nil)
            let order = FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)])
            let point = Point(lng: 117, lat: 39)
            func date(_ seconds: Double) -> Date { midnight.addingTimeInterval(seconds) }
            @MainActor func manual(_ seconds: Double) throws {
                let place = Place(name: "北门", observedAt: date(seconds), device: point)
                try Ledger.addVisit(place, source: .manual, in: context)
            }
            @MainActor func shortcut(_ seconds: Double) async throws {
                let fix = CLLocation(
                    coordinate: point.coordinate, altitude: 0, horizontalAccuracy: 10,
                    verticalAccuracy: 0, timestamp: date(seconds))
                try await locations.recordShortcut(fix, name: "系统地名", at: date(seconds)) { _ in
                    XCTFail("跨日仍可沿用上一条地名")
                    throw LedgerError.network
                }
            }

            try manual(-180)
            try await shortcut(-120)
            try manual(-60)
            try await shortcut(0)
            let overnight = try context.fetch(order)
            XCTAssertEqual(overnight.map(\.observedAt), [date(-180), date(-60), midnight])
            XCTAssertEqual(overnight.last?.title, "北门")
            XCTAssertEqual(overnight.last?.reusedName, true)

            try manual(60)
            XCTAssertEqual(try context.fetch(order).map(\.observedAt), [date(-180), date(-60), midnight, date(60)])
            try await shortcut(120)
            try manual(180)
            XCTAssertEqual(
                try context.fetch(order).map(\.observedAt), [date(-180), date(-60), midnight, date(180)])
        }
    }

    @MainActor func testStayPreservesLinkedAndImportedVisits() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let t = try localDate()
        func place(_ offset: Double) -> Place {
            Place(name: "公园", observedAt: t.addingTimeInterval(offset), device: .init(lng: 117, lat: 39))
        }
        try Ledger.addVisit(place(0), source: .manual, in: context)
        try Ledger.addVisit(place(60), source: .automatic, in: context)
        try Ledger.addVisit(place(70), source: .imported, in: context)
        let bill = try Ledger.save(.init(product: "咖啡", amount: "15", place: place(80)), in: context)
        try Ledger.addVisit(place(120), source: .shortcut, in: context)
        let rows = try context.fetch(FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)]))
        XCTAssertEqual(rows.map(\.place), [place(0), place(70), place(80), place(120)])
        XCTAssertEqual(bill.visit?.place, place(80))
        XCTAssertEqual(rows.first(where: { $0.bill != nil })?.bill?.id, bill.id)
    }

    @MainActor func testStayDoesNotEraseAmbiguousOrDelayedSamples() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let time = try localDate()
        let here = Point(lng: 117, lat: 39)
        let fixes: [(Double, Point?)] = [
            (0, here), (60, here), (30, here), (60, here), (120, here),
            (180, nil), (240, here), (300, here),
        ]
        for (offset, point) in fixes {
            let place = Place(name: "公园", observedAt: time.addingTimeInterval(offset), device: point)
            try Ledger.addVisit(place, source: .automatic, in: context)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), fixes.count)
    }

    @MainActor func testRespectsEditsDeletionsAndUnrelatedMerchants() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let time = try localDate()
        let start = Place(name: "路口", observedAt: time.addingTimeInterval(-90), device: .init(lng: 117, lat: 39))
        try Ledger.addVisit(start, source: .manual, in: context)
        let row = try XCTUnwrap(context.fetch(FetchDescriptor<Visit>()).first)
        row.title = "图书馆"
        try Ledger.commit(context)
        let fix = CLLocation(
            coordinate: .init(latitude: 39.00015, longitude: 117.0001), altitude: 0, horizontalAccuracy: 10,
            verticalAccuracy: 0, timestamp: time)
        let changed = try await locations.resolve(fix, bill: nil)
        XCTAssertEqual(changed.name, "图书馆")
        XCTAssertTrue(changed.reusedName)
        var calls = [NearbyQuery]()
        let service: PlaceMatcher.Lookup = { request in
            calls.append(request)
            return try JSONDecoder().decode(
                MapResponse.self, from: Data(#"{"status":"1","pois":[{"name":"海河咖啡","distance":35}]}"#.utf8))
        }
        let bill = Draft(product: "海河咖啡", category: .food, amount: "10")
        let candidate = try await locations.resolve(fix, bill: bill, using: service)
        XCTAssertEqual(candidate.name, "海河咖啡")
        XCTAssertTrue(candidate.candidate)
        XCTAssertFalse(candidate.reusedName)
        XCTAssertEqual(calls.map(\.radius), [500])

        let moved = try await locations.resolve(
            CLLocation(latitude: 39.01, longitude: 117), bill: nil, using: service)
        XCTAssertEqual(moved.name, "海河咖啡")
        XCTAssertFalse(moved.reusedName)
        XCTAssertEqual(calls.map(\.radius), [500, 200])

        // An unnamed latest location must not be skipped to reuse an older name.
        let empty = Place(name: "  ", observedAt: fix.timestamp.addingTimeInterval(-1), device: start.device)
        try Ledger.addVisit(empty, source: .automatic, in: context)
        let fallback = try await locations.resolve(fix, bill: nil, using: service)
        XCTAssertEqual(fallback.name, "海河咖啡")
        XCTAssertEqual(calls.map(\.radius), [500, 200, 200])
        for item in try context.fetch(FetchDescriptor<Visit>()) { context.delete(item) }
        try Ledger.commit(context)
        let removed = try await locations.resolve(fix, bill: nil)
        XCTAssertTrue(removed.name.isEmpty)
        XCTAssertFalse(removed.reusedName)
    }
}
