import SwiftUI
import CoreLocation
import CoreMotion
import MapKit

// MARK: - Movement profiles

enum GPSActivity: String, CaseIterable, Codable {
    case walk, hike, bicycle, run, motorcycle, car, train, aircraft, boat

    var title: String {
        switch self {
        case .walk: "Walk"
        case .hike: "Trail / Hike"
        case .bicycle: "Bicycle"
        case .run: "Run"
        case .motorcycle: "Motorcycle"
        case .car: "Car / Taxi"
        case .train: "Train"
        case .aircraft: "Aircraft"
        case .boat: "Ship / Speedboat / Jet Ski"
        }
    }

    var symbol: String {
        switch self {
        case .walk: "figure.walk"
        case .hike: "figure.hiking"
        case .bicycle: "bicycle"
        case .run: "figure.run"
        case .motorcycle: if #available(iOS 18.0, *) { "motorcycle" } else { "scooter" }
        case .car: "car.fill"
        case .train: "tram.fill"
        case .aircraft: "airplane"
        case .boat: "ferry.fill"
        }
    }

    var color: Color {
        switch self {
        case .walk: .mint
        case .hike: .green
        case .bicycle: .yellow
        case .run: .orange
        case .motorcycle: .pink
        case .car: .cyan
        case .train: Color(red: 0.78, green: 0.65, blue: 1)
        case .aircraft: Color(red: 0.54, green: 0.80, blue: 1)
        case .boat: Color(red: 0.24, green: 0.90, blue: 0.96)
        }
    }

    /// Camera range in metres. Keep more track ahead at high ground speeds.
    func cameraDistance(speed: Double?) -> Double {
        let range: (base: Double, seconds: Double, limit: Double)
        switch self {
        case .walk: range = (180, 55, 1_000)
        case .hike: range = (320, 85, 2_000)
        case .bicycle: range = (260, 45, 3_000)
        case .run: range = (210, 50, 1_500)
        case .motorcycle: range = (350, 44, 6_000)
        case .car: range = (420, 48, 8_000)
        case .train: range = (800, 65, 20_000)
        case .aircraft: range = (2_000, 135, 100_000)
        case .boat: range = (620, 84, 12_000)
        }
        guard let speed, speed.isFinite, speed > 0 else { return range.base }
        return min(range.limit, range.base + speed * range.seconds)
    }
}

// MARK: - Only accepted, current locations enter the live dashboard or recorder.

struct GPSTrailPoint: Codable, Equatable {
    let latitude, longitude, accuracy: Double
    let altitude, speed, course: Double?
    let timestamp: Date

    init?(_ fix: CLLocation, now: Date) {
        guard CLLocationCoordinate2DIsValid(fix.coordinate),
              fix.coordinate.latitude != 0 || fix.coordinate.longitude != 0,
              fix.horizontalAccuracy.isFinite, fix.horizontalAccuracy > 0,
              (-1...30).contains(now.timeIntervalSince(fix.timestamp)) else { return nil }
        latitude = fix.coordinate.latitude
        longitude = fix.coordinate.longitude
        accuracy = fix.horizontalAccuracy
        altitude = fix.verticalAccuracy > 0 && fix.altitude.isFinite ? fix.altitude : nil
        speed = fix.speed.isFinite && fix.speed >= 0 ? fix.speed : nil
        course = (0..<360).contains(fix.course) ? fix.course : nil
        timestamp = fix.timestamp
    }

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    func distance(to target: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude))
    }
}

struct GPSTrail: Identifiable, Codable {
    struct Leg: Identifiable, Codable {
        let id: UUID
        var points: [GPSTrailPoint]
    }

    let id: UUID
    let activity: GPSActivity
    let started: Date
    private(set) var legs: [Leg] = []
    private(set) var distance: Double = 0
    private(set) var count = 0

    init(activity: GPSActivity, started: Date) {
        id = UUID()
        self.activity = activity
        self.started = started
    }

    var last: GPSTrailPoint? { legs.last?.points.last }

    /// Never connect a suspension, an out-of-order callback or a long outage.
    @discardableResult
    mutating func append(_ point: GPSTrailPoint, newLeg: Bool = false) -> Bool {
        if let previous = last {
            let interval = point.timestamp.timeIntervalSince(previous.timestamp)
            guard interval > 0 else { return false }
            if !newLeg, interval <= 30 {
                let step = point.distance(to: previous.coordinate)
                // Do not add every sub-metre fluctuation to the travelled distance.
                guard step >= max(1, min(10, point.accuracy * 0.3)) else { return false }
                distance += step
                legs[legs.count - 1].points.append(point)
                count += 1
                return true
            }
        }
        legs.append(Leg(id: UUID(), points: [point]))
        count += 1
        return true
    }
}

