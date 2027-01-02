import MapKit
import SwiftUI

struct VisitTimePicker: View {
    @Binding var time: Date

    var body: some View {
        HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                Label("记录时间", systemImage: "clock").fixedSize()
                Text("记录时间").fixedSize()
                Image(systemName: "clock")
            }.accessibilityHidden(true)
            Spacer(minLength: 0)
            DatePicker("记录时间", selection: $time, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.compact).labelsHidden().dynamicTypeSize(...DynamicTypeSize.large)
                .layoutPriority(1).accessibilityIdentifier("visitTime")
        }.frame(minHeight: 44).font(.subheadline).foregroundStyle(Ink.main)
    }
}

/// Keep the draft current on every pan sample. Only the coordinate line needs
/// those updates while the name and the confirmation button stay unchanged.
@MainActor @Observable
private final class PickedPlace {
    var value: Place? {
        didSet {
            if oldValue?.name != value?.name { name = value?.name ?? "" }
            if oldValue?.device?.valid != value?.device?.valid { valid = value?.device?.valid == true }
        }
    }
    private(set) var name: String
    private(set) var valid: Bool

    init(_ place: Place?) {
        value = place
        name = place?.name ?? ""
        valid = place?.device?.valid == true
    }
}

private struct PickedCoordinate: View {
    let picked: PickedPlace
    let locating: Bool

    var body: some View {
        if let point = picked.value?.device {
            HStack {
                Text("WGS-84  " + point.pair)
                    .monospacedDigit().accessibilityIdentifier("pickedCoordinate")
                if let accuracy = picked.value?.accuracy, accuracy.isFinite, accuracy > 0 {
                    Text("±" + accuracy.formatted(.number.precision(.fractionLength(0))) + " 米")
                }
            }
        } else {
            Text(locating ? "正在定位，也可以拖动地图选点" : "搜索地点、输入经纬度或轻点地图选点")
        }
    }
}

