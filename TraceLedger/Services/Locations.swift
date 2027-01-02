import CoreLocation
import Foundation
import Observation
import SwiftData
import SwiftUI

extension Place {
    // Only accept device coordinates here. MarkPlaceIntent decodes its map
    // placemark before entering the shared recording path.
    init(fix: CLLocation, at time: Date, name: String) {
        let point = Point(lng: fix.coordinate.longitude, lat: fix.coordinate.latitude)
        let accuracy = fix.horizontalAccuracy
        self.init(
            name: name, observedAt: time, device: point,
            accuracy: accuracy.isFinite && accuracy > 0 ? accuracy : nil)
    }
}

enum LocationFixPolicy {
    // A cached kilometre-scale fix is unsuitable for 100 m name reuse.
    static func best(in fixes: [CLLocation], now: Date = .now) -> CLLocation? {
        fixes.filter {
            CLLocationCoordinate2DIsValid($0.coordinate)
                && (0...100).contains($0.horizontalAccuracy)
                && (-2...15).contains(now.timeIntervalSince($0.timestamp))
        }.min { lhs, rhs in
            lhs.horizontalAccuracy == rhs.horizontalAccuracy
                ? lhs.timestamp > rhs.timestamp : lhs.horizontalAccuracy < rhs.horizontalAccuracy
        }
    }
}

