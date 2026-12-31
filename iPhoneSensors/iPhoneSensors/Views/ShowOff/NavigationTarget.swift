import SwiftUI
import MapKit

/// Only explicitly bookmarked places are persisted. The active target is shared
/// by the instruments, independent of whether a GPS trail is being recorded.
struct NavigationTarget: Codable, Identifiable, Equatable {
    let name: String
    let latitude: Double
    let longitude: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var id: String { "\(latitude),\(longitude)" }
    var coordinates: String { String(format: "%.5f, %.5f", latitude, longitude) }
    /// Built in, so its name follows the app language; names people typed are shown as they are.
    static var mecca: NavigationTarget { .init(.init(latitude: 21.4225, longitude: 39.8262), name: L("Mecca · Qibla")) }

    init(_ coordinate: CLLocationCoordinate2D, name: String) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = title.isEmpty ? L("Dropped pin") : String(title.prefix(100))
    }

    static func parse(_ input: String) -> CLLocationCoordinate2D? {
        let fields = input.replacingOccurrences(of: "°", with: "").replacingOccurrences(of: "−", with: "-")
            .split { $0 == "," || $0.isWhitespace }
        guard fields.count == 2, let lat = Double(fields[0]), let lon = Double(fields[1]),
              lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return .init(latitude: lat, longitude: lon)
    }

    var location: CLLocation { .init(latitude: latitude, longitude: longitude) }
}

@MainActor
final class NavigationTargets: ObservableObject {
    static let shared = NavigationTargets()
    static let key = "navigation.favorites.v1"
    private let defaults: UserDefaults
    @Published private(set) var selected: NavigationTarget?
    @Published private(set) var favorites: [NavigationTarget] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([NavigationTarget].self, from: data) {
            favorites = saved.filter { CLLocationCoordinate2DIsValid($0.coordinate) }
        }
    }

    func set(_ coordinate: CLLocationCoordinate2D, name: String = L("Dropped pin")) {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        selected = .init(coordinate, name: name)
    }

    func toggleFavorite(_ target: NavigationTarget) {
        if let i = favorites.firstIndex(where: { $0.id == target.id }) {
            favorites.remove(at: i)
        } else if CLLocationCoordinate2DIsValid(target.coordinate) {
            favorites.insert(target, at: 0)
        }
        defaults.set(try? JSONEncoder().encode(favorites), forKey: Self.key)
    }

    func clear() { selected = nil }
    func reset() {
        clear()
        favorites = []
        defaults.removeObject(forKey: Self.key)
    }
}

struct TargetDirection {
    enum Reference: String { case device = "Facing", course = "Travel", north = "North up" }
    let distance: Double
    let accuracy: Double
    let bearing: Double?
    let rotation: Double?
    let reference: Reference
    var nearby: Bool { distance <= accuracy }

