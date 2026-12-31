import Foundation
import CoreLocation
import Combine
import UIKit

@MainActor
class LocationSensorManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()

    @Published var latitude: Double = 0
    @Published var longitude: Double = 0
    @Published var altitude: Double = 0
    @Published var speed: Double = 0
    @Published var course: Double = 0
    @Published var horizontalAccuracy: Double = 0
    @Published var verticalAccuracy: Double = 0
    @Published var speedAccuracy: Double = 0
    @Published var courseAccuracy: Double = 0
    @Published var floor: Int?
    @Published var timestamp: Date = Date()

    @Published var heading: Double = 0
    @Published var headingAccuracy: Double = 0
    @Published var magneticHeading: Double = 0
    @Published var trueHeading: Double = 0
    @Published var headingTimestamp: Date = Date()

    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published var locationAccuracy: CLAccuracyAuthorization = .reducedAccuracy
    @Published var isAuthorized = false
    @Published var authorizationDescriptionKey: String = "location.authorization.notDetermined"

    // MARK: Fix diagnostics (drives every "no data yet" / loading state)
    /// System-wide Location Services switch (Settings › Privacy › Location Services).
    @Published var servicesEnabled = true
    /// Last CoreLocation error, human readable (nil once a fix arrives).
    @Published var lastErrorDescription: String?
    /// Raw `CLError.Code` of the last error, if any.
    @Published var lastErrorCode: Int?
    /// Number of location fixes received this session.
    @Published var fixCount = 0
    /// When updates were (re)started — used for "searching for… 12 s".
    @Published var searchStartedAt: Date?
    /// iOS 15+: fix was produced by a simulator / external accessory.
    @Published var isSimulatedBySoftware: Bool?
    @Published var isProducedByAccessory: Bool?
    /// iOS 15+: altitude above the WGS84 ellipsoid (vs. `altitude` = above mean sea level).
    @Published var ellipsoidalAltitude: Double = 0
    @Published var headingAvailable = CLLocationManager.headingAvailable()
    /// Most recent valid fix as a full `CLLocation` (nil until the first fix).
    /// Consumers (GeoIntelService: reverse geocoding, session stats) observe this.
    @Published var lastLocation: CLLocation?
    /// Number of heading samples received this session.
    @Published var headingCount = 0

    /// A heading sample has arrived and `headingAccuracy` is valid (CoreLocation
    /// reports a negative accuracy when the heading is invalid / uncalibrated).
    /// Also false once access is revoked (no stale heading shown as live).
    var headingValid: Bool { headingCount > 0 && headingAccuracy >= 0 && !fixState.isBlocked }
    /// True heading needs a location fix; CoreLocation reports -1 until then.
    var trueHeadingValid: Bool { headingValid && trueHeading >= 0 }
    /// Best heading to display: true north when known, magnetic otherwise.
    var bestHeading: Double { trueHeadingValid ? trueHeading : magneticHeading }
    /// A fix exists AND access hasn't since been revoked / services turned off.
    /// UI gates on this so a revoked session shows the blocked state, not old data.
    var showsFix: Bool { hasFix && !fixState.isBlocked }
    /// Speed / course are negative when CoreLocation can't determine them.
    var speedValid: Bool { showsFix && speed >= 0 }
    var courseValid: Bool { showsFix && course >= 0 }
    var verticalValid: Bool { showsFix && verticalAccuracy > 0 }

    /// True once a real fix has been received (valid accuracy, non-null island).
    var hasFix: Bool {
        fixCount > 0 && horizontalAccuracy > 0 && (latitude != 0 || longitude != 0)
    }

    /// Seconds since the last fix (∞ when none).
    var fixAge: TimeInterval {
        hasFix ? Date().timeIntervalSince(timestamp) : .infinity
    }

    var fixState: GeoFixState {
        if !servicesEnabled { return .servicesOff }
        switch authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        default: break
        }
        if !hasFix {
            if lastErrorCode == CLError.Code.denied.rawValue { return .denied }
            return .searching(since: searchStartedAt, error: lastErrorDescription)
        }
        if fixAge > 30 { return .stale(age: fixAge) }
        return .fix(GeoFixQuality(horizontalAccuracy: horizontalAccuracy))
    }

    /// Stream of sensor samples for the logging pipeline.
    let samplePublisher = PassthroughSubject<SensorSample, Never>()

    private var isStarted = false
    /// Set when a caller asked for updates; lets us auto-start once permission arrives.
    private var wantsUpdates = false
    private var locationUpdateCount = 0
    private var headingUpdateCount = 0

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.headingFilter = kCLHeadingFilterNone
        // Keep compass heading relative to the top of the *screen*, so it stays
        // correct when the UI rotates to landscape (otherwise it reads 90° off).
        orientationObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncHeadingOrientation() }
        }
        syncHeadingOrientation()
        appLog("[Location] ── Manager initialized ──")
    }

    private var orientationObserver: NSObjectProtocol?

    /// Heading must be relative to the top of the *UI*, so follow the interface
    /// orientation (not the raw device orientation: they differ when rotation is
    /// locked or the phone is upside-down, which iPhone UIs don't support).
    /// Read after a short delay so the scene has finished rotating.
    private func syncHeadingOrientation() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive } ??
                UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            guard let orientation = scene?.effectiveGeometry.interfaceOrientation else { return }
            let mapped = Self.headingOrientation(for: orientation)
            if self.locationManager.headingOrientation != mapped {
                self.locationManager.headingOrientation = mapped
            }
        }
    }

    /// UIInterfaceOrientation → CLDeviceOrientation. Note the landscape cases are
    /// mirrored: interface landscape-left means the device is rotated landscape-right.
    nonisolated static func headingOrientation(for interface: UIInterfaceOrientation) -> CLDeviceOrientation {
        switch interface {
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return .portrait
        }
    }

    func startUpdates() {
        wantsUpdates = true
        refreshServicesEnabled()
        guard !isStarted else {
            appLog("[Location] ⚠ Already started")
            return
        }
        let status = locationManager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            appLog("[Location] ⏭ Location not authorized (status: \(authorizationStatusDebugString(status))). Skipping location updates.")
            return
        }
        isStarted = true
        searchStartedAt = Date()
        lastErrorDescription = nil
        lastErrorCode = nil
        appLog("[Location] ═══════════════════════════════════")
        appLog("[Location] STARTING LOCATION SENSORS")
        appLog("[Location] ═══════════════════════════════════")
        appLog("[Location] Auth status: \(authorizationStatusDebugString(status))")

        locationManager.startUpdatingLocation()
        locationManager.startUpdatingHeading()

        appLog("[Location] ✓ Location updates started")
        appLog("[Location] ✓ Heading updates started")
        appLog("[Location] ═══════════════════════════════════")
    }

    /// Ask for When-In-Use permission (no-op unless the status is `.notDetermined`).
    /// Marks updates as wanted so they start automatically once granted.
    func requestAuthorization() {
        wantsUpdates = true
        guard locationManager.authorizationStatus == .notDetermined else { return }
        locationManager.requestWhenInUseAuthorization()
    }

    func stopUpdates() {
        wantsUpdates = false
        guard isStarted else { return }
        isStarted = false
        locationManager.stopUpdatingLocation()
        locationManager.stopUpdatingHeading()
        appLog("[Location] ■ Stopped")
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else {
            appLog("[Location] ⚠ Empty locations")
            return
        }
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.locationUpdateCount += 1
            self.latitude = location.coordinate.latitude
            self.longitude = location.coordinate.longitude
            self.altitude = location.altitude
            self.speed = location.speed
            self.course = location.course
            self.horizontalAccuracy = location.horizontalAccuracy
            self.verticalAccuracy = location.verticalAccuracy
            self.speedAccuracy = location.speedAccuracy
            self.courseAccuracy = location.courseAccuracy
            self.floor = location.floor?.level
            self.timestamp = location.timestamp
            self.ellipsoidalAltitude = location.ellipsoidalAltitude
            if let info = location.sourceInformation {
                self.isSimulatedBySoftware = info.isSimulatedBySoftware
                self.isProducedByAccessory = info.isProducedByAccessory
            }
            if location.horizontalAccuracy > 0 {
                self.lastLocation = location
                self.fixCount += 1
                self.lastErrorDescription = nil
                self.lastErrorCode = nil
            }
            self.samplePublisher.send(SensorSample(
                sensorID: .gps,
                payload: .location(LocationPayload(
                    lat: location.coordinate.latitude,
                    lon: location.coordinate.longitude,
                    alt: location.altitude,
                    speed: location.speed,
                    course: location.course,
                    horizAccuracy: location.horizontalAccuracy,
                    vertAccuracy: location.verticalAccuracy,
                    speedAccuracy: location.speedAccuracy,
                    courseAccuracy: location.courseAccuracy,
                    floor: location.floor?.level))))
            if self.locationUpdateCount <= 5 || self.locationUpdateCount % 20 == 0 {
                appLog("[Location] Update #\(self.locationUpdateCount): alt:\(String(format: "%.1f", location.altitude))m hAcc:\(String(format: "%.1f", location.horizontalAccuracy))m")
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.headingUpdateCount += 1
            self.headingCount += 1
            self.heading = newHeading.trueHeading
            self.headingAccuracy = newHeading.headingAccuracy
            self.magneticHeading = newHeading.magneticHeading
            self.trueHeading = newHeading.trueHeading
            self.headingTimestamp = newHeading.timestamp
            self.samplePublisher.send(SensorSample(
                sensorID: .heading,
                payload: .heading(
                    trueHeading: newHeading.trueHeading >= 0 ? newHeading.trueHeading : nil,
                    magneticHeading: newHeading.magneticHeading,
                    accuracy: newHeading.headingAccuracy)))
            if self.headingUpdateCount <= 5 || self.headingUpdateCount % 20 == 0 {
                appLog("[Location] 🧭 #\(self.headingUpdateCount): true=\(String(format: "%.1f", newHeading.trueHeading))° mag=\(String(format: "%.1f", newHeading.magneticHeading))° acc=\(String(format: "%.1f", newHeading.headingAccuracy))°")
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.authorizationStatus = manager.authorizationStatus
            self.locationAccuracy = manager.accuracyAuthorization
            self.isAuthorized = manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
            self.authorizationDescriptionKey = self.authorizationStatusLocalizationKey(manager.authorizationStatus)
            appLog("[Location] 🔐 Auth changed: \(self.authorizationStatusDebugString(manager.authorizationStatus))")
            appLog("[Location] 🔐 Is authorized: \(self.isAuthorized)")
            self.refreshServicesEnabled()
            // Root-cause fix: startUpdates() bails out while permission is pending,
            // so restart automatically the moment the user grants access.
            if self.isAuthorized && self.wantsUpdates && !self.isStarted {
                self.startUpdates()
            } else if !self.isAuthorized && self.isStarted {
                self.isStarted = false
                manager.stopUpdatingLocation()
                manager.stopUpdatingHeading()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        appLog("[Location] ❌ Error: \(error.localizedDescription)")
        let code = (error as? CLError)?.code.rawValue
        if let code { appLog("[Location] ❌ CLError code: \(code)") }
        let text = Self.describe(errorCode: code, fallback: error.localizedDescription)
        Task { @MainActor [weak self] in
            self?.lastErrorCode = code
            self?.lastErrorDescription = text
        }
    }

    nonisolated static func describe(errorCode: Int?, fallback: String) -> String {
        switch errorCode {
        case CLError.Code.locationUnknown.rawValue?:
            return L("Location unknown yet — still acquiring (no GPS/Wi-Fi/cell fix)")
        case CLError.Code.denied.rawValue?:
            return L("Location access denied")
        case CLError.Code.network.rawValue?:
            return L("Network unavailable for assisted positioning")
        case CLError.Code.headingFailure.rawValue?:
            return L("Heading unavailable — magnetic interference")
        case CLError.Code.promptDeclined.rawValue?:
            return L("Precise location prompt declined")
        default:
            return fallback
        }
    }

    /// `locationServicesEnabled()` can block, so query it off the main actor.
    func refreshServicesEnabled() {
        Task.detached(priority: .utility) {
            let enabled = CLLocationManager.locationServicesEnabled()
            await MainActor.run { [weak self] in self?.servicesEnabled = enabled }
        }
    }

    private func authorizationStatusLocalizationKey(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "location.authorization.notDetermined"
        case .restricted: return "location.authorization.restricted"
        case .denied: return "location.authorization.denied"
        case .authorizedAlways: return "location.authorization.always"
        case .authorizedWhenInUse: return "location.authorization.whenInUse"
        @unknown default: return "location.authorization.unknown"
        }
    }

    private func authorizationStatusDebugString(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorizedAlways: return "authorizedAlways"
        case .authorizedWhenInUse: return "authorizedWhenInUse"
        @unknown default: return "unknown"
        }
    }
}