@MainActor @Observable
final class Locations: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var awaiting: [UUID: CheckedContinuation<CLLocation, Error>] = [:]
    private var timerTask: Task<Void, Never>?
    private var refinementTask: Task<Void, Never>?
    private var bestFix: CLLocation?
    private let storage: UserDefaults?
    private let context: ModelContext
    let demo: Bool
    private(set) var status: CLAuthorizationStatus = .notDetermined
    private(set) var mapDatum: MapDatum
    private var residents: ResidentConfiguration { didSet { residents.store(in: storage) } }
    var residentPlaces: [ResidentPlace] { residents.places }
    var pendingNames: [String] { residents.pendingNames }
    var attach: Bool { didSet { storage?.set(attach, forKey: "attach") } }

    init(context: ModelContext, demo: Bool, storage: UserDefaults?) {
        self.context = context
        self.demo = demo
        self.storage = storage
        mapDatum = MapDatum(rawValue: storage?.string(forKey: "mapDatum") ?? "") ?? .wgs84
        residents = ResidentConfiguration(storage: storage)
        attach = storage?.bool(forKey: "attach") ?? false
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        status = manager.authorizationStatus
    }

    func saveResident(_ place: ResidentPlace, replacing pendingName: String? = nil) {
        residents.save(place, replacing: pendingName)
    }

    func removeResident(id: UUID) {
        residents.places.removeAll { $0.id == id }
    }

    func moveResidents(from offsets: IndexSet, to destination: Int) {
        residents.places.move(fromOffsets: offsets, toOffset: destination)
    }

    func removePending(_ name: String) {
        residents.pendingNames.removeAll { $0 == name }
    }

    func residentPlace(at point: Point) -> ResidentPlace? {
        ResidentPlace.nearest(to: point, among: residentPlaces)
    }

    // Comparing the saved area identity also handles two overlapping circles with the same name,
    // and prevents a deleted place from leaking into the next nearby fix.
    func localMatch(for sample: Place) throws -> Place? {
        guard let point = sample.device, point.valid else { return nil }
        let previous = try Ledger.previousIndependent(at: sample.observedAt, in: context)
        let resident = residentPlace(at: point)
        var place = sample
        place.residentID = resident?.id
        if let reuse = PlaceMatcher.reusingName(from: previous, for: place),
            resident == nil || reuse.name == resident?.name
        {
            return reuse
        }
        guard let resident else { return nil }
        place.name = resident.name
        place.matchedPreset = true
        place.reusedName = false
        place.amap = point.forAMap
        return place
    }

    var authorized: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    func calibrate(device: CLLocation, annotation: CLLocation) -> Bool {
        guard let detected = MapDatum.detected(device: device, annotation: annotation) else { return false }
        if detected != mapDatum {
            mapDatum = detected
            storage?.set(detected.rawValue, forKey: "mapDatum")
        }
        return true
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        manager.stopUpdatingLocation()
        refinementTask?.cancel()
        refinementTask = nil
        bestFix = nil
        timerTask?.cancel()
        timerTask = nil
        let pending = awaiting
        awaiting.removeAll()
        for continuation in pending.values { continuation.resume(with: result) }
    }

    private func finishBestFix() {
        if let fix = bestFix, let fresh = LocationFixPolicy.best(in: [fix]) {
            finish(.success(fresh))
        } else {
            finish(.failure(LedgerError.timedOut))
        }
    }

    // Only explicit, explained foreground actions may request permission. Even if the status
    // changes during a shortcut, the default path can only use access that already exists.
    func requestAccess() {
        guard status == .notDetermined, UIApplication.shared.applicationState == .active else { return }
        manager.requestWhenInUseAuthorization()
    }

    func current(requestAccessIfNeeded: Bool = false) async throws -> CLLocation {
        if demo { return CLLocation(latitude: 39.11300, longitude: 117.19510) }
        guard
            authorized
                || (requestAccessIfNeeded && status == .notDetermined
                    && UIApplication.shared.applicationState == .active)
        else { throw LedgerError.denied }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                awaiting[id] = continuation
                guard awaiting.count == 1 else { return }
                timerTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    if !Task.isCancelled { self?.finishBestFix() }
                }
                if authorized {
                    manager.startUpdatingLocation()
                } else if requestAccessIfNeeded && status == .notDetermined {
                    requestAccess()
                } else {
                    finish(.failure(LedgerError.denied))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.awaiting.removeValue(forKey: id)?.resume(throwing: CancellationError())
                if self?.awaiting.isEmpty == true { self?.finish(.failure(CancellationError())) }
            }
        }
    }

    private var mapLookup: PlaceMatcher.Lookup? {
        guard storage != nil, let key = Secret.amap.read(), !key.trimmed.isEmpty else { return nil }
        return { try await ServiceClient.live.lookup($0, key: key) }
    }

    func capture(bill: Draft, requestAccessIfNeeded: Bool = false) async throws -> Place {
        // An automatic expense needs a matched merchant. Don't request GPS without a lookup service.
        let lookup = mapLookup
        guard demo || lookup != nil else {
            throw LedgerError.model("未配置高德地图，未自动添加地点。")
        }
        let fix = try await current(requestAccessIfNeeded: requestAccessIfNeeded)
        try Task.checkCancellation()
        return try await resolve(fix, bill: bill, using: lookup)
    }

    // The signed shortcut supplies the system action's fix, even when the app was not running.
    // This also avoids a second GPS query, a foreground permission prompt and changes to app navigation.
    @discardableResult
    func recordShortcut(
        _ supplied: CLLocation?, name: String? = nil, at time: Date = .now, using lookup: PlaceMatcher.Lookup? = nil
    ) async throws -> Visit {
        let fix: CLLocation
        if let supplied {
            fix = supplied
        } else {
            // Legacy one-action shortcuts depend on existing app authorization. Never prompt from the background.
            guard authorized || demo else { throw ShortcutLocationError.updateShortcut }
            do {
                fix = try await current()
            } catch {
                try Task.checkCancellation()
                throw ShortcutLocationError.updateShortcut
            }
        }
        var place = try await resolve(fix, bill: nil, using: lookup, shortcutTime: time, fallbackName: name)
        try Task.checkCancellation()
        // A second automation or a manual edit may have finished during the POI request.
        if !place.reusedName, !place.matchedPreset, let local = try localMatch(for: place) {
            place = local
        }
        return try Ledger.addVisit(place, source: .shortcut, in: context)
    }

    func resolve(
        _ fix: CLLocation, bill: Draft?, using injected: PlaceMatcher.Lookup? = nil,
        shortcutTime: Date? = nil, fallbackName: String? = nil
    ) async throws -> Place {
        let sample = Place(fix: fix, at: shortcutTime ?? fix.timestamp, name: fallbackName?.trimmed ?? "")
        return try await resolve(sample, bill: bill, using: injected, allowFallback: shortcutTime != nil)
    }

    // An unnamed pin is resolved only on confirmation. Never send intermediate map gestures to AMap.
    func resolve(
        _ sample: Place, bill: Draft? = nil, using injected: PlaceMatcher.Lookup? = nil, allowFallback: Bool = true
    ) async throws -> Place {
        var place = sample
        guard let point = place.device, point.valid else { throw LedgerError.timedOut }
        if bill == nil, let local = try localMatch(for: place) { return local }
        if demo {
            place.name = bill == nil ? "五大道文化旅游区" : "成都道店"
            place.accuracy = 20
            place.candidate = bill != nil
            return place
        }
        guard GCJCoverage.contains(point), let lookup = injected ?? mapLookup else {
            if bill != nil { throw LedgerError.model("无法查询附近商户，未自动添加地点。") }
            return place
        }
        let match: Match?
        if let bill {
            match = try await PlaceMatcher.merchant(
                device: point, category: bill.category, product: bill.product, lookup: lookup)
            try Task.checkCancellation()
        } else if allowFallback {
            match = await optionalMatch(point, lookup: lookup)
            try Task.checkCancellation()
        } else {
            match = try await PlaceMatcher.independent(device: point, lookup: lookup)
        }
        guard let match else {
            if bill != nil { throw LedgerError.model("500 米内未匹配到商户，未自动添加地点。") }
            if allowFallback { return place }
            throw LedgerError.model("200 米内没有匹配到有效地点，本次未记录。")
        }
        // Match.location is the projected fix, never the POI's coordinates.
        place.amap = match.location
        place.name = match.title
        place.candidate = bill != nil
        return place
    }

    // Save the coordinate and system place name even if an optional map lookup times out or is offline.
    private func optionalMatch(_ point: Point, lookup: @escaping PlaceMatcher.Lookup) async -> Match? {
        return await withTaskGroup(of: Match?.self) { group in
            group.addTask { try? await PlaceMatcher.independent(device: point, lookup: lookup) }
            group.addTask {
                try? await Task.sleep(for: .seconds(8))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let newStatus = manager.authorizationStatus
        Task { @MainActor in
            status = newStatus
            if authorized {
                if !awaiting.isEmpty { self.manager.startUpdatingLocation() }
            } else if status == .denied || status == .restricted {
                finish(.failure(LedgerError.denied))
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        let denied = (error as? CLError)?.code == .denied
        Task { @MainActor in
            if denied { finish(.failure(LedgerError.denied)) } else { finishBestFix() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard !awaiting.isEmpty else { return }
            var samples = locations
            if let bestFix { samples.append(bestFix) }
            guard let best = LocationFixPolicy.best(in: samples) else { return }
            bestFix = best
            if best.horizontalAccuracy <= 30 {
                finish(.success(best))
            } else if refinementTask == nil {
                // Give Core Location a short chance to refine the first coarse fix.
                refinementTask = Task { [weak owner = self] in
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { owner?.finishBestFix() }
                }
            }
        }
    }
}

private enum ShortcutLocationError: LocalizedError {
    case updateShortcut
    var errorDescription: String? {
        "未收到当前位置。请从迹账的「设置 → 快捷指令」重新导入「迹账记录位置」，并先运行一次允许定位。"
    }
}
