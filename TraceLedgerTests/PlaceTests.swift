import XCTest

@testable import TraceLedger

final class PlaceTests: XCTestCase {
    struct Fixture: Decodable {
        struct Example: Decodable {
            struct Expected: Decodable {
                var time: String
                var poi: String
                var lng: Double
                var lat: Double
            }
            var name: String
            var preferred: String
            var responses: [String: MapResponse]
            var expectedQueries: [String]
            var expectedRecord: Expected?
        }
        var time: String
        var deviceLocation: Point
        var cases: [Example]
    }

    func testAll45ShortcutSamples() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "location_cases", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertEqual(fixture.cases.count, 45)
        for sample in fixture.cases {
            var queries = [String]()
            let match = try await PlaceMatcher.independent(
                device: fixture.deviceLocation, preferred: sample.preferred
            ) { request in
                XCTAssertEqual(request.limit, request.keyword == nil ? 1 : 25)
                XCTAssertEqual(request.radius, 200)
                let label = request.keyword ?? "fallback"
                queries.append(label)
                return try XCTUnwrap(sample.responses[label], sample.name)
            }
            XCTAssertEqual(queries, sample.expectedQueries, sample.name)
            XCTAssertEqual(match?.title, sample.expectedRecord?.poi, sample.name)
            if let value = sample.expectedRecord {
                XCTAssertEqual(fixture.time, value.time)
                let spot = try XCTUnwrap(match)
                XCTAssertEqual(spot.location.lng, value.lng, accuracy: 1e-10, sample.name)
                XCTAssertEqual(spot.location.lat, value.lat, accuracy: 1e-10, sample.name)
                XCTAssertEqual(spot.isPreset, queries.last != "fallback", sample.name)
            }
        }
    }

    func testCampusQualifierRequiresTheSameSchoolAndWholeBuildingName() {
        let preset = "晨光大学西区公寓"
        XCTAssertTrue(PlaceMatcher.sameBuilding(preset, "晨光大学（东湖校区）西区公寓"))
        XCTAssertTrue(PlaceMatcher.sameBuilding("晨光大学9号楼", "晨光大学东湖校区9栋"))
        for other in [
            "晨光大学东湖校区西区公寓水房", "晨光大学东湖校区东区公寓", "星河大学东湖校区西区公寓",
            "西区公寓快递柜", "晨光大学东湖分部西区公寓",
        ] {
            XCTAssertFalse(PlaceMatcher.sameBuilding(preset, other), other)
        }
        XCTAssertFalse(PlaceMatcher.sameBuilding("晨光大学南湖校区西区公寓", "晨光大学东湖校区西区公寓"))
        XCTAssertFalse(PlaceMatcher.sameBuilding("晨光大学9号楼", "晨光大学东湖校区19栋"))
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
