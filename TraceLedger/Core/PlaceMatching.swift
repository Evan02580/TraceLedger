import CoreLocation
import Foundation

extension Point {
    // Invert the same transform for historical AMap coordinates. The source pair is kept separately.
    var fromAMap: Point {
        guard GCJCoverage.contains(self) else { return self }
        var estimate = self
        for _ in 0..<6 {
            let projected = estimate.projected
            estimate = Point(lng: estimate.lng + lng - projected.lng, lat: estimate.lat + lat - projected.lat)
        }
        return GCJCoverage.contains(estimate) ? estimate : self
    }

    // At a boundary, don't guess if either end falls outside the projection area.
    var forAMap: Point {
        guard GCJCoverage.contains(self) else { return self }
        let result = projected
        return GCJCoverage.contains(result) ? result : self
    }

    private var projected: Point {
        let x = lng - 105
        let y = lat - 35
        let pi = Double.pi
        let a = 6378245.0
        let e = 0.006693421622965943
        let common = (40.0 / 3) * (sin(6 * x * pi) + sin(2 * x * pi))
        var dy = -100 + 2 * x + 3 * y + y * y / 5 + x * y / 10 + sqrt(abs(x)) / 5 + common
        dy +=
            (2.0 / 3) * (20 * sin(y * pi) + 40 * sin(y * pi / 3) + 160 * sin(y * pi / 12) + 320 * sin(y * pi / 30))
        var dx = 300 + x + 2 * y + x * x / 10 + x * y / 10 + sqrt(abs(x)) / 10 + common
        dx +=
            (2.0 / 3) * (20 * sin(x * pi) + 40 * sin(x * pi / 3) + 150 * sin(x * pi / 12) + 300 * sin(x * pi / 30))
        let radians = lat * pi / 180
        let magic = 1 - e * sin(radians) * sin(radians)
        return Point(
            lng: lng + dx * 180 * sqrt(magic) / (a * pi * cos(radians)),
            lat: lat + dy * 180 * magic * sqrt(magic) / (a * (1 - e) * pi))
    }
}

struct MapResponse: Decodable {
    var status: String
    var pois: [Candidate]?
    var infocode: String?

    struct Candidate: Decodable {
        var name: String?
        var distance: String?
        var location: String?
        var address: String?
        enum CodingKeys: CodingKey { case name, distance, location, address }

        init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            name = try? d.decode(String.self, forKey: .name)
            distance = try? d.decode(String.self, forKey: .distance)
            if distance == nil, let meters = try? d.decode(Double.self, forKey: .distance) {
                distance = String(meters)
            }
            location = try? d.decode(String.self, forKey: .location)
            // AMap can also send [] or null for an empty address.
            address = try? d.decode(String.self, forKey: .address)
        }

        func within(_ radius: Double) -> Bool {
            guard let value = distance, value.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil,
                let meters = Double(value)
            else { return false }
            return (0...radius).contains(meters)
        }

        var point: Point? {
            guard let pair = location?.split(separator: ",", omittingEmptySubsequences: false),
                pair.count == 2, let lon = Double(pair[0]), let lat = Double(pair[1])
            else { return nil }
            let value = Point(lng: lon, lat: lat)
            return value.valid ? value : nil
        }
    }
}

struct NearbyQuery: Equatable {
    let center: Point
    let keyword: String?
    let radius: Int
    let limit: Int

    func url(key: String) throws -> URL {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "restapi.amap.com"
        url.path = "/v5/place/around"
        var args = [
            "key": key, "location": center.pair, "radius": String(radius),
            "page_size": String(limit), "page_num": "1", "output": "JSON",
        ]
        if let keyword {
            args["keywords"] = String(keyword.prefix(80))
        } else {
            args["sortrule"] = "distance"
            args["types"] = (Array(1...20) + [22, 97, 99]).map { String(format: "%02d0000", $0) }.joined(
                separator: "|")
        }
        url.queryItems = args.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let result = url.url else { throw LedgerError.network }
        return result
    }
}

