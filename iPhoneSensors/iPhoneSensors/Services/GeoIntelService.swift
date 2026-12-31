// Geolocation intelligence: fix diagnostics, reverse geocoding, fallbacks (owned by the GPS work package).
//
// Gathers everything iOS exposes about geolocation *besides* the raw fix that
// `LocationSensorManager` already publishes, verified against the iOS 27.2 SDK:
//
//  • CLLocationManager capability checks — headingAvailable(),
//    significantLocationChangeMonitoringAvailable(), isMonitoringAvailable(for:),
//    isRangingAvailable(), isAuthorizedForWidgetUpdates, accuracyAuthorization.
//  • CLLocationUpdate.liveUpdates() (iOS 17) diagnostics — on iOS 18+:
//    stationary, authorizationDenied(Globally), authorizationRestricted,
//    insufficientlyInUse, locationUnavailable, accuracyLimited,
//    serviceSessionRequired, authorizationRequestInProgress. Run only while a
//    GPS screen is visible and only when permission is already granted (an
//    implicit CLServiceSession could otherwise raise the permission prompt).
//  • Reverse geocoding — MKReverseGeocodingRequest (iOS 26+, MapKit) with a
//    CLGeocoder fallback (deprecated in iOS 26). Throttled.
//  • Magnetic declination (true − magnetic heading), heading calibration state.
//  • Coarse, permission-free hints: time zone + locale region, plus the
//    user-tapped IP geolocation (`IPGeoService`). These are *hints*, never a fix.
//
// Not exposed by iOS (surfaced honestly in the UI): GNSS satellite count / PRN /
// SNR / DOP / constellation, raw NMEA, cell-tower or Wi-Fi AP lists.

import Foundation
import CoreLocation
import MapKit
import Combine
import SwiftUI
import UIKit

// MARK: - Models

struct GeoSource: Identifiable, Equatable {
    enum Status: String {
        case active, searching, available, notUsed, needsPermission, unavailable, notExposed

        var label: String {
            switch self {
            case .active: return L("LIVE")
            case .searching: return L("SEARCHING")
            case .available: return L("AVAILABLE")
            case .notUsed: return L("NOT USED")
            case .needsPermission: return L("NEEDS PERMISSION")
            case .unavailable: return L("UNAVAILABLE")
            case .notExposed: return L("NOT EXPOSED")
            }
        }

        var color: Color {
            switch self {
            case .active: return .green
            case .searching: return .orange
            case .available: return .cyan
            case .notUsed: return .gray
            case .needsPermission: return .yellow
            case .unavailable: return .red
            case .notExposed: return .gray
            }
        }
    }

    let id: String
    let name: String
    let api: String
    let icon: String
    let status: Status
    let detail: String
}

struct GeoPlace: Equatable {
    var name: String?
    var locality: String?
    var cityWithContext: String?
    var administrativeArea: String?
    var country: String?
    var countryCode: String?
    var timeZone: String?
    var fullAddress: String?
    var provider: String
    var fetchedAt = Date()

    /// Best single-line label, e.g. "Siam Paragon · Bangkok, Thailand".
    var title: String {
        let city = cityWithContext ?? [locality, administrativeArea, country].compactMap { $0 }.joined(separator: ", ")
        if let name, !name.isEmpty, name != city { return city.isEmpty ? name : "\(name) · \(city)" }
        return city.isEmpty ? (fullAddress ?? L("Unknown place")) : city
    }
}

struct GeoLiveDiagnostics: Equatable {
    var running = false
    var updates = 0
    var lastAt: Date?
    var hasLocation = false
    var stationary = false
    var authorizationDenied = false
    var authorizationDeniedGlobally = false
    var authorizationRestricted = false
    var insufficientlyInUse = false
    var locationUnavailable = false
    var accuracyLimited = false
    var serviceSessionRequired = false
    var authorizationRequestInProgress = false
    /// Diagnostic flags are iOS 18+; on iOS 17 only location presence is known.
    var flagsSupported = false

    /// Human readable active flags (empty = nothing wrong reported).
    var activeFlags: [String] {
        var out: [String] = []
        if authorizationDeniedGlobally { out.append(L("Location Services off")) }
        else if authorizationDenied { out.append(L("Authorization denied")) }
        if authorizationRestricted { out.append(L("Restricted")) }
        if insufficientlyInUse { out.append(L("App not in use")) }
        if authorizationRequestInProgress { out.append(L("Permission prompt showing")) }
        if serviceSessionRequired { out.append(L("Service session required")) }
        if locationUnavailable { out.append(L("Location unavailable")) }
        if accuracyLimited { out.append(L("Approximate only")) }
        if stationary { out.append(L("Stationary — updates paused")) }
        return out
    }

    var summary: String {
        guard running else { return L("Idle") }
        if updates == 0 { return L("Waiting for first update") }
        let flags = activeFlags
        if !flags.isEmpty { return flags.joined(separator: " · ") }
        return hasLocation ? L("Delivering locations") : L("No location in update")
    }
}

struct GeoSessionStats: Equatable {
    var speedMin: Double?
    var speedMax: Double?
    var speedSum = 0.0
    var speedCount = 0
    var altMin: Double?
    var altMax: Double?
    var altSum = 0.0
    var altCount = 0
    /// Last 20 valid speed samples, km/h.
    var speedHistory: [Double] = []
    var startedAt = Date()