/// Keep file I/O and encoding off the UI actor. An interrupted recording's
/// checkpoint and the finished trail have the same ID, so there is one file.
actor GPSTrailArchive {
    private let directory: URL

    init(directory: URL = URL.documentsDirectory.appending(path: "GPSTrails", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    private func file(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".plist") }

    func save(_ trail: GPSTrail) throws {
        guard trail.count > 0 else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var url = directory
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try url.setResourceValues(settings)
        let data = try PropertyListEncoder().encode(trail)
        try data.write(to: file(trail.id), options: [.atomic, .completeFileProtection])
    }

    func load(_ id: UUID) throws -> GPSTrail {
        try PropertyListDecoder().decode(GPSTrail.self, from: Data(contentsOf: file(id)))
    }

    struct Summary: Identifiable {
        let id: UUID
        let activity: GPSActivity
        let started: Date
        let distance: Double
        let count: Int
    }

    func list(excluding current: UUID?) throws -> [Summary] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var result: [Summary] = []
        for url in files where url.pathExtension == "plist" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  id != current, let trail = try? load(id), trail.id == id else { continue }
            result.append(Summary(id: id, activity: trail.activity, started: trail.started,
                                  distance: trail.distance, count: trail.count))
        }
        return result.sorted { $0.started > $1.started }
    }

    func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: file(id))
    }
}

/// MapKit gets immutable pieces. Rebuild only the open end of a long route
/// after a new fix, never on a heading update or timer tick.
struct GPSTrailDrawing {
    struct Piece: Identifiable {
        let id: Date
        let line: MKPolyline
    }
    private(set) var lines: [Piece] = []
    private var open: [GPSTrailPoint] = []

    mutating func append(_ point: GPSTrailPoint, startsLeg: Bool) {
        if startsLeg { open.removeAll(keepingCapacity: true) }
        if open.count > 1 { lines.removeLast() }
        open.append(point)
        guard open.count > 1 else { return }
        let coordinates = open.map(\.coordinate)
        let line = MKGeodesicPolyline(coordinates: coordinates, count: coordinates.count)
        lines.append(Piece(id: open[0].timestamp, line: line))
        if open.count == 128 { open = [point] }
    }
}

/// Owned by Show-Off, outside the page identity which changes on every swipe.
@MainActor
final class GPSTrailSession: ObservableObject {
    let archive: GPSTrailArchive
    @Published var destination: CLLocationCoordinate2D?
    @Published private(set) var recordingActivity: GPSActivity?
    @Published var message: String?
    private(set) var trail: GPSTrail?
    private(set) var drawing = GPSTrailDrawing()
    private var activeSince: Date?
    private var needsNewLeg = false
    private var lastSave: Task<Void, Never>?

    init(archive: GPSTrailArchive = GPSTrailArchive()) {
        self.archive = archive
    }

    func start(_ activity: GPSActivity, point: GPSTrailPoint?, now: Date = Date()) {
        guard recordingActivity == nil else { return }
        var track = GPSTrail(activity: activity, started: now)
        if let point {
            track.append(point)
            drawing.append(point, startsLeg: true)
        }
        trail = track
        activeSince = now
        needsNewLeg = false
        recordingActivity = activity
    }

    func record(_ point: GPSTrailPoint) {
        guard let activeSince, point.timestamp >= activeSince,
              trail?.append(point, newLeg: needsNewLeg) == true else { return }
        drawing.append(point, startsLeg: trail?.legs.last?.points.count == 1)
        needsNewLeg = false
        objectWillChange.send()
        if let trail, trail.count.isMultiple(of: 120) { save(trail) }
    }

    func setActive(_ active: Bool, now: Date = Date()) {
        guard let trail else { return }
        if active {
            if activeSince == nil { activeSince = now }
        } else if activeSince != nil {
            activeSince = nil
            needsNewLeg = true
            if trail.count > 0 { save(trail) }
        }
    }

    func stop() {
        guard let trail else { return }
        self.trail = nil
        drawing = GPSTrailDrawing()
        recordingActivity = nil
        activeSince = nil
        guard trail.count > 0 else {
            message = String(localized: "No trail saved. No current location arrived while recording.")
            return
        }
        save(trail)
    }

    private func save(_ snapshot: GPSTrail) {
        let pending = lastSave
        lastSave = Task { [archive, weak self] in
            await pending?.value
            do { try await archive.save(snapshot) }
            catch { self?.message = String(localized: "Couldn’t save this trail. \(error.localizedDescription)") }
        }
    }

    func savedTrails() async throws -> [GPSTrailArchive.Summary] {
        await lastSave?.value
        return try await archive.list(excluding: trail?.id)
    }
}

