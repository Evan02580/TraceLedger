import CoreLocation
import Foundation

struct ResidentPlace: Identifiable, Codable, Equatable {
    static let radiusRange: ClosedRange<Double> = 10...500
    static let defaultRadius: Double = 100

    var id = UUID()
    var name: String
    var center: Point
    var radius: Double

    var valid: Bool {
        !name.trimmed.isEmpty && center.valid && Self.radiusRange.contains(radius)
    }

    static func nearest(to point: Point, among places: [Self]) -> Self? {
        guard point.valid, !places.isEmpty else { return nil }
        let fix = CLLocation(latitude: point.lat, longitude: point.lng)
        var best: Self?
        var minimum = CLLocationDistance.infinity
        for place in places {
            let center = CLLocation(latitude: place.center.lat, longitude: place.center.lng)
            let distance = fix.distance(from: center)
            // Include the boundary. Equal distances keep the first place in list order.
            if distance <= place.radius, distance < minimum {
                best = place
                minimum = distance
            }
        }
        return best
    }
}

struct ResidentConfiguration: Codable {
    private static let key = "residentPlaces"
    var places: [ResidentPlace] = []
    var pendingNames: [String] = []

    init(storage: UserDefaults?) {
        guard let storage else { return }
        if let data = storage.data(forKey: Self.key),
            let saved = try? JSONDecoder().decode(Self.self, from: data)
        {
            var ids = Set<UUID>()
            places = saved.places.filter { $0.valid && ids.insert($0.id).inserted }
            pendingNames = saved.pendingNames
        } else if let names = storage.string(forKey: "presets") {
            // The old keywords contain no coordinates. Only the user can disambiguate them.
            var seen = Set<String>()
            pendingNames = names.components(separatedBy: CharacterSet(charactersIn: "、，,\n"))
                .map(\.trimmed).filter { !$0.isEmpty && seen.insert($0).inserted }
        }
    }

    func store(in storage: UserDefaults?) {
        guard let storage, let data = try? JSONEncoder().encode(self) else { return }
        storage.set(data, forKey: Self.key)
        storage.removeObject(forKey: "presets")
    }

    mutating func save(_ place: ResidentPlace, replacing pendingName: String?) {
        guard place.valid else { return }
        var place = place
        place.name = place.name.trimmed
        if let index = places.firstIndex(where: { $0.id == place.id }) {
            places[index] = place
        } else {
            places.append(place)
        }
        if let pendingName { pendingNames.removeAll { $0 == pendingName } }
    }
}
