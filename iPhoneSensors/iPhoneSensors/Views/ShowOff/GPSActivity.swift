import SwiftUI
import CoreLocation
import CoreMotion
import MapKit

// MARK: - Movement profiles

enum GPSActivity: String, CaseIterable, Codable {
    case walk, hike, bicycle, run, motorcycle, car, train, aircraft, boat

    var title: String { LS(name) }

    /// English; the Show-Off list is built once and must not keep one language.
    var name: String {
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
    // Optional so trails saved by earlier versions continue to decode.
    let verticalAccuracy: Double?
    let timestamp: Date

    init?(_ fix: CLLocation, now: Date) {
        guard CLLocationCoordinate2DIsValid(fix.coordinate),
              fix.coordinate.latitude != 0 || fix.coordinate.longitude != 0,
              fix.horizontalAccuracy.isFinite, fix.horizontalAccuracy > 0,
              (-1...30).contains(now.timeIntervalSince(fix.timestamp)) else { return nil }
        latitude = fix.coordinate.latitude
        longitude = fix.coordinate.longitude
        accuracy = fix.horizontalAccuracy
        verticalAccuracy = fix.verticalAccuracy.isFinite && fix.verticalAccuracy > 0 ? fix.verticalAccuracy : nil
        altitude = verticalAccuracy != nil && fix.altitude.isFinite ? fix.altitude : nil
        speed = fix.speed.isFinite && fix.speed >= 0 ? fix.speed : nil
        course = (0..<360).contains(fix.course) ? fix.course : nil
        timestamp = fix.timestamp
    }

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var reliableForDistance: Bool { accuracy <= 30 }

    func distance(to target: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude))
    }
}

// MARK: - Activity instruments derived from accepted fixes

/// All distances are metres and times are seconds. Interpolate the crossing
/// between GPS samples, carrying the uncompleted part into the next split.
struct GPSSplit {
    let length: Double
    private(set) var distance = 0.0
    private var elapsed = 0.0
    private(set) var lastTime: TimeInterval?

    init(length: Double) { self.length = length }

    mutating func advance(by step: Double, in duration: TimeInterval) {
        let total = distance + step
        guard total >= length else {
            distance = total
            elapsed += duration
            return
        }
        let remainder = total.truncatingRemainder(dividingBy: length)
        let carry = duration * (remainder / step)
        lastTime = total >= length * 2 ? duration * (length / step) : elapsed + duration - carry
        distance = remainder
        elapsed = carry
    }

    mutating func interrupt() {
        distance = 0
        elapsed = 0
    }
}

/// A bounded, in-memory window for this activity. The recorder keeps its own
/// window so switching pages never loses the current run split.
struct GPSTripMetrics {
    private struct Sample {
        let fix: GPSTrailPoint
        let distance: Double
    }
    private var samples: [Sample] = []
    var recentSpeeds: [GPSTrailPoint] {
        guard let last = samples.last?.fix.timestamp else { return [] }
        return samples.compactMap { last.timeIntervalSince($0.fix.timestamp) <= 60 ? $0.fix : nil }
    }
    private var distanceFix: GPSTrailPoint?
    private var elevationFix: GPSTrailPoint?
    private(set) var kilometres = GPSSplit(length: 1000)
    private(set) var miles = GPSSplit(length: 1609.344)
    private(set) var grade: Double?
    private(set) var climb: Double?
    private(set) var ascent: Double?
    private(set) var peakSpeed: Double?
    private(set) var elevations: [Double] = []

    /// Keep completed readings. Do not interpolate over a pause or a lost fix.
    mutating func interrupt() {
        samples.removeAll(keepingCapacity: true)
        elevations.removeAll(keepingCapacity: true)
        distanceFix = nil
        elevationFix = nil
        grade = nil
        climb = nil
        kilometres.interrupt()
        miles.interrupt()
    }

    mutating func append(_ point: GPSTrailPoint) {
        if let last = samples.last {
            let gap = point.timestamp.timeIntervalSince(last.fix.timestamp)
            guard gap > 0 else { return }
            if gap > 30 { interrupt() }
        }
        if let speed = point.speed { peakSpeed = max(speed, peakSpeed ?? speed) }
        guard point.reliableForDistance else { interrupt(); return }
        var distance = samples.last?.distance ?? 0
        if let previous = distanceFix {
            let step = point.distance(to: previous.coordinate)
            if step >= max(1, point.accuracy * 0.3) {
                let interval = point.timestamp.timeIntervalSince(previous.timestamp)
                distance += step
                kilometres.advance(by: step, in: interval)
                miles.advance(by: step, in: interval)
                distanceFix = point
            }
        } else {
            distanceFix = point
        }
        samples.append(Sample(fix: point, distance: distance))
        if samples.count > 180 { samples.removeFirst() }
        grade = nil
        climb = nil
        guard let altitude = point.altitude, let error = point.verticalAccuracy, error <= 20 else {
            elevationFix = nil
            elevations.removeAll(keepingCapacity: true)
            return
        }

        // Ignore small vertical fluctuations within the uncertainty of the fixes.
        if let anchor = elevationFix, let start = anchor.altitude, let uncertainty = anchor.verticalAccuracy {
            let change = altitude - start
            let significant = abs(change) >= max(3, hypot(error, uncertainty))
            ascent = (ascent ?? 0) + (significant ? max(0, change) : 0)
            if significant { elevationFix = point }
        } else {
            elevationFix = point
        }
        elevations.append(altitude)
        if elevations.count > 40 { elevations.removeFirst() }

        for sample in samples.reversed() {
            let age = point.timestamp.timeIntervalSince(sample.fix.timestamp)
            guard age <= 90, let previous = sample.fix.altitude,
                  let precision = sample.fix.verticalAccuracy, precision <= 20 else { break }
            if climb == nil, (8...20).contains(age) { climb = (altitude - previous) / age }
            let run = distance - sample.distance
            if grade == nil, run >= 100 {
                grade = (altitude - previous) / run * 100
            }
            if grade != nil && (climb != nil || age > 20) { break }
        }
    }
}