private struct GPSTrailLifecycle: ViewModifier {
    @ObservedObject var trails: GPSTrailSession
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .background {
                if trails.recordingActivity != nil { GPSTrailFeed(trails: trails) }
            }
            .onChange(of: phase) { _, phase in trails.setActive(phase == .active) }
            .onDisappear { trails.stop() }
    }
}

/// Isolate frequent location and heading publications from the Show-Off container.
private struct GPSTrailFeed: View {
    let trails: GPSTrailSession
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var loc: LocationSensorManager

    var body: some View {
        Color.clear.allowsHitTesting(false)
            .onChange(of: loc.fixCount, initial: true) { _, _ in
                guard phase == .active, loc.fixState.isFix, let location = loc.lastLocation,
                      let point = GPSTrailPoint(location, now: Date()) else { return }
                trails.record(point)
            }
    }
}

extension View {
    func gpsTrailLifecycle(_ trails: GPSTrailSession) -> some View {
        modifier(GPSTrailLifecycle(trails: trails))
    }
}

// MARK: - Live page

private struct GPSActivityTitle: View {
    let activity: GPSActivity
    @EnvironmentObject private var locale: LocalizationManager

    var body: some View {
        let language = locale.currentLanguage
        Text(language == .english ? activity.title :
                SOSensors.all[0].localizedVariantName(at: activity.variantIndex, language: language))
    }
}

private enum GPSActivitySheet: String, Identifiable {
    case sensors, trails, fix
    var id: String { rawValue }
}

struct GPSActivityView: View {
    let activity: GPSActivity
    @EnvironmentObject private var loc: LocationSensorManager
    @EnvironmentObject private var trails: GPSTrailSession
    @Environment(\.soChromeInsets) private var chrome
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    @State private var picking = false
    @State private var sheet: GPSActivitySheet?

    var body: some View {
        GeometryReader { geo in
            let paired = geo.size.width >= 480 && geo.size.width > geo.size.height
            let compact = paired ? geo.size.height < 330 : geo.size.height < 470
            let layout = paired ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let state = loc.fixState
                let point = state.isFix ? loc.lastLocation.flatMap { GPSTrailPoint($0, now: tick.date) } : nil
                layout {
                    GPSActivityMap(activity: activity, point: point, state: state,
                                   simulated: loc.isSimulatedBySoftware == true,
                                   separateControls: geo.size.width >= 660 && geo.size.height >= 560,
                                   picking: $picking) {
                        present(.fix)
                    }
                    .frame(maxWidth: .infinity, minHeight: paired ? nil : geo.size.height * 0.35, maxHeight: .infinity)

                    let panel = GPSActivityPanel(activity: activity, point: point, compact: compact,
                                                 picking: $picking, present: present)
                    ViewThatFits(in: .vertical) {
                        panel.fixedSize(horizontal: false, vertical: true)
                        ScrollView { panel }
                            .frame(maxHeight: paired ? nil : max(120, geo.size.height * 0.62))
                            .soInteractive()
                    }
                    .frame(width: paired ? min(460, max(250, geo.size.width * 0.49)) : min(625, geo.size.width))
                    .layoutPriority(1)
                }
            }
        }
        .padding(.top, chrome.top)
        .padding(.bottom, chrome.bottom)
        .padding(.horizontal, chrome.side)
        .background {
            LinearGradient(colors: [activity.color.opacity(0.13), .black, activity.color.opacity(0.06)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
        }
        .sheet(item: $sheet) { item in
            NavigationStack {
                Group {
                    switch item {
                    case .trails: GPSTrailLibrary()
                    case .sensors: GPSMovementDetails()
                    case .fix:
                        ScrollView {
                            GeoAcquiringView(loc: loc, accent: activity.color, compact: true)
                                .padding(.vertical)
                        }
                        .soInteractive()
                        .navigationTitle("GPS status")
                        .navigationBarTitleDisplayMode(.inline)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { sheet = nil } label: { SOTextLabel("Done") }.soControl()
                    }
                }
            }
            .preferredColorScheme(.dark)
            .presentationDetents([.large])
        }
        .alert("Trail recording", isPresented: Binding(get: { trails.message != nil },
                                                       set: { if !$0 { trails.message = nil } })) {
            Button("OK") { trails.message = nil }
        } message: {
            Text(trails.message ?? "")
        }
    }

    private func present(_ item: GPSActivitySheet) {
        stopPlayback()
        sheet = item
    }
}

private struct GPSActivityMap: View {
    let activity: GPSActivity
    let point: GPSTrailPoint?
    let state: GeoFixState
    let simulated: Bool
    let separateControls: Bool
    @Binding var picking: Bool
    let status: () -> Void
    @EnvironmentObject private var trails: GPSTrailSession
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera: MapCameraPosition = .automatic
    @State private var following = true
    @State private var lastRange: Double?