    var speedAvg: Double? { speedCount > 0 ? speedSum / Double(speedCount) : nil }
    var altAvg: Double? { altCount > 0 ? altSum / Double(altCount) : nil }
    var isEmpty: Bool { speedCount == 0 && altCount == 0 }

    mutating func add(_ location: CLLocation) {
        if location.speed >= 0 {
            let kph = location.speed * 3.6
            speedMin = min(speedMin ?? kph, kph)
            speedMax = max(speedMax ?? kph, kph)
            speedSum += kph
            speedCount += 1
            speedHistory.append(kph)
            if speedHistory.count > 20 { speedHistory.removeFirst(speedHistory.count - 20) }
        }
        if location.verticalAccuracy > 0 {
            let a = location.altitude
            altMin = min(altMin ?? a, a)
            altMax = max(altMax ?? a, a)
            altSum += a
            altCount += 1
        }
    }
}

struct GeoCapabilities: Equatable {
    var headingAvailable = false
    var significantChangeAvailable = false
    var regionMonitoringAvailable = false
    var beaconMonitoringAvailable = false
    var rangingAvailable = false
    var widgetUpdatesAuthorized = false
    var liveUpdateDiagnostics = false      // iOS 18
    var serviceSession = false             // iOS 18
    var mapKitReverseGeocoding = false     // iOS 26
    var maritimeConfiguration = false      // iOS 27
}

// MARK: - Service

@MainActor
final class GeoIntelService: ObservableObject {
    static let shared = GeoIntelService()

    @Published private(set) var capabilities = GeoCapabilities()
    @Published private(set) var live = GeoLiveDiagnostics()
    @Published private(set) var place: GeoPlace?
    @Published private(set) var geocodeError: String?
    @Published private(set) var isGeocoding = false
    /// Reverse geocoding sends coordinates to Apple, so it is opt-in: off by default,
    /// a one-shot `lookUpPlace()` on tap, or continuous when the user enables it.
    @Published var autoPlaceLookup: Bool = UserDefaults.standard.bool(forKey: GeoIntelService.autoPlaceKey) {
        didSet { UserDefaults.standard.set(autoPlaceLookup, forKey: Self.autoPlaceKey) }
    }
    static let autoPlaceKey = "geo.autoPlaceLookup"
    /// True once there is a usable fix that a tap could geocode.
    @Published private(set) var canLookUpPlace = false
    @Published private(set) var stats = GeoSessionStats()
    /// Last 60 declination samples (true − magnetic), degrees.
    @Published private(set) var declinationHistory: [Double] = []
    /// Last 60 heading-accuracy samples, degrees.
    @Published private(set) var headingAccuracyHistory: [Double] = []

    let ipGeo = IPGeoService.shared

    private let probe = CLLocationManager()
    private weak var loc: LocationSensorManager?
    private var cancellables = Set<AnyCancellable>()
    private var liveTask: Task<Void, Never>?
    private var geocodeTask: Task<Void, Never>?
    private var lastGeocoded: CLLocation?
    private var latestFix: CLLocation?
    private var lastGeocodeAt: Date?
    private var clients = 0
    private var lastHeadingSampleAt = Date.distantPast