    static func turn(to bearing: Double, from heading: Double) -> Double {
        (bearing - heading + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    init?(_ target: NavigationTarget, fix: CLLocation?, heading: Double?, now: Date) {
        guard let fix, CLLocationCoordinate2DIsValid(target.coordinate),
              CLLocationCoordinate2DIsValid(fix.coordinate), fix.horizontalAccuracy.isFinite,
              fix.horizontalAccuracy > 0, (-1...30).contains(now.timeIntervalSince(fix.timestamp)) else { return nil }
        let metres = fix.distance(from: target.location)
        distance = metres
        accuracy = fix.horizontalAccuracy
        let from: Double
        if let heading, (0..<360).contains(heading) {
            reference = .device
            from = heading
        } else if (0..<360).contains(fix.course), fix.speed.isFinite, fix.speed >= 1 {
            reference = .course
            from = fix.course
        } else {
            reference = .north
            from = 0
        }
        let antipodal = abs(target.latitude + fix.coordinate.latitude) < 1e-8 &&
            abs(abs(target.longitude - fix.coordinate.longitude) - 180) < 1e-8
        guard metres > fix.horizontalAccuracy, !antipodal else {
            rotation = nil
            bearing = nil
            return
        }
        let degrees = GeoIntelService.bearing(from: fix.coordinate, to: target.coordinate)
        bearing = degrees
        rotation = Self.turn(to: degrees, from: from)
    }

    @MainActor init?(_ target: NavigationTarget, loc: LocationSensorManager, now: Date) {
        guard loc.showsFix else { return nil }
        let fresh = loc.trueHeadingValid && (-1...10).contains(now.timeIntervalSince(loc.headingTimestamp))
        self.init(target, fix: loc.lastLocation, heading: fresh ? loc.trueHeading : nil, now: now)
    }

    var range: String { SOU.text(distance, distance < 1000 ? .length : .distance, digits: distance < 1000 ? 0 : 2) }
    var summary: String {
        guard let bearing else { return nearby ? L("Within GPS accuracy") : L("Bearing undefined") }
        return "\(Int(bearing.rounded()) % 360)° T · \(LS(reference.rawValue))"
    }
}

typealias NavigationMapStyle = SOMapStyleKind

extension SOMapStyleKind {
    static let key = "gpsmap.style"
    var style: MapStyle {
        switch self {
        case .standard: .standard(elevation: .realistic)
        case .hybrid: .hybrid(elevation: .realistic)
        case .imagery: .imagery(elevation: .realistic)
        }
    }
    var native: MKMapType {
        switch self {
        case .standard: .standard
        case .hybrid: .hybrid
        case .imagery: .satellite
        }
    }
}

struct NavigationMapStyleButton: View {
    @AppStorage(NavigationMapStyle.key) private var style = NavigationMapStyle.standard
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    var body: some View {
        Steady(key: style) { menu }.soControl()
    }

    private var menu: some View {
        Menu {
            ForEach(NavigationMapStyle.allCases) { option in
                Button {
                    stopPlayback()
                    style = option
                    SOHaptics.tick()
                } label: {
                    if option == style { Label(option.label, systemImage: "checkmark") }
                    else { Text(option.label) }
                }
                .accessibilityIdentifier("navigation.layer." + option.rawValue)
            }
        } label: {
            navigationIcon("square.3.layers.3d")
        }
        .accessibilityIdentifier("navigation.layers")
        .accessibilityLabel(L("Map type"))
        .accessibilityValue(style.label)
    }
}

private func navigationIcon(_ symbol: String, color: Color = .white) -> some View {
    Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
        .foregroundStyle(color).frame(width: 36, height: 36)
        .background(.black.opacity(0.76), in: Circle())
        .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 0.7))
        .frame(width: 44, height: 44).contentShape(Rectangle())
}

struct DestinationPickerButton: View {
    @ObservedObject private var targets = NavigationTargets.shared
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    @State private var opened = false
    var onOpen: (() -> Void)? = nil

    var body: some View {
        Button {
            onOpen?()
            stopPlayback()
            SOHaptics.tick()
            opened = true
        } label: {
            navigationIcon("scope", color: targets.selected == nil ? .white : .mint)
        }
        .buttonStyle(.plain).soControl()
        .accessibilityLabel(L("Set destination"))
        .accessibilityValue(targets.selected?.name ?? L("None", meaning: "destination"))
        .accessibilityIdentifier("target.open")
        .sheet(isPresented: $opened) { DestinationPicker() }
    }
}

/// Compact readout used on map dashboards as well as camera overlays.
/// A missing compass never turns a true bearing into a magnetic heading.
struct TargetGuidanceView: View {
    var compact = false
    @ObservedObject private var targets = NavigationTargets.shared
    @EnvironmentObject private var loc: LocationSensorManager