enum GPSNavigationEstimate {
    static func travelTime(distance: Double, speed: Double?) -> TimeInterval? {
        guard distance.isFinite, distance > 0, let speed, speed.isFinite, speed > 0.5 else { return nil }
        return distance / speed
    }

    static func knots(_ speed: Double?) -> Double? {
        guard let speed, speed.isFinite, speed >= 0 else { return nil }
        return speed * (3600.0 / 1852.0)
    }

    static func pace(_ speed: Double?, system: SOUnitSystem) -> String {
        guard let speed, speed.isFinite, speed > 0.1 else { return SOU.missing }
        if system == .science { return String(format: "%.2f s/m", 1 / speed) }
        let seconds = Int(((system == .imperial ? 1609.344 : 1000) / speed).rounded())
        return String(format: "%d:%02d/%@", seconds / 60, seconds % 60, SOU.symbol(.distance, in: system))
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
    /// A leg is only ever created with its first point.
    var isEmpty: Bool { legs.isEmpty }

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
        guard !trail.isEmpty else { return }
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
    @Published private(set) var recordingActivity: GPSActivity?
    @Published var message: String?
    private(set) var trail: GPSTrail?
    private(set) var drawing = GPSTrailDrawing()
    private(set) var metrics = GPSTripMetrics()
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
            metrics.append(point)
        }
        trail = track
        activeSince = now
        needsNewLeg = false
        recordingActivity = activity
    }

    func record(_ point: GPSTrailPoint) {
        guard let activeSince, point.timestamp >= activeSince else { return }
        metrics.append(point)
        guard trail?.append(point, newLeg: needsNewLeg) == true else { return }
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
            metrics.interrupt()
            if !trail.isEmpty { save(trail) }
        }
    }

    func stop() {
        guard let trail else { return }
        self.trail = nil
        drawing = GPSTrailDrawing()
        metrics = GPSTripMetrics()
        recordingActivity = nil
        activeSince = nil
        guard !trail.isEmpty else {
            message = L("No trail saved. No current location arrived while recording.")
            return
        }
        save(trail)
    }

    private func save(_ snapshot: GPSTrail) {
        let pending = lastSave
        lastSave = Task { [archive, weak self] in
            await pending?.value
            do { try await archive.save(snapshot) }
            catch { self?.message = L("Couldn’t save this trail. \(error.localizedDescription)") }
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
    @Environment(\.scenePhase) private var phase
    @State private var picking = false
    @State private var overviewRequest = 0
    @State private var metrics = GPSTripMetrics()
    @State private var sheet: GPSActivitySheet?

    var body: some View {
        GeometryReader { geo in
            let paired = geo.size.width >= 480 && geo.size.width > geo.size.height
            let panelWidth = paired ? min(490, max(250, geo.size.width * 0.49)) : min(760, geo.size.width)
            let compact = panelWidth < 320 || geo.size.height < (paired ? 345 : 530)
            let expanded = panelWidth >= 410 && geo.size.height >= (paired ? 470 : 755)
            let layout = paired ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let state = loc.fixState
                let point = state.isFix ? loc.lastLocation.flatMap { GPSTrailPoint($0, now: tick.date) } : nil
                layout {
                    GPSActivityMap(activity: activity, point: point, state: state,
                                   simulated: loc.isSimulatedBySoftware == true,
                                   separateControls: geo.size.width >= 660 && geo.size.height >= 560,
                                   overviewRequest: overviewRequest,
                                   picking: $picking) {
                        present(.fix)
                    }
                    .frame(maxWidth: .infinity, minHeight: paired ? nil : geo.size.height * 0.35, maxHeight: .infinity)

                    GPSActivityPanel(activity: activity, point: point,
                                     metrics: trails.recordingActivity == activity ? trails.metrics : metrics,
                                     compact: compact, expanded: expanded,
                                     showHistory: paired && expanded && geo.size.height >= 680, picking: $picking,
                                     overviewRequest: $overviewRequest, present: present)
                        .frame(width: panelWidth)
                        // The map already reserves 35% of a portrait window.
                        // Let it take the space left by the actual instruments.
                        .layoutPriority(1)
                }
                .onChange(of: point?.timestamp, initial: true) { _, _ in
                    if phase == .active, let point { metrics.append(point) }
                    else { metrics.interrupt() }
                }
                .onChange(of: phase) { _, newPhase in
                    if newPhase != .active { metrics.interrupt() }
                }
            }
        }
        .padding(.top, chrome.top)
        .padding(.bottom, chrome.bottom)
        .padding(.horizontal, chrome.side)
        .background {
            LinearGradient(colors: [activity.color.opacity(0.13), .black, activity.color.opacity(0.09)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
        }
        .sheet(item: $sheet) { item in
            NavigationStack {
                Group {
                    switch item {
                    case .trails: GPSTrailLibrary()
                    case .sensors: GPSMovementDetails(activity: activity)
                    case .fix:
                        ScrollView {
                            GeoAcquiringView(loc: loc, accent: activity.color, compact: true)
                                .padding(.vertical)
                        }
                        .soInteractive()
                        .navigationTitle(L("GPS status"))
                        .navigationBarTitleDisplayMode(.inline)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { sheet = nil } label: { SOTextLabel(L("Done")) }.soControl()
                    }
                }
            }
            .preferredColorScheme(.dark)
            .presentationDetents([.large])
        }
        .alert(L("Trail recording"), isPresented: Binding(get: { trails.message != nil },
                                                       set: { if !$0 { trails.message = nil } })) {
            Button(L("OK")) { trails.message = nil }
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
    let overviewRequest: Int
    @Binding var picking: Bool
    let status: () -> Void
    @EnvironmentObject private var trails: GPSTrailSession
    @ObservedObject private var targets = NavigationTargets.shared
    @AppStorage(NavigationMapStyle.key) private var style = NavigationMapStyle.standard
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
                        Marker(L("Start"), systemImage: "play.fill", coordinate: first.coordinate).tint(.green)
                    }
                }
                if let target = targets.selected {
                    Marker(target.name, systemImage: "flag.fill", coordinate: target.coordinate)
                        .tint(.orange)
                    if let point {
                        MapPolyline(coordinates: [point.coordinate, target.coordinate], contourStyle: .geodesic)
                            .stroke(.orange, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    }
                }
                if let point {
                    MapCircle(center: point.coordinate, radius: point.accuracy)
                        .foregroundStyle(activity.color.opacity(0.15))
                    Annotation(L("Location"), coordinate: point.coordinate) {
                        Image(systemName: activity.symbol)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 34, height: 34)
                            .background(activity.color, in: Circle())
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .overlay {
                                // This map is north-up. Only show a travel arrow for a valid GPS course.
                                if let course = point.course {
                                    Image(systemName: "arrowtriangle.up.fill")
                                        .font(.system(size: 12, weight: .black))
                                        .foregroundStyle(activity.color)
                                        .offset(y: -23)
                                        .rotationEffect(.degrees(course))
                                }
                            }
                            .shadow(radius: 3)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapControls { }
            .mapStyle(style.style)
            .onTapGesture { position in
                guard picking, let pin = proxy.convert(position, from: .local),
                      CLLocationCoordinate2DIsValid(pin) else { return }
                SOHaptics.thud()
                targets.set(pin)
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
            .onChange(of: overviewRequest) { _, _ in
                guard let target = targets.selected else { return }
                explore()
                if point == nil {
                    camera = .camera(MapCamera(centerCoordinate: target.coordinate, distance: activity.cameraDistance(speed: nil)))
                } else {
                    // Fit the current fix, destination and any recorded legs.
                    camera = .automatic
                }
            }
            .onChange(of: targets.selected, initial: true) { _, _ in focusWithoutFix() }
            .accessibilityIdentifier("gps.activity.map")
        }
        // Keep the status and follow targets outside MapKit's hit region
        // when a large window can afford a dedicated row.
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, separateControls ? 48 : 0)
        .overlay(alignment: .top) {
            GeometryReader { geo in
                mapControls(narrow: geo.size.width < 310)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: 46)
        }
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
        .soInteractive()
        .soControl()
    }

    private func mapControls(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 2 : 5) {
            if picking {
                Label { SOTextLabel(L("Tap the map to set a pin")) } icon: { Image(systemName: "flag.fill") }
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
                            Text((simulated ? L("SIM ") : L("GPS ")) + SOU.accuracy(point.accuracy, .length, digits: 0))
                        } else {
                            Text(state.isFix ? L("Invalid fix") : state.hudLabel())
                        }
                        if !narrow { Image(systemName: "info.circle") }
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
                NavigationMapStyleButton()
                DestinationPickerButton()
                Button {
                    SOHaptics.tap()
                    stopPlayback()
                    following = true
                    recenter(animated: false)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: following ? "location.fill" : "location")
                        if !narrow { SOTextLabel(following ? L("Auto") : L("Follow")) }
                    }
                        .foregroundStyle(following ? Color.black : .white)
                        .padding(.horizontal, 9)
                        .frame(height: 34)
                        .background(following ? activity.color : Color.black.opacity(0.82), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .fixedSize()
                .buttonStyle(SOPressStyle())
                .accessibilityLabel(L("Recenter and zoom with speed"))
                .accessibilityValue(following ? L("Auto") : L("Explore"))
                .accessibilityIdentifier("gps.follow")
            }
        }
        .font(.system(size: 12, weight: .bold, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.68)
        .padding(.horizontal, narrow ? 3 : 7)
        .padding(.top, 2)
    }

    private func focusWithoutFix() {
        guard point == nil, let target = targets.selected else { return }
        camera = .camera(MapCamera(centerCoordinate: target.coordinate, distance: activity.cameraDistance(speed: nil)))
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
            Marker(L("Start"), systemImage: "play.fill", coordinate: start.coordinate)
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
    let metrics: GPSTripMetrics
    let compact: Bool
    let expanded: Bool
    let showHistory: Bool
    @Binding var picking: Bool
    @Binding var overviewRequest: Int
    let present: (GPSActivitySheet) -> Void
    @ObservedObject private var targets = NavigationTargets.shared
    @EnvironmentObject private var trails: GPSTrailSession
    @EnvironmentObject private var loc: LocationSensorManager
    @Environment(\.stopShowOffPlayback) private var stopPlayback

    var body: some View {
        let spacing: CGFloat = compact ? 5 : expanded ? 15 : 9
        let dashboard = VStack(spacing: spacing) {
            if targets.selected != nil {
                GPSDestinationRow {
                    stopPlayback()
                    picking = false
                    overviewRequest += 1
                } clear: {
                    stopPlayback()
                    targets.clear()
                    picking = false
                }
            }
            GPSInstrumentReadings(activity: activity, point: point, metrics: metrics,
                                  target: targets.selected, compact: compact, expanded: expanded)
                .soReactive(0.7)
            if showHistory {
                GPSSpeedHistory(activity: activity, point: point, metrics: metrics)
            }
            if let trail = trails.trail {
                HStack(spacing: 6) {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red)
                    GPSActivityTitle(activity: trail.activity)
                    Spacer(minLength: 4)
                    if !trail.isEmpty {
                        GPSDistance(trail.distance)
                        Text(L("· \(trail.count) pts"))
                    } else {
                        SOTextLabel(L("Waiting for GPS"))
                    }
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("gps.recording")
            }
        }

        VStack(spacing: spacing) {
            // Keep the action bar fixed even on the shortest landscape window.
            ViewThatFits(in: .vertical) {
                dashboard.fixedSize(horizontal: false, vertical: true)
                ScrollView { dashboard }.soInteractive()
            }
            HStack(spacing: 6) {
                let active = trails.recordingActivity != nil
                GPSActivityButton(title: active ? L("Stop") : L("Record"),
                                  symbol: active ? "stop.fill" : "record.circle",
                                  color: active ? .red : activity.color) {
                    stopPlayback()
                    if active { trails.stop() }
                    else if loc.fixState.isBlocked { present(.fix) }
                    else { trails.start(activity, point: point) }
                }
                .accessibilityIdentifier("gps.record")
                GPSActivityButton(title: picking ? L("Cancel") : (targets.selected == nil ? L("Pin") : L("Move")),
                                  symbol: picking ? "xmark" : "flag.fill", color: picking ? .orange : nil) {
                    stopPlayback()
                    picking.toggle()
                }
                .accessibilityLabel(picking ? L("Cancel pin") : L("Set destination"))
                .accessibilityIdentifier("gps.destination")
                GPSActivityButton(title: L("Trails"), symbol: "point.topleft.down.curvedto.point.bottomright.up") {
                    present(.trails)
                }
                .accessibilityIdentifier("gps.trails")
                GPSActivityButton(title: nil, symbol: "waveform.path.ecg") { present(.sensors) }
                    .frame(width: 44)
                    .accessibilityLabel(L("All movement sensors"))
                    .accessibilityIdentifier("gps.sensors")
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
        }
        .foregroundStyle(.white)
        .padding(compact ? 8 : expanded ? 18 : 12)
        .background {
            let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
            shape.fill(LinearGradient(colors: [activity.color.opacity(0.13), .white.opacity(0.045), .white.opacity(0.07)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.strokeBorder(activity.color.opacity(0.27), lineWidth: 1)
        }
    }
}

/// Extra space next to the map on tall, wide windows. Time, not sample index,
/// determines horizontal position. Never bridge a missing speed or a pause.
private struct GPSSpeedHistory: View {
    let activity: GPSActivity
    let point: GPSTrailPoint?
    let metrics: GPSTripMetrics

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label(L("Ground speed"), systemImage: "chart.xyaxis.line")
                Spacer()
                Text("60 s").foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.semibold))
            if let point {
                let samples = metrics.recentSpeeds
                let top = samples.compactMap(\.speed).max()
                Canvas { context, size in
                    let bottom = size.height - 3
                    for part in 0...4 {
                        let y = bottom - (bottom - 3) * CGFloat(part) / 4
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(grid, with: .color(.white.opacity(0.13)), lineWidth: 1)
                    }
                    let scale = max(1, (top ?? 0) * 1.12)
                    var path = Path()
                    var previous: Date?
                    for fix in samples {
                        let age = point.timestamp.timeIntervalSince(fix.timestamp)
                        guard let speed = fix.speed, (0...60).contains(age) else {
                            previous = nil
                            continue
                        }
                        let x = (size.width - 6) * CGFloat(1 - age / 60) + 3
                        let y = bottom - (bottom - 3) * CGFloat(speed / scale)
                        let p = CGPoint(x: x, y: y)
                        if let previous, fix.timestamp.timeIntervalSince(previous) <= 5 {
                            path.addLine(to: p)
                        } else {
                            path.move(to: p)
                        }
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)),
                                     with: .color(activity.color))
                        previous = fix.timestamp
                    }
                    context.stroke(path, with: .color(activity.color), lineWidth: 2)
                }
                .frame(height: 98)
                .overlay { if top == nil { Text(L("Waiting for GPS speed")).foregroundStyle(.secondary) } }
                .accessibilityHidden(true)
                HStack {
                    Text(L("Peak")).foregroundStyle(.secondary)
                    Text(SOU.text(top, .speed)).soReadout()
                    Spacer()
                    Text(GPSMovement.direction(point.course))
                }
                .font(.subheadline.bold()).monospacedDigit()
                Divider()
                HStack {
                    Text(String(format: "%.5f, %.5f", point.latitude, point.longitude))
                    Spacer()
                    Text(SOU.accuracy(point.accuracy, .length))
                }
                .font(.callout.monospacedDigit())
            } else {
                Text(L("Waiting for a fresh GPS fix")).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(14)
        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 16))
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
    let overview: () -> Void
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                SOHaptics.tap()
                overview()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(L("Show destination on map"))
            .accessibilityIdentifier("gps.targetOverview")
            TargetGuidanceView(compact: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                SOHaptics.tap()
                clear()
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title3)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(L("Clear destination"))
            .accessibilityIdentifier("gps.clearDestination")
        }
        .buttonStyle(SOPressStyle())
        .soControl()
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct GPSInstrumentReadings: View {
    let activity: GPSActivity
    let point: GPSTrailPoint?
    let metrics: GPSTripMetrics
    let target: NavigationTarget?
    let compact: Bool
    let expanded: Bool
    @EnvironmentObject private var sensor: MotionSensorManager
    @EnvironmentObject private var loc: LocationSensorManager

    var body: some View {
        let movement = GPSMovement(sensor, loc)
        let diameter: CGFloat = compact ? 104 : expanded ? 182 : 136
        VStack(spacing: compact ? 5 : expanded ? 14 : 10) {
            HStack(spacing: compact ? 8 : 14) {
                VStack(alignment: .leading, spacing: compact ? 1 : expanded ? 6 : 3) {
                    HStack(spacing: 6) {
                        Image(systemName: activity.symbol)
                        GPSActivityTitle(activity: activity)
                    }
                    .font(.system(size: compact ? 14 : expanded ? 20 : 16, weight: .bold, design: .rounded))
                    .lineLimit(activity == .boat ? 2 : 1)
                    .foregroundStyle(activity.color)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("gps.activity.\(activity.rawValue)")
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text(SOU.value(point?.speed, .speed))
                            .font(.system(size: compact ? 38 : expanded ? 66 : 52, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(SOU.symbol(.speed))
                            .font(.system(size: expanded ? 17 : 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .soReadout()
                    .soUnitReading(.speed, value: point?.speed, digits: 1)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("gps.speed")
                    profile(movement)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GPSActivityDial(activity: activity, point: point, metrics: metrics,
                                hasTarget: target != nil,
                                direction: target.flatMap { TargetDirection($0, fix: point == nil ? nil : loc.lastLocation,
                                                                             heading: nil, now: Date()) },
                                roll: movement.motion?.attitude.roll, diameter: diameter)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.56)
            HStack(spacing: 3) {
                GPSMetric(title: L("Accel"), value: movement.acceleration, unit: .acceleration, digits: 2)
                Divider()
                GPSMetric(title: L("Gyro"), value: movement.rotation, unit: .rotation)
                Divider()
                GPSMetric(title: L("Compass"), text: movement.compass)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, compact ? 3 : 7)
            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 13))
        }
    }

    @ViewBuilder
    private func profile(_ data: GPSMovement) -> some View {
        switch activity {
        case .walk:
            GPSMetric(title: L("Steps"), text: data.steps?.numberOfSteps.stringValue ?? SOU.missing, inline: true)
            GPSMetric(title: L("Cadence"), text: data.cadence, inline: true)
        case .hike:
            GPSMetric(title: L("Altitude"), value: point?.altitude, unit: .length, inline: true)
            GPSMetric(title: L("Relative"), value: data.barometer?.relativeAltitude.doubleValue, unit: .length, inline: true)
        case .bicycle:
            GPSMetric(title: L("Course"), text: GPSMovement.direction(point?.course), inline: true)
            GPSMetric(title: L("Altitude"), value: point?.altitude, unit: .length, inline: true)
        case .run:
            GPSMetric(title: L("Pace"), text: GPSNavigationEstimate.pace(point?.speed, system: SOU.system), inline: true)
            GPSMetric(title: L("Cadence"), text: data.cadence, inline: true)
        case .motorcycle:
            GPSMetric(title: L("Device pitch"), value: data.motion.map { $0.attitude.pitch * 180 / .pi }, unit: .angle, inline: true)
            GPSMetric(title: L("Course"), text: GPSMovement.direction(point?.course), inline: true)
        case .car:
            GPSMetric(title: L("Course"), text: GPSMovement.direction(point?.course), inline: true)
            GPSMetric(title: L("Accuracy"), value: point?.accuracy, unit: .length, inline: true)
        case .train:
            GPSMetric(title: L("Peak"), value: point == nil ? nil : metrics.peakSpeed, unit: .speed, inline: true)
            GPSMetric(title: L("Speed ±"), value: point?.speed == nil || loc.speedAccuracy < 0 ? nil : loc.speedAccuracy,
                      unit: .speed, inline: true)
        case .aircraft:
            GPSMetric(title: L("GPS alt"), value: point?.altitude, unit: .length, digits: 0, inline: true)
            GPSMetric(title: L("Pressure"), value: data.barometer?.pressure.doubleValue, unit: .pressure, inline: true)
        case .boat:
            GPSMetric(title: L("Course"), text: GPSMovement.direction(point?.course), inline: true)
            GPSMetric(title: L("Device pitch"), value: data.motion.map { $0.attitude.pitch * 180 / .pi }, unit: .angle, inline: true)
        }
    }
}

/// The dial's text stays upright. Only the actual course, roll, grade, profile
/// or split progress moves. A missing sample never adds a synthetic pointer.
private struct GPSActivityDial: View {
    let activity: GPSActivity
    let point: GPSTrailPoint?
    let metrics: GPSTripMetrics
    let hasTarget: Bool
    let direction: TargetDirection?
    let roll: Double?
    let diameter: CGFloat

    private var split: GPSSplit { SOU.system == .imperial ? metrics.miles : metrics.kilometres }
    private var hasDistance: Bool { point?.reliableForDistance == true }

    private var timeToTarget: Double? {
        guard let direction, !direction.nearby else { return nil }
        return GPSNavigationEstimate.travelTime(distance: direction.distance, speed: point?.speed)
    }

    var body: some View {
        let color = activity.color
        ZStack {
            Circle().fill(.black.opacity(0.4))
            Circle().fill(RadialGradient(colors: [color.opacity(0.14), .clear], center: .center,
                                         startRadius: 0, endRadius: diameter * 0.52))
            GPSDialScale(activity: activity, course: point?.course, bearing: direction?.bearing, roll: roll,
                         grade: point == nil ? nil : metrics.grade,
                         climb: point == nil ? nil : metrics.climb,
                         elevations: point == nil ? [] : metrics.elevations,
                         splitFraction: hasDistance ? split.distance / split.length : nil)
                .accessibilityHidden(true)
            VStack(spacing: 2) {
                switch activity {
                case .walk:
                    Image(systemName: "stopwatch")
                    SOLabel(text: L("Pace"))
                    Text(GPSNavigationEstimate.pace(point?.speed, system: SOU.system)).soReadout()
                case .hike:
                    SOLabel(text: L("Ascent"))
                    quantity(point == nil || metrics.elevations.isEmpty ? nil : metrics.ascent, .length, digits: 0)
                case .bicycle:
                    SOLabel(text: L("Grade"))
                    Text(point.flatMap { _ in metrics.grade }.map { String(format: "%+.1f%%", $0) } ?? SOU.missing)
                        .soReadout()
                case .run:
                    SOLabel(text: SOU.system == .imperial ? L("Last mile") : L("Last km"))
                    Text(splitTime).soReadout()
                    GPSDistance(hasDistance ? split.distance : nil)
                        .font(.system(size: max(11, diameter * 0.1), weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                case .motorcycle:
                    SOLabel(text: L("Device roll"))
                    quantity(roll.map { $0 * 180 / .pi }, .angle)
                case .car:
                    if !hasTarget {
                        Image(systemName: "speedometer")
                        SOLabel(text: L("Peak"))
                        quantity(point == nil ? nil : metrics.peakSpeed, .speed)
                    } else {
                        Image(systemName: "clock")
                        SOLabel(text: L("Direct time"))
                        Text(timeToTarget.map(GeoIntelService.elapsed) ?? SOU.missing).soReadout()
                    }
                case .train:
                    SOLabel(text: L("Course"))
                    Text(GPSMovement.direction(point?.course)).soReadout()
                case .aircraft:
                    SOLabel(text: L("GPS climb"))
                    quantity(point == nil ? nil : metrics.climb, .climb)
                case .boat:
                    SOLabel(text: L("Over ground"))
                    Text(GPSNavigationEstimate.knots(point?.speed).map { String(format: "%.1f kn", $0) } ?? SOU.missing)
                        .soReadout()
                }
            }
            .font(.system(size: max(16, diameter * 0.156), weight: .bold, design: .rounded))
            .foregroundStyle(color)
            .monospacedDigit()
            .frame(width: diameter * 0.68)
            .offset(y: activity == .hike || activity == .bicycle ? -diameter * 0.07 : 0)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gps.cockpit.\(activity.rawValue)")
    }

    private var splitTime: String {
        guard hasDistance, let duration = split.lastTime else { return SOU.missing }
        let seconds = Int(duration.rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func quantity(_ value: Double?, _ unit: SOQuantity, digits: Int = 1) -> some View {
        Text(SOU.text(value, unit, digits: digits))
            .soReadout()
            .soUnitReading(unit, value: value, digits: digits)
    }
}

/// Normalized 140-point face. Compass instruments use true north at the top
/// and the same orange as the target flag. The GPS track is the solid wedge.
private struct GPSDialScale: View {
    let activity: GPSActivity
    let course: Double?
    let bearing: Double?
    let roll: Double?
    let grade: Double?
    let climb: Double?
    let elevations: [Double]
    let splitFraction: Double?

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 140
            context.scaleBy(x: scale, y: scale)
            let color = activity.color
            let compass = activity == .boat || activity == .train || activity == .car
            let count = compass ? 72 : 60
            context.stroke(Path(ellipseIn: CGRect(x: 2, y: 2, width: 136, height: 136)),
                           with: .color(color.opacity(0.4)), lineWidth: 1)
            var strong = Path(), fine = Path()
            for index in 0..<count {
                let angle = Double(index) * 360 / Double(count)
                if index.isMultiple(of: compass ? 6 : 5) {
                    strong.move(to: polar(angle, 56))
                    strong.addLine(to: polar(angle, 64))
                } else {
                    fine.move(to: polar(angle, 60))
                    fine.addLine(to: polar(angle, 64))
                }
            }
            context.stroke(strong, with: .color(color.opacity(0.93)), lineWidth: 2)
            context.stroke(fine, with: .color(.white.opacity(0.33)), lineWidth: 1.2)
            switch activity {
            case .train, .boat, .car:
                for (angle, label) in [(0.0, "N"), (180.0, "S")] {
                    context.draw(Text(verbatim: label).font(.system(size: 11, weight: .bold)).foregroundStyle(.white),
                                 at: polar(angle, 46))
                }
                if let course {
                    var arrow = Path()
                    arrow.move(to: polar(course, 68))
                    arrow.addLine(to: polar(course - 8, 51))
                    arrow.addLine(to: polar(course + 8, 51))
                    arrow.closeSubpath()
                    context.fill(arrow, with: .color(color))
                }
                if let bearing {
                    let p = polar(bearing, 62)
                    let dot = Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
                    context.fill(dot, with: .color(.orange))
                    context.stroke(dot, with: .color(.white), lineWidth: 1.5)
                }
            case .motorcycle:
                if let roll, roll.isFinite {
                    let degrees = roll * 180 / .pi
                    var line = Path()
                    for edge in [-90.0, 90.0] {
                        line.move(to: polar(edge - degrees, 48))
                        line.addLine(to: polar(edge - degrees, 67))
                    }
                    context.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            case .bicycle:
                var baseline = Path()
                baseline.move(to: CGPoint(x: 34, y: 98))
                baseline.addLine(to: CGPoint(x: 106, y: 98))
                context.stroke(baseline, with: .color(.white.opacity(0.48)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if let grade {
                    let slope = atan(grade / 100)
                    let x = 33 * cos(slope), y = 33 * sin(slope)
                    var road = Path()
                    road.move(to: CGPoint(x: 70 - x, y: 98 + y))
                    road.addLine(to: CGPoint(x: 70 + x, y: 98 - y))
                    context.stroke(road, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            case .hike:
                if elevations.count > 1, let low = elevations.min(), let high = elevations.max() {
                    let span = max(5, high - low)
                    var profile = Path()
                    for (index, altitude) in elevations.enumerated() {
                        let x = 37 + 66 * Double(index) / Double(elevations.count - 1)
                        let y = 106 - 20 * (altitude - low) / span
                        let p = CGPoint(x: x, y: y)
                        if index == 0 { profile.move(to: p) } else { profile.addLine(to: p) }
                    }
                    context.stroke(profile, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    profile.addLine(to: CGPoint(x: 103, y: 108))
                    profile.addLine(to: CGPoint(x: 37, y: 108))
                    profile.closeSubpath()
                    context.fill(profile, with: .color(color.opacity(0.2)))
                }
            case .aircraft:
                for sign in [-1.0, 1.0] {
                    let active = climb.map { $0 * sign > 0 } ?? false
                    var chevron = Path()
                    chevron.move(to: CGPoint(x: 58, y: 70 - sign * 29))
                    chevron.addLine(to: CGPoint(x: 70, y: 70 - sign * 40))
                    chevron.addLine(to: CGPoint(x: 82, y: 70 - sign * 29))
                    context.stroke(chevron, with: .color(active ? color : .white.opacity(0.18)),
                                   style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
            case .run:
                if let splitFraction, splitFraction > 0 {
                    var arc = Path()
                    arc.addArc(center: CGPoint(x: 70, y: 70), radius: 66, startAngle: .degrees(-90),
                               endAngle: .degrees(360 * splitFraction - 90), clockwise: false)
                    context.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                }
            case .walk:
                break // The outer marks form a fixed stopwatch bezel.
            }
        }
    }

    private func polar(_ degrees: Double, _ radius: Double) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(x: 70 + radius * sin(radians), y: 70 - radius * cos(radians))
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
    let activity: GPSActivity
    @EnvironmentObject private var locale: LocalizationManager
    @EnvironmentObject private var sensor: MotionSensorManager
    @EnvironmentObject private var loc: LocationSensorManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let data = GPSMovement(sensor, loc)
            let point = loc.fixState.isFix ? loc.lastLocation.flatMap { GPSTrailPoint($0, now: tick.date) } : nil
            List {
                Section {
                    switch activity {
                    case .walk:
                        Text(L("Pace uses your current GPS speed. Steps and cadence come from the pedometer."))
                    case .hike:
                        Text(L("Ascent adds GPS elevation gains larger than the estimated vertical uncertainty. The graph shows up to 40 recent altitude readings."))
                    case .bicycle:
                        Text(L("Estimated grade compares the GPS elevation change to at least 100 m of travel within 90 seconds. A positive value indicates a climb."))
                    case .run:
                        Text(L("The ring tracks the next kilometre or mile. Its centre shows the last completed split and distance into the current one. A pause or lost fix restarts an unfinished split."))
                    case .motorcycle:
                        Text(L("The white bars show device roll. Mount position affects this reading, so the angle can differ from the rider’s lean."))
                    case .car:
                        Text(L("Choose a destination to replace peak speed with straight-line travel time at current speed. This estimate ignores roads, turns and traffic."))
                    case .train:
                        Text(L("The triangle shows the true course of travel. The orange dot marks the destination bearing. Peak shows the highest GPS speed measured during this activity."))
                    case .aircraft:
                        Text(L("Climb estimates the GPS altitude change per second over 8 to 20 seconds. Pressure is measured inside the cabin. For observation only."))
                    case .boat:
                        Text(L("Knots measure speed over ground. The triangle marks the true course and the orange dot marks the destination bearing. This map does not show navigable channels."))
                    }
                } header: {
                    GPSActivityTitle(activity: activity)
                } footer: {
                    Text(L("Activity statistics start when you open the view. Recording starts a new session and keeps the readings across screen changes."))
                }
                Section(L("Position")) {
                    LabeledContent(L("GPS"), value: loc.fixState.hudLabel())
                    LabeledContent(L("Speed"), value: SOU.text(point?.speed, .speed))
                    LabeledContent(L("Course"), value: GPSMovement.direction(point?.course))
                    LabeledContent(L("Compass"), value: data.compass)
                    LabeledContent(L("Altitude"), value: SOU.text(point?.altitude, .length))
                    LabeledContent(L("Accuracy"), value: SOU.accuracy(point?.accuracy, .length))
                }
                Section {
                    GPSAxes(L("Accelerometer"), .acceleration, data.accelerometer.map {
                        ($0.acceleration.x, $0.acceleration.y, $0.acceleration.z)
                    })
                    GPSAxes(L("User acceleration"), .acceleration, data.motion.map {
                        ($0.userAcceleration.x, $0.userAcceleration.y, $0.userAcceleration.z)
                    })
                    GPSAxes(L("Gravity"), .acceleration, data.motion.map {
                        ($0.gravity.x, $0.gravity.y, $0.gravity.z)
                    })
                    GPSAxes(L("Gyroscope"), .rotation, data.gyro.map {
                        ($0.rotationRate.x, $0.rotationRate.y, $0.rotationRate.z)
                    })
                    GPSAxes(L("Magnetometer"), .field, data.magnetometer.map {
                        ($0.magneticField.x, $0.magneticField.y, $0.magneticField.z)
                    })
                } header: {
                    Text(L("Device axes"))
                } footer: {
                    Text(L("Accel and gyro show total magnitudes on the map. Accel includes gravity. T means true north and M means magnetic north."))
                }
                Section(L("Device attitude")) {
                    LabeledContent(L("Roll"), value: SOU.text(data.motion.map { $0.attitude.roll * 180 / .pi }, .angle))
                    LabeledContent(L("Pitch"), value: SOU.text(data.motion.map { $0.attitude.pitch * 180 / .pi }, .angle))
                    LabeledContent(L("Yaw"), value: SOU.text(data.motion.map { $0.attitude.yaw * 180 / .pi }, .angle))
                }
                Section {
                    LabeledContent(L("Steps"), value: data.steps?.numberOfSteps.stringValue ?? SOU.missing)
                    LabeledContent(L("Cadence"), value: data.cadence)
                    LabeledContent(L("Walking distance"), value: GPSDistance(data.steps?.distance?.doubleValue).label)
                    LabeledContent(L("Relative altitude"), value: SOU.text(data.barometer?.relativeAltitude.doubleValue, .length))
                    LabeledContent(L("Pressure"), value: SOU.text(data.barometer?.pressure.doubleValue, .pressure))
                } header: {
                    Text(L("Pedometer and barometer"))
                } footer: {
                    Text(L("Steps, walking distance and relative altitude start with the app’s sensor session. A dash means a current reading is unavailable."))
                }
            }
            .monospacedDigit()
            .soInteractive()
        }
        .navigationTitle(SOText.localized(L("Movement sensors"), language: locale.currentLanguage))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GPSAxes: View {
    let title: String
    let unit: SOQuantity
    let axes: (Double, Double, Double)?

    init(_ title: String, _ unit: SOQuantity, _ axes: (Double, Double, Double)?) {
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
                    ContentUnavailableView(L("No saved trails"), systemImage: "map",
                                           description: Text(L("Tap Record, then Stop to save a GPS trail.")))
                }
                ForEach(saved) { summary in
                    HStack {
                        NavigationLink {
                            GPSSavedMap(id: summary.id, archive: trails.archive)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    GPSActivityTitle(activity: summary.activity).font(.headline)
                                    Text(ScreenText.dateAndTime(summary.started))
                                    Text(L("\(GPSDistance(summary.distance).label) · \(summary.count) pts"))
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
                        .accessibilityLabel(L("Delete trail"))
                        .accessibilityIdentifier("gps.deleteTrail")
                    }
                }
            } footer: {
                Text(L("Saved on this device. Recording continues across Show-Off screens while the app is active. Leaving Show-Off saves the trail. A destination pin gives a direct bearing and distance."))
            }
        }
        .soInteractive()
        .navigationTitle(L("Saved trails"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { saved = try await trails.savedTrails() }
            catch { self.error = error.localizedDescription }
            loading = false
        }
        .confirmationDialog(L("Delete this trail?"), isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { summary in
            Button(L("Delete trail"), role: .destructive) {
                Task {
                    do {
                        try await trails.archive.delete(summary.id)
                        saved.removeAll { $0.id == summary.id }
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
        .alert(L("Saved trails"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L("OK")) { error = nil }
        } message: { Text(error ?? "") }
    }
}

private struct GPSSavedMap: View {
    let id: UUID
    let archive: GPSTrailArchive
    @ObservedObject private var targets = NavigationTargets.shared
    @AppStorage(NavigationMapStyle.key) private var style = NavigationMapStyle.standard
    @State private var trail: GPSTrail?
    @State private var error: String?

    var body: some View {
        VStack {
            if let trail {
                HStack(spacing: 6) {
                    Label { GPSActivityTitle(activity: trail.activity) } icon: { Image(systemName: trail.activity.symbol) }
                        .foregroundStyle(trail.activity.color)
                    Spacer(minLength: 0)
                    Text(GPSDistance(trail.distance).label)
                    NavigationMapStyleButton()
                    DestinationPickerButton()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .font(.headline)
                .padding(.horizontal)
                Map {
                    GPSTrailLine(trail: trail)
                    if trail.count > 1, let last = trail.last {
                        Marker(L("End"), systemImage: "flag.fill", coordinate: last.coordinate).tint(.orange)
                    }
                    if let target = targets.selected,
                       !matches(target, trail.legs.first?.points.first), !matches(target, trail.last) {
                        Marker(target.name, systemImage: "scope", coordinate: target.coordinate).tint(.mint)
                    }
                }
                .mapStyle(style.style)
                .soInteractive()
                .accessibilityIdentifier("gps.savedMap")
                HStack(spacing: 8) {
                    if let first = trail.legs.first?.points.first {
                        endpoint(first, start: true)
                    }
                    if trail.count > 1, let last = trail.last {
                        endpoint(last, start: false)
                    }
                }
                .padding(.horizontal)
                if targets.selected != nil {
                    TargetGuidanceView(compact: true).padding(.horizontal)
                }
            } else if let error {
                ContentUnavailableView(L("Trail unavailable"), systemImage: "map", description: Text(error))
            } else { ProgressView() }
        }
        .navigationTitle(trail.map { ScreenText.dateAndTime($0.started) } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { trail = try await archive.load(id) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func matches(_ target: NavigationTarget, _ point: GPSTrailPoint?) -> Bool {
        target.latitude == point?.latitude && target.longitude == point?.longitude
    }

    private func endpoint(_ point: GPSTrailPoint, start: Bool) -> some View {
        let selected = targets.selected?.latitude == point.latitude && targets.selected?.longitude == point.longitude
        return Button {
            SOHaptics.tap()
            targets.set(point.coordinate, name: start ? L("Trail start") : L("Trail end"))
        } label: {
            Label {
                Text(start ? L("Target start") : L("Target end"))
                    .lineLimit(1).minimumScaleFactor(0.68)
            } icon: {
                Image(systemName: selected ? "checkmark.circle.fill" : "scope")
            }
            .font(.subheadline.bold())
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? .black : .white)
            .background(selected ? Color.mint : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(SOPressStyle())
        .accessibilityIdentifier(start ? "gps.trailStart" : "gps.trailEnd")
    }
}
