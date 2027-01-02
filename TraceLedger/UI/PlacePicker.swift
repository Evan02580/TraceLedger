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

/// Keep the draft current on every pan sample without invalidating the name
/// and confirmation controls as the coordinates and radius overlay move.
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
    @Environment(\.dynamicTypeSize) private var typeSize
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
    @State private var explainLocation = false
    @State private var locationError: String?
    @State private var locationTask: Task<Void, Never>?
    @State private var started = false
    @State private var submitted = false
    @State private var preserveName = false
    @State private var radius = ResidentPlace.defaultRadius
    @State private var visibleMeters = 0.0

    private enum Field { case search, name }
    private enum Destination {
        case place(independent: Bool, (Place) throws -> Void)
        case resident(id: UUID?, (ResidentPlace) -> Void)
    }
    private let destination: Destination
    private var independent: Bool {
        if case .place(let independent, _) = destination { return independent }
        return false
    }
    private var isResident: Bool {
        if case .resident = destination { return true }
        return false
    }
    private var title: String {
        switch destination {
        case .place: "选择位置"
        case .resident(let id, _): id == nil ? "添加常驻点" : "编辑常驻点"
        }
    }

    init(initial: Place?, independent: Bool = true, onConfirm: @escaping (Place) throws -> Void) {
        destination = .place(independent: independent, onConfirm)
        var place = initial
        if place?.device == nil, let projected = place?.amap { place?.device = projected.fromAMap }
        _picked = State(initialValue: PickedPlace(place))
    }

    init(resident: ResidentPlace?, suggestedName: String = "", onSave: @escaping (ResidentPlace) -> Void) {
        destination = .resident(id: resident?.id, onSave)
        let name = resident?.name ?? suggestedName
        _picked = State(initialValue: PickedPlace(Place(name: name, observedAt: .now, device: resident?.center)))
        _radius = State(initialValue: resident?.radius ?? ResidentPlace.defaultRadius)
        _preserveName = State(initialValue: !name.trimmed.isEmpty)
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
                        } else if isResident && typeSize.isAccessibilitySize {
                            ScrollView { controls }.frame(maxHeight: frame.size.height * 0.55)
                        } else {
                            controls
                        }
                    }
                }
            }
            .disabled(submitted)
            .sheetStyle().navigationTitle(title)
            .interactiveDismissDisabled(submitted)
            .task(id: submitted) {
                if submitted { await confirm() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        submitted = false
                        locationTask?.cancel()
                        dismiss()
                    }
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
                } else if locations.status != .notDetermined || locations.demo {
                    locate()
                }
            }
            .alert("使用当前位置选点？", isPresented: $explainLocation) {
                Button("继续") { locate(requestAccessIfNeeded: true) }
                Button("手动选点", role: .cancel) {}
            } message: {
                Text("用本次定位把地图移到你所在的位置，不持续跟踪。你也可以搜索地点或拖动地图。")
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

    private func region(_ point: Point, meters: Double? = nil) -> MKCoordinateRegion {
        let span = meters ?? (isResident ? max(80, radius * 3) : 700)
        return MKCoordinateRegion(
            center: locations.mapDatum.coordinate(for: point),
            latitudinalMeters: span, longitudinalMeters: span)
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
                if isResident, let point = selection?.device {
                    // In landscape MapKit can extend beyond the safe area of a SwiftUI overlay.
                    // Anchor the pin to the same map coordinate as the circle in every orientation.
                    let center = locations.mapDatum.coordinate(for: point)
                    MapCircle(center: center, radius: radius)
                        .foregroundStyle(palette.accent.opacity(0.16))
                        .stroke(palette.accent, lineWidth: 2)
                    Annotation("", coordinate: center, anchor: .center) { centerPin }
                        .annotationTitles(.hidden)
                }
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
            .accessibilityIdentifier("placeMap")
            .onMapCameraChange(frequency: .continuous) { update in
                guard focus == nil, camera.positionedByUser else { return }
                movePin(to: update.camera.centerCoordinate, recenter: false)
            }
            .onMapCameraChange(frequency: .onEnd) { update in
                if isResident {
                    let meters = MKMetersPerMapPointAtLatitude(update.camera.centerCoordinate.latitude)
                    visibleMeters = min(update.rect.width, update.rect.height) * meters
                }
                guard focus == nil, camera.positionedByUser else { return }
                movePin(to: update.camera.centerCoordinate, recenter: false)
                suggestLocalName()
            }
            .onTapGesture(coordinateSpace: .local) { tap in
                guard let coordinate = proxy.convert(tap, from: .local) else { return }
                movePin(to: coordinate, recenter: true)
            }
            .overlay {
                if !isResident || !picked.valid { centerPin }
            }
            .overlay(alignment: .bottomTrailing) {
                IconButton("回到当前位置", "location.fill", backed: true) {
                    if locations.status == .notDetermined && !locations.demo {
                        explainLocation = true
                    } else {
                        locate()
                    }
                }.accessibilityIdentifier("currentPlace").padding(14)
            }
        }
    }

    private var centerPin: some View {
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

    private var controls: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let locationError, focus == nil {
                Message(text: locationError, symbol: "location.slash", warning: true)
            }
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse").foregroundStyle(palette.accent).accessibilityHidden(true)
                TextField(isResident ? "地点名称（必填）" : "地点名称（选填）", text: Binding(get: { picked.name }, set: editName))
                    .font(.body).foregroundStyle(Ink.main).focused($focus, equals: .name)
                    .accessibilityLabel("地点名称").accessibilityIdentifier("pickedPlaceName")
                    .submitLabel(.done).onSubmit { focus = nil }.frame(minHeight: 44)
                if locating { ProgressView().accessibilityLabel("正在定位") }
            }.padding(.horizontal, 12).background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
            if focus == nil {
                PickedCoordinate(picked: picked, locating: locating)
                if isResident {
                    radiusControls
                } else if independent {
                    VisitTimePicker(time: Binding(get: { visitTime }, set: changeVisitTime))
                }
            }
            Button {
                submitted = true
            } label: {
                ActionLabel(text: isResident ? "保存常驻点" : "确认位置", symbol: "checkmark", loading: submitted)
            }.buttonStyle(Press()).disabled(!canConfirm)
                .accessibilityIdentifier("confirmPlace").padding(.top, 4)
        }.font(.footnote).foregroundStyle(Ink.sub)
            .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private var radiusControls: some View {
        let value = "\(Int(radius)) 米"
        let label = Text("半径 " + value).font(.subheadline.weight(.medium)).monospacedDigit()
            .foregroundStyle(Ink.main).accessibilityIdentifier("residentRadiusValue")
        let slider = Slider(value: $radius, in: ResidentPlace.radiusRange, step: 10, onEditingChanged: fitRadius)
            .accessibilityLabel("常驻点半径").accessibilityValue(value).accessibilityIdentifier("residentRadius")
            .frame(minWidth: 100, minHeight: 44)
        let stepper = Stepper(
            "微调半径", value: $radius, in: ResidentPlace.radiusRange, step: 10,
            onEditingChanged: fitRadius
        )
        .labelsHidden().accessibilityValue(value).accessibilityIdentifier("residentRadiusStep")
        .fixedSize().frame(minHeight: 44)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                // Reserve the width of the largest value so the slider stays still while dragging.
                Text("半径 500 米").font(.subheadline.weight(.medium)).monospacedDigit()
                    .fixedSize().hidden().overlay(alignment: .leading) { label }
                slider
                stepper
            }
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    label
                    Spacer(minLength: 0)
                    stepper
                }
                slider
            }
        }
    }

    private func fitRadius(_ editing: Bool) {
        // Show the circle growing at the current scale. Only reframe after the
        // gesture if the boundary would be clipped or hard to see.
        guard !editing, let point = selection?.device,
            radius > visibleMeters * 0.44 || radius < visibleMeters * 0.12
        else { return }
        camera = .region(region(point))
    }

    private var canConfirm: Bool {
        picked.valid && !locating && !submitted && (!isResident || !picked.name.trimmed.isEmpty)
    }

    private func confirm() async {
        guard var place = selection, let point = place.device else {
            submitted = false
            return
        }
        place.name = place.name.trimmed
        do {
            switch destination {
            case .place(let independent, let onConfirm):
                place.candidate = false
                if independent {
                    place.observedAt = visitTime
                    if place.name.isEmpty {
                        if automaticFix != nil {
                            // Reuse a pending GPS suggestion instead of starting a second request.
                            await locationTask?.value
                            place = selection ?? place
                        } else {
                            place = try await locations.resolve(place)
                        }
                    }
                }
                guard submitted, !Task.isCancelled else { return }
                // A shortcut may have finished while this sheet was displaying a POI suggestion.
                if independent, automaticFix != nil, !place.matchedPreset, !place.reusedName,
                    let local = try locations.localMatch(for: place)
                {
                    place = local
                }
                try onConfirm(place)
            case .resident(let id, let onSave):
                onSave(ResidentPlace(id: id ?? UUID(), name: place.name, center: point, radius: radius))
            }
            dismiss()
        } catch {
            guard submitted, !Task.isCancelled else { return }
            submitted = false
            locationError = error.localizedDescription
        }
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
        guard let fix = automaticFix else {
            suggestLocalName()
            return
        }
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

    // Evaluate only the final tap, search result or drag endpoint. Panning
    // should never trigger a network lookup or a full scan on each frame.
    private func suggestLocalName() {
        guard independent, picked.name.isEmpty, let sample = selection,
            let match = try? locations.localMatch(for: sample)
        else { return }
        selection = match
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
                        let name = preserveName || (isResident && result.name.isEmpty) ? picked.name : result.name
                        setPlace(
                            Place(name: name, observedAt: selectionTime, device: result.point),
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
        preserveName = (isResident || independent) && !value.trimmed.isEmpty
        if selection == nil { selection = Place(name: "", observedAt: selectionTime) }
        if selection?.device != nil {
            locationTask?.cancel()
            locating = false
        }
        selection?.name = value
        selection?.matchedPreset = false
        selection?.reusedName = false
        selection?.residentID = nil
        selection?.candidate = false
        selection?.amap = nil
    }

    private func locate(requestAccessIfNeeded: Bool = false) {
        focus = nil
        automaticFix = nil
        calibrationFix = nil
        locationTask?.cancel()
        locationError = nil
        locating = true
        locationTask = Task { @MainActor in
            do {
                let fix = try await locations.current(requestAccessIfNeeded: requestAccessIfNeeded)
                try Task.checkCancellation()
                let typed = isResident || preserveName || selection?.device == nil ? picked.name : ""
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
        let name = isResident || preserveName ? picked.name : ""
        setPlace(Place(name: name, observedAt: selectionTime, device: point), recenter: recenter)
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
        if recenter, let point = place.device {
            camera = .region(region(point))
            suggestLocalName()
        }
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