    var body: some View {
        MapReader { proxy in
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                if let activity = trails.recordingActivity {
                    ForEach(trails.drawing.lines) { piece in
                        MapPolyline(piece.line)
                            .stroke(activity.color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    }
                    if let first = trails.trail?.legs.first?.points.first {
                        Marker("Start", systemImage: "play.fill", coordinate: first.coordinate).tint(.green)
                    }
                }
                if let target = trails.destination {
                    Marker("Destination", systemImage: "flag.fill", coordinate: target)
                        .tint(.orange)
                    if let point {
                        MapPolyline(coordinates: [point.coordinate, target], contourStyle: .geodesic)
                            .stroke(.orange, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    }
                }
                if let point {
                    MapCircle(center: point.coordinate, radius: point.accuracy)
                        .foregroundStyle(activity.color.opacity(0.15))
                    Annotation("Location", coordinate: point.coordinate) {
                        Image(systemName: activity.symbol)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 34, height: 34)
                            .background(activity.color, in: Circle())
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .shadow(radius: 3)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapControls { }
            .mapStyle(.standard(elevation: activity == .hike ? .realistic : .flat))
            .onTapGesture { position in
                guard picking, let pin = proxy.convert(position, from: .local),
                      CLLocationCoordinate2DIsValid(pin) else { return }
                SOHaptics.thud()
                trails.destination = pin
                picking = false
            }
            // A decelerating map can report another user camera update *after*
            // Follow has recentered it. Only a fresh gesture cancels following.
            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in explore() })
            .simultaneousGesture(MagnifyGesture().onChanged { _ in explore() })
            .simultaneousGesture(TapGesture(count: 2).onEnded { explore() })
            .onChange(of: point?.timestamp, initial: true) { old, _ in
                if following && !picking { recenter(animated: old != nil) }
            }
            .accessibilityIdentifier("gps.activity.map")
        }
        // Keep the status and follow targets outside MapKit's hit region
        // when a large window can afford a dedicated row.
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, separateControls ? 48 : 0)
        .overlay(alignment: .top) {
            HStack(spacing: 6) {
                if picking {
                    Label { SOTextLabel("Tap the map to set a pin") } icon: { Image(systemName: "flag.fill") }
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(.black.opacity(0.85), in: Capsule())
                        .allowsHitTesting(false)
                } else {
                    Button(action: status) {
                        HStack(spacing: 5) {
                            Circle().fill(point == nil ? .yellow : activity.color).frame(width: 6, height: 6)
                            if let point {
                                Text((simulated ? "SIM " : "GPS ") + SOU.accuracy(point.accuracy, .length, digits: 0))
                            } else {
                                Text(state.isFix ? String(localized: "Invalid fix") : state.hudLabel())
                            }
                            Image(systemName: "info.circle")
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 34)
                        .background(.black.opacity(0.82), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SOPressStyle())
                    .accessibilityIdentifier("gps.fix")
                    Spacer(minLength: 0)
                    Button {
                        SOHaptics.tap()
                        stopPlayback()
                        following = true
                        recenter(animated: false)
                    } label: {
                        Label { SOTextLabel(following ? "Auto" : "Follow") } icon: {
                            Image(systemName: following ? "location.fill" : "location")
                        }
                            .foregroundStyle(following ? Color.black : .white)
                            .padding(.horizontal, 9)
                            .frame(height: 34)
                            .background(following ? activity.color : Color.black.opacity(0.82), in: Capsule())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SOPressStyle())
                    .accessibilityLabel("Recenter and zoom with speed")
                    .accessibilityValue(following ? "Auto" : "Explore")
                    .accessibilityIdentifier("gps.follow")
                }
            }
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.68)
            .padding(.horizontal, 7)
            .padding(.top, 2)
        }
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .soInteractive()
        .soControl()
    }

    private func explore() {
        guard following else { return }
        following = false
        stopPlayback()
    }

    private func recenter(animated: Bool) {
        guard let point else { return }
        let requested = activity.cameraDistance(speed: point.speed)
        // Hysteresis avoids a breathing map when reported speeds vary very slightly.
        let range = lastRange.flatMap { abs($0 - requested) < $0 * 0.05 ? $0 : nil } ?? requested
        lastRange = range
        withAnimation(animated && !reduceMotion ? .easeInOut(duration: 0.45) : nil) {
            camera = .camera(MapCamera(centerCoordinate: point.coordinate, distance: range))
        }
    }
}

private struct GPSTrailLine: MapContent {
    let trail: GPSTrail