// MARK: - Fix state model

enum GeoFixQuality: String {
    case excellent, good, fair, poor

    init(horizontalAccuracy acc: Double) {
        switch acc {
        case ..<10: self = .excellent
        case ..<30: self = .good
        case ..<100: self = .fair
        default: self = .poor
        }
    }

    /// The word for it in capitals ("EXCELLENT"), in the app language.
    var title: String {
        let key = "geo.fix.quality." + rawValue
        return Translations.get(key, language: .current)
    }
}

enum GeoFixState: Equatable {
    case servicesOff
    case notDetermined
    case denied
    case restricted
    case searching(since: Date?, error: String?)
    case stale(age: TimeInterval)
    case fix(GeoFixQuality)

    var isFix: Bool { if case .fix = self { return true }; return false }

    /// Permission / system switch prevents location entirely (needs user action).
    var isBlocked: Bool {
        switch self {
        case .servicesOff, .notDetermined, .denied, .restricted: return true
        default: return false
        }
    }

    /// Short uppercase HUD label, e.g. "FIX · GOOD", "ACQUIRING 12s", "NO PERMISSION".
    func hudLabel(now: Date = Date()) -> String {
        switch self {
        case .servicesOff: return Translations.get("geo.fix.hud.servicesOff", language: .current)
        case .notDetermined: return Translations.get("geo.fix.hud.awaitingPermission", language: .current)
        case .denied: return Translations.get("geo.fix.hud.denied", language: .current)
        case .restricted: return Translations.get("geo.fix.hud.restricted", language: .current)
        case .searching(let since, _):
            if let since { return String(format: Translations.get("geo.fix.hud.acquiringSeconds", language: .current), Int(now.timeIntervalSince(since))) }
            return Translations.get("geo.fix.hud.acquiring", language: .current)
        case .stale(let age): return String(format: Translations.get("geo.fix.hud.staleSeconds", language: .current), Int(age))
        case .fix(let q):
            return String(format: Translations.get("geo.fix.hud.fix", language: .current), q.title)
        }
    }

    /// One-line human explanation for loading / empty states.
    var detail: String {
        switch self {
        case .servicesOff: return Translations.get("geo.fix.detail.servicesOff", language: .current)
        case .notDetermined: return Translations.get("geo.fix.detail.notDetermined", language: .current)
        case .denied: return Translations.get("geo.fix.detail.denied", language: .current)
        case .restricted: return Translations.get("geo.fix.detail.restricted", language: .current)
        case .searching(_, let error):
            return error ?? Translations.get("geo.fix.detail.searching", language: .current)
        case .stale: return Translations.get("geo.fix.detail.stale", language: .current)
        case .fix: return Translations.get("geo.fix.detail.fix", language: .current)
        }
    }
}