    private init() {
        refreshCapabilities()
        // Re-publish IP lookups so views observing this service refresh.
        ipGeo.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: Lifecycle

    /// Bind to the shared location manager (idempotent).
    func attach(_ manager: LocationSensorManager) {
        guard loc !== manager else { return }
        loc = manager
        manager.$lastLocation
            .compactMap { $0 }
            .sink { [weak self] location in self?.ingest(location) }
            .store(in: &cancellables)
        manager.$headingCount
            .dropFirst()
            .sink { [weak self, weak manager] _ in
                guard let self, let manager else { return }
                // Read on the next runloop turn so the heading values are updated.
                DispatchQueue.main.async { self.ingestHeading(manager) }
            }
            .store(in: &cancellables)
        manager.$authorizationStatus
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.refreshCapabilities()
                    self?.updateLiveUpdatesRunning()
                }
            }
            .store(in: &cancellables)
    }

    /// A GPS / heading screen became visible.
    func activate(_ manager: LocationSensorManager) {
        attach(manager)
        clients += 1
        refreshCapabilities()
        updateLiveUpdatesRunning()
    }

    /// A GPS / heading screen went away.
    func deactivate() {
        clients = max(0, clients - 1)
        updateLiveUpdatesRunning()
    }

    func refreshCapabilities() {
        var c = GeoCapabilities()
        c.headingAvailable = CLLocationManager.headingAvailable()
        c.significantChangeAvailable = CLLocationManager.significantLocationChangeMonitoringAvailable()
        c.regionMonitoringAvailable = CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
        c.beaconMonitoringAvailable = CLLocationManager.isMonitoringAvailable(for: CLBeaconRegion.self)
        c.rangingAvailable = CLLocationManager.isRangingAvailable()
        c.widgetUpdatesAuthorized = probe.isAuthorizedForWidgetUpdates
        if #available(iOS 18.0, *) {
            c.liveUpdateDiagnostics = true
            c.serviceSession = true
        }
        if #available(iOS 26.0, *) { c.mapKitReverseGeocoding = true }
        if #available(iOS 27.0, *) { c.maritimeConfiguration = true }
        if c != capabilities { capabilities = c }
    }

    // MARK: CLLocationUpdate.liveUpdates() diagnostics

    private var isAuthorized: Bool {
        guard let loc else { return false }
        return loc.authorizationStatus == .authorizedWhenInUse || loc.authorizationStatus == .authorizedAlways
    }

    private func updateLiveUpdatesRunning() {
        let shouldRun = clients > 0 && isAuthorized
        if shouldRun, liveTask == nil {
            startLiveUpdates()
        } else if !shouldRun, liveTask != nil {
            liveTask?.cancel()
            liveTask = nil
            live.running = false
        }
    }

    private func startLiveUpdates() {
        var d = GeoLiveDiagnostics()
        d.running = true
        if #available(iOS 18.0, *) { d.flagsSupported = true }
        live = d
        liveTask = Task { [weak self] in
            do {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if Task.isCancelled { break }
                    guard let self else { return }
                    self.apply(update)
                }
            } catch {
                appLog("[GeoIntel] liveUpdates ended: \(error.localizedDescription)")
            }
            // Sequence ended on its own (not via cancel): allow a later restart.
            guard let self, !Task.isCancelled else { return }
            self.liveTask = nil
            self.live.running = false
        }
    }

    private func apply(_ update: CLLocationUpdate) {
        var d = live
        d.updates += 1
        d.lastAt = Date()
        d.hasLocation = update.location != nil
        if #available(iOS 18.0, *) {
            d.stationary = update.stationary
            d.authorizationDenied = update.authorizationDenied
            d.authorizationDeniedGlobally = update.authorizationDeniedGlobally
            d.authorizationRestricted = update.authorizationRestricted
            d.insufficientlyInUse = update.insufficientlyInUse
            d.locationUnavailable = update.locationUnavailable
            d.accuracyLimited = update.accuracyLimited
            d.serviceSessionRequired = update.serviceSessionRequired
            d.authorizationRequestInProgress = update.authorizationRequestInProgress
        }
        if d != live { live = d }
    }

    // MARK: Fix ingestion → stats + reverse geocoding

    private func ingest(_ location: CLLocation) {
        stats.add(location)
        maybeGeocode(location)
    }

    func resetStats() {
        stats = GeoSessionStats()
    }

    private func ingestHeading(_ m: LocationSensorManager) {
        // Sample at ~1 Hz: heading can arrive at tens of Hz, which would make
        // "last 60 samples" cover only a second or two and republish constantly.
        guard m.headingValid, Date().timeIntervalSince(lastHeadingSampleAt) >= 1 else { return }
        lastHeadingSampleAt = Date()
        headingAccuracyHistory.append(m.headingAccuracy)
        if headingAccuracyHistory.count > 60 { headingAccuracyHistory.removeFirst(headingAccuracyHistory.count - 60) }
        if let d = Self.declination(trueHeading: m.trueHeading, magneticHeading: m.magneticHeading) {
            declinationHistory.append(d)
            if declinationHistory.count > 60 { declinationHistory.removeFirst(declinationHistory.count - 60) }
        }
    }

    private func maybeGeocode(_ location: CLLocation) {
        let usable = location.horizontalAccuracy > 0 && location.horizontalAccuracy < 3000
        if usable {
            latestFix = location
            if !canLookUpPlace { canLookUpPlace = true }
        }
        // Only when the user opted in, and only while a GPS / heading screen is visible.
        guard autoPlaceLookup, clients > 0, usable, !isGeocoding else { return }
        if let last = lastGeocoded, let at = lastGeocodeAt {
            let age = Date().timeIntervalSince(at)
            let moved = location.distance(from: last)
            // Apple rate-limits geocoding: refresh on ~150 m movement (≥30 s apart) or every 5 min.
            guard (moved > 150 && age > 30) || age > 300 else { return }
        }
        geocode(location)
    }

    /// One-shot reverse geocode of the latest fix (user tapped "Look up place").
    func lookUpPlace() {
        guard let fix = latestFix, !isGeocoding else { return }
        geocode(fix)
    }

    private func geocode(_ location: CLLocation) {
        lastGeocoded = location
        lastGeocodeAt = Date()
        isGeocoding = true
        geocodeTask?.cancel()
        geocodeTask = Task { [weak self] in
            let result = await Self.reverseGeocode(location)
            guard let self, !Task.isCancelled else { return }
            self.isGeocoding = false
            switch result {
            case .success(let p):
                self.place = p
                self.geocodeError = nil
            case .failure(let e):
                self.geocodeError = e.localizedDescription
            }
        }
    }

    private static func reverseGeocode(_ location: CLLocation) async -> Result<GeoPlace, Error> {
        if #available(iOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else {
                return .failure(CLError(.geocodeFoundNoResult))
            }
            request.preferredLocale = Locale.current
            do {
                let items = try await request.mapItems
                guard let item = items.first else { return .failure(CLError(.geocodeFoundNoResult)) }
                var p = GeoPlace(provider: "MapKit MKReverseGeocodingRequest (iOS 26)")
                p.name = item.name
                p.fullAddress = item.address?.fullAddress
                if let reps = item.addressRepresentations {
                    p.locality = reps.cityName
                    p.cityWithContext = reps.cityWithContext
                    p.country = reps.regionName
                    p.countryCode = reps.region?.identifier
                }
                p.timeZone = item.timeZone?.identifier
                return .success(p)
            } catch {
                return .failure(error)
            }
        } else {
            do {
                let marks = try await CLGeocoder().reverseGeocodeLocation(location)
                guard let m = marks.first else { return .failure(CLError(.geocodeFoundNoResult)) }
                var p = GeoPlace(provider: "CLGeocoder (iOS < 26)")
                p.name = m.name ?? m.areasOfInterest?.first ?? m.ocean ?? m.inlandWater
                p.locality = m.locality ?? m.subAdministrativeArea
                p.administrativeArea = m.administrativeArea
                p.country = m.country
                p.countryCode = m.isoCountryCode
                p.timeZone = m.timeZone?.identifier
                p.fullAddress = [m.thoroughfare, m.locality, m.administrativeArea, m.postalCode, m.country]
                    .compactMap { $0 }.joined(separator: ", ")
                return .success(p)
            } catch {
                return .failure(error)
            }
        }
    }

    // MARK: IP fallback (user-initiated only)

    var ipResult: IPGeoResult? { ipGeo.result }
    var isLocatingViaIP: Bool { ipGeo.isLoading }

    /// Call ONLY from an explicit user tap ("Locate via IP").
    func locateViaIP() {
        guard !ipGeo.isLoading else { return }
        Task { await ipGeo.lookup() }
    }

    // MARK: Permission-free coarse hints

    var timeZoneHint: String {
        let tz = TimeZone.current
        let offset = tz.secondsFromGMT() / 60
        let sign = offset >= 0 ? "+" : "−"
        return String(format: "%@ (UTC%@%d:%02d)", tz.identifier, sign, abs(offset) / 60, abs(offset) % 60)
    }

    var regionHint: String {
        guard let code = Locale.current.region?.identifier else { return L("Unknown") }
        let name = ScreenText.names.localizedString(forRegionCode: code) ?? code
        return "\(name) (\(code))"
    }

    // MARK: Heading helpers

    /// Magnetic declination = true − magnetic heading, wrapped to (−180, 180].
    /// Nil when true heading is unknown (CoreLocation reports −1 without a fix).
    nonisolated static func declination(trueHeading: Double, magneticHeading: Double) -> Double? {
        guard trueHeading >= 0, magneticHeading >= 0 else { return nil }
        var d = (trueHeading - magneticHeading).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    /// Heading calibration hint from `CLHeading.headingAccuracy`.
    nonisolated static func calibration(accuracy: Double) -> (label: String, hint: String, level: Int) {
        if accuracy < 0 { return ("INVALID", L("Heading invalid — wave the device in a figure-8 to calibrate."), 0) }
        if accuracy <= 10 { return ("GOOD", L("Compass calibrated (±\(Int(accuracy.rounded()))°)."), 3) }
        if accuracy <= 25 { return (L("FAIR", meaning: "accuracy"), L("Usable — move away from metal or magnets for better accuracy."), 2) }
        return ("POOR", L("Interference — move away from metal and wave in a figure-8."), 1)
    }

    nonisolated static func cardinal(_ deg: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let d = (deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return names[Int((d / 45).rounded()) % 8]
    }

    /// Initial great-circle bearing from `a` to `b`, degrees 0..<360.
    nonisolated static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let φ1 = a.latitude * .pi / 180, φ2 = b.latitude * .pi / 180
        let Δλ = (b.longitude - a.longitude) * .pi / 180
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        let θ = atan2(y, x) * 180 / .pi
        return (θ + 360).truncatingRemainder(dividingBy: 360)
    }

    // MARK: Formatting

    nonisolated static func dms(_ value: Double, isLatitude: Bool) -> String {
        let hemi = isLatitude ? (value >= 0 ? "N" : "S") : (value >= 0 ? "E" : "W")
        let a = abs(value)
        let d = Int(a)
        let mFull = (a - Double(d)) * 60
        let m = Int(mFull)
        let s = (mFull - Double(m)) * 60
        return String(format: "%d°%02d'%05.2f\"%@", d, m, s, hemi)
    }

    nonisolated static func elapsed(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let s = Int(seconds)
        if s < 60 { return "\(s) s" }
        if s < 3600 { return L("\(s / 60) min \(s % 60) s") }
        return L("\(s / 3600) h \((s % 3600) / 60) min")
    }

    // MARK: Sources

    /// Every geolocation source iOS offers, with what is available / active now.
    func sources(for loc: LocationSensorManager) -> [GeoSource] {
        let authorized = loc.authorizationStatus == .authorizedWhenInUse || loc.authorizationStatus == .authorizedAlways
        let noPerm: GeoSource.Status = loc.servicesEnabled ? .needsPermission : .unavailable
        var out: [GeoSource] = []

        // 1. Fused GNSS / Wi-Fi / cell fix
        let fixStatus: GeoSource.Status = !authorized ? noPerm : (loc.showsFix ? .active : .searching)
        var fixDetail = loc.fixState.detail
        if loc.showsFix {
            var src = L("GPS/GLONASS/Galileo/BeiDou + Wi-Fi + cell, fused by iOS")
            if loc.isSimulatedBySoftware == true { src = L("Simulated by software (Xcode / simulator)") }
            else if loc.isProducedByAccessory == true { src = L("External accessory (MFi GNSS receiver)") }
            fixDetail = "\(src) · " + ScreenText.value(String(format: "±%.0f m", loc.horizontalAccuracy))
        }
        out.append(GeoSource(id: "fix", name: L("Location fix"), api: "CLLocationManager", icon: "location.fill",
                             status: fixStatus, detail: fixDetail))

        // 2. Precise vs approximate
        let precise = loc.locationAccuracy == .fullAccuracy
        out.append(GeoSource(id: "accuracy", name: L("Precise location"), api: "accuracyAuthorization",
                             icon: "scope",
                             status: !authorized ? noPerm : (precise ? .active : .available),
                             detail: precise ? L("Full accuracy granted")
                                     : L("Reduced accuracy — iOS returns an approximate (~km) position. Turn on Precise Location in Settings.")))

        // 3. Live updates diagnostics
        out.append(GeoSource(id: "live", name: L("Live updates"), api: "CLLocationUpdate.liveUpdates() · iOS 17",
                             icon: "dot.radiowaves.left.and.right",
                             status: !authorized ? noPerm : (live.running ? (live.hasLocation ? .active : .searching) : .available),
                             detail: live.flagsSupported || !live.running ? live.summary
                                     : L("\(live.summary) (diagnostic flags need iOS 18)")))

        // 4. Service session
        out.append(GeoSource(id: "session", name: L("Service session"), api: "CLServiceSession · iOS 18",
                             icon: "person.badge.key",
                             status: capabilities.serviceSession ? .available : .unavailable,
                             detail: capabilities.serviceSession
                                     ? L("Supported — not created explicitly; the When-In-Use permission already granted covers live updates")
                                     : L("Requires iOS 18")))

        // 5. Heading
        out.append(GeoSource(id: "heading", name: L("Compass heading"), api: "CLHeading",
                             icon: "safari",
                             status: !loc.headingAvailable ? .unavailable : (!authorized ? noPerm : (loc.headingValid ? .active : .searching)),
                             detail: !loc.headingAvailable ? L("No magnetometer heading on this device")
                                     : (loc.headingValid ? Self.calibration(accuracy: loc.headingAccuracy).hint
                                        : L("Waiting for a calibrated heading sample"))))

        // 6. Floor
        out.append(GeoSource(id: "floor", name: L("Indoor floor"), api: "CLFloor",
                             icon: "building.2",
                             status: loc.floor != nil ? .active : (authorized ? .available : noPerm),
                             detail: loc.floor.map { L("Floor level \($0)") }
                                     ?? L("Only reported inside venues Apple has indoor-mapped (airports, malls)")))

        // 7. Reverse geocoding
        let geoAPI = capabilities.mapKitReverseGeocoding ? "MKReverseGeocodingRequest · iOS 26" : "CLGeocoder"
        out.append(GeoSource(id: "geocode", name: L("Place name"), api: geoAPI,
                             icon: "mappin.and.ellipse",
                             status: place != nil ? .active : (isGeocoding ? .searching : (loc.showsFix ? .available : .notUsed)),
                             detail: place?.title ?? geocodeError ?? L("Runs after the first fix (Apple Maps, rate limited)")))

        // 8. Coarse hints
        out.append(GeoSource(id: "tz", name: L("Time zone & region"), api: "TimeZone / Locale",
                             icon: "clock", status: .active,
                             detail: L("\(timeZoneHint) · \(regionHint) — device settings, not a position")))
        let ipDetail: String = {
            if let g = ipResult?.geo {
                return L("\([g.city, g.region, g.country].compactMap { $0 }.joined(separator: ", ")) — coarse, from public IP")
            }
            if let e = ipResult?.errors.first { return e }
            return L("Tap “Locate via IP” — contacts ipwho.is + Cloudflare once, nothing stored")
        }()
        out.append(GeoSource(id: "ip", name: L("IP geolocation"), api: "IPGeoService (network)",
                             icon: "network",
                             status: ipResult?.geo != nil ? .active : (isLocatingViaIP ? .searching : .notUsed),
                             detail: ipDetail))

        // 9. Monitoring capabilities (reported, not started)
        out.append(GeoSource(id: "sigchange", name: L("Significant changes"), api: "startMonitoringSignificantLocationChanges",
                             icon: "arrow.triangle.swap",
                             status: capabilities.significantChangeAvailable ? .notUsed : .unavailable,
                             detail: capabilities.significantChangeAvailable
                                     ? L("Supported (cell-tower level, ~500 m) — not started to save battery")
                                     : L("Not supported on this device")))
        out.append(GeoSource(id: "region", name: L("Geofencing"), api: "CLMonitor / isMonitoringAvailable(for:)",
                             icon: "circle.dashed",
                             status: capabilities.regionMonitoringAvailable ? .notUsed : .unavailable,
                             detail: capabilities.regionMonitoringAvailable ? L("Circular-region monitoring supported — not used")
                                     : L("Region monitoring not supported")))
        out.append(GeoSource(id: "beacon", name: L("iBeacon ranging"), api: "isRangingAvailable()",
                             icon: "sensor.tag.radiowaves.forward",
                             status: capabilities.rangingAvailable ? .notUsed : .unavailable,
                             detail: capabilities.rangingAvailable ? L("Supported — needs a known beacon UUID, not used")
                                     : L("Not supported on this device")))
        out.append(GeoSource(id: "visits", name: L("Visits"), api: "startMonitoringVisits",
                             icon: "house",
                             status: .notUsed,
                             detail: L("Supported — not started (visit monitoring persists across app relaunches)")))

        // 10. Not exposed
        out.append(GeoSource(id: "gnss", name: L("GNSS satellites"), api: "—",
                             icon: "antenna.radiowaves.left.and.right.slash",
                             status: .notExposed,
                             detail: L("iOS has no public API for satellite count, PRN, SNR, DOP or raw NMEA")))
        return out
    }
}

