import CoreLocation
import SwiftData
import XCTest

@testable import TraceLedger

final class MapDatumTests: XCTestCase {
    private let sample = Point(lng: 117.12, lat: 39.12)

    private func fix(_ point: Point, accuracy: Double = 10, at time: Date = .now) -> CLLocation {
        CLLocation(
            coordinate: point.coordinate, altitude: 0, horizontalAccuracy: accuracy,
            verticalAccuracy: 0, timestamp: time)
    }

    func testProjectionIsReversibleAndAppliedOnlyOnce() {
        let gcj = sample.forAMap
        XCTAssertEqual(gcj.lng, 117.12642767813, accuracy: 1e-10)
        XCTAssertEqual(gcj.lat, 39.1211586145709, accuracy: 1e-10)
        XCTAssertEqual(MapDatum.wgs84.coordinate(for: sample).longitude, sample.lng)
        XCTAssertEqual(MapDatum.gcj02.coordinate(for: sample).longitude, gcj.lng)
        for datum in [MapDatum.gcj02, .wgs84] {
            let pin = datum.coordinate(for: sample)
            let saved = datum.devicePoint(for: pin)
            XCTAssertEqual(saved.lng, sample.lng, accuracy: 1e-9)
            XCTAssertEqual(saved.lat, sample.lat, accuracy: 1e-9)
            XCTAssertEqual(datum.coordinate(for: saved).longitude, pin.longitude, accuracy: 1e-9)
        }
    }

    func testNoProjectionInNeighbouringRegionsOrAbroad() {
        for point in [
            Point(lng: 126.978, lat: 37.566), Point(lng: 103.82, lat: 1.35),
            Point(lng: 114.17, lat: 22.29), Point(lng: 113.55, lat: 22.197),
            Point(lng: 121.565, lat: 25.035), Point(lng: -122.4, lat: 37.75),
        ] {
            XCTAssertEqual(point.forAMap, point)
            XCTAssertEqual(point.fromAMap, point)
            XCTAssertEqual(MapDatum.gcj02.coordinate(for: point).longitude, point.lng)
        }
    }

    func testCalibrationRejectsAmbiguousCoarseAndOldSamples() {
        let now = Date()
        let raw = fix(sample, at: now)
        let projected = fix(sample.forAMap, at: now)
        XCTAssertGreaterThan(raw.distance(from: projected), 500)
        XCTAssertEqual(MapDatum.detected(device: raw, annotation: projected, now: now), .gcj02)
        XCTAssertEqual(MapDatum.detected(device: raw, annotation: raw, now: now), .wgs84)
        for uncertain in [
            fix(Point(lng: sample.lng + 0.003, lat: sample.lat), at: now),
            fix(sample.forAMap, accuracy: 200, at: now),
            fix(sample.forAMap, at: now.addingTimeInterval(-5)),
        ] {
            XCTAssertNil(MapDatum.detected(device: raw, annotation: uncertain, now: now))
        }
        XCTAssertNil(MapDatum.detected(device: raw, annotation: projected, now: now.addingTimeInterval(11)))
    }

    func testFreshAccurateFixWinsEvenWhenNotLast() {
        let now = Date()
        let old = fix(sample, accuracy: 1, at: now.addingTimeInterval(-45))
        let coarse = fix(sample, accuracy: 900, at: now)
        let unusable = fix(sample, accuracy: -1, at: now)
        let recent = fix(sample, accuracy: 12, at: now)
        let earlier = fix(sample, accuracy: 12, at: now.addingTimeInterval(-2))
        XCTAssertNil(LocationFixPolicy.best(in: [old, coarse, unusable], now: now))
        XCTAssertTrue(LocationFixPolicy.best(in: [old, recent, earlier, coarse], now: now) === recent)
    }

    @MainActor
    func testBackgroundMatchUsesDeviceCoordinatesAndPreservesActualFixesWithoutLookup() async throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let locations = Locations(context: context, demo: false, storage: nil)
        let pin = MapDatum.gcj02.coordinate(for: Point(lng: sample.lng, lat: sample.lat + 0.0003))
        let center = MapDatum.gcj02.devicePoint(for: pin)
        locations.saveResident(ResidentPlace(name: "晨光图书馆", center: center, radius: 50))
        let now = try XCTUnwrap(
            Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()))
        for index in 0...2 {
            let time = now.addingTimeInterval(Double(index) * 60)
            let next = Point(lng: sample.lng, lat: sample.lat + Double(index) * 0.0001)
            let supplied = fix(next.forAMap, at: time.addingTimeInterval(-2))
            let device = MarkPlaceIntent.deviceFix(from: supplied, countryCode: "CN")
            try await locations.recordShortcut(device, name: "系统地名", at: time) { _ in
                XCTFail("常驻点命中后不应查询高德")
                throw LedgerError.network
            }
        }
        let saved = try context.fetch(FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)]))
        XCTAssertEqual(saved.map(\.title), ["晨光图书馆", "晨光图书馆"])
        XCTAssertEqual(saved.map(\.reusedName), [false, true])
        XCTAssertEqual(saved.map(\.observedAt), [now, now.addingTimeInterval(120)])
        XCTAssertEqual(saved.first?.place.device?.pair, sample.pair)
        XCTAssertEqual(saved.last?.place.device?.pair, Point(lng: sample.lng, lat: sample.lat + 0.0002).pair)
        for row in saved { XCTAssertEqual(row.place.amap, row.place.device?.forAMap) }
    }

    @MainActor
    func testOfflineShortcutMatchesAbroadAndKeepsSystemNameOrUnnamedFixOutside() async throws {
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: nil)
        let abroad = Point(lng: 126.978, lat: 37.566)
        locations.saveResident(ResidentPlace(name: "北园9号楼", center: abroad, radius: 30))
        let now = Date()
        try await locations.recordShortcut(fix(abroad), name: "路口", at: now)
        try await locations.recordShortcut(fix(sample), name: "北园9栋", at: now.addingTimeInterval(60))
        try await locations.recordShortcut(fix(.init(lng: 117.1, lat: 39.13)), at: now.addingTimeInterval(120))
        let rows = try box.mainContext.fetch(FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)]))
        XCTAssertEqual(rows.map(\.title), ["北园9号楼", "北园9栋", ""])
        XCTAssertEqual(rows.map(\.matchedPreset), [true, false, false])
        XCTAssertEqual(rows.first?.place.device, abroad)
        XCTAssertTrue(rows.dropFirst().allSatisfy { $0.place.device != nil && $0.place.amap == nil })
    }
}