    var body: some MapContent {
        ForEach(trail.legs) { leg in
            if leg.points.count > 1 {
                MapPolyline(coordinates: leg.points.map(\.coordinate), contourStyle: .geodesic)
                    .stroke(trail.activity.color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
        }
        if let start = trail.legs.first?.points.first {
            Marker("Start", systemImage: "play.fill", coordinate: start.coordinate)
                .tint(.green)
        }
    }
}

// MARK: - Activity instruments

/// Keep absent hardware distinct from a stationary sensor reporting zero.
private struct GPSMovement {
    let accelerometer: CMAccelerometerData?
    let gyro: CMGyroData?
    let motion: CMDeviceMotion?
    let magnetometer: CMMagnetometerData?
    let barometer: CMAltitudeData?
    let steps: CMPedometerData?
    let heading: Double?
    let trueNorth: Bool

    @MainActor
    init(_ sensor: MotionSensorManager, _ loc: LocationSensorManager) {
        let uptime = ProcessInfo.processInfo.systemUptime
        func fresh<T: CMLogItem>(_ sample: T?, for seconds: TimeInterval = 2) -> T? {
            guard let sample, (-0.1...seconds).contains(uptime - sample.timestamp) else { return nil }
            return sample
        }
        accelerometer = fresh(sensor.lastAccelerometerData)
        gyro = fresh(sensor.lastGyroData)
        motion = fresh(sensor.lastDeviceMotion)
        magnetometer = fresh(sensor.lastMagnetometerData)
        barometer = fresh(sensor.lastAltitudeData, for: 10)
        let now = Date()
        steps = sensor.lastPedometerData.flatMap { (-1...30).contains(now.timeIntervalSince($0.endDate)) ? $0 : nil }
        let valid = loc.headingAvailable && loc.headingValid && loc.headingAccuracy.isFinite
            && (-1...30).contains(now.timeIntervalSince(loc.headingTimestamp))
        trueNorth = valid && loc.trueHeadingValid && (0..<360).contains(loc.trueHeading)
        let direction = trueNorth ? loc.trueHeading : loc.magneticHeading
        heading = valid && (0..<360).contains(direction) ? direction : nil
    }

    var compass: String {
        guard let heading else { return SOU.missing }
        return Self.direction(heading) + (trueNorth ? " T" : " M")
    }

    static func direction(_ value: Double?) -> String {
        guard let value, (0..<360).contains(value) else { return SOU.missing }
        return "\(Int(value.rounded()) % 360)° \(GeoIntelService.cardinal(value))"
    }

    var acceleration: Double? {
        accelerometer.map {
            let a = $0.acceleration
            return hypot(hypot(a.x, a.y), a.z)
        }
    }

    var rotation: Double? {
        gyro.map {
            let r = $0.rotationRate
            return hypot(hypot(r.x, r.y), r.z)
        }
    }

    var cadence: String {
        guard let hz = steps?.currentCadence?.doubleValue, hz.isFinite, hz >= 0 else { return SOU.missing }
        return String(format: "%.0f spm", hz * 60)
    }
}

private struct GPSDistance: View {
    let metres: Double?
    init(_ metres: Double?) { self.metres = metres }

    private var unit: SOQuantity { (metres ?? 0) < 1_000 ? .length : .distance }
    private var digits: Int { unit == .distance ? 2 : ((metres ?? 0) < 100 ? 1 : 0) }
    var label: String { SOU.text(metres, unit, digits: digits) }

    var body: some View {
        Text(label).soReadout().soUnitReading(unit, value: metres, digits: digits)
    }
}

private struct GPSActivityPanel: View {
    let activity: GPSActivity
    let point: GPSTrailPoint?
    let compact: Bool
    @Binding var picking: Bool
    let present: (GPSActivitySheet) -> Void
    @EnvironmentObject private var trails: GPSTrailSession
    @EnvironmentObject private var loc: LocationSensorManager
    @Environment(\.stopShowOffPlayback) private var stopPlayback

    var body: some View {
        VStack(spacing: compact ? 4 : 10) {
            GPSInstrumentReadings(activity: activity, point: point, compact: compact)
                .soReactive(0.7)
            if let trail = trails.trail {
                HStack(spacing: 6) {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red)
                    GPSActivityTitle(activity: trail.activity)
                    Spacer(minLength: 4)
                    if trail.count > 0 {
                        GPSDistance(trail.distance)
                        Text("· \(trail.count) pts")
                    } else {
                        SOTextLabel("Waiting for GPS")
                    }
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("gps.recording")
            }
            if let destination = trails.destination {
                GPSDestinationRow(point: point, destination: destination) {
                    trails.destination = nil
                    picking = false
                }
            }
            HStack(spacing: 6) {
                let active = trails.recordingActivity != nil
                GPSActivityButton(title: active ? "Stop" : "Record",
                                  symbol: active ? "stop.fill" : "record.circle",
                                  color: active ? .red : activity.color) {
                    stopPlayback()
                    if active { trails.stop() }
                    else if loc.fixState.isBlocked { present(.fix) }
                    else { trails.start(activity, point: point) }
                }
                .accessibilityIdentifier("gps.record")
                GPSActivityButton(title: picking ? "Cancel" : (trails.destination == nil ? "Pin" : "Move"),
                                  symbol: picking ? "xmark" : "flag.fill", color: picking ? .orange : nil) {
                    stopPlayback()
                    picking.toggle()
                }
                .accessibilityLabel(picking ? "Cancel pin" : "Set destination")
                .accessibilityIdentifier("gps.destination")
                GPSActivityButton(title: "Trails", symbol: "point.topleft.down.curvedto.point.bottomright.up") {
                    present(.trails)
                }
                .accessibilityIdentifier("gps.trails")
                GPSActivityButton(title: nil, symbol: "waveform.path.ecg") { present(.sensors) }
                    .frame(width: 44)
                    .accessibilityLabel("All movement sensors")
                    .accessibilityIdentifier("gps.sensors")
            }
        }
        .foregroundStyle(.white)
        .padding(compact ? 8 : 12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(activity.color.opacity(0.22), lineWidth: 1))
    }
}

private struct GPSActivityButton: View {
    let title: String?
    let symbol: String
    var color: Color?
    let action: () -> Void

    var body: some View {
        Button {
            SOHaptics.tap()
            action()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .bold))
                if let title {
                    SOTextLabel(title)
                        .font(.system(size: 11, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.68)
                }
            }
            .foregroundStyle(color == nil ? .white : .black)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(color ?? Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(SOPressStyle())
    }
}

private struct GPSDestinationRow: View {
    let point: GPSTrailPoint?
    let destination: CLLocationCoordinate2D
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "flag.fill").foregroundStyle(.orange)
            if let point {
                let distance = point.distance(to: destination)
                SOTextLabel("Direct")
                GPSDistance(distance)
                if distance > 1 {
                    let bearing = GeoIntelService.bearing(from: point.coordinate, to: destination)
                    Text("· \(GPSMovement.direction(bearing)) T")
                }
            } else {
                Text(String(format: "%.4f°, %.4f°", destination.latitude, destination.longitude))
            }
            Spacer(minLength: 0)
            Button {
                SOHaptics.tap()
                clear()
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title3)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(SOPressStyle())
            .soControl()
            .accessibilityLabel("Clear destination")
            .accessibilityIdentifier("gps.clearDestination")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .font(.system(size: 13, weight: .medium, design: .rounded))
    }
}

private struct GPSInstrumentReadings: View {
    let activity: GPSActivity
    let point: GPSTrailPoint?
    let compact: Bool
    @EnvironmentObject private var sensor: MotionSensorManager
    @EnvironmentObject private var loc: LocationSensorManager