/// A map selection is a draft. Only the caller writes it to the ledger after explicit confirmation.
struct PlacePicker: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(Locations.self) private var locations
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @FocusState private var focus: Field?
    @State private var picked: PickedPlace
    private var selection: Place? {
        get { picked.value }
        nonmutating set { picked.value = newValue }
    }
    @State private var visitTime = Date.now
    @State private var automaticFix: CLLocation?
    @State private var camera: MapCameraPosition = .automatic
    @State private var calibrationFix: CLLocation?
    @State private var query = ""
    @State private var results: [ResultPlace] = []
    @State private var searchMessage: String?
    @State private var locating = false
    @State private var locationError: String?
    @State private var locationTask: Task<Void, Never>?
    @State private var started = false
    @State private var submitted = false

    private enum Field { case search, name }
    private let independent: Bool
    private let onConfirm: (Place) throws -> Void

    init(initial: Place?, independent: Bool = true, onConfirm: @escaping (Place) throws -> Void) {
        self.independent = independent
        self.onConfirm = onConfirm
        var place = initial
        if place?.device == nil, let projected = place?.amap { place?.device = projected.fromAMap }
        _picked = State(initialValue: PickedPlace(place))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { frame in
                let compact = verticalSizeClass == .compact
                let layout = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    VStack(spacing: 0) {
                        if focus != .name { searchField }
                        ZStack {
                            map
                            if !query.trimmed.isEmpty { searchResults }
                        }.frame(maxHeight: .infinity)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if focus != .search && query.trimmed.isEmpty {
                        if compact {
                            ScrollView { controls }.frame(width: min(362, frame.size.width * 0.53))
                        } else {
                            controls
                        }
                    }
                }
            }
            .sheetStyle().navigationTitle("选择位置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                if focus != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("收起键盘") { focus = nil }
                    }
                }
            }
            .onAppear {
                guard !started else { return }
                started = true
                if let point = selection?.device {
                    camera = .region(region(point))
                } else {
                    locate()
                }
            }
            .onDisappear { locationTask?.cancel() }
            .task(id: calibrationFix?.timestamp) {
                guard let fix = calibrationFix else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { finishCalibration(fix) }
            }
            .onChange(of: focus) { _, field in
                // Freeze a user-panned map before the keyboard resizes it. A layout change
                // is not a new selection and must not clear a name currently being typed.
                if field != nil, camera.positionedByUser, let point = selection?.device {
                    if var view = camera.camera {
                        view.centerCoordinate = locations.mapDatum.coordinate(for: point)
                        camera = .camera(view)
                    } else {
                        camera = .region(region(point))
                    }
                }
            }
            .task(id: query) { await search() }
        }
    }

    private func region(_ point: Point, meters: Double = 700) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: locations.mapDatum.coordinate(for: point),
            latitudinalMeters: meters, longitudinalMeters: meters)
    }

    private func finishCalibration(_ fix: CLLocation) {
        guard calibrationFix === fix else { return }
        calibrationFix = nil
        if let point = selection?.device, !camera.positionedByUser {
            camera = .region(region(point))
        }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, interactionModes: focus == nil ? [.pan, .zoom] : []) {
                if let fix = calibrationFix {
                    UserAnnotation { user in
                        Circle().fill(.blue).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .onChange(of: user.location?.timestamp, initial: true) { _, _ in
                                guard calibrationFix === fix, let annotation = user.location,
                                    locations.calibrate(device: fix, annotation: annotation)
                                else { return }
                                finishCalibration(fix)
                            }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .mapControls { MapScaleView() }
            .onMapCameraChange(frequency: .continuous) { update in
                guard focus == nil, camera.positionedByUser else { return }
                movePin(to: update.camera.centerCoordinate, recenter: false)
            }
            .onMapCameraChange(frequency: .onEnd) { update in
                guard focus == nil, camera.positionedByUser else { return }
                movePin(to: update.camera.centerCoordinate, recenter: false)
            }
            .onTapGesture(coordinateSpace: .local) { tap in
                guard let coordinate = proxy.convert(tap, from: .local) else { return }
                movePin(to: coordinate, recenter: true)
            }
            .overlay {
                // The dot, not the middle of the raised badge, marks the exact camera centre.
                Circle().fill(palette.button).frame(width: 10, height: 10)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                    .overlay {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 36, weight: .medium))
                            .symbolRenderingMode(.palette).foregroundStyle(palette.buttonLabel, palette.button)
                            .background(.white, in: Circle()).offset(y: -25)
                    }
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay(alignment: .bottomTrailing) {
                IconButton("回到当前位置", "location.fill", backed: true) { locate() }
                    .accessibilityIdentifier("currentPlace").padding(14)
            }
            .accessibilityIdentifier("placeMap")
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let locationError, focus == nil {
                Message(text: locationError, symbol: "location.slash", warning: true)
            }
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse").foregroundStyle(palette.accent).accessibilityHidden(true)
                TextField("地点名称（选填）", text: Binding(get: { picked.name }, set: editName))
                    .font(.body).foregroundStyle(Ink.main).focused($focus, equals: .name)
                    .accessibilityLabel("地点名称").accessibilityIdentifier("pickedPlaceName")
                    .submitLabel(.done).onSubmit { focus = nil }.frame(minHeight: 44)
                if locating { ProgressView().accessibilityLabel("正在定位") }
            }.padding(.horizontal, 12).background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
            if focus == nil {
                PickedCoordinate(picked: picked, locating: locating)
                if independent {
                    VisitTimePicker(time: Binding(get: { visitTime }, set: changeVisitTime))
                }
            }
            Button {
                guard var place = selection, place.device?.valid == true, !locating, !submitted else { return }
                submitted = true
                locationTask?.cancel()
                place.name = place.name.trimmed
                place.candidate = false
                if independent { place.observedAt = visitTime }
                do {
                    try onConfirm(place)
                    dismiss()
                } catch {
                    submitted = false
                    locationError = error.localizedDescription
                }
            } label: {
                ActionLabel(text: "确认位置", symbol: "checkmark")
            }.buttonStyle(Press()).disabled(!picked.valid || locating || submitted)
                .accessibilityIdentifier("confirmPlace").padding(.top, 4)
        }.font(.footnote).foregroundStyle(Ink.sub)
            .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private var selectionTime: Date { independent ? visitTime : .now }

    private func changeVisitTime(_ time: Date) {
        guard time != visitTime else { return }
        visitTime = time
        selection?.observedAt = time
        // A name borrowed for the old time can come from a later visit. Clear
        // automatic suggestions immediately, but keep explicit edits and search results.
        if automaticFix != nil || selection?.reusedName == true {
            selection?.name = ""
            selection?.reusedName = false
            selection?.matchedPreset = false
            selection?.amap = nil
        }
        guard let fix = automaticFix else { return }
        locationTask?.cancel()
        locationTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await suggestName(for: fix, at: time)
        }
    }

    private func suggestName(for fix: CLLocation, at time: Date) async {
        guard let suggestion = try? await locations.resolve(fix, bill: nil, shortcutTime: time),
            !Task.isCancelled, automaticFix === fix, visitTime == time
        else { return }
        selection = suggestion
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.sub).accessibilityHidden(true)
            TextField("搜索地点或输入经度,纬度", text: $query)
                .focused($focus, equals: .search)
                .submitLabel(.search).onSubmit { focus = nil }
                .accessibilityLabel("搜索地点").accessibilityIdentifier("searchPlace")
                .frame(minHeight: 44)
            if !query.isEmpty {
                IconButton("清除搜索", "xmark.circle.fill") {
                    query = ""
                    focus = nil
                }
            }
        }.padding(.leading, 12).background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 18).padding(.vertical, 10)
    }

    private var searchResults: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let searchMessage {
                    Message(text: searchMessage).padding(.vertical, 16)
                } else if results.isEmpty {
                    ProgressView("正在搜索").frame(maxWidth: .infinity).padding(.top, 24)
                }
                ForEach(results) { result in
                    Button {
                        focus = nil
                        query = ""
                        setPlace(
                            Place(name: result.name, observedAt: selectionTime, device: result.point),
                            recenter: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.name.isEmpty ? "使用此坐标" : result.name).font(.body.weight(.medium))
                            Text(result.detail).font(.footnote).foregroundStyle(Ink.sub)
                        }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(Press()).multilineTextAlignment(.leading)
                    Divider()
                }
            }.padding(.horizontal, 18)
        }.background(palette.canvas).scrollDismissesKeyboard(.interactively)
    }

    private func editName(_ value: String) {
        automaticFix = nil
        if selection == nil { selection = Place(name: "", observedAt: selectionTime) }
        if selection?.device != nil {
            locationTask?.cancel()
            locating = false
        }
        selection?.name = value
        selection?.matchedPreset = false
        selection?.reusedName = false
        selection?.candidate = false
        selection?.amap = nil
    }

    private func locate() {
        focus = nil
        automaticFix = nil
        calibrationFix = nil
        locationTask?.cancel()
        locationError = nil
        locating = true
        locationTask = Task { @MainActor in
            do {
                let fix = try await locations.current()
                try Task.checkCancellation()
                let typed = selection?.device == nil ? selection?.name ?? "" : ""
                let place = Place(fix: fix, at: selectionTime, name: typed)
                guard let point = place.device, point.valid else { throw LedgerError.timedOut }
                selection = place
                // Only sample the map when explicitly locating. Keep both plausible
                // positions visible briefly so the annotation can provide a fresh fix.
                if !locations.demo, locations.authorized, (0...30).contains(fix.horizontalAccuracy),
                    point.forAMap != point
                {
                    calibrationFix = fix
                    camera = .region(region(point, meters: 2_000))
                } else {
                    camera = .region(region(point))
                }
                locating = false
                if typed.trimmed.isEmpty, independent {
                    automaticFix = fix
                    await suggestName(for: fix, at: place.observedAt)
                }
            } catch {
                guard !Task.isCancelled else { return }
                locating = false
                locationError =
                    locations.status == .denied || locations.status == .restricted
                    ? "定位权限未开启，可搜索地点或在地图上选点。"
                    : "暂时无法定位，可搜索地点或在地图上选点。"
            }
        }
    }

    private func movePin(to coordinate: CLLocationCoordinate2D, recenter: Bool) {
        let point = locations.mapDatum.devicePoint(for: coordinate)
        guard point.valid else { return }
        if let previous = selection?.device {
            // Equal six-decimal labels are possible only for very close samples.
            // Keep the original rounding at boundaries, without formatting every drag twice.
            if abs(previous.lng - point.lng) < 0.000002, abs(previous.lat - point.lat) < 0.000002,
                previous.pair == point.pair
            {
                return
            }
        }
        if focus != nil { focus = nil }
        setPlace(Place(name: "", observedAt: selectionTime, device: point), recenter: recenter)
    }

    private func setPlace(_ place: Place, recenter: Bool) {
        if automaticFix != nil { automaticFix = nil }
        if calibrationFix != nil { calibrationFix = nil }
        if let locationTask {
            locationTask.cancel()
            self.locationTask = nil
        }
        if locating { locating = false }
        if locationError != nil { locationError = nil }
        selection = place
        if recenter, let point = place.device { camera = .region(region(point)) }
    }

    private func search() async {
        let input = query.trimmed
        results = []
        searchMessage = nil
        guard !input.isEmpty else { return }
        if let point = ResultPlace.coordinate(input) {
            results = [ResultPlace(name: "", detail: "设备 WGS-84 · " + point.pair, point: point)]
            let device = point.fromAMap
            if device != point {
                results.append(ResultPlace(name: "", detail: "高德 GCJ-02 · " + point.pair, point: device))
            }
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(400))
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = input
            if let point = selection?.device { request.region = region(point) }
            let response = try await MKLocalSearch(request: request).start()
            try Task.checkCancellation()
            results = response.mapItems.compactMap { ResultPlace($0, datum: locations.mapDatum) }
            if results.isEmpty { searchMessage = "未找到匹配地点，可换个关键词或直接在地图上选点。" }
        } catch {
            guard !Task.isCancelled else { return }
            searchMessage = "搜索暂不可用。可输入经度和纬度，用逗号分隔，或清空搜索后在地图上选点。"
        }
    }
}

private struct ResultPlace: Identifiable {
    let id = UUID()
    let name: String
    let detail: String
    let point: Point

    static func coordinate(_ input: String) -> Point? {
        let parts = input.components(separatedBy: CharacterSet(charactersIn: ",，")).map(\.trimmed)
        guard parts.count == 2, let lng = Double(parts[0]), let lat = Double(parts[1]) else { return nil }
        let point = Point(lng: lng, lat: lat)
        return point.valid ? point : nil
    }
}

extension ResultPlace {
    init?(_ item: MKMapItem, datum: MapDatum) {
        let coordinate: CLLocationCoordinate2D
        let detail: String?
        if #available(iOS 26, *) {
            coordinate = item.location.coordinate
            detail = item.address?.fullAddress
        } else {
            coordinate = item.placemark.coordinate
            detail = item.placemark.title
        }
        let point = datum.devicePoint(for: coordinate)
        guard point.valid else { return nil }
        self.init(name: item.name ?? "", detail: detail ?? point.pair, point: point)
    }
}
