import CoreLocation
import SwiftData
import XCTest

@testable import TraceLedger

final class PlaceTests: XCTestCase {
    @MainActor
    func testClosestContainingCenterWinsAndOnlyTiesFollowListOrder() throws {
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: nil)
        let fix = Point(lng: 117, lat: 39)
        let campus = ResidentPlace(name: "学校", center: Point(lng: 117, lat: 39.0012), radius: 500)
        let gate = ResidentPlace(name: "东门", center: Point(lng: 117, lat: 39.0002), radius: 10)
        let library = ResidentPlace(name: "图书馆", center: Point(lng: 117, lat: 39.0004), radius: 50)
        let lobby = ResidentPlace(name: "大厅", center: library.center, radius: 100)
        for place in [campus, gate, library, lobby] { locations.saveResident(place) }

        // The nearest center (gate) is outside its radius. Both the library and lobby
        // contain this fix and beat the larger campus despite coming after it.
        XCTAssertEqual(locations.residentPlace(at: fix), library)
        locations.moveResidents(from: IndexSet(integer: 3), to: 2)
        XCTAssertEqual(locations.residentPlace(at: fix), lobby)
        XCTAssertEqual(locations.residentPlace(at: gate.center), gate)
        XCTAssertEqual(locations.residentPlace(at: campus.center), campus)
        XCTAssertNil(locations.residentPlace(at: Point(lng: 117, lat: 39.02)))
    }

    @MainActor
    func testRadiusIncludesBoundaryAndEditsUseActualDistance() throws {
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: nil)
        let fix = Point(lng: 117, lat: 39)
        let center = Point(lng: 117, lat: 39.001)
        let distance = CLLocation(latitude: fix.lat, longitude: fix.lng)
            .distance(from: CLLocation(latitude: center.lat, longitude: center.lng))
        var place = ResidentPlace(name: "公园", center: center, radius: distance)
        locations.saveResident(place)
        XCTAssertEqual(locations.residentPlace(at: fix), place)
        place.radius -= 0.01
        locations.saveResident(place)
        XCTAssertNil(locations.residentPlace(at: fix))
        XCTAssertEqual(locations.residentPlace(at: center), place)
    }

    @MainActor
    func testInvalidResidentCannotOverwriteAnExistingPlace() throws {
        let box = try Ledger.container(memory: true)
        let locations = Locations(context: box.mainContext, demo: false, storage: nil)
        let point = Point(lng: 117, lat: 39)
        let valid = ResidentPlace(name: "公园", center: point, radius: 200)
        locations.saveResident(valid)
        let invalid: [(String, Point, Double)] = [
            ("  ", point, 100), ("北门", Point(lng: .nan, lat: 39), 100),
            ("北门", Point(lng: 181, lat: 39), 100), ("北门", Point(lng: 117, lat: -91), 100),
            ("北门", point, 9), ("北门", point, 501), ("北门", point, .infinity),
        ]
        for (name, center, radius) in invalid {
            locations.saveResident(ResidentPlace(id: valid.id, name: name, center: center, radius: radius))
            XCTAssertEqual(locations.residentPlaces, [valid])
        }
    }

    func testIndependentLookupQueriesOnlyNearestPOIAndValidatesTheResponse() async throws {
        let device = Point(lng: 117, lat: 39)
        let samples: [(String, String?)] = [
            (#"{"status":"1","pois":[{"name":" 公园 ","distance":"0","location":"117.5,39.5"}]}"#, "公园"),
            (#"{"status":"1","pois":[{"name":"公园","distance":199.99}]}"#, "公园"),
            (#"{"status":"1","pois":[{"name":"公园","distance":"200.0"}]}"#, "公园"),
            (#"{"status":"0","pois":[{"name":"公园","distance":20}]}"#, nil),
            (#"{"status":"1","pois":[]}"#, nil),
            (#"{"status":"1","pois":[{"name":"公园","distance":"200.01"}]}"#, nil),
            (#"{"status":"1","pois":[{"name":"公园","distance":-1}]}"#, nil),
            (#"{"status":"1","pois":[{"name":"公园","distance":"abc"}]}"#, nil),
            (#"{"status":"1","pois":[{"name":"公园"}]}"#, nil),
            (#"{"status":"1","pois":[{"name":"  ","distance":"10"}]}"#, nil),
            (#"{"status":"1","pois":[{"distance":"10"}]}"#, nil),
        ]
        for (json, expected) in samples {
            var requests: [NearbyQuery] = []
            let match = try await PlaceMatcher.independent(device: device) { request in
                requests.append(request)
                return try JSONDecoder().decode(MapResponse.self, from: Data(json.utf8))
            }
            XCTAssertEqual(requests, [.init(center: device.forAMap, keyword: nil, radius: 200, limit: 1)])
            XCTAssertEqual(match?.title, expected, json)
            if let match { XCTAssertEqual(match.location, device.forAMap, json) }
        }
    }

    func testMercantileSearchUsesSampleAndAddress() async throws {
        let device = Point(lng: 117.12, lat: 39.12)
        let data = Data(
            #"{"status":"1","pois":[{"name":"湖边咖啡","address":"北街3号","distance":"500","location":"117,39"}]}"#.utf8)
        let accepted = try await PlaceMatcher.merchant(device: device, category: .food, product: "湖边咖啡") {
            request in
            XCTAssertEqual(request.keyword, "湖边咖啡")
            XCTAssertEqual(request.limit, 1)
            XCTAssertEqual(request.radius, 500)
            return try JSONDecoder().decode(MapResponse.self, from: data)
        }
        let match = try XCTUnwrap(accepted)
        XCTAssertEqual(match.location.lng, 117.12642767813, accuracy: 1e-10)
        XCTAssertEqual(match.location.lat, 39.1211586145709, accuracy: 1e-10)
        XCTAssertEqual(match.title, "湖边咖啡 北街3号")
        for cat in [Category.transit, .online, .other, .transfer, .living] {
            let ignored = try await PlaceMatcher.merchant(device: device, category: cat, product: "店铺") { _ in
                XCTFail("不应查询 \(cat)")
                return MapResponse(status: "0")
            }
            XCTAssertNil(ignored)
        }
    }

    func testMerchantRejectsInvalidSites() async throws {
        for (status, distance, expected) in [
            ("0", "10", false), ("1", "500.01", false), ("1", "250", true), ("1", "-2", false),
        ] {
            let raw = #"{"status":"\#(status)","pois":[{"name":"咖啡店","address":[],"distance":"\#(distance)"}]}"#
            let match = try await PlaceMatcher.merchant(
                device: .init(lng: 117, lat: 39), category: .food, product: "咖啡"
            ) { _ in
                try JSONDecoder().decode(MapResponse.self, from: Data(raw.utf8))
            }
            XCTAssertEqual(match?.title, expected ? "咖啡店" : nil)
        }
    }

    func testNearbyQuery() throws {
        let q = NearbyQuery(center: .init(lng: 117, lat: 39), keyword: "C++ 餐厅 & 春", radius: 500, limit: 1)
        let url = try q.url(key: "placeholder")
        XCTAssertTrue(url.absoluteString.contains("C%2B%2B"))
        XCTAssertTrue(url.absoluteString.contains("%26"))
        XCTAssertEqual(url.host, "restapi.amap.com")
    }
}