    var body: some View {
        let movement = GPSMovement(sensor, loc)
        VStack(spacing: compact ? 6 : 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Image(systemName: activity.symbol)
                        GPSActivityTitle(activity: activity)
                    }
                    .font(.system(size: compact ? 14 : 16, weight: .bold, design: .rounded))
                    .lineLimit(activity == .boat ? 2 : 1)
                    .foregroundStyle(activity.color)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("gps.activity.\(activity.rawValue)")
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text(SOU.value(point?.speed, .speed))
                            .font(.system(size: compact ? 42 : 54, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(SOU.symbol(.speed))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .soReadout()
                    .soUnitReading(.speed, value: point?.speed, digits: 1)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("gps.speed")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: compact ? 4 : 10) {
                    profile(movement)
                }
                .frame(maxWidth: .infinity)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.56)
            Divider()
            HStack(spacing: 4) {
                GPSMetric(title: "Accel", value: movement.acceleration, unit: .acceleration, digits: 2)
                GPSMetric(title: "Gyro", value: movement.rotation, unit: .rotation)
                GPSMetric(title: "Compass", text: movement.compass)
            }
        }
    }

    @ViewBuilder
    private func profile(_ data: GPSMovement) -> some View {
        switch activity {
        case .walk:
            GPSMetric(title: "Steps", text: data.steps?.numberOfSteps.stringValue ?? SOU.missing, inline: true)
            GPSMetric(title: "Cadence", text: data.cadence, inline: true)
        case .hike:
            GPSMetric(title: "Altitude", value: point?.altitude, unit: .length, inline: true)
            GPSMetric(title: "Relative", value: data.barometer?.relativeAltitude.doubleValue, unit: .length, inline: true)
        case .bicycle:
            GPSMetric(title: "Course", text: GPSMovement.direction(point?.course), inline: true)
            GPSMetric(title: "Altitude", value: point?.altitude, unit: .length, inline: true)
        case .run:
            GPSMetric(title: "Pace", text: pace, inline: true)
            GPSMetric(title: "Cadence", text: data.cadence, inline: true)
        case .motorcycle:
            GPSMetric(title: "Device roll", value: data.motion.map { $0.attitude.roll * 180 / .pi }, unit: .angle, inline: true)
            GPSMetric(title: "Course", text: GPSMovement.direction(point?.course), inline: true)
        case .car:
            GPSMetric(title: "Course", text: GPSMovement.direction(point?.course), inline: true)
            GPSMetric(title: "Accuracy", value: point?.accuracy, unit: .length, inline: true)
        case .train:
            GPSMetric(title: "Course", text: GPSMovement.direction(point?.course), inline: true)
            GPSMetric(title: "Speed ±", value: point?.speed == nil || loc.speedAccuracy < 0 ? nil : loc.speedAccuracy,
                      unit: .speed, inline: true)
        case .aircraft:
            GPSMetric(title: "GPS alt", value: point?.altitude, unit: .length, digits: 0, inline: true)
            GPSMetric(title: "Pressure", value: data.barometer?.pressure.doubleValue, unit: .pressure, inline: true)
        case .boat:
            GPSMetric(title: "Course", text: GPSMovement.direction(point?.course), inline: true)
            GPSMetric(title: "Device pitch", value: data.motion.map { $0.attitude.pitch * 180 / .pi }, unit: .angle, inline: true)
        }
    }