// MARK: - Lifecycle modifier

private struct GeoIntelLifecycle: ViewModifier {
    @ObservedObject var loc: LocationSensorManager
    func body(content: Content) -> some View {
        content
            .onAppear { GeoIntelService.shared.activate(loc) }
            .onDisappear { GeoIntelService.shared.deactivate() }
    }
}

extension View {
    /// Keeps GeoIntelService's live diagnostics running while this view is on screen.
    func geoIntelLifecycle(_ loc: LocationSensorManager) -> some View {
        modifier(GeoIntelLifecycle(loc: loc))
    }
}

// MARK: - Shared actions

enum GeoActions {
    @MainActor static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Real-data sparkline (no synthetic waves)

struct GeoSparkline: View {
    let values: [Double]
    var color: Color
    var symmetric = false

    var body: some View {
        Canvas { ctx, size in
            guard values.count >= 2 else { return }
            var lo = values.min() ?? 0, hi = values.max() ?? 1
            if symmetric { let m = max(abs(lo), abs(hi), 0.5); lo = -m; hi = m }
            if hi - lo < 0.001 { hi = lo + 1 }
            let step = size.width / CGFloat(values.count - 1)
            var p = Path()
            for (i, v) in values.enumerated() {
                let y = size.height * (1 - CGFloat((v - lo) / (hi - lo)))
                let pt = CGPoint(x: CGFloat(i) * step, y: y)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            if symmetric {
                var mid = Path()
                let y0 = size.height * (1 - CGFloat((0 - lo) / (hi - lo)))
                mid.move(to: .init(x: 0, y: y0)); mid.addLine(to: .init(x: size.width, y: y0))
                ctx.stroke(mid, with: .color(.white.opacity(0.15)), lineWidth: 0.5)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Show-Off acquiring state (dark, SO style)

/// Replaces zeros / fake "FIX" readouts in every Show-Off GPS & heading variant
/// while there's no usable data. Lives inside `SOVariant` content, so it is
/// already cleared of the top bar, pills and sensor rail.
struct GeoAcquiringView: View {
    @ObservedObject var loc: LocationSensorManager
    @ObservedObject var intel = GeoIntelService.shared
    var accent: Color = SO.gpsAccent
    var title: String = "GPS"
    var compact = false
    /// Heading screens: missing heading rather than missing fix.
    var headingMode = false

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView(showsIndicators: false) { content.padding(.vertical, 8) }
        }
    }

    private var isBlocked: Bool {
        switch loc.fixState {
        case .servicesOff, .denied, .restricted, .notDetermined: return true
        default: return false
        }
    }

    private var content: some View {
        AdaptiveCardGrid(minWidth: 290, spacing: compact ? 10 : 16) {
            VStack(spacing: 14) {
                if !compact { GeoScanner(accent: accent, blocked: isBlocked).frame(width: 132, height: 132) }
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            if compact { GeoPulseDot(color: isBlocked ? .yellow : accent) }
                            Text(headline(now: ctx.date))
                                .font(.system(size: compact ? 15 : 20, weight: .heavy).width(.condensed))
                                .tracking(ScreenText.spacing(2))
                                .foregroundStyle(isBlocked ? .yellow : .white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        Text(reason)
                            .font(.system(size: compact ? 11 : 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: compact ? 10 : 16) {
                chips
                hints
                actions
            }
        }
        .padding(.horizontal, compact ? 4 : 14)
        .frame(maxWidth: compact ? 520 : 860)
        .frame(maxWidth: .infinity)
    }

    private func headline(now: Date) -> String {
        if headingMode {
            if !loc.headingAvailable { return L("NO COMPASS ON THIS DEVICE") }
            if isBlocked { return loc.fixState.hudLabel(now: now) }
            if loc.headingCount > 0 && loc.headingAccuracy < 0 { return L("CALIBRATING COMPASS") }
            return L("WAITING FOR HEADING")
        }
        return loc.fixState.hudLabel(now: now)
    }

    private var reason: String {
        if headingMode {
            if !loc.headingAvailable { return L("This device has no magnetometer heading (CLLocationManager.headingAvailable() is false).") }
            if isBlocked { return loc.fixState.detail }
            return L("Heading comes from the magnetometer. Wave the device in a figure-8 and keep away from metal or magnets.")
        }
        var r = loc.fixState.detail
        if let e = loc.lastErrorDescription, !r.contains(e) { r += " · \(e)" }
        let flags = intel.live.activeFlags
        if !flags.isEmpty { r += " · " + L("iOS reports: \(flags.joined(separator: ", "))") }
        return r
    }

    private var authText: String {
        switch loc.authorizationStatus {
        case .authorizedWhenInUse: return L("IN USE")
        case .authorizedAlways: return L("ALWAYS")
        case .denied: return L("DENIED")
        case .restricted: return L("RESTRICTED")
        case .notDetermined: return L("ASK")
        @unknown default: return "?"
        }
    }

    private var chips: some View {
        let items: [(String, String, Color)] = [
            ("SERVICES", loc.servicesEnabled ? "ON" : "OFF", loc.servicesEnabled ? .green : .red),
            ("AUTH", authText, loc.isAuthorized ? .green : .yellow),
            ("PRECISE", loc.locationAccuracy == .fullAccuracy ? L("FULL", meaning: "accuracy") : "REDUCED",
             loc.locationAccuracy == .fullAccuracy ? .green : .orange),
            ("COMPASS", !loc.headingAvailable ? "NONE" : (loc.headingValid ? "LIVE" : "WAIT"),
             !loc.headingAvailable ? .red : (loc.headingValid ? .green : .orange)),
            ("LIVE API", intel.live.running ? "\(intel.live.updates)" : "IDLE", intel.live.hasLocation ? .green : .gray),
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
            ForEach(items, id: \.0) { item in
                HStack(spacing: 5) {
                    Circle().fill(item.2).frame(width: 5, height: 5)
                    Text("\(LS(item.0)) · \(LS(item.1))")
                        .font(.system(size: 9.5, weight: .heavy).width(.condensed))
                        .tracking(ScreenText.spacing(0.8))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(.white.opacity(0.06)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var hints: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("COARSE HINTS · NOT A FIX"))
                .font(.system(size: 9, weight: .heavy).width(.condensed))
                .tracking(ScreenText.spacing(1.4))
                .foregroundStyle(.white.opacity(0.45))
            hintRow("clock", intel.timeZoneHint)
            if !compact { hintRow("globe", L("Region setting: \(intel.regionHint)")) }
            if let g = intel.ipResult?.geo {
                let place = [g.city, g.region, g.countryCode ?? g.country].compactMap { $0 }.joined(separator: ", ")
                let coord = (g.latitude != nil && g.longitude != nil)
                    ? String(format: " (≈%.2f, %.2f)", g.latitude ?? 0, g.longitude ?? 0) : ""
                hintRow("network", "IP: \(place)\(coord)")
            } else if let err = intel.ipResult?.errors.first {
                hintRow("exclamationmark.triangle", err)
            }
            if loc.showsFix == false, let last = loc.lastLocation {
                hintRow("clock.arrow.circlepath",
                        LF("Last fix %.5f, %.5f · %@ ago", last.coordinate.latitude, last.coordinate.longitude,
                               GeoIntelService.elapsed(Date().timeIntervalSince(last.timestamp))))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
    }

    private func hintRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(accent.opacity(0.9))
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            switch loc.fixState {
            case .notDetermined:
                soButton(Translations.get("permission.continue", language: .current), icon: "location", filled: true) { loc.requestAuthorization() }
            case .denied, .restricted, .servicesOff:
                soButton(L("Open Settings"), icon: "gear", filled: true) { GeoActions.openSettings() }
            default:
                if loc.isAuthorized && loc.locationAccuracy == .reducedAccuracy {
                    soButton(L("Precise: Settings"), icon: "scope", filled: false) { GeoActions.openSettings() }
                }
            }
            if !headingMode {
                soButton(intel.isLocatingViaIP ? L("Locating…") : L("Locate via IP"),
                         icon: intel.isLocatingViaIP ? "hourglass" : "network", filled: false) {
                    intel.locateViaIP()
                }
                .disabled(intel.isLocatingViaIP)
            }
        }
    }

    private func soButton(_ title: String, icon: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title.uppercased()).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.system(size: 11, weight: .heavy).width(.condensed))
            .tracking(ScreenText.spacing(1))
            .foregroundStyle(filled ? .black : .white)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(filled ? accent : Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(.white.opacity(filled ? 0 : 0.18), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

/// Animated scanning radar used by the acquiring state.
struct GeoScanner: View {
    var accent: Color
    var blocked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SOTick(speed: reduceMotion ? 0 : 1) { t in
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) / 2
                let col = blocked ? Color.yellow : accent
                for i in 1...3 {
                    let rr = r * CGFloat(i) / 3
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                               with: .color(col.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                guard !blocked else { return }
                // Expanding ping
                let phase = CGFloat((t / 2).truncatingRemainder(dividingBy: 1))
                let pr = r * phase
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - pr, y: c.y - pr, width: pr * 2, height: pr * 2)),
                           with: .color(col.opacity(Double(1 - phase) * 0.8)), lineWidth: 1.5)
                // Sweep
                let a = Angle.degrees((t * 90).truncatingRemainder(dividingBy: 360))
                var wedge = Path()
                wedge.move(to: c)
                wedge.addArc(center: c, radius: r, startAngle: a - .degrees(40), endAngle: a, clockwise: false)
                wedge.closeSubpath()
                ctx.fill(wedge, with: .color(col.opacity(0.22)))
            }
            .overlay {
                Image(systemName: blocked ? "location.slash.fill" : "location.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(blocked ? .yellow : accent)
                    .shadow(color: (blocked ? Color.yellow : accent).opacity(0.8), radius: 10)
            }
        }
        .accessibilityHidden(true)
    }
}

struct GeoPulseDot: View {
    var color: Color
    var body: some View {
        SOTick { t in
            let p = (sin(t * 4) + 1) / 2
            Circle().fill(color).frame(width: 7, height: 7)
                .shadow(color: color, radius: 3 + 5 * p)
                .opacity(0.5 + 0.5 * p)
        }
        .frame(width: 10, height: 10)
        .accessibilityHidden(true)
    }
}

// MARK: - Detail-page status card (adaptive light / dark)

/// Acquiring / blocked state for the regular (non Show-Off) detail pages.
struct GeoStatusCard: View {
    @ObservedObject var loc: LocationSensorManager
    @ObservedObject var intel = GeoIntelService.shared
    var headingMode = false

    private var isBlocked: Bool {
        switch loc.fixState {
        case .servicesOff, .denied, .restricted, .notDetermined: return true
        default: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if isBlocked {
                    Image(systemName: "location.slash.fill").font(.title2).foregroundStyle(.orange)
                } else {
                    ProgressView()
                }
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(now: ctx.date)).font(.headline)
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: 0) {
                DataRow(label: L("Location Services"), value: loc.servicesEnabled ? L("On") : L("Off"), icon: "location.circle")
                DataRow(label: L("Authorization"), value: authText, icon: "lock.shield")
                DataRow(label: L("Accuracy"), value: loc.locationAccuracy == .fullAccuracy ? L("Precise") : L("Approximate"), icon: "scope")
                DataRow(label: L("Compass hardware"), value: loc.headingAvailable ? L("Available") : L("Not available"), icon: "safari")
                if intel.live.running {
                    DataRow(label: L("Live updates (iOS)"), value: intel.live.summary, icon: "dot.radiowaves.left.and.right")
                }
                DataRow(label: L("Time zone"), value: intel.timeZoneHint, icon: "clock")
                DataRow(label: L("Region setting"), value: intel.regionHint, icon: "globe")
                if let g = intel.ipResult?.geo {
                    DataRow(label: L("IP location (coarse)"),
                            value: [g.city, g.countryCode ?? g.country].compactMap { $0 }.joined(separator: ", "),
                            icon: "network")
                }
                if let last = loc.lastLocation, !loc.showsFix {
                    DataRow(label: L("Last fix"),
                            value: String(format: "%.5f, %.5f", last.coordinate.latitude, last.coordinate.longitude),
                            icon: "clock.arrow.circlepath")
                }
            }

            HStack(spacing: 10) {
                switch loc.fixState {
                case .notDetermined:
                    Button { loc.requestAuthorization() } label: {
                        Label(Translations.get("permission.continue", language: .current), systemImage: "location").frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                case .denied, .restricted, .servicesOff:
                    Button { GeoActions.openSettings() } label: {
                        Label(L("Open Settings"), systemImage: "gear").frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                default:
                    EmptyView()
                }
                if !headingMode {
                    Button { intel.locateViaIP() } label: {
                        Label(intel.isLocatingViaIP ? L("Locating…") : L("Locate via IP"), systemImage: "network")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .disabled(intel.isLocatingViaIP)
                }
            }
            if !headingMode {
                GeoLimitNote(text: L("“Locate via IP” is optional and only runs when you tap it: it asks ipwho.is and Cloudflare for your public IP’s approximate city. It is a coarse hint, not a GPS fix."),
                             icon: "hand.raised")
            }
        }
        .glassCard()
    }

    private func title(now: Date) -> String {
        if headingMode {
            if !loc.headingAvailable { return L("No compass on this device") }
            if isBlocked { return loc.fixState.hudLabel(now: now).capitalized }
            return loc.headingCount > 0 ? L("Calibrating compass…") : L("Waiting for heading…")
        }
        switch loc.fixState {
        case .searching(let since, _):
            if let since { return L("Acquiring location · \(GeoIntelService.elapsed(now.timeIntervalSince(since)))") }
            return L("Acquiring location…")
        default:
            return loc.fixState.hudLabel(now: now).capitalized
        }
    }

    private var subtitle: String {
        if headingMode && !isBlocked {
            return L("Heading comes from the magnetometer — wave the device in a figure-8 and keep away from metal.")
        }
        var s = loc.fixState.detail
        let flags = intel.live.activeFlags
        if !flags.isEmpty { s += " " + L("iOS reports: \(flags.joined(separator: ", "))") + "." }
        return s
    }

    private var authText: String {
        switch loc.authorizationStatus {
        case .authorizedWhenInUse: return L("While Using")
        case .authorizedAlways: return L("Always")
        case .denied: return L("Denied")
        case .restricted: return L("Restricted")
        case .notDetermined: return L("Not asked yet")
        @unknown default: return L("Unknown")
        }
    }
}

/// Adaptive (light + dark) variant of the Toolbox `TBLimitNote` for the regular
/// detail pages, which follow the system appearance.
struct GeoLimitNote: View {
    let text: String
    var icon: String = "lock.shield"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.footnote).foregroundStyle(.orange)
            Text(text).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// One row of the "Sources" list on the detail page.
struct GeoSourceRow: View {
    let source: GeoSource

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: source.icon)
                .foregroundStyle(source.status.color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(source.name).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 6)
                    Text(source.status.label)
                        .font(.system(size: 9, weight: .heavy).width(.condensed))
                        .tracking(ScreenText.spacing(0.8))
                        .foregroundStyle(source.status.color)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(source.status.color.opacity(0.14), in: Capsule())
                }
                Text(source.api).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                Text(source.detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