struct Match {
    let title: String
    let location: Point
    let isPreset: Bool
}

enum PlaceMatcher {
    typealias Lookup = (NearbyQuery) async throws -> MapResponse

    static func withinReuseRange(_ meters: CLLocationDistance) -> Bool {
        meters >= 0 && meters < 100
    }

    static func nearby(_ lhs: Point?, _ rhs: Point?) -> Bool {
        guard let lhs, let rhs, lhs.valid, rhs.valid else { return false }
        let first = CLLocation(latitude: lhs.lat, longitude: lhs.lng)
        let second = CLLocation(latitude: rhs.lat, longitude: rhs.lng)
        return withinReuseRange(first.distance(from: second))
    }

    static func reusingName(from previous: Place?, for current: Place) -> Place? {
        guard let previous, !previous.name.trimmed.isEmpty, !previous.candidate,
            let newPoint = current.device, previous.observedAt <= current.observedAt,
            nearby(previous.device, newPoint)
        else { return nil }
        // Never propagate the old device or preset coordinates.
        var place = current
        place.name = previous.name.trimmed
        place.reusedName = true
        place.matchedPreset = false
        if previous.amap != nil { place.amap = newPoint.forAMap }
        return place
    }

    static func sameBuilding(_ preference: String, _ candidate: String) -> Bool {
        func normalize(_ name: String) -> String {
            name.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "号楼|栋|幢|座", with: "楼", options: .regularExpression)
        }
        let target = normalize(candidate)
        let expected = normalize(preference)
        // AMap's keyword search is fuzzy. A matching building suffix alone (or
        // no building suffix) is insufficient evidence of a preferred place.
        guard !expected.isEmpty else { return false }
        if !target.contains(expected) {
            // AMap can insert the campus between a school and a building. Only
            // accept the entire remaining name, never a facility inside it.
            guard !expected.contains("校区"),
                let match = target.wholeMatch(of: #/(.+?(?:大学|学院|学校|中学|小学)).+?校区(.+)/#),
                match.1 + match.2 == expected
            else { return false }
        }
        let markers = expected.matches(of: #/\d+楼|[a-z](?:区|楼)/#)
        return markers.allSatisfy { m in
            target.range(of: "(?<![0-9a-z])" + m.0, options: .regularExpression) != nil
        }
    }

    static func presets(_ input: String) -> [String] {
        var seen = Set<String>()
        return input.components(separatedBy: CharacterSet(charactersIn: "、，,\n"))
            .map { $0.trimmed }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func independent(device: Point, preferred: String, lookup: Lookup) async throws -> Match? {
        let center = device.forAMap
        for name in presets(preferred) {
            try Task.checkCancellation()
            let response = try await lookup(.init(center: center, keyword: name, radius: 200, limit: 25))
            guard response.status == "1" else { continue }
            for candidate in response.pois ?? [] {
                guard candidate.within(200), let point = candidate.point,
                    let title = candidate.name, sameBuilding(name, title)
                else { continue }
                return Match(title: name, location: point, isPreset: true)
            }
        }
        try Task.checkCancellation()
        let nearest = try await lookup(.init(center: center, keyword: nil, radius: 200, limit: 1))
        guard nearest.status == "1", let first = nearest.pois?.first, first.within(200),
            let name = first.name?.trimmed, !name.isEmpty
        else { return nil }
        return Match(title: name, location: center, isPreset: false)
    }

    static func merchant(device: Point, category: Category, product: String, lookup: Lookup) async throws -> Match?
    {
        guard category.supportsNearbySearch, !product.trimmed.isEmpty else { return nil }
        let center = device.forAMap
        let result = try await lookup(.init(center: center, keyword: product.trimmed, radius: 500, limit: 1))
        guard result.status == "1", let first = result.pois?.first, first.within(500),
            let name = first.name?.trimmed, !name.isEmpty
        else { return nil }
        let address = first.address?.trimmed ?? ""
        let title = ["", "[]", "null"].contains(address) ? name : name + " " + address
        return Match(title: title, location: center, isPreset: false)
    }
}