    private var pace: String {
        guard let speed = point?.speed, speed > 0.1 else { return SOU.missing }
        if SOU.system == .science { return String(format: "%.2f s/m", 1 / speed) }
        let seconds = Int(((SOU.system == .imperial ? 1609.344 : 1000) / speed).rounded())
        return String(format: "%d:%02d/%@", seconds / 60, seconds % 60, SOU.symbol(.distance))
    }
}

private struct GPSMetric: View {
    let title: String
    var value: Double?
    var unit: SOQuantity?
    var digits = 1
    var text: String?
    var inline = false

    var body: some View {
        let layout = inline ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 3))
        layout {
            SOLabel(text: title, size: 11, opacity: 0.76)
            if inline { Spacer(minLength: 0) }
            if let unit {
                Text(SOU.text(value, unit, digits: digits))
                    .soReadout()
                    .soUnitReading(unit, value: value, digits: digits)
            } else {
                Text(text ?? SOU.missing).soReadout()
            }
        }
        .font(.system(size: inline ? 13 : 15, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Expanded sensors and saved trail maps

private struct GPSMovementDetails: View {
    @EnvironmentObject private var locale: LocalizationManager
    @EnvironmentObject private var sensor: MotionSensorManager
    @EnvironmentObject private var loc: LocationSensorManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let data = GPSMovement(sensor, loc)
            let point = loc.fixState.isFix ? loc.lastLocation.flatMap { GPSTrailPoint($0, now: tick.date) } : nil
            List {
                Section("Position") {
                    LabeledContent("GPS", value: loc.fixState.hudLabel())
                    LabeledContent("Speed", value: SOU.text(point?.speed, .speed))
                    LabeledContent("Course", value: GPSMovement.direction(point?.course))
                    LabeledContent("Compass", value: data.compass)
                    LabeledContent("Altitude", value: SOU.text(point?.altitude, .length))
                    LabeledContent("Accuracy", value: SOU.accuracy(point?.accuracy, .length))
                }
                Section {
                    GPSAxes("Accelerometer", .acceleration, data.accelerometer.map {
                        ($0.acceleration.x, $0.acceleration.y, $0.acceleration.z)
                    })
                    GPSAxes("User acceleration", .acceleration, data.motion.map {
                        ($0.userAcceleration.x, $0.userAcceleration.y, $0.userAcceleration.z)
                    })
                    GPSAxes("Gravity", .acceleration, data.motion.map {
                        ($0.gravity.x, $0.gravity.y, $0.gravity.z)
                    })
                    GPSAxes("Gyroscope", .rotation, data.gyro.map {
                        ($0.rotationRate.x, $0.rotationRate.y, $0.rotationRate.z)
                    })
                    GPSAxes("Magnetometer", .field, data.magnetometer.map {
                        ($0.magneticField.x, $0.magneticField.y, $0.magneticField.z)
                    })
                } header: {
                    Text("Device axes")
                } footer: {
                    Text("Accel and gyro show total magnitudes on the map. Accel includes gravity. T means true north and M means magnetic north.")
                }
                Section("Device attitude") {
                    LabeledContent("Roll", value: SOU.text(data.motion.map { $0.attitude.roll * 180 / .pi }, .angle))
                    LabeledContent("Pitch", value: SOU.text(data.motion.map { $0.attitude.pitch * 180 / .pi }, .angle))
                    LabeledContent("Yaw", value: SOU.text(data.motion.map { $0.attitude.yaw * 180 / .pi }, .angle))
                }
                Section {
                    LabeledContent("Steps", value: data.steps?.numberOfSteps.stringValue ?? SOU.missing)
                    LabeledContent("Cadence", value: data.cadence)
                    LabeledContent("Walking distance", value: GPSDistance(data.steps?.distance?.doubleValue).label)
                    LabeledContent("Relative altitude", value: SOU.text(data.barometer?.relativeAltitude.doubleValue, .length))
                    LabeledContent("Pressure", value: SOU.text(data.barometer?.pressure.doubleValue, .pressure))
                } header: {
                    Text("Pedometer and barometer")
                } footer: {
                    Text("Steps, walking distance and relative altitude start with the app’s sensor session. A dash means a current reading is unavailable.")
                }
            }
            .monospacedDigit()
            .soInteractive()
        }
        .navigationTitle(SOText.localized("Movement sensors", language: locale.currentLanguage))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GPSAxes: View {
    let title: LocalizedStringKey
    let unit: SOQuantity
    let axes: (Double, Double, Double)?

    init(_ title: LocalizedStringKey, _ unit: SOQuantity, _ axes: (Double, Double, Double)?) {
        self.title = title
        self.unit = unit
        self.axes = axes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(SOU.symbol(unit)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                axis("X", axes?.0)
                axis("Y", axes?.1)
                axis("Z", axes?.2)
            }
        }
    }

    private func axis(_ title: String, _ value: Double?) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(SOU.value(value, unit, digits: 2))
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.68)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct GPSTrailLibrary: View {
    @EnvironmentObject private var trails: GPSTrailSession
    @State private var saved: [GPSTrailArchive.Summary] = []
    @State private var loading = true
    @State private var pendingDeletion: GPSTrailArchive.Summary?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                if loading { ProgressView() }
                else if saved.isEmpty {
                    ContentUnavailableView("No saved trails", systemImage: "map",
                                           description: Text("Tap Record, then Stop to save a GPS trail."))
                }
                ForEach(saved) { summary in
                    HStack {
                        NavigationLink {
                            GPSSavedMap(id: summary.id, archive: trails.archive)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    GPSActivityTitle(activity: summary.activity).font(.headline)
                                    Text(summary.started.formatted(date: .abbreviated, time: .shortened))
                                    Text("\(GPSDistance(summary.distance).label) · \(summary.count) pts")
                                }
                                .font(.subheadline)
                            } icon: {
                                Image(systemName: summary.activity.symbol).foregroundStyle(summary.activity.color)
                            }
                        }
                        Button(role: .destructive) { pendingDeletion = summary } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .soControl()
                        .accessibilityLabel("Delete trail")
                        .accessibilityIdentifier("gps.deleteTrail")
                    }
                }
            } footer: {
                Text("Saved on this device. Recording continues across Show-Off screens while the app is active. Leaving Show-Off saves the trail. A destination pin gives a direct bearing and distance.")
            }
        }
        .soInteractive()
        .navigationTitle("Saved trails")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { saved = try await trails.savedTrails() }
            catch { self.error = error.localizedDescription }
            loading = false
        }
        .confirmationDialog("Delete this trail?", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { summary in
            Button("Delete trail", role: .destructive) {
                Task {
                    do {
                        try await trails.archive.delete(summary.id)
                        saved.removeAll { $0.id == summary.id }
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
        .alert("Saved trails", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}

private struct GPSSavedMap: View {
    let id: UUID
    let archive: GPSTrailArchive
    @State private var trail: GPSTrail?
    @State private var error: String?

    var body: some View {
        VStack {
            if let trail {
                HStack {
                    Label { GPSActivityTitle(activity: trail.activity) } icon: { Image(systemName: trail.activity.symbol) }
                        .foregroundStyle(trail.activity.color)
                    Spacer()
                    Text(GPSDistance(trail.distance).label)
                }
                .font(.headline)
                .padding(.horizontal)
                Map {
                    GPSTrailLine(trail: trail)
                    if trail.count > 1, let last = trail.last {
                        Marker("End", systemImage: "flag.fill", coordinate: last.coordinate).tint(.orange)
                    }
                }
                .soInteractive()
                .accessibilityIdentifier("gps.savedMap")
            } else if let error {
                ContentUnavailableView("Trail unavailable", systemImage: "map", description: Text(error))
            } else { ProgressView() }
        }
        .navigationTitle(trail?.started.formatted(date: .abbreviated, time: .shortened) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { trail = try await archive.load(id) }
            catch { self.error = error.localizedDescription }
        }
    }
}