    var body: some View {
        if let target = targets.selected {
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                let guide = TargetDirection(target, loc: loc, now: clock.date)
                HStack(spacing: 8) {
                    if let angle = guide?.rotation {
                        Image(systemName: "location.north.fill").rotationEffect(.degrees(angle))
                            .foregroundStyle(.mint).frame(width: 27, height: 30)
                    } else {
                        Image(systemName: guide?.nearby == true ? "scope" : "mappin.circle")
                            .foregroundStyle(.orange).frame(width: 27, height: 30)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: target.name).font(.system(size: compact ? 14 : 17, weight: .semibold))
                        Text(guide?.summary ?? (loc.fixState.isBlocked ? L("Location unavailable") : L("Waiting for GPS")))
                            .font(.system(size: compact ? 11 : 13, weight: .medium)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let guide {
                        Text(guide.range).font(.system(size: compact ? 15 : 20, weight: .bold, design: .rounded))
                            .monospacedDigit().foregroundStyle(.mint)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(height: compact ? 40 : 50)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("target.guidance")
            }
        }
    }
}

/// The rose rotates with the device. A GPS course or north-up fallback would
/// misplace a marker on that dial, so only the separate readout uses those.
struct TargetCompassMarker: View {
    let radius: CGFloat
    @ObservedObject private var targets = NavigationTargets.shared
    @EnvironmentObject private var loc: LocationSensorManager

    var body: some View {
        if let target = targets.selected {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                if let guide = TargetDirection(target, loc: loc, now: tick.date),
                   guide.reference == .device, let angle = guide.rotation {
                    let diameter: CGFloat = radius < 90 ? 21 : 26
                    Image(systemName: "location.north.fill")
                        .font(.system(size: diameter * 0.57, weight: .semibold))
                        .foregroundStyle(.black).frame(width: diameter, height: diameter)
                        .background(.mint, in: Circle())
                        .overlay(Circle().stroke(.black, lineWidth: 1))
                        .offset(y: -radius)
                        .rotationEffect(.degrees(angle))
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }
}

struct NavigationTargetCard: View {
    @ObservedObject private var targets = NavigationTargets.shared
    @State private var showing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { showing = true } label: {
                HStack {
                    Label(targets.selected == nil ? L("Set destination") : L("Destination"), systemImage: "scope")
                        .font(.headline)
                    Spacer()
                    Image(systemName: "chevron.forward").font(.caption.bold())
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("target.open")
            if targets.selected != nil {
                TargetGuidanceView()
            } else {
                Text(L("Find a place, enter coordinates or pick a point on the map."))
                    .foregroundStyle(.secondary).font(.subheadline)
            }
        }
        .glassCard()
        .sheet(isPresented: $showing) { DestinationPicker() }
    }
}

private struct DestinationPicker: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var loc: LocationSensorManager
    @ObservedObject private var targets = NavigationTargets.shared
    @AppStorage(NavigationMapStyle.key) private var style = NavigationMapStyle.standard
    @State private var camera: MapCameraPosition = .automatic
    @State private var pin: NavigationTarget?
    @State private var name = ""
    @State private var query = ""
    @State private var matches: [MKMapItem] = []
    @State private var search: MKLocalSearch?
    @State private var message: String?
    @FocusState private var typing: Bool
    @FocusState private var naming: Bool
    private var preview: NavigationTarget? {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? pin : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Keep the submit action stationary as the keyboard resizes the sheet.
                if !naming {
                    searchBar.padding(.horizontal, 14).padding(.bottom, 6)
                }
                GeometryReader { proxy in
                    let wide = proxy.size.width >= 540 && (proxy.size.height < 400 || proxy.size.width >= 680)
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                    layout {
                        if wide || !(typing || naming) || proxy.size.height >= 420 {
                            map.frame(height: wide ? nil : min(340, proxy.size.height * 0.46))
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                                ForEach(matches, id: \.self) { item in
                                    let place = item.placemark
                                    let result = NavigationTarget(place.coordinate, name: item.name ?? query)
                                    choice(result, icon: "mappin.and.ellipse", address: place.title)
                                        .accessibilityIdentifier("target.result")
                                }
                                if let pin = preview {
                                    editor(pin)
                                }
                                Divider()
                                choice(.mecca, icon: "moon.stars.fill").accessibilityIdentifier("target.mecca")
                                if let current = liveFix {
                                    choice(NavigationTarget(current, name: L("Current location")), icon: "location.circle")
                                        .accessibilityLabel(L("Use my current location"))
                                }
                                if !targets.favorites.isEmpty {
                                    Text(L("Saved places")).font(.headline)
                                    ForEach(targets.favorites) { saved in choice(saved, icon: "star.fill") }
                                }
                                Text(L("Tap the map to drop a pin. Place searches go to Apple Maps when you submit. Coordinates are matched locally. Star a place to keep it on this device."))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }.padding(16)
                        }
                        .id(preview?.id ?? (matches.isEmpty ? "query" : "results"))
                        .scrollDismissesKeyboard(.interactively)
                        .frame(width: wide ? min(400, proxy.size.width * 0.49) : nil)
                    }
                }
            }
            .navigationTitle(L("Destination")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
                if targets.selected != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(L("Clear"), role: .destructive) { targets.clear(); dismiss() }
                            .accessibilityIdentifier("target.clear")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let pin = preview, !naming {
                    Button {
                        let target = NavigationTarget(pin.coordinate, name: name)
                        targets.set(target.coordinate, name: target.name)
                        dismiss()
                    } label: {
                        Label(L("Set destination"), systemImage: "location.fill")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                    .padding(.horizontal, 14).padding(.vertical, 6).background(.ultraThinMaterial)
                    .accessibilityIdentifier("target.confirm")
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let active = targets.selected { choose(active) }
            else if let liveFix { focus(liveFix, distance: 2500) }
            else { camera = .rect(.world) }
        }
        .onDisappear { search?.cancel(); search = nil }
    }

    private var liveFix: CLLocationCoordinate2D? {
        guard loc.showsFix, loc.fixAge <= 30 else { return nil }
        return loc.lastLocation?.coordinate
    }

    private var map: some View {
        MapReader { reader in
            Map(position: $camera) {
                if let current = liveFix {
                    Annotation(L("You"), coordinate: current) {
                        Circle().fill(.blue).frame(width: 15, height: 15).overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                    if let pin = preview {
                        MapPolyline(coordinates: [current,pin.coordinate], contourStyle: .geodesic)
                            .stroke(.mint, style: StrokeStyle(lineWidth: 3, dash: [7,5]))
                    }
                }
                if let pin = preview { Marker(pin.name, coordinate: pin.coordinate).tint(.orange) }
            }
            .mapStyle(style.style).mapControls { }
            .onTapGesture { point in
                guard let coordinate = reader.convert(point, from: .local),
                      CLLocationCoordinate2DIsValid(coordinate) else { return }
                choose(NavigationTarget(coordinate, name: L("Dropped pin")), move: false)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 0) {
                    NavigationMapStyleButton()
                    if let current = liveFix {
                        Button { focus(current, distance: 1600) } label: { navigationIcon("location.fill") }
                            .accessibilityLabel(L("Show current position"))
                    }
                }.padding(6)
            }
            .accessibilityIdentifier("target.map")
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            TextField(L("Place or latitude, longitude"), text: $query)
                .submitLabel(.search).autocorrectionDisabled().focused($typing)
                .onSubmit { submit() }.textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("target.query")
                .onChange(of: query) { _, _ in
                    search?.cancel()
                    search = nil
                    matches = []
                    message = nil
                }
            Button(action: submit) {
                Group {
                    if search != nil { ProgressView() }
                    else { Image(systemName: "magnifyingglass").font(.headline) }
                }.frame(width: 44, height: 44).background(.mint.opacity(0.15), in: Circle())
            }
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || search != nil)
            .accessibilityIdentifier("target.search").accessibilityLabel(L("Find destination"))
        }
    }

    private func choice(_ target: NavigationTarget, icon: String, address: String? = nil) -> some View {
        Button { choose(target) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.mint).frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: target.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(verbatim: address ?? target.coordinates)
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 2)
                if preview?.id == target.id { Image(systemName: "checkmark").foregroundStyle(.mint) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func editor(_ target: NavigationTarget) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                TextField(L("Name this place"), text: $name).font(.headline)
                    .focused($naming).submitLabel(.done).onSubmit { naming = false }
                    .accessibilityIdentifier("target.name")
                Text(target.coordinates).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityIdentifier("target.coordinates")
            }
            let saved = targets.favorites.contains { $0.id == target.id }
            Button {
                targets.toggleFavorite(NavigationTarget(target.coordinate, name: name))
            } label: {
                Image(systemName: saved ? "star.fill" : "star").foregroundStyle(.yellow).frame(width: 44, height: 44)
            }
            .accessibilityLabel(saved ? L("Remove saved place") : L("Save place"))
            .accessibilityIdentifier("target.save")
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func focus(_ coordinate: CLLocationCoordinate2D, distance: Double) {
        camera = .camera(MapCamera(centerCoordinate: coordinate, distance: distance))
    }

    private func choose(_ target: NavigationTarget, move: Bool = true) {
        typing = false
        naming = false
        search?.cancel()
        search = nil
        matches = []
        query = ""
        message = nil
        pin = target
        name = target.name
        if move { focus(target.coordinate, distance: 1150) }
    }

    private func submit() {
        typing = false
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, search == nil else { return }
        if let coordinate = NavigationTarget.parse(text) {
            choose(NavigationTarget(coordinate, name: text))
            return
        }
        if text.allSatisfy({ $0.isNumber || $0.isWhitespace || "−°-+,.".contains($0) }) {
            message = L("Use latitude from −90 to 90, then longitude from −180 to 180.")
            return
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        let pending = MKLocalSearch(request: request)
        search = pending
        message = nil
        Task { @MainActor in
            defer { if pending === search { search = nil } }
            do {
                let response = try await pending.start()
                guard pending === search else { return }
                matches = Array(response.mapItems.filter { CLLocationCoordinate2DIsValid($0.placemark.coordinate) }.prefix(8))
                message = matches.isEmpty ? L("No matching places. Try coordinates or drop a pin.") : L("Select a result to preview it.")
            } catch {
                if pending === search { message = L("Search unavailable. Enter coordinates or drop a pin instead.") }
            }
        }
    }
}

/// The older track and detail maps use UIKit. Keep the target independent of the
/// accuracy circle and the recorded line so moving or clearing it can't erase either.
@MainActor
final class TargetMapOverlay {
    private var active: NavigationTarget?
    private var marker: MKPointAnnotation?
    private var line: MKGeodesicPolyline?
    private var from: CLLocationCoordinate2D?

    func update(_ map: MKMapView, target: NavigationTarget?, origin: CLLocationCoordinate2D?) {
        let changed = active != target
        if changed {
            if let marker { map.removeAnnotation(marker) }
            marker = nil
            active = target
            if let target {
                let annotation = MKPointAnnotation()
                annotation.coordinate = target.coordinate
                annotation.title = target.name
                marker = annotation
                map.addAnnotation(annotation)
            }
        }
        guard changed || from?.latitude != origin?.latitude || from?.longitude != origin?.longitude else { return }
        from = origin
        if let line { map.removeOverlay(line) }
        line = nil
        guard let target, let origin, CLLocationCoordinate2DIsValid(origin) else { return }
        let route = MKGeodesicPolyline(coordinates: [origin,target.coordinate], count: 2)
        line = route
        map.addOverlay(route)
    }

    func renderer(_ overlay: MKOverlay) -> MKOverlayRenderer? {
        guard let line, overlay === line else { return nil }
        let view = MKPolylineRenderer(polyline: line)
        view.lineWidth = 3
        view.strokeColor = .systemOrange
        view.lineDashPattern = [6,5]
        return view
    }

    func view(_ annotation: MKAnnotation) -> MKAnnotationView? {
        guard let marker, marker === annotation else { return nil }
        let view = MKMarkerAnnotationView(annotation: marker, reuseIdentifier: nil)
        view.markerTintColor = .systemOrange
        view.glyphImage = UIImage(systemName: "flag.fill")
        view.canShowCallout = true
        return view
    }
}

struct TargetBearingInstrument: View {
    private enum Mode: String, CaseIterable { case target = "Target", magnetic = "Magnetic N", north = "True N" }
    @EnvironmentObject private var loc: LocationSensorManager
    @ObservedObject private var targets = NavigationTargets.shared
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    @State private var mode = Mode.target
    @State private var choosing = false

    var body: some View {
        SOVariant(sensor: "HEADING", accent: SO.headingAccent) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let destination = targets.selected ?? .mecca
                let guide = TargetDirection(destination, loc: loc, now: context.date)
                let angle = rotation(guide, now: context.date)
                GeometryReader { geo in
                    let paired = geo.size.width > 495 && geo.size.width > geo.size.height
                    let layout = paired ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 10))
                    layout {
                        dial(angle, guide: guide)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        ViewThatFits(in: .vertical) {
                            controls(destination, guide: guide, angle: angle)
                            ScrollView { controls(destination, guide: guide, angle: angle) }.soInteractive()
                        }
                        .frame(width: paired ? min(420,geo.size.width * 0.51) : nil)
                        .layoutPriority(1)
                    }.frame(maxWidth: 960).frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(isPresented: $choosing) { DestinationPicker() }
    }

    private func rotation(_ guide: TargetDirection?, now: Date) -> Double? {
        if mode == .target { return guide?.rotation }
        guard loc.headingValid, (-1...10).contains(now.timeIntervalSince(loc.headingTimestamp)) else { return nil }
        if mode == .north && !loc.trueHeadingValid { return nil }
        let heading = mode == .magnetic ? loc.magneticHeading : loc.trueHeading
        return (0..<360).contains(heading) ? TargetDirection.turn(to: 0, from: heading) : nil
    }

    private func dial(_ angle: Double?, guide: TargetDirection?) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width,geo.size.height,470)
            let accent = SO.headingAccent
            ZStack {
                Circle().fill(RadialGradient(colors: [accent.opacity(0.19), .black.opacity(0.24)],
                                             center: .center, startRadius: 0, endRadius: side * 0.47))
                Circle().stroke(accent.opacity(0.34), lineWidth: 1)
                Canvas { context, size in
                    let r = size.width * 0.48
                    context.translateBy(x: size.width/2, y: size.height/2)
                    for i in 0..<72 {
                        let major = i % 6 == 0
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: -r))
                        path.addLine(to: CGPoint(x: 0, y: -r * (major ? 0.88 : 0.95)))
                        context.stroke(path, with: .color(i == 0 ? accent : .white.opacity(major ? 0.8 : 0.28)),
                                       lineWidth: major ? 2.5 : 1)
                        context.rotate(by: .degrees(5))
                    }
                }
                if let angle {
                    Image(systemName: "location.north.fill")
                        .font(.system(size: side * 0.48, weight: .medium))
                        .foregroundStyle(LinearGradient(colors: [.white,accent], startPoint: .top, endPoint: .bottom))
                        .shadow(color: accent.opacity(0.6), radius: 12)
                        .rotationEffect(.degrees(angle))
                } else {
                    Image(systemName: guide?.nearby == true && mode == .target ? "scope" : "location.slash")
                        .font(.system(size: side * 0.23)).foregroundStyle(.secondary)
                }
            }.frame(width: side,height: side).frame(maxWidth: .infinity,maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    private func controls(_ target: NavigationTarget, guide: TargetDirection?, angle: Double?) -> some View {
        VStack(spacing: 10) {
            if mode == .target {
                Button {
                    stopPlayback()
                    choosing = true
                } label: {
                    HStack {
                        Image(systemName: "scope")
                        Text(verbatim: target.name).lineLimit(1).minimumScaleFactor(0.6)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").font(.callout)
                    }
                    .font(.headline).padding(.horizontal, 14).frame(minHeight: 46)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                }
                .accessibilityIdentifier("target.open").accessibilityLabel(L("Set destination"))
                .accessibilityValue(target.name).buttonStyle(SOPressStyle()).soControl()
                Text(target.coordinates).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if let guide {
                    HStack {
                        Text(guide.range).font(.title2.bold().monospacedDigit())
                        Spacer()
                        Text(guide.summary).font(.subheadline.weight(.medium)).foregroundStyle(.mint)
                    }.lineLimit(1).minimumScaleFactor(0.65).accessibilityElement(children: .combine)
                        .accessibilityIdentifier("target.guidance")
                } else {
                    Text(loc.fixState.isBlocked ? L("Location unavailable") : L("Waiting for a fresh GPS fix"))
                        .font(.subheadline).foregroundStyle(.orange)
                }
            }
            if let angle {
                Text(directionLabel(angle, guide: guide))
                    .font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.68)
            } else if mode != .target {
                Text(mode == .north ? L("Waiting for true heading") : L("Waiting for compass"))
                    .foregroundStyle(.orange).font(.subheadline)
            }
            HStack(spacing: 5) {
                ForEach(Mode.allCases, id: \.self) { choice in
                    Button {
                        mode = choice
                        SOHaptics.tick()
                    } label: {
                        Text(LS(choice.rawValue)).font(.system(size: 13, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .frame(maxWidth: .infinity,minHeight: 44)
                            .background(choice == mode ? SO.headingAccent.opacity(0.65) : .white.opacity(0.08), in: Capsule())
                    }.buttonStyle(SOPressStyle()).soControl()
                }
            }
        }.padding(.horizontal, 4).frame(maxWidth: 490).fixedSize(horizontal: false, vertical: true)
    }

    private func directionLabel(_ angle: Double, guide: TargetDirection?) -> String {
        if mode == .target && guide?.reference == .north { return L("North up · No heading") }
        let value = Int(abs(angle).rounded())
        if value < 2 { return L("Straight ahead") }
        if mode == .target && guide?.reference == .course {
            return angle < 0 ? L("\(value)° left of travel") : L("\(value)° right of travel")
        }
        return angle < 0 ? L("\(value)° left") : L("\(value)° right")
    }
}
