import CoreLocation
import Foundation

/// The ledger stores WGS-84. MapKit's user annotation and the device fix can differ
/// on a regional basemap. Only project at the map boundary, in both directions.
enum MapDatum: String {
    case wgs84, gcj02

    func coordinate(for point: Point) -> CLLocationCoordinate2D {
        (self == .gcj02 ? point.forAMap : point).coordinate
    }

    func devicePoint(for coordinate: CLLocationCoordinate2D) -> Point {
        let point = Point(lng: coordinate.longitude, lat: coordinate.latitude)
        return self == .gcj02 ? point.fromAMap : point
    }

    // Compare two actual fixes. An old sample, motion, a coarse reading or
    // an ambiguous difference must never switch the display projection.
    static func detected(device: CLLocation, annotation: CLLocation, now: Date = .now) -> MapDatum? {
        guard
            [device, annotation].allSatisfy({
                CLLocationCoordinate2DIsValid($0.coordinate) && (0...30).contains($0.horizontalAccuracy)
                    && abs($0.timestamp.timeIntervalSince(now)) <= 10
            }), abs(device.timestamp.timeIntervalSince(annotation.timestamp)) <= 2
        else { return nil }
        let point = Point(lng: device.coordinate.longitude, lat: device.coordinate.latitude)
        let projected = point.forAMap
        guard projected != point else { return nil }
        let rawDistance = annotation.distance(from: device)
        let projectedDistance = annotation.distance(
            from: CLLocation(latitude: projected.lat, longitude: projected.lng))
        if rawDistance <= 35 && projectedDistance >= 120 { return .wgs84 }
        if projectedDistance <= 35 && rawDistance >= 120 { return .gcj02 }
        return nil
    }
}

/// Geographic guard for the local projection, not a basemap. The old rectangular
/// guard also included e.g. Seoul and Singapore. Bundled public-domain Natural Earth
/// 1:10m admin-0 CHN exterior rings, rounded to five decimals (source URL in JSON).
/// Pre-index by latitude so a bulk import doesn't scan every edge for every record.
enum GCJCoverage {
    private struct Region: Decodable { let rings: [[[Double]]] }
    private struct Edge {
        let start: Point
        let end: Point
    }

    private static let bands: [Int: [Edge]] = {
        guard let url = Bundle.main.url(forResource: "GCJCoverage", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let region = try? JSONDecoder().decode(Region.self, from: data)
        else { return [:] }
        var bands: [Int: [Edge]] = [:]
        for ring in region.rings {
            for (a, b) in zip(ring, ring.dropFirst()) {
                guard a.count == 2, b.count == 2, a[1] != b[1] else { continue }
                let edge = Edge(start: Point(lng: a[0], lat: a[1]), end: Point(lng: b[0], lat: b[1]))
                for band in Int(min(a[1], b[1]) * 10)...Int(max(a[1], b[1]) * 10) {
                    bands[band, default: []].append(edge)
                }
            }
        }
        return bands
    }()

    static func contains(_ point: Point) -> Bool {
        guard point.valid, let edges = bands[Int(point.lat * 10)] else { return false }
        var inside = false
        for edge in edges {
            let a = edge.start
            let b = edge.end
            guard (a.lat > point.lat) != (b.lat > point.lat) else { continue }
            let crossing = a.lng + (point.lat - a.lat) * (b.lng - a.lng) / (b.lat - a.lat)
            if crossing > point.lng { inside.toggle() }
        }
        return inside
    }
}
