import SwiftUI
import UIKit
import AVFoundation
import CoreLocation

// MARK: - Augmented Reality · Sensor Suite
//
// Ten swipeable, camera-backed "starship cockpit" instrument clusters rendering
// live motion / compass / GPS / barometer / system telemetry over the rear camera.
//
// Architecture
// • `ARDisplayRegistry.all` — the single list of displays (id, title, accent, builder).
//   The TabView, page counter and jump menu are all driven from it.
// • `ARPageView` — one page: a 30 fps `TimelineView` that samples the sensor managers
//   into an `ARReadout`, then lays out [display content] + the shared
//   `ARInstrumentStrip` (attitude, raw gyro, compass, geolocation fix state) that every
//   display carries at the bottom.
// • `arHudOpacity` environment value — user-controlled HUD/backdrop opacity
//   (0 = see-through … 0.99 = near-opaque), persisted under `ar.hudOpacity`.
//
// Honesty: every value comes from a real sensor or a clearly-labelled derivation
// (e.g. racing "gear" is derived from GPS speed). Invalid CoreLocation sentinels
// (negative speed / course / accuracy) render as "--", never as numbers, and while
// there is no fix every display shows the acquiring state + reason instead of zeros.
// iOS never exposes GNSS satellite counts, so none are shown.
//
// The seven newer displays live in `ARDisplays.swift`.

// MARK: Palette + type tokens

enum ARTheme {
    static func hex(_ value: UInt32, _ alpha: Double = 1) -> Color {
        Color(.sRGB,
              red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255,
              opacity: alpha)
    }

    static let deepBg   = hex(0x07020E)
    static let screenBg = hex(0x08030F)
    static let magenta  = hex(0xFF3DF0)
    static let purple   = hex(0xB14CFF)
    static let textHi   = hex(0xF3E9FF)
    static let textMid  = hex(0x9A7FB8)
    static let textSoft = hex(0xCDB6EE)
    static let valueCy  = hex(0xCDEBFF)
    static let green    = hex(0x3DFF9E)
    static let yellow   = hex(0xFFD60A)
    static let red      = hex(0xFF5A7A)
    static let cyan     = hex(0x3DE8FF)
    static let amber    = hex(0xFFA531)
    static let ice      = hex(0x9FD8FF)

    static func panelBorder(_ a: Double = 0.22) -> Color { hex(0xB14CFF, a) }
    /// Panel glass fill — alpha is the user HUD opacity (0…0.99).
    static func panelFill(_ opacity: Double) -> Color { hex(0x12071F, opacity) }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: - HUD opacity (environment)

enum ARHUD {
    static let storageKey = "ar.hudOpacity"
    static let defaultOpacity = 0.55
    static let maxOpacity = 0.99
    static func clamp(_ v: Double) -> Double {
        guard v.isFinite else { return defaultOpacity }
        return min(maxOpacity, max(0, v))
    }
}

private struct ARHudOpacityKey: EnvironmentKey {
    static let defaultValue: Double = ARHUD.defaultOpacity
}

extension EnvironmentValues {
    /// How opaque HUD panels and the camera tint are, clamped to 0…0.99.
    var arHudOpacity: Double {
        get { ARHUD.clamp(self[ARHudOpacityKey.self]) }
        set { self[ARHudOpacityKey.self] = ARHUD.clamp(newValue) }
    }
}

// MARK: - Sensor sources (identity-equatable so the root never re-renders per sample)

struct ARSources: Equatable {
    let motion: MotionSensorManager
    let location: LocationSensorManager
    let system: SystemSensorManager

    static func == (a: ARSources, b: ARSources) -> Bool {
        a.motion === b.motion && a.location === b.location && a.system === b.system
    }
}

/// Non-published rolling memory for derived telemetry (v-speed EMA, peak-G hold,
/// steadiness timer, magnetometer "contacts", G trace). Fed from the 30 fps
/// timeline with time gates, so duplicate frames are harmless.
final class ARTelemetryMemory {
    struct MagContact {
        var bearing: Double     // degrees, device frame
        var strength: Double    // µT
        var time: Date
    }

    private(set) var vSpeed = 0.0
    private(set) var peakG = 1.0
    private(set) var maxSpeed = 0.0
    private(set) var steadySince: Date?
    private(set) var contacts: [MagContact] = []
    private(set) var gTrace: [Double] = []
    private(set) var startPressure: Double?

    private var lastAlt = Double.nan
    private var lastAltTime = Date.distantPast
    private var peakTime = Date.distantPast
    private var lastTrace = Date.distantPast
    private var lastContact = Date.distantPast

    // swiftlint:disable:next function_parameter_count - one argument per live reading
    func ingest(now: Date, relAlt: Double, baroLive: Bool, pressure: Double,
                gTotal: Double, gyroMag: Double, motionLive: Bool,
                speed: Double, magBearing: Double, magStrength: Double, magLive: Bool) {
        // Barometric vertical speed — only on a genuinely new altimeter sample.
        if baroLive {
            if startPressure == nil, pressure > 0 { startPressure = pressure }
            if lastAlt.isNaN {
                lastAlt = relAlt; lastAltTime = now
            } else if relAlt != lastAlt {
                let dt = now.timeIntervalSince(lastAltTime)
                if dt > 0.05 {
                    let inst = (relAlt - lastAlt) / dt
                    vSpeed = vSpeed * 0.6 + inst * 0.4
                }
                lastAlt = relAlt; lastAltTime = now
            } else if now.timeIntervalSince(lastAltTime) > 3 {
                vSpeed *= 0.9   // no change for a while → decay towards 0
            }
        }

        if motionLive {
            if gTotal > peakG || now.timeIntervalSince(peakTime) > 6 {
                peakG = gTotal; peakTime = now
            }
            if gyroMag < 0.06 {
                if steadySince == nil { steadySince = now }
            } else {
                steadySince = nil
            }
            if now.timeIntervalSince(lastTrace) >= 1.0 / 15.0 {
                lastTrace = now
                gTrace.append(gTotal)
                if gTrace.count > 120 { gTrace.removeFirst(gTrace.count - 120) }
            }
        }

        if speed >= 0 { maxSpeed = max(maxSpeed, speed) }

        if magLive, now.timeIntervalSince(lastContact) >= 0.25 {
            lastContact = now
            contacts.append(MagContact(bearing: magBearing, strength: magStrength, time: now))
            if contacts.count > 48 { contacts.removeFirst(contacts.count - 48) }
        }
    }
}

// MARK: - Live readout derived from the real sensor managers

struct ARReadout {
    var now = Date()

    // Camera-boresight attitude (the rear camera looks along device −Z).
    var pitch = 0.0          // camera elevation above the horizon, degrees
    var roll = 0.0           // bank around the boresight, degrees (right-down positive)
    // Raw CoreMotion attitude (reference frame: xMagneticNorthZVertical), degrees.
    var attPitch = 0.0
    var attRoll = 0.0
    var attYaw = 0.0
    var motionLive = false

    var gyroAvailable = false
    var gyroX = 0.0, gyroY = 0.0, gyroZ = 0.0      // raw gyroscope, rad/s
    var gravX = 0.0, gravY = 0.0, gravZ = 0.0      // gravity unit vector, device frame
    var ax = 0.0, ay = 0.0, az = 0.0               // raw accelerometer, g
    var userAx = 0.0, userAy = 0.0, userAz = 0.0   // user acceleration, g
    var magAvailable = false
    var magX = 0.0, magY = 0.0, magZ = 0.0         // µT (calibrated when available)
    var magCalibrated = false                      // device-motion calibrated field in use
    var magBearing = 0.0                           // tilt-compensated bearing of horizontal B vs. forward
    var magAccuracyKey = "magaccuracy.unknown"

    // Compass
    var compassAvailable = false
    var headingValid = false
    var heading = 0.0            // true when available, else magnetic
    var magneticHeading = 0.0
    var isTrueHeading = false
    var headingAccuracy = -1.0

    // Geolocation
    var fixState: GeoFixState = .searching(since: nil, error: nil)
    var hasFix = false
    var lat = 0.0, lon = 0.0
    var altitude = 0.0           // above mean sea level
    var ellipsoidalAltitude = 0.0
    var hAcc = -1.0, vAcc = -1.0
    var speed = -1.0, speedAcc = -1.0
    var course = -1.0, courseAcc = -1.0
    var floor: Int?
    var simulated: Bool?
    var accessory: Bool?
    var fixCount = 0
    var reducedAccuracy = false

    // Barometer
    var baroAvailable = false
    var baroLive = false
    var pressureKPa = 0.0
    var relAltitude = 0.0
    var vSpeed = 0.0

    // System
    var battery: Float = -1
    var batteryState: UIDevice.BatteryState = .unknown
    var thermal: ProcessInfo.ThermalState = .nominal
    var lowPower = false
    var cores = 0
    var memoryBytes: UInt64 = 0
    var uptime: TimeInterval = 0

    // Memory-derived
    var peakG = 1.0
    var steadyFor: TimeInterval = 0
    var maxSpeed = 0.0

    init() {}

    @MainActor
    init(_ src: ARSources, memory: ARTelemetryMemory, now: Date,
         orientation: UIInterfaceOrientation = .portrait) {
        let m = src.motion, l = src.location, sys = src.system
        let deg = 180.0 / .pi
        self.now = now

        motionLive = m.isDeviceMotionAvailable && (m.gravX != 0 || m.gravY != 0 || m.gravZ != 0)
        attPitch = m.pitch * deg
        attRoll = m.roll * deg
        attYaw = m.yaw * deg
        gravX = m.gravX; gravY = m.gravY; gravZ = m.gravZ
        let gz = max(-1, min(1, m.gravZ))
        pitch = asin(gz) * deg
        // Bank is measured in the *screen* frame, so rotate gravity by the interface orientation.
        let sx: Double, sy: Double
        switch orientation {
        case .landscapeRight: sx = -m.gravY; sy = m.gravX
        case .landscapeLeft: sx = m.gravY; sy = -m.gravX
        case .portraitUpsideDown: sx = -m.gravX; sy = -m.gravY
        default: sx = m.gravX; sy = m.gravY
        }
        if (sx * sx + sy * sy) > 0.01 {
            roll = atan2(sx, -sy) * deg
        }

        gyroAvailable = m.isGyroscopeAvailable
        gyroX = m.gyroX; gyroY = m.gyroY; gyroZ = m.gyroZ
        ax = m.accX; ay = m.accY; az = m.accZ
        userAx = m.userAccX; userAy = m.userAccY; userAz = m.userAccZ
        magAvailable = m.isMagnetometerAvailable
        if m.calMagX != 0 || m.calMagY != 0 || m.calMagZ != 0 {
            magX = m.calMagX; magY = m.calMagY; magZ = m.calMagZ
            magCalibrated = m.calMagAccuracy != "magaccuracy.uncalibrated"
        } else {
            magX = m.magX; magY = m.magY; magZ = m.magZ
        }
        magAccuracyKey = m.calMagAccuracy

        compassAvailable = l.headingAvailable
        headingAccuracy = l.headingAccuracy
        magneticHeading = ARReadout.wrap360(l.magneticHeading)
        headingValid = compassAvailable && l.headingAccuracy >= 0
            && (l.magneticHeading != 0 || l.headingAccuracy != 0)
        isTrueHeading = headingValid && l.trueHeading >= 0 && (l.trueHeading != 0 || l.hasFix)
        heading = isTrueHeading ? ARReadout.wrap360(l.trueHeading) : magneticHeading

        fixState = l.fixState
        hasFix = l.hasFix
        lat = l.latitude; lon = l.longitude
        altitude = l.altitude
        ellipsoidalAltitude = l.ellipsoidalAltitude
        hAcc = l.horizontalAccuracy; vAcc = l.verticalAccuracy
        speed = l.speed; speedAcc = l.speedAccuracy
        course = l.course; courseAcc = l.courseAccuracy
        floor = l.floor
        simulated = l.isSimulatedBySoftware
        accessory = l.isProducedByAccessory
        fixCount = l.fixCount
        reducedAccuracy = l.locationAccuracy == .reducedAccuracy

        baroAvailable = m.isAltimeterAvailable
        pressureKPa = m.pressure
        baroLive = baroAvailable && m.pressure > 0
        relAltitude = m.relativeAltitude

        battery = sys.batteryLevel
        batteryState = sys.batteryState
        thermal = sys.thermalState
        lowPower = sys.isLowPowerModeEnabled
        cores = sys.activeProcessorCount
        memoryBytes = sys.physicalMemory
        uptime = sys.systemUptime

        magBearing = ARReadout.horizontalBearing(b: (magX, magY, magZ), g: (gravX, gravY, gravZ))
        memory.ingest(now: now, relAlt: relAltitude, baroLive: baroLive, pressure: pressureKPa,
                      gTotal: gTotal, gyroMag: gyroMag, motionLive: motionLive,
                      speed: speedValid ? speed : -1,
                      magBearing: magBearing, magStrength: magField,
                      magLive: magAvailable && magField > 0)
        vSpeed = memory.vSpeed
        peakG = memory.peakG
        maxSpeed = memory.maxSpeed
        steadyFor = memory.steadySince.map { now.timeIntervalSince($0) } ?? 0
    }

    // Validity
    var altitudeValid: Bool { hasFix && vAcc > 0 }
    var speedValid: Bool { hasFix && speed >= 0 }
    var courseValid: Bool { hasFix && course >= 0 }
    var isStale: Bool { if case .stale = fixState { return true }; return false }
    var fixLabel: String { fixState.hudLabel(now: now) }
    /// The label without the "FIX ·" in front, which every language writes its own way.
    var fixQuality: String {
        guard case .fix(let quality) = fixState else { return fixLabel }
        let key = "geo.fix.quality." + quality.rawValue
        return Translations.get(key, language: .current)
    }

    var velMs: Double { speedValid ? speed : 0 }
    var speedKmh: Double { velMs * 3.6 }
    var pressureHPa: Double { pressureKPa * 10 }

    var gTotal: Double { (ax * ax + ay * ay + az * az).squareRoot() }
    var gUser: Double { (userAx * userAx + userAy * userAy + userAz * userAz).squareRoot() }
    /// Lateral / longitudinal user-acceleration in the camera frame (forward = −Z).
    var gLat: Double { userAx }
    var gLon: Double { -userAz }
    var gyroMag: Double { (gyroX * gyroX + gyroY * gyroY + gyroZ * gyroZ).squareRoot() }
    var magField: Double { (magX * magX + magY * magY + magZ * magZ).squareRoot() }

    // Racing derivations — labelled as derived in the UI (no engine telemetry on iPhone).
    var rpm: Double { 900 + (min(speedKmh, 300) / 300) * 7100 }
    var gear: Int {
        switch speedKmh {
        case ..<1: return 0
        case ..<20: return 1
        case ..<45: return 2
        case ..<95: return 3
        case ..<150: return 4
        case ..<215: return 5
        default: return 6
        }
    }
    var throttle: Double { min(1, max(0, gLon) * 1.4) }
    var brake: Double { min(1, max(0, -gLon) * 1.6) }

    var cardinal: String { ARFmt.cardinal(heading) }

    var magAccuracyLabel: String {
        switch magAccuracyKey {
        case "magaccuracy.high": return L("HIGH")
        case "magaccuracy.medium": return L("MED")
        case "magaccuracy.low": return L("LOW")
        case "magaccuracy.uncalibrated": return L("UNCAL")
        default: return "--"
        }
    }

    var thermalLabel: String {
        switch thermal {
        case .nominal: return L("NOMINAL")
        case .fair: return L("FAIR")
        case .serious: return L("SERIOUS")
        case .critical: return L("CRITICAL")
        @unknown default: return "--"
        }
    }

    var thermalColor: Color {
        switch thermal {
        case .nominal: return ARTheme.green
        case .fair: return ARTheme.yellow
        case .serious: return ARTheme.amber
        default: return ARTheme.red
        }
    }

    var batteryLabel: String {
        battery < 0 ? "--" : "\(Int((Double(battery) * 100).rounded()))%"
    }

    var batteryStateLabel: String {
        switch batteryState {
        case .charging: return L("CHARGING")
        case .full: return L("FULL")
        case .unplugged: return L("ON BATTERY")
        default: return L("UNKNOWN")
        }
    }

    var sourceLabel: String {
        if simulated == true { return L("SIMULATED") }
        if accessory == true { return L("ACCESSORY") }
        if simulated == nil && accessory == nil { return "--" }
        return L("DEVICE")
    }

    static func wrap360(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = v.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Rotation rate about the local vertical, °/s, right-turn positive (any posture).
    var turnRate: Double { (gyroX * gravX + gyroY * gravY + gyroZ * gravZ) * 180 / .pi }

    /// Tilt-compensated bearing (degrees, clockwise) of the horizontal component of `b`
    /// relative to the device's horizontal "forward": the camera boresight (−Z) when the
    /// phone is held up, otherwise the top edge (+Y). Screen-plane fallback without gravity.
    static func horizontalBearing(b: (Double, Double, Double), g: (Double, Double, Double)) -> Double {
        let gn = (g.0 * g.0 + g.1 * g.1 + g.2 * g.2).squareRoot()
        guard gn > 0.1 else { return wrap360(atan2(b.0, b.1) * 180 / .pi) }
        let u = (-g.0 / gn, -g.1 / gn, -g.2 / gn)   // up
        func dot(_ a: (Double, Double, Double), _ c: (Double, Double, Double)) -> Double {
            a.0 * c.0 + a.1 * c.1 + a.2 * c.2
        }
        func flat(_ v: (Double, Double, Double)) -> (Double, Double, Double) {
            let k = dot(v, u)
            return (v.0 - k * u.0, v.1 - k * u.1, v.2 - k * u.2)
        }
        var f = flat((0, 0, -1))
        if dot(f, f) < 0.25 { f = flat((0, 1, 0)) }
        let fn = dot(f, f).squareRoot()
        guard fn > 0.01 else { return 0 }
        f = (f.0 / fn, f.1 / fn, f.2 / fn)
        let right = (f.1 * u.2 - f.2 * u.1, f.2 * u.0 - f.0 * u.2, f.0 * u.1 - f.1 * u.0)   // f × up
        let bh = flat(b)
        return wrap360(atan2(dot(bh, right), dot(bh, f)) * 180 / .pi)
    }

    /// Signed smallest difference a − b in degrees (−180…180).
    static func angleDiff(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

// MARK: - Formatting helpers (invalid → "--")

enum ARFmt {
    static func lat(_ v: Double) -> String { String(format: "%.5f° ", abs(v)) + (v >= 0 ? "N" : "S") }
    static func lon(_ v: Double) -> String { String(format: "%.5f° ", abs(v)) + (v >= 0 ? "E" : "W") }

    static func dms(_ v: Double, pos: String, neg: String) -> String {
        let a = abs(v)
        let d = Int(a)
        let mFull = (a - Double(d)) * 60
        let m = Int(mFull)
        let s = (mFull - Double(m)) * 60
        return String(format: "%d°%02d′%04.1f″ ", d, m, s) + (v >= 0 ? pos : neg)
    }

    /// A position accuracy in metres, printed in the unit system in use.
    static func acc(_ v: Double) -> String {
        v >= 0 && v.isFinite ? SOU.accuracy(v, .length, digits: 0) : "--"
    }

    static func heading(_ v: Double) -> String { String(format: "%03d°", Int(v.rounded()) % 360) }

    static func signed(_ v: Double, _ digits: Int = 1) -> String {
        String(format: "%+.\(digits)f", v)
    }

    static func cardinal(_ h: Double) -> String {
        let names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                     "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let i = Int((ARReadout.wrap360(h) / 22.5).rounded()) % 16
        return names[i]
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        if s >= 86400 { return "\(s / 86400)d \((s / 3600) % 24)h" }
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

// MARK: - Camera backdrop (own capture session — CameraSensorManager only probes capabilities)

final class ARCameraController: ObservableObject {
    enum Status { case idle, live, denied, unavailable }
    @Published var status: Status = .idle

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.1moby.allsensors.ar.camera")
    private var configured = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                granted ? self?.configureAndRun() : self?.publish(.denied)
            }
        default:
            publish(.denied)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func publish(_ s: Status) {
        DispatchQueue.main.async { [weak self] in self?.status = s }
    }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .high
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(for: .video)
                guard let device,
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input) else {
                    self.session.commitConfiguration()
                    self.publish(.unavailable)
                    return
                }
                self.session.addInput(input)
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            self.publish(.live)
        }
    }
}

struct ARCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer?.session = session
        view.previewLayer?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    }
}

// MARK: - Display context + registry

/// Everything a display needs for one frame.
struct ARContext {
    let r: ARReadout
    let memory: ARTelemetryMemory
    let elapsed: TimeInterval
    /// Decorative animation clock — frozen at 0 when Reduce Motion is on.
    let anim: Double
    let reduceMotion: Bool
    let clock: String
    let camLabel: String
    let camLive: Bool
    let size: CGSize
    let accent: Color

    /// Type/stroke scale relative to a ~390 × 560 pt iPhone content area.
    var s: CGFloat {
        let k = min(size.width / 370, size.height / 520)
        return max(0.82, min(1.55, k))
    }
}

struct ARDisplay: Identifiable {
    let id: String
    let title: String
    let accent: Color
    let build: (ARContext) -> AnyView
}

enum ARDisplayRegistry {
    static var all: [ARDisplay] { [
        ARDisplay(id: "cockpit", title: L("SPACECRAFT COCKPIT"), accent: ARTheme.magenta) {
            AnyView(ARSpacecraftDashboard(ctx: $0))
        },
        ARDisplay(id: "racing", title: L("RACING TELEMETRY"), accent: ARTheme.red) {
            AnyView(ARRacingDashboard(ctx: $0))
        },
        ARDisplay(id: "headsup", title: L("AR / VR HEADS-UP"), accent: ARTheme.purple) {
            AnyView(ARHeadsUpDashboard(ctx: $0))
        },
        ARDisplay(id: "warp", title: L("WARP HELM"), accent: ARTheme.cyan) {
            AnyView(ARWarpHelmDisplay(ctx: $0))
        },
        ARDisplay(id: "orbit", title: L("ORBITAL NAV RING"), accent: ARTheme.ice) {
            AnyView(AROrbitalRingDisplay(ctx: $0))
        },
        ARDisplay(id: "fighter", title: L("FIGHTER TARGETING"), accent: ARTheme.green) {
            AnyView(ARFighterDisplay(ctx: $0))
        },
        ARDisplay(id: "sonar", title: L("MAGNETIC SONAR"), accent: ARTheme.hex(0x2DFFC4)) {
            AnyView(ARSonarDisplay(ctx: $0))
        },
        ARDisplay(id: "lander", title: L("LANDER DESCENT"), accent: ARTheme.amber) {
            AnyView(ARLanderDisplay(ctx: $0))
        },
        ARDisplay(id: "exosuit", title: L("EXOSUIT SYSTEMS"), accent: ARTheme.yellow) {
            AnyView(ARExosuitDisplay(ctx: $0))
        },
        ARDisplay(id: "astro", title: L("DEEP-SPACE ASTROGATION"), accent: ARTheme.hex(0x8C9EFF)) {
            AnyView(ARAstrogationDisplay(ctx: $0))
        },
    ] }
}

// MARK: - Shared HUD primitives

/// Status bar atom: glowing dot + label.
struct ARLiveDot: View {
    var color: Color
    var label: String
    var size: CGFloat = 6

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .shadow(color: color, radius: 4)
            Text(label)
                .font(ARTheme.mono(10, .semibold))
                .tracking(ScreenText.spacing(1.2))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

/// Movie-cockpit corner brackets.
struct ARCornerBrackets: Shape {
    var length: CGFloat = 10
    func path(in rect: CGRect) -> Path {
        let l = min(length, rect.width * 0.3, rect.height * 0.3)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

/// Translucent glass panel with bracket corners; fill alpha follows the HUD opacity.
struct ARPanel: ViewModifier {
    var border: Double = 0.22
    var accent: Color = ARTheme.purple
    var corners: Bool = true
    @Environment(\.arHudOpacity) private var hud

    func body(content: Content) -> some View {
        content
            .background(ARTheme.panelFill(hud), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(accent.opacity(border), lineWidth: 1)
            )
            .overlay {
                if corners {
                    ARCornerBrackets()
                        .stroke(accent.opacity(0.85), lineWidth: 1.5)
                        .shadow(color: accent.opacity(0.6), radius: 3)
                        .allowsHitTesting(false)
                }
            }            .soReactive()
    }
}

extension View {
    func arPanel(_ border: Double = 0.22, accent: Color = ARTheme.purple, corners: Bool = true) -> some View {
        modifier(ARPanel(border: border, accent: accent, corners: corners))
    }
    func arLabel(_ size: CGFloat = 10) -> some View {
        font(ARTheme.mono(size, .semibold))
            .tracking(ScreenText.spacing(1.6))
            .foregroundStyle(ARTheme.textMid)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// Labelled value cell used in data grids.
struct ARDataCell: View {
    var label: String
    var value: String
    var tint: Color = ARTheme.valueCy
    var accent: Color = ARTheme.purple
    var s: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).arLabel(9 * s)
            Text(value)
                .font(ARTheme.mono(13 * s, .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .soReadout(0.8)
        }
        .padding(.horizontal, 8 * s).padding(.vertical, 6 * s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .arPanel(0.2, accent: accent, corners: false)
    }
}

struct ARSectionTitle: View {
    var title: String
    var trailing: String
    var accent: Color
    var s: CGFloat = 1

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(ARTheme.display(13 * s, .bold)).tracking(ScreenText.spacing(3.5))
                .foregroundStyle(accent)
                .shadow(color: accent.opacity(0.6), radius: 5)
                .lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 6)
            Text(trailing).font(ARTheme.mono(11 * s)).foregroundStyle(ARTheme.textMid)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

/// Clock · camera · GPS state header row shared by displays.
struct ARStatusRow: View {
    let ctx: ARContext
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            Text(ctx.clock).font(ARTheme.mono(12 * ctx.s, .semibold)).foregroundStyle(ARTheme.textSoft)
            if let trailing {
                Text(trailing).font(ARTheme.mono(10 * ctx.s)).foregroundStyle(ARTheme.textMid)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 4)
            ARLiveDot(color: ctx.camLive ? ARTheme.green : ARTheme.amber, label: ctx.camLabel)
            ARLiveDot(color: ARGeoStyle.color(ctx.r.fixState),
                      label: ctx.r.fixState.isFix ? L("GPS") : (ctx.r.isStale ? L("STALE") : L("NO FIX")))
        }
    }
}

enum ARGeoStyle {
    static func color(_ s: GeoFixState) -> Color {
        switch s {
        case .fix(let q):
            switch q {
            case .excellent, .good: return ARTheme.green
            case .fair: return ARTheme.yellow
            case .poor: return ARTheme.amber
            }
        case .stale: return ARTheme.yellow
        case .searching, .notDetermined: return ARTheme.amber
        case .denied, .restricted, .servicesOff: return ARTheme.red
        }
    }
}

/// Animated "ACQUIRING…" state with elapsed seconds + the reason.
struct ARAcquiringView: View {
    let r: ARReadout
    var anim: Double
    var accent: Color = ARTheme.amber
    var s: CGFloat = 1
    var compact = false

    var body: some View {
        let color = ARGeoStyle.color(r.fixState)
        let dots = String(repeating: "·", count: Int(anim * 2.5) % 4)
        HStack(spacing: 10 * s) {
            Canvas { g, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let rad = min(size.width, size.height) / 2 - 1.5
                g.stroke(Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)),
                         with: .color(color.opacity(0.3)), lineWidth: 1)
                g.stroke(Path(ellipseIn: CGRect(x: c.x - rad * 0.5, y: c.y - rad * 0.5, width: rad, height: rad)),
                         with: .color(color.opacity(0.25)), lineWidth: 1)
                let a0 = anim * 4.0
                var arc = Path()
                arc.addArc(center: c, radius: rad, startAngle: .radians(a0),
                           endAngle: .radians(a0 + 1.6), clockwise: false)
                g.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                var sweep = Path()
                sweep.move(to: c)
                sweep.addLine(to: CGPoint(x: c.x + rad * cos(-a0 * 0.7), y: c.y + rad * sin(-a0 * 0.7)))
                g.stroke(sweep, with: .color(color.opacity(0.7)), lineWidth: 1)
            }
            .frame(width: (compact ? 22 : 34) * s, height: (compact ? 22 : 34) * s)

            VStack(alignment: .leading, spacing: 2) {
                Text(r.fixLabel + (r.fixState.isFix ? "" : " " + dots))
                    .font(ARTheme.mono((compact ? 11 : 13) * s, .bold))
                    .foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(r.fixState.detail)
                    .font(ARTheme.mono((compact ? 9 : 10) * s, .regular))
                    .foregroundStyle(ARTheme.textSoft)
                    .lineLimit(compact ? 1 : 2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ARDatum: Identifiable {
    var id: String { label }
    let label: String
    let value: String
    var tint: Color = ARTheme.valueCy
}

enum ARGeoItems {
    /// Full geolocation set, most important first. Invalid values render "--".
    static func all(_ r: ARReadout) -> [ARDatum] {
        let speedAcc: String = r.speedAcc >= 0 ? " ±" + SOU.value(r.speedAcc, .speed, delta: true) : ""
        var items: [ARDatum] = [
            ARDatum(label: L("LAT"), value: ARFmt.lat(r.lat)),
            ARDatum(label: L("LON"), value: ARFmt.lon(r.lon)),
            ARDatum(label: L("ALT MSL"), value: r.altitudeValid ? SOU.text(r.altitude, .length, digits: 0) : "--"),
            ARDatum(label: L("H-ACC"), value: ARFmt.acc(r.hAcc), tint: ARGeoStyle.color(r.fixState)),
            ARDatum(label: L("V-ACC"), value: r.vAcc > 0 ? ARFmt.acc(r.vAcc) : "--"),
            ARDatum(label: L("ELLIPSOID"), value: r.altitudeValid ? SOU.text(r.ellipsoidalAltitude, .length, digits: 0) : "--"),
            ARDatum(label: L("SPEED"), value: r.speedValid ? SOU.text(r.speed, .speed) + speedAcc : "--"),
            ARDatum(label: L("COURSE"), value: r.courseValid
                    ? ARFmt.heading(r.course) + (r.courseAcc >= 0 ? String(format: " ±%.0f°", r.courseAcc) : "")
                    : "--"),
            ARDatum(label: L("FLOOR"), value: r.floor.map { "L\($0)" } ?? "--"),
            ARDatum(label: L("SOURCE"), value: r.sourceLabel,
                    tint: r.simulated == true ? ARTheme.amber : ARTheme.valueCy),
            ARDatum(label: L("QUALITY"), value: r.fixQuality
                    + (r.reducedAccuracy ? L(" · APPROX") : ""),
                    tint: ARGeoStyle.color(r.fixState)),
            ARDatum(label: L("FIXES"), value: "\(r.fixCount)"),
        ]
        if r.reducedAccuracy {
            items[3] = ARDatum(label: L("H-ACC"), value: L("\(ARFmt.acc(r.hAcc)) APPROX"), tint: ARTheme.amber)
        }
        return items
    }
}

/// Geolocation block: acquiring state when there's no fix, otherwise a data grid.
struct ARGeoBlock: View {
    let r: ARReadout
    var anim: Double
    var accent: Color
    var s: CGFloat = 1
    var columns = 3
    var maxRows = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * s) {
            HStack {
                Text(L("◈ GEOLOCATION")).arLabel(9 * s)
                Spacer()
                Text(r.fixLabel).font(ARTheme.mono(9 * s, .bold))
                    .foregroundStyle(ARGeoStyle.color(r.fixState))
            }
            if r.hasFix {
                let items = Array(ARGeoItems.all(r).prefix(columns * maxRows))
                let rows = stride(from: 0, to: items.count, by: columns).map {
                    Array(items[$0..<min($0 + columns, items.count)])
                }
                ForEach(rows.indices, id: \.self) { i in
                    HStack(spacing: 6 * s) {
                        ForEach(rows[i]) { d in
                            ARDataCell(label: d.label, value: d.value, tint: d.tint, accent: accent, s: s)
                        }
                    }
                }
            } else {
                ARAcquiringView(r: r, anim: anim, s: s)
                    .padding(10 * s)
                    .arPanel(0.25, accent: ARGeoStyle.color(r.fixState))
            }
        }
    }
}

/// Scrolling compass tape — fixed centre, ticks every 5°, labels every 30°.
struct ARCompassTape: View {
    var heading: Double
    var span: Double = 120
    var accent: Color = ARTheme.magenta
    var markers: [(deg: Double, color: Color)] = []

    var body: some View {
        Canvas { ctx, size in
            let pxPerDeg = size.width / span
            let start = heading - span / 2
            let end = heading + span / 2
            var d = (start / 5).rounded(.up) * 5
            while d <= end {
                let x = (d - start) * pxPerDeg
                let deg = ((Int(d.rounded()) % 360) + 360) % 360
                let major = deg % 30 == 0
                let cardinal = deg % 90 == 0
                let tickH: CGFloat = major ? size.height * 0.45 : size.height * 0.22
                var line = Path()
                line.move(to: CGPoint(x: x, y: size.height))
                line.addLine(to: CGPoint(x: x, y: size.height - tickH))
                ctx.stroke(line,
                           with: .color(cardinal ? accent : ARTheme.textHi.opacity(0.4)),
                           lineWidth: 1)
                if major {
                    let label = ["N", "E", "S", "W"][((deg / 90) % 4 + 4) % 4]
                    let text = cardinal ? label : "\(deg)"
                    ctx.draw(Text(text)
                                .font(ARTheme.mono(cardinal ? 10 : 9, cardinal ? .bold : .regular))
                                .foregroundColor(cardinal ? accent : ARTheme.textMid),
                             at: CGPoint(x: x, y: size.height * 0.22))
                }
                d += 5
            }
            for m in markers {
                let delta = ARReadout.angleDiff(m.deg, heading)
                guard abs(delta) < span / 2 else { continue }
                let x = size.width / 2 + delta * pxPerDeg
                var tri = Path()
                tri.move(to: CGPoint(x: x, y: size.height - 1))
                tri.addLine(to: CGPoint(x: x - 4, y: size.height - 8))
                tri.addLine(to: CGPoint(x: x + 4, y: size.height - 8))
                tri.closeSubpath()
                ctx.fill(tri, with: .color(m.color))
            }
        }
        .overlay(alignment: .top) { ARTopMarker(color: accent) }
    }
}

struct ARTopMarker: View {
    var color: Color = ARTheme.magenta
    var body: some View {
        ARTriangle()
            .fill(color)
            .frame(width: 10, height: 7)
            .shadow(color: color, radius: 3)
    }
}

struct ARTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// Small attitude ball (camera boresight elevation + bank), Canvas-drawn.
struct ARAttitudeBall: View {
    var pitch: Double
    var roll: Double
    var accent: Color = ARTheme.magenta

    var body: some View {
        Canvas { g, size in
            let d = min(size.width, size.height)
            let rad = d / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let disk = Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: d, height: d))
            var inner = g
            inner.clip(to: disk)
            inner.translateBy(x: c.x, y: c.y)
            inner.rotate(by: .degrees(-roll))
            let off = CGFloat(max(-90, min(90, pitch))) * rad / 45
            inner.fill(Path(CGRect(x: -d, y: -d * 3 + off, width: d * 2, height: d * 3)),
                       with: .color(ARTheme.hex(0x3A1A78, 0.85)))
            inner.fill(Path(CGRect(x: -d, y: off, width: d * 2, height: d * 3)),
                       with: .color(ARTheme.hex(0x160822, 0.9)))
            var hz = Path()
            hz.move(to: CGPoint(x: -d, y: off)); hz.addLine(to: CGPoint(x: d, y: off))
            inner.stroke(hz, with: .color(accent), lineWidth: 1.5)
            for p in [-20.0, -10.0, 10.0, 20.0] {
                let y = off - CGFloat(p) * rad / 45
                let w = rad * (abs(p) == 20 ? 0.5 : 0.3)
                var rung = Path()
                rung.move(to: CGPoint(x: -w, y: y)); rung.addLine(to: CGPoint(x: w, y: y))
                inner.stroke(rung, with: .color(ARTheme.textHi.opacity(0.5)), lineWidth: 0.8)
            }
            g.stroke(disk, with: .color(accent.opacity(0.6)), lineWidth: 1)
            var plane = Path()
            plane.move(to: CGPoint(x: c.x - rad * 0.55, y: c.y))
            plane.addLine(to: CGPoint(x: c.x - rad * 0.18, y: c.y))
            plane.addLine(to: CGPoint(x: c.x, y: c.y + rad * 0.14))
            plane.addLine(to: CGPoint(x: c.x + rad * 0.18, y: c.y))
            plane.addLine(to: CGPoint(x: c.x + rad * 0.55, y: c.y))
            g.stroke(plane, with: .color(ARTheme.yellow), lineWidth: 1.8)
        }
    }
}

// MARK: - Shared bottom instrument strip (all displays)

/// Always-visible gyro / attitude / compass / GPS-state strip at the bottom of every display.
struct ARInstrumentStrip: View {
    let r: ARReadout
    let accent: Color
    var anim: Double
    var s: CGFloat = 1

    var body: some View {
        VStack(spacing: 6 * s) {
            compassRow
            HStack(spacing: 6 * s) {
                attitudeCell
                gyroCell
                    .soUnitReading(.rotation, value: r.gyroAvailable ? r.gyroMag : nil, digits: 0)
            }
            .frame(height: 58 * s)
            geoLine
                .soUnitReading(.speed, value: r.speedValid ? r.speed : nil)
        }
        .padding(8 * s)
        .arPanel(0.35, accent: accent)
    }

    // Compass: heading box · tape · true/mag + accuracy
    private var compassRow: some View {
        HStack(spacing: 6 * s) {
            VStack(spacing: 0) {
                Text(r.headingValid ? ARFmt.heading(r.heading) : "---°")
                    .font(ARTheme.display(17 * s, .bold))
                    .foregroundStyle(ARTheme.textHi)
                    .shadow(color: accent.opacity(0.7), radius: 5)
                Text(r.headingValid ? r.cardinal : L("HDG"))
                    .font(ARTheme.mono(9 * s, .bold)).foregroundStyle(accent)
            }
            .frame(width: 58 * s)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(r.headingValid
                                ? L("Heading \(Int(r.heading)) degrees \(r.isTrueHeading ? L("true") : L("magnetic"))")
                                : L("Heading unavailable"))

            ZStack {
                ARCompassTape(heading: r.headingValid ? r.heading : 0, span: 110, accent: accent,
                              markers: r.courseValid ? [(r.course, ARTheme.cyan)] : [])
                    .opacity(r.headingValid ? 1 : 0.25)
                if !r.headingValid {
                    Text(r.compassAvailable ? L("COMPASS CALIBRATING…") : L("NO COMPASS ON THIS DEVICE"))
                        .font(ARTheme.mono(9 * s, .bold)).foregroundStyle(ARTheme.amber)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(ARTheme.deepBg.opacity(0.7), in: Capsule())
                }
            }
            .frame(height: 28 * s)
            .clipped()

            VStack(alignment: .trailing, spacing: 1) {
                Text(r.headingValid ? (r.isTrueHeading ? L("TRUE") : L("MAG")) : "--")
                    .font(ARTheme.mono(9 * s, .bold))
                    .foregroundStyle(r.isTrueHeading ? ARTheme.green : ARTheme.amber)
                Text(r.headingValid && r.headingAccuracy >= 0 ? String(format: "±%.0f°", r.headingAccuracy) : "±--")
                    .font(ARTheme.mono(9 * s)).foregroundStyle(ARTheme.textSoft)
                Text(r.headingValid ? "M " + ARFmt.heading(r.magneticHeading) : "M ---")
                    .font(ARTheme.mono(9 * s)).foregroundStyle(ARTheme.textMid)
            }
            .frame(width: 50 * s, alignment: .trailing)
        }
    }

    private var attitudeCell: some View {
        HStack(spacing: 6 * s) {
            ARAttitudeBall(pitch: r.pitch, roll: r.roll, accent: accent)
                .frame(width: 52 * s, height: 52 * s)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("DEVICE P/R/Y")).arLabel(8 * s)
                if r.motionLive {
                    attLine("P", r.attPitch)
                    attLine("R", r.attRoll)
                    attLine("Y", r.attYaw)
                } else {
                    Text(L("NO MOTION\nDATA")).font(ARTheme.mono(9 * s, .bold)).foregroundStyle(ARTheme.amber)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(attitudeSpoken)
    }

    private var attitudeSpoken: String {
        let pitch = SOU.text(r.attPitch, .angle, digits: 0)
        let roll = SOU.text(r.attRoll, .angle, digits: 0)
        let yaw = SOU.text(r.attYaw, .angle, digits: 0)
        return L("Attitude pitch \(pitch), roll \(roll), yaw \(yaw)")
    }

    private func attLine(_ axis: String, _ v: Double) -> some View {
        // Zero-padded to six characters in degrees ("+012.3") and in radians ("+0.215").
        let unit = SOU.unit(.angle)
        let number = String(format: "%+06.\(max(0, 1 + unit.digits))f", unit.convert(v))
        let value = unit.symbol == "°" ? number + unit.symbol : number + " " + unit.symbol
        return HStack(spacing: 4) {
            Text(axis).font(ARTheme.mono(9 * s, .bold)).foregroundStyle(accent)
            Text(value).font(ARTheme.mono(10 * s)).foregroundStyle(ARTheme.valueCy)
                .soReadout(0.6)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private var gyroCell: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(L("GYRO \(SOU.symbol(.rotation))")).arLabel(8 * s)
                Spacer(minLength: 2)
                Text(r.gyroAvailable ? "|ω| " + SOU.value(r.gyroMag, .rotation, digits: 0) : "N/A")
                    .font(ARTheme.mono(8 * s, .bold)).foregroundStyle(accent)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .soReadout(0.6)
            }
            Canvas { g, size in
                let rows: [(String, Double, Color)] = [("X", r.gyroX, ARTheme.red),
                                                       ("Y", r.gyroY, ARTheme.green),
                                                       ("Z", r.gyroZ, ARTheme.cyan)]
                let rowH = size.height / 3
                let labelW: CGFloat = 10
                let valueW: CGFloat = size.width * 0.34
                let barW = size.width - labelW - valueW - 6
                for (i, row) in rows.enumerated() {
                    let y = rowH * (CGFloat(i) + 0.5)
                    g.draw(Text(row.0).font(ARTheme.mono(9 * s, .bold)).foregroundColor(row.2),
                           at: CGPoint(x: labelW / 2, y: y))
                    let x0 = labelW + 3
                    let mid = x0 + barW / 2
                    g.fill(Path(CGRect(x: x0, y: y - 2, width: barW, height: 4)),
                           with: .color(ARTheme.purple.opacity(0.18)))
                    g.fill(Path(CGRect(x: mid - 0.5, y: y - 4, width: 1, height: 8)),
                           with: .color(ARTheme.textMid))
                    // Signed sqrt scale so small rates are visible, full scale ±4 rad/s.
                    let v = max(-4, min(4, row.1))
                    let frac = (abs(v) / 4).squareRoot() * (v < 0 ? -1 : 1)
                    let w = CGFloat(frac) * barW / 2
                    g.fill(Path(CGRect(x: min(mid, mid + w), y: y - 2, width: abs(w), height: 4)),
                           with: .color(row.2))
                    g.draw(Text(SOU.value(row.1, .rotation, digits: 0, signed: true))
                                .font(ARTheme.mono(9 * s)).foregroundColor(ARTheme.valueCy),
                           at: CGPoint(x: size.width - valueW / 2, y: y))
                }
            }
            .opacity(r.gyroAvailable ? 1 : 0.3)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gyroSpoken)
    }

    private var gyroSpoken: String {
        let x = SOU.value(r.gyroX, .rotation, digits: 0, signed: true)
        let y = SOU.value(r.gyroY, .rotation, digits: 0, signed: true)
        let z = SOU.text(r.gyroZ, .rotation, digits: 0, signed: true)
        return L("Gyroscope x \(x), y \(y), z \(z)")
    }

    private var geoLine: some View {
        let color = ARGeoStyle.color(r.fixState)
        let pulse = r.fixState.isFix ? 1.0 : (0.45 + 0.55 * abs(sin(anim * 3)))
        let detail: String
        if r.hasFix {
            var parts = [ARFmt.acc(r.hAcc)]
            if r.altitudeValid { parts.append(L("\(SOU.text(r.altitude, .length, digits: 0)) MSL")) }
            if r.speedValid { parts.append(SOU.text(r.speed, .speed)) }
            if r.baroLive { parts.append(SOU.text(r.pressureKPa, .pressure)) }
            detail = parts.joined(separator: " · ")
        } else {
            detail = r.fixState.detail
        }
        let line = Text(detail)
            .font(ARTheme.mono(9 * s)).foregroundStyle(ARTheme.textSoft)
            .lineLimit(1).minimumScaleFactor(0.75)
        return HStack(spacing: 6 * s) {
            Circle().fill(color).frame(width: 6 * s, height: 6 * s)
                .shadow(color: color, radius: 4).opacity(pulse)
            Text(r.fixLabel)
                .font(ARTheme.mono(9 * s, .bold)).foregroundStyle(color)
                .lineLimit(1).fixedSize()
            // Without a fix the line is the reason text, which has no unit to fold.
            if r.hasFix { line.soReadout(0.6) } else { line }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Artificial-horizon attitude disk (camera elevation + bank).
struct ARArtificialHorizon: View {
    var pitch: Double
    var roll: Double
    var diameter: CGFloat = 200
    var accent: Color = ARTheme.magenta

    var body: some View {
        let pxPerDeg = diameter / 50
        ZStack {
            ZStack {
                VStack(spacing: 0) {
                    LinearGradient(colors: [ARTheme.hex(0x5A23A3, 0.85), ARTheme.hex(0x7B2FD1, 0.85)],
                                   startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: [ARTheme.hex(0x1C0A32, 0.9), ARTheme.hex(0x0A0414, 0.9)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .center) {
                    Rectangle()
                        .fill(accent)
                        .frame(height: 2)
                        .shadow(color: accent, radius: 6)
                }
                .overlay(alignment: .center) {
                    ZStack {
                        ForEach([-30, -20, -10, 10, 20, 30], id: \.self) { p in
                            HStack(spacing: 4) {
                                Rectangle().fill(ARTheme.textHi.opacity(0.55))
                                    .frame(width: p % 20 == 0 ? diameter * 0.28 : diameter * 0.16, height: 1)
                                Text("\(abs(p))").font(ARTheme.mono(diameter * 0.045)).foregroundStyle(ARTheme.textHi.opacity(0.6))
                            }
                            .offset(y: CGFloat(-p) * pxPerDeg)
                        }
                    }
                }
                .frame(width: diameter * 1.9, height: diameter * 4)
                .offset(y: CGFloat(max(-90, min(90, pitch))) * pxPerDeg)
                .rotationEffect(.degrees(-roll))
            }
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())

            // Bank scale ticks.
            Canvas { g, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let rad = size.width / 2 - 2
                for a in [-60.0, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60] {
                    let ang = Angle.degrees(a - 90).radians
                    let len: CGFloat = a.truncatingRemainder(dividingBy: 30) == 0 ? 9 : 5
                    var t = Path()
                    t.move(to: CGPoint(x: c.x + rad * cos(ang), y: c.y + rad * sin(ang)))
                    t.addLine(to: CGPoint(x: c.x + (rad - len) * cos(ang), y: c.y + (rad - len) * sin(ang)))
                    g.stroke(t, with: .color(ARTheme.textHi.opacity(0.7)), lineWidth: 1.2)
                }
            }
            .frame(width: diameter, height: diameter)

            HStack(spacing: diameter * 0.045) {
                Rectangle().fill(ARTheme.yellow).frame(width: diameter * 0.12, height: 3)
                Circle().stroke(ARTheme.yellow, lineWidth: 2).frame(width: 9, height: 9)
                Rectangle().fill(ARTheme.yellow).frame(width: diameter * 0.12, height: 3)
            }
            .shadow(color: ARTheme.yellow, radius: 4)
        }
        .frame(width: diameter, height: diameter)
        .overlay(Circle().strokeBorder(ARTheme.purple.opacity(0.45), lineWidth: 2))
        .overlay(alignment: .top) {
            ARTopMarker(color: accent).padding(.top, 3)
                .rotationEffect(.degrees(-roll), anchor: UnitPoint(x: 0.5, y: diameter / 2 / 10))
        }
        .shadow(color: ARTheme.purple.opacity(0.35), radius: 15)
        .accessibilityElement()
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        let elevation = SOU.text(pitch, .angle, digits: 0)
        let bank = SOU.text(roll, .angle, digits: 0)
        return L("Artificial horizon, elevation \(elevation), bank \(bank)")
    }
}

/// 270° gauge with needle + redline ticks. `speed` and `maxSpeed` are km/h: the dial
/// is laid out in km/h and only its printed numbers follow the unit system.
struct ARSpeedGauge: View {
    /// km/h.
    var speed: Double
    /// Metric full scale in km/h. Other systems use a round full scale near it.
    var maxSpeed: Double = 300
    var diameter: CGFloat = 240
    var accent: Color = ARTheme.magenta
    var valid = true

    /// Full scale in the unit in use: 300 km/h, 200 mph, 100 m/s.
    static func fullScale(_ maxKmh: Double, in system: SOUnitSystem = SOU.system) -> Double {
        let raw = SOU.converted(maxKmh / 3.6, .speed, in: system)
        let step = SOU.step(maxKmh / 3.6 / 5, .speed, in: system)
        // The tolerance keeps 300.0000001 km/h (from the m/s round trip) at 300.
        return (raw / step - 1e-6).rounded(.up) * step
    }

    var body: some View {
        // Needle and labels both use the unit in use, so they always agree.
        let top = Self.fullScale(maxSpeed)
        let shown = SOU.converted(speed / 3.6, .speed)
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2 - 18
            let sweep = 270.0
            let frac = valid && top > 0 ? min(max(shown / top, 0), 1) : 0
            let lw = max(5, size.width * 0.036)

            ctx.stroke(arc(center: c, radius: r, start: 135, sweep: sweep),
                       with: .color(ARTheme.purple.opacity(0.16)),
                       style: StrokeStyle(lineWidth: lw, lineCap: .round))
            if frac > 0 {
                ctx.stroke(arc(center: c, radius: r, start: 135, sweep: sweep * frac),
                           with: .color(accent),
                           style: StrokeStyle(lineWidth: lw, lineCap: .round))
            }

            for i in 0...10 {
                let a = Angle.degrees(135 + Double(i) * 27).radians
                let big = i % 2 == 0
                let r1 = r + 6
                let r2 = r + (big ? -8 : -3)
                var tick = Path()
                tick.move(to: CGPoint(x: c.x + r1 * cos(a), y: c.y + r1 * sin(a)))
                tick.addLine(to: CGPoint(x: c.x + r2 * cos(a), y: c.y + r2 * sin(a)))
                ctx.stroke(tick,
                           with: .color(i >= 9 ? ARTheme.red : ARTheme.textHi.opacity(0.55)),
                           lineWidth: big ? 2.5 : 1.5)
                if big {
                    let lr = r - 22
                    let mark = SOU.tick(top / 10 * Double(i), step: top / 5)
                    ctx.draw(Text(mark).font(ARTheme.mono(9)).foregroundColor(ARTheme.textMid),
                             at: CGPoint(x: c.x + lr * cos(a), y: c.y + lr * sin(a)))
                }
            }

            if valid {
                let na = Angle.degrees(135 + frac * sweep).radians
                var needle = Path()
                needle.move(to: c)
                needle.addLine(to: CGPoint(x: c.x + (r - 14) * cos(na), y: c.y + (r - 14) * sin(na)))
                ctx.stroke(needle, with: .color(ARTheme.yellow),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)),
                     with: .color(ARTheme.hex(0x1A0A2E)))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)),
                       with: .color(ARTheme.yellow), lineWidth: 2)
        }
        .frame(width: diameter, height: diameter)
    }

    private func arc(center: CGPoint, radius: CGFloat, start: Double, sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: center, radius: radius,
                 startAngle: .degrees(start), endAngle: .degrees(start + sweep),
                 clockwise: false)
        return p
    }
}

/// Vertical sliding tape (SPD / ALT). The reading is converted to the unit in use
/// first, and the rows sit on a round step of that unit (`SOU.step`), so the
/// centre row and the labels always agree.
struct ARVerticalTape: View {
    /// The reading in the quantity's passed-in unit (m/s, m).
    var value: Double
    /// The metric row step in the passed-in unit.
    var step: Double
    var quantity: SOQuantity
    /// A difference (relative altitude): scaled but not offset.
    var delta = false
    var signed = false
    var rowH: CGFloat = 22
    var accent: Color = ARTheme.magenta

    var body: some View {
        let shown = SOU.converted(value, quantity, delta: delta)
        let rowStep = SOU.step(step, quantity)
        let base = (shown / rowStep).rounded() * rowStep
        let offset = CGFloat((shown - base) / rowStep) * rowH
        VStack(spacing: 0) {
            ForEach((-5...5).reversed(), id: \.self) { i in
                let v = base + Double(i) * rowStep
                let cur = i == 0
                Text(SOU.tick(v, step: rowStep, signed: signed))
                    .font(ARTheme.mono(cur ? rowH * 0.7 : rowH * 0.52, cur ? .bold : .regular))
                    .foregroundStyle(cur ? .white : ARTheme.textHi.opacity(0.4))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .shadow(color: cur ? accent.opacity(0.7) : .clear, radius: 6)
                    .frame(height: rowH)
            }
        }
        .offset(y: offset)
        .soReadout(0.6)
    }
}

/// Fighter-style pitch ladder + horizon line.
struct ARPitchLadder: View {
    var pitch: Double
    var roll: Double
    var pxPerDeg: CGFloat = 5
    var accent: Color = ARTheme.magenta

    var body: some View {
        ZStack {
            Rectangle()
                .fill(accent)
                .frame(height: 2)
                .shadow(color: accent, radius: 5)
                .padding(.horizontal, 14)
            ForEach([20, 10, -10, -20], id: \.self) { p in
                HStack {
                    Rectangle().fill(accent.opacity(0.5)).frame(width: 26, height: 1)
                    Text((p > 0 ? "+" : "") + "\(p)")
                        .font(ARTheme.mono(9))
                        .foregroundStyle(accent.opacity(0.85))
                    Spacer()
                    Text((p > 0 ? "+" : "") + "\(p)")
                        .font(ARTheme.mono(9))
                        .foregroundStyle(accent.opacity(0.85))
                    Rectangle().fill(accent.opacity(0.5)).frame(width: 26, height: 1)
                }
                .padding(.horizontal, 28)
                .offset(y: CGFloat(-p) * pxPerDeg)
            }
        }
        .offset(y: CGFloat(max(-60, min(60, pitch))) * pxPerDeg)
        .rotationEffect(.degrees(-roll))
    }
}

// MARK: - Backdrop overlays

struct ARScanlines: View {
    var opacity: Double = 0.5
    var body: some View {
        Canvas { g, size in
            var p = Path()
            var y: CGFloat = 0
            while y < size.height {
                p.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                y += 3
            }
            g.fill(p, with: .color(.black.opacity(opacity)))
        }
        .allowsHitTesting(false)
    }
}

struct ARSynthwaveGrid: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [ARTheme.magenta.opacity(0.45),
                                                  ARTheme.purple.opacity(0.12),
                                                  .clear],
                                         center: .center, startRadius: 0, endRadius: geo.size.width * 0.22))
                    .frame(width: geo.size.width * 0.44, height: geo.size.width * 0.44)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.30)

                GridFloor()
                    .stroke(ARTheme.magenta.opacity(0.55), lineWidth: 1)
                    .frame(width: geo.size.width * 1.6, height: geo.size.height * 0.46)
                    .rotation3DEffect(.degrees(68), axis: (x: 1, y: 0, z: 0),
                                      anchor: .bottom, perspective: 0.5)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.78)
                    .opacity(0.45)
            }
        }
        .allowsHitTesting(false)
    }
}

struct GridFloor: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let cols = 12, rows = 8
        for i in 0...cols {
            let x = rect.width / CGFloat(cols) * CGFloat(i)
            p.move(to: CGPoint(x: x, y: 0))
            p.addLine(to: CGPoint(x: x, y: rect.height))
        }
        for j in 0...rows {
            let y = rect.height / CGFloat(rows) * CGFloat(j)
            p.move(to: CGPoint(x: 0, y: y))
            p.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return p
    }
}

// MARK: - Display 01 · Spacecraft Cockpit

struct ARSpacecraftDashboard: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let horizonD = max(110, min(ctx.size.width * 0.58, ctx.size.height * 0.36))
        let speedSub: String = r.speedValid
            ? (r.speedAcc >= 0 ? L("\(SOU.accuracy(r.speedAcc, .speed)) GPS") : L("GPS"))
            : (r.hasFix ? L("SPEED INVALID") : r.fixLabel)
        let baroSub: String = r.baroLive
            ? L("BARO \(SOU.text(r.pressureKPa, .pressure))")
            : (r.baroAvailable ? L("BARO WARMING UP") : L("NO BAROMETER"))
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: L("MET \(metClock(ctx.elapsed))"))

            ARSectionTitle(title: L("ORBITAL ATTITUDE"), trailing: L("BORESIGHT · CAM"), accent: ctx.accent, s: s)

            HStack(alignment: .center) {
                attitudeReadout(L("ELEV"), r.pitch)
                Spacer()
                attitudeReadout(L("BANK"), r.roll)
            }
            .overlay(ARArtificialHorizon(pitch: r.pitch, roll: r.roll, diameter: horizonD, accent: ctx.accent)
                        .soReactive())
            .frame(height: horizonD + 6)

            HStack(spacing: 8 * s) {
                metricCard(L("VELOCITY · \(SOU.symbol(.speed))"),
                           r.speedValid ? SOU.value(r.speed, .speed) : "--",
                           sub: speedSub, subReadout: r.speedValid && r.speedAcc >= 0,
                           color: ARTheme.textHi)
                metricCard(L("V·SPEED · \(SOU.symbol(.climb))"),
                           r.baroLive ? SOU.value(r.vSpeed, .climb, signed: true) : "--",
                           sub: baroSub, subReadout: r.baroLive,
                           color: ctx.accent)
            }

            ARGeoBlock(r: r, anim: ctx.anim, accent: ctx.accent, s: s,
                       columns: 3, maxRows: ctx.size.height > 600 ? 4 : (ctx.size.height > 470 ? 2 : 1))

            Spacer(minLength: 0)
        }
    }

    /// Radians carry their symbol on the label line, so the number stays as narrow
    /// as "+12.3°" beside the horizon disk.
    private func attitudeReadout(_ label: String, _ degrees: Double) -> some View {
        let symbol = SOU.symbol(.angle)
        let glued = symbol == "°"
        let value = glued ? SOU.text(degrees, .angle, signed: true) : SOU.value(degrees, .angle, signed: true)
        return VStack(spacing: 2) {
            Text(glued ? label : label + " " + symbol)
                .font(ARTheme.mono(10 * ctx.s)).tracking(ScreenText.spacing(2)).foregroundStyle(ARTheme.textMid)
                .lineLimit(1)
            Text(value).font(ARTheme.display(19 * ctx.s, .semibold)).foregroundStyle(ARTheme.textHi)
                .monospacedDigit().lineLimit(1)
                .soReadout()
        }
    }

    /// `subReadout`: the sub line shows a converted quantity (not a status), so it folds with the value.
    private func metricCard(_ label: String, _ value: String, sub: String, subReadout: Bool,
                            color: Color) -> some View {
        let subLine = Text(sub).font(ARTheme.mono(9 * ctx.s)).foregroundStyle(ARTheme.textMid)
            .lineLimit(1).minimumScaleFactor(0.7)
        return VStack(alignment: .leading, spacing: 1) {
            Text(label).arLabel(9 * ctx.s)
            Text(value).font(ARTheme.display(26 * ctx.s, .semibold)).foregroundStyle(color)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .soReadout()
            if subReadout { subLine.soReadout(0.6) } else { subLine }
        }
        .padding(.horizontal, 11 * ctx.s).padding(.vertical, 8 * ctx.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .arPanel(0.22, accent: ctx.accent)
    }
}

// MARK: - Display 02 · Racing Telemetry

struct ARRacingDashboard: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let gaugeD = max(140, min(ctx.size.width * 0.7, ctx.size.height * 0.42))
        let padD = max(70, min(ctx.size.width * 0.27, ctx.size.height * 0.17))
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: L("SESSION \(metClock(ctx.elapsed))"))

            ARSectionTitle(title: L("TRACK TELEMETRY"),
                           trailing: r.speedValid ? L("GPS SPEED") : r.fixLabel, accent: ctx.accent, s: s)

            VStack(spacing: 6 * s) {
                HStack {
                    Text(L("SHIFT LIGHTS · DERIVED FROM GPS SPEED")).arLabel(9 * s)
                    Spacer()
                    Text(r.speedValid ? String(format: "%.1fk*", r.rpm / 1000) : "--")
                        .font(ARTheme.display(13 * s, .semibold)).foregroundStyle(ARTheme.textHi)
                }
                ARRpmTach(fraction: r.speedValid ? min(r.rpm, 8000) / 8000 : 0)
                    .frame(height: 18 * s)
            }
            .padding(.horizontal, 11 * s).padding(.vertical, 8 * s)
            .frame(maxWidth: .infinity)
            .arPanel(0.22, accent: ctx.accent)

            ZStack {
                ARSpeedGauge(speed: r.speedKmh, diameter: gaugeD, accent: ctx.accent, valid: r.speedValid)
                VStack(spacing: 2) {
                    Text(r.speedValid ? SOU.value(r.speed, .speed, digits: 0) : "--")
                        .font(ARTheme.display(gaugeD * 0.22, .bold)).foregroundStyle(ARTheme.textHi)
                        .shadow(color: ctx.accent.opacity(0.5), radius: 18)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .soReadout()
                    Text(SOU.symbol(.speed)).font(ARTheme.mono(10 * s)).tracking(ScreenText.spacing(4)).foregroundStyle(ARTheme.textMid)
                    let hasSpeedAcc = r.speedValid && r.speedAcc >= 0
                    // A speed without an accuracy says so; "NO SPEED" is only for no speed.
                    let accLine = Text(hasSpeedAcc ? SOU.accuracy(r.speedAcc, .speed)
                                       : r.speedValid ? "± --" : (r.hasFix ? L("NO SPEED") : L("ACQUIRING")))
                        .font(ARTheme.mono(9 * s)).foregroundStyle(r.speedValid ? ARTheme.textMid : ARTheme.amber)
                        .lineLimit(1)
                    if hasSpeedAcc { accLine.soReadout(0.6) } else { accLine }
                    HStack(spacing: 6) {
                        Text(L("GEAR*")).font(ARTheme.mono(9 * s)).tracking(ScreenText.spacing(1.4)).foregroundStyle(ARTheme.textMid)
                        Text(r.speedValid ? (r.gear == 0 ? "N" : "\(r.gear)") : "-")
                            .font(ARTheme.display(17 * s, .bold))
                            .foregroundStyle(ctx.accent)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ctx.accent.opacity(0.4)))
                    .padding(.top, 4)
                }
            }
            .frame(height: gaugeD)
            .soReactive()

            HStack(spacing: 8 * s) {
                VStack(spacing: 4) {
                    HStack {
                        Text(L("G-FORCE")).arLabel(9 * s)
                        Spacer()
                        Text(SOU.text((r.gLat * r.gLat + r.gLon * r.gLon).squareRoot(), .acceleration, digits: 2))
                            .font(ARTheme.display(12 * s, .semibold)).foregroundStyle(ARTheme.textHi)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .soReadout(0.8)
                    }
                    ARGForcePad(gLat: r.gLat, gLon: r.gLon, accent: ctx.accent)
                        .frame(width: padD, height: padD)
                }
                .padding(8 * s)
                .frame(width: padD + 20 * s)
                .arPanel(0.22, accent: ctx.accent)

                VStack(spacing: 8 * s) {
                    pedal(L("ACCEL (LONG. g)"), r.throttle, ARTheme.green, [ARTheme.purple, ARTheme.green])
                    pedal(L("DECEL (LONG. g)"), r.brake, ARTheme.red, [ARTheme.magenta, ARTheme.red])
                    HStack {
                        Text(L("V-MAX")).arLabel(9 * s)
                        Spacer()
                        Text(r.maxSpeed > 0 ? SOU.text(r.maxSpeed, .speed, digits: 0) : "--")
                            .font(ARTheme.mono(11 * s, .bold)).foregroundStyle(ARTheme.textHi)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .soReadout(0.8)
                    }
                    Text(L("* derived from GPS speed — iPhone exposes no engine data"))
                        .font(ARTheme.mono(8 * s)).foregroundStyle(ARTheme.textMid)
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity)
            }

            Spacer(minLength: 0)
        }
    }

    private func pedal(_ label: String, _ value: Double, _ valueColor: Color, _ fill: [Color]) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).arLabel(9 * ctx.s)
                Spacer()
                Text("\(Int(value * 100))%").font(ARTheme.mono(9 * ctx.s)).foregroundStyle(valueColor)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(ARTheme.purple.opacity(0.14))
                    Capsule()
                        .fill(LinearGradient(colors: fill, startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * value)
                }
            }
            .frame(height: 8)
        }
        .soReactive()
    }
}

struct ARRpmTach: View {
    var fraction: Double
    var body: some View {
        Canvas { g, size in
            let n = 24
            let gap: CGFloat = 2
            let w = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
            for i in 0..<n {
                let on = Double(i) / Double(n) < fraction
                let color = i >= 20 ? ARTheme.red : i >= 16 ? ARTheme.yellow : ARTheme.magenta
                let h = size.height * (0.5 + 0.5 * CGFloat(i) / CGFloat(n))
                let rect = CGRect(x: CGFloat(i) * (w + gap), y: size.height - h, width: w, height: h)
                g.fill(Path(roundedRect: rect, cornerRadius: 2),
                       with: .color(on ? color : ARTheme.purple.opacity(0.14)))
            }
        }
    }
}

struct ARGForcePad: View {
    var gLat: Double
    var gLon: Double
    var accent: Color = ARTheme.magenta
    var body: some View {
        GeometryReader { geo in
            let r = geo.size.width / 2
            let gx = max(-1, min(1, gLat / 1.5))
            let gy = max(-1, min(1, gLon / 1.5))
            ZStack {
                Circle().strokeBorder(ARTheme.purple.opacity(0.3), lineWidth: 1)
                Rectangle().fill(ARTheme.purple.opacity(0.25)).frame(width: 1)
                Rectangle().fill(ARTheme.purple.opacity(0.25)).frame(height: 1)
                Circle().strokeBorder(ARTheme.purple.opacity(0.3),
                                      style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: r, height: r)
                Circle().fill(accent)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 2))
                    .shadow(color: accent, radius: 8)
                    .offset(x: gx * (r - 7), y: -gy * (r - 7))
            }
        }
    }
}

// MARK: - Display 03 · AR / VR Heads-Up

struct ARHeadsUpDashboard: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let tapeW = 54 * s
        let tapeH = max(100, min(170, ctx.size.height * 0.3))
        ZStack {
            ARSynthwaveGrid()

            VStack(spacing: 6 * s) {
                HStack {
                    Text(L("FOV · HEADS-UP")).arLabel(9 * s)
                    Spacer()
                    ARLiveDot(color: ctx.camLive ? ARTheme.green : ARTheme.amber, label: ctx.camLabel)
                }

                // Centre HUD: side tapes + pitch ladder + reticle + markers.
                ZStack {
                    ARPitchLadder(pitch: r.pitch, roll: r.roll, pxPerDeg: ctx.size.height / 90, accent: ctx.accent)
                        .padding(.horizontal, tapeW + 8)
                        .clipped()
                        .soReactive()

                    HStack {
                        sideTape(L("SPD \(SOU.symbol(.speed))"), width: tapeW, height: tapeH) {
                            if r.speedValid {
                                ARVerticalTape(value: r.velMs, step: 5 / 3.6, quantity: .speed,
                                               rowH: 20 * s, accent: ctx.accent)
                            } else {
                                Text("--").font(ARTheme.mono(16 * s, .bold)).foregroundStyle(ARTheme.amber)
                            }
                        }
                        Spacer()
                        sideTape(L("ALT \(SOU.symbol(.length))"), width: tapeW, height: tapeH) {
                            if r.altitudeValid {
                                ARVerticalTape(value: r.altitude, step: 10, quantity: .length,
                                               rowH: 20 * s, accent: ctx.accent)
                            } else if r.baroLive {
                                ARVerticalTape(value: r.relAltitude, step: 1, quantity: .length, delta: true,
                                               signed: true, rowH: 20 * s, accent: ctx.accent)
                            } else {
                                Text("--").font(ARTheme.mono(16 * s, .bold)).foregroundStyle(ARTheme.amber)
                            }
                        }
                    }

                    markers(width: ctx.size.width - tapeW * 2 - 20)
                        .soReactive(0.6)

                    HStack(spacing: 7) {
                        Rectangle().fill(ARTheme.yellow).frame(width: 18, height: 2)
                        Circle().stroke(ARTheme.yellow, lineWidth: 2).frame(width: 8, height: 8)
                        Rectangle().fill(ARTheme.yellow).frame(width: 18, height: 2)
                    }
                    .shadow(color: ARTheme.yellow, radius: 4)
                    .soReactive()
                }
                .frame(maxHeight: .infinity)

                HStack(spacing: 8 * s) {
                    hudCluster(L("◈ POSITION")) {
                        if r.hasFix {
                            Text(ARFmt.lat(r.lat) + "\n" + ARFmt.lon(r.lon) + "\n" + ARFmt.acc(r.hAcc)
                                 + (r.isStale ? L(" · STALE") : ""))
                                .soReadout(0.6)
                        } else {
                            ARAcquiringView(r: r, anim: ctx.anim, s: s, compact: true)
                        }
                    }
                    hudCluster(L("◈ BARO / FLOOR")) {
                        if r.baroLive {
                            Text(baroText(r)).soReadout(0.6)
                        } else {
                            Text(baroText(r))
                        }
                    }
                }
            }
        }
    }

    private func baroText(_ r: ARReadout) -> String {
        let p = r.baroLive ? SOU.text(r.pressureKPa, .pressure) : (r.baroAvailable ? L("BARO…") : L("NO BARO"))
        let climb = SOU.text(r.relAltitude, .length, signed: true, delta: true)
            + "  " + SOU.text(r.vSpeed, .climb, signed: true)
        let rel = r.baroLive ? "Δ " + climb : "Δ --"
        let fl = L("FLOOR ") + (r.floor.map { "L\($0)" } ?? "--")
        return p + "\n" + rel + "\n" + fl
    }

    /// Real markers on the horizon line: true/mag north and GPS course-over-ground.
    private func markers(width: CGFloat) -> some View {
        let r = ctx.r
        let pxPerDeg = width / 60
        var items: [(String, Double, Color)] = []
        if r.headingValid {
            items.append(("N", ARReadout.angleDiff(0, r.heading), ARTheme.cyan))
            if r.courseValid {
                items.append((L("CRS"), ARReadout.angleDiff(r.course, r.heading), ARTheme.yellow))
            }
        }
        return ZStack {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                let clamped = max(-30, min(30, item.1))
                VStack(spacing: 3) {
                    Rectangle().fill(.clear)
                        .frame(width: 12, height: 12)
                        .overlay(Rectangle().stroke(item.2, lineWidth: 2).rotationEffect(.degrees(45)))
                        .shadow(color: item.2, radius: 6)
                    Text(item.0 + (abs(item.1) > 30 ? (item.1 > 0 ? " ›" : " ‹") : ""))
                        .font(ARTheme.mono(8)).tracking(ScreenText.spacing(1.2)).foregroundStyle(item.2)
                }
                .offset(x: CGFloat(clamped) * pxPerDeg, y: -36)
            }
        }
    }

    private func sideTape<Content: View>(_ label: String, width: CGFloat, height: CGFloat,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 4) {
            Text(label).font(ARTheme.mono(8)).tracking(ScreenText.spacing(1)).foregroundStyle(ctx.accent.opacity(0.85))
                .lineLimit(1).minimumScaleFactor(0.7)
            content().frame(maxHeight: .infinity)
        }
        .padding(.top, 4)
        .frame(width: width, height: height)
        .clipped()
        .arPanel(0.4, accent: ctx.accent)
    }

    private func hudCluster<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(ARTheme.mono(9 * ctx.s)).tracking(ScreenText.spacing(2)).foregroundStyle(ctx.accent.opacity(0.85))
            content()
                .font(ARTheme.mono(11 * ctx.s)).foregroundStyle(ARTheme.valueCy)
                .lineSpacing(2).lineLimit(3).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 64 * ctx.s, alignment: .topLeading)
        .arPanel(0.35, accent: ctx.accent)
    }
}

// MARK: - Backdrop VR effects

/// Depth-of-field vignette — darkens edges like a VR lens. Strength follows HUD opacity.
struct ARVRVignette: View {
    var strength: Double = 1
    var body: some View {
        GeometryReader { geo in
            let maxR = max(geo.size.width, geo.size.height) / 2 * 1.2
            RadialGradient(
                colors: [.clear, .clear,
                         ARTheme.deepBg.opacity(0.3 * strength),
                         ARTheme.deepBg.opacity(0.7 * strength),
                         ARTheme.deepBg.opacity(0.9 * strength)],
                center: .center, startRadius: maxR * 0.35, endRadius: maxR)
        }
    }
}

/// Floating holographic particle field (disabled under Reduce Motion).
struct ARVRParticleField: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                for i in 0..<40 {
                    let seed = Double(i) * 0.137
                    let x = CGFloat((seed * 7.3).truncatingRemainder(dividingBy: 1)) * size.width
                    let y = CGFloat((seed * 11.7).truncatingRemainder(dividingBy: 1)) * size.height
                    let px = x + CGFloat(sin(time * 0.15 + seed * 6.28)) * 12
                    let py = y + CGFloat(cos(time * 0.12 + seed * 6.28)) * 8
                    let r: CGFloat = 0.6 + seed * 1.2
                    ctx.fill(Path(ellipseIn: CGRect(x: px, y: py, width: r, height: r)),
                             with: .color(ARTheme.magenta.opacity(0.08 + seed * 0.2)))
                }
                for i in 0..<25 {
                    let seed = Double(i + 100) * 0.149
                    let x = CGFloat((seed * 5.1).truncatingRemainder(dividingBy: 1)) * size.width
                    let y = CGFloat((seed * 9.3).truncatingRemainder(dividingBy: 1)) * size.height
                    let px = x + CGFloat(sin(time * 0.3 + seed * 6.28)) * 20
                    let py = y + CGFloat(cos(time * 0.25 + seed * 6.28)) * 15
                    let r: CGFloat = 1.0 + (seed - 14.9) * 0.4
                    let o = 0.15 + (seed - 14.9) * 0.05
                    // Soft halo drawn as a larger low-alpha disc (no per-particle blur filter).
                    ctx.fill(Path(ellipseIn: CGRect(x: px - r * 1.5, y: py - r * 1.5, width: r * 4, height: r * 4)),
                             with: .color(ARTheme.purple.opacity(o * 0.25)))
                    ctx.fill(Path(ellipseIn: CGRect(x: px, y: py, width: r, height: r)),
                             with: .color(ARTheme.purple.opacity(o)))
                }
            }
        }
    }
}

// MARK: - Container

/// Entry point (Dashboard button + `--ar` launch arg). Observes the sensor managers
/// only to hand identity-stable references down; the equatable root ignores sample churn.
struct ARSensorSuiteView: View {
    /// `initialPage` is 0-based (used by the `--ar <n>` launch argument, 1-based there).
    let initialPage: Int
    init(initialPage: Int = 0) {
        self.initialPage = max(0, initialPage)
    }

    @EnvironmentObject private var motion: MotionSensorManager
    @EnvironmentObject private var location: LocationSensorManager
    @EnvironmentObject private var system: SystemSensorManager

    var body: some View {
        EquatableView(content: ARSuiteRoot(sources: ARSources(motion: motion, location: location, system: system), initialPage: initialPage))
    }
}

private struct ARSuiteRoot: View, Equatable {
    let sources: ARSources

    init(sources: ARSources, initialPage: Int) {
        self.sources = sources
        _page = State(initialValue: initialPage)
    }

    @EnvironmentObject private var locManager: LocalizationManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var camera = ARCameraController()
    @AppStorage(ARHUD.storageKey) private var storedOpacity: Double = ARHUD.defaultOpacity
    @State private var page: Int
    @State private var startDate = Date()
    @State private var memory = ARTelemetryMemory()
    @State private var showOpacity = false
    @State private var orientation: UIInterfaceOrientation = .portrait

    static func == (a: ARSuiteRoot, b: ARSuiteRoot) -> Bool { a.sources == b.sources }

    /// Current interface orientation of the foreground window scene (iOS 16+ API).
    @MainActor
    static func interfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.effectiveGeometry.interfaceOrientation ?? .portrait
    }

    private let displays = ARDisplayRegistry.all
    private var hud: Double { ARHUD.clamp(storedOpacity) }
    private var current: ARDisplay { displays[min(max(page, 0), displays.count - 1)] }

    private var camLabel: String {
        switch camera.status {
        case .live: return L("CAM LIVE")
        case .denied: return L("CAM DENIED")
        case .unavailable: return L("NO CAM")
        case .idle: return L("CAM…")
        }
    }

    var body: some View {
        ZStack {
            backdrop

            TabView(selection: $page) {
                ForEach(displays.indices, id: \.self) { i in
                    Group {
                        if abs(i - page) <= 1 {
                            ARPageView(display: displays[i], sources: sources, memory: memory,
                                       startDate: startDate, camLabel: camLabel,
                                       camLive: camera.status == .live, active: i == page,
                                       orientation: orientation)
                        } else {
                            Color.clear
                        }
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            topBar
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { orientation = Self.interfaceOrientation() }
                    .onChange(of: geo.size) { _, _ in orientation = Self.interfaceOrientation() }
            }
        }
        .environment(\.arHudOpacity, hud)
        .background(ARTheme.deepBg.ignoresSafeArea())
        .statusBarHidden(true)
        .environment(\.colorScheme, .dark)
        .onAppear {
            startDate = Date()
            camera.start()
            sources.location.startUpdates()   // idempotent; auto-starts once authorized
        }
        .onDisappear { camera.stop() }
    }

    // MARK: Backdrop — camera (tint follows HUD opacity) or a tinted fallback.

    @ViewBuilder
    private var backdrop: some View {
        let live = camera.status == .live
        Group {
            if live {
                ARCameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .overlay(
                        LinearGradient(colors: [ARTheme.hex(0x0F051C, hud),
                                                ARTheme.hex(0x280B37, hud * 0.85),
                                                ARTheme.hex(0x0F051C, hud)],
                                       startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea()
                    )
            } else {
                RadialGradient(colors: [ARTheme.purple.opacity(0.20),
                                        ARTheme.magenta.opacity(0.10), .clear],
                               center: .top, startRadius: 0, endRadius: 600)
                    .background(ARTheme.deepBg)
                    .ignoresSafeArea()
            }
        }
        .overlay {
            Image("ShowOffCockpitBackdrop")
                .resizable()
                .scaledToFill()
                .opacity(live ? 0.33 * hud : 0.62)
                .saturation(1.2)
                .blendMode(.screen)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay(ARScanlines(opacity: live ? 0.5 * hud : 0.35).ignoresSafeArea())
        .overlay {
            ARVRVignette(strength: live ? hud / ARHUD.defaultOpacity * 0.8 : 1)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay {
            if !reduceMotion {
                ARVRParticleField()
                    .opacity(live ? max(0.3, hud) : 1)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Top bar: close · title + counter (jump menu) · opacity

    private var topBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                chromeButton("xmark", label: locManager.t("ar.close")) { dismiss() }

                Menu {
                    ForEach(displays.indices, id: \.self) { i in
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) { page = i }
                        } label: {
                            if i == page {
                                Label(String(format: "%02d · ", i + 1) + displays[i].title, systemImage: "checkmark")
                            } else {
                                Text(String(format: "%02d · ", i + 1) + displays[i].title)
                            }
                        }
                    }
                } label: {
                    titleBlock
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel(L("Display \(page + 1) of \(displays.count): \(current.title). Choose display"))

                DestinationPickerButton()
                chromeButton("circle.lefthalf.filled", label: L("HUD opacity"),
                             active: showOpacity) {
                    withAnimation(.easeOut(duration: 0.2)) { showOpacity.toggle() }
                }
            }

            if showOpacity {
                opacityPanel
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
    }

    private var titleBlock: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(current.title)
                    .font(ARTheme.display(12, .bold)).tracking(ScreenText.spacing(2.2))
                    .foregroundStyle(ARTheme.textHi)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(current.accent)
            }
            HStack(spacing: 6) {
                Text(String(format: "%02d/%02d", page + 1, displays.count))
                    .font(ARTheme.mono(9, .bold)).foregroundStyle(current.accent)
                HStack(spacing: 3) {
                    ForEach(displays.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == page ? current.accent : ARTheme.purple.opacity(0.35))
                            .frame(width: i == page ? 12 : 4, height: 4)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func chromeButton(_ symbol: String, label: String, active: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(active ? current.accent : ARTheme.textHi)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder((active ? current.accent : ARTheme.purple).opacity(0.5)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var opacityPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("HUD OPACITY")).font(ARTheme.mono(10, .bold)).tracking(ScreenText.spacing(2)).foregroundStyle(ARTheme.textSoft)
                Spacer()
                Text("\(Int((hud * 100).rounded()))%")
                    .font(ARTheme.mono(13, .bold)).foregroundStyle(current.accent)
                    .monospacedDigit()
            }
            HStack(spacing: 8) {
                Image(systemName: "eye").font(.system(size: 12)).foregroundStyle(ARTheme.textMid)
                Slider(value: Binding(get: { hud }, set: { storedOpacity = ARHUD.clamp($0) }),
                       in: 0...ARHUD.maxOpacity, step: 0.01)
                    .tint(current.accent)
                    .accessibilityLabel(L("HUD opacity"))
                    .accessibilityValue(L("\(Int((hud * 100).rounded())) percent"))
                Image(systemName: "square.fill").font(.system(size: 12)).foregroundStyle(ARTheme.textMid)
            }
            HStack(spacing: 6) {
                presetButton(L("SEE-THROUGH"), 0)
                presetButton("25%", 0.25)
                presetButton("55%", 0.55)
                presetButton("99%", 0.99)
            }
            Text(camera.status == .live
                 ? L("0% shows the raw camera; 99% makes panels and tint nearly opaque.")
                 : L("No camera feed — tinted backdrop shown; opacity still applies to panels."))
                .font(ARTheme.mono(9)).foregroundStyle(ARTheme.textMid)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: 440)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(current.accent.opacity(0.45)))
        .overlay(ARCornerBrackets().stroke(current.accent, lineWidth: 1.5).allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
    }

    private func presetButton(_ title: String, _ value: Double) -> some View {
        let selected = abs(hud - value) < 0.005
        return Button {
            storedOpacity = ARHUD.clamp(value)
        } label: {
            Text(title)
                .font(ARTheme.mono(9, .bold))
                .foregroundStyle(selected ? ARTheme.deepBg : ARTheme.textHi)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? current.accent : ARTheme.purple.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Set HUD opacity to \(Int(value * 100)) percent"))
    }
}

/// One display page: 30 fps sampling → display content + shared bottom strip.
private struct ARPageView: View {
    let display: ARDisplay
    let sources: ARSources
    let memory: ARTelemetryMemory
    let startDate: Date
    let camLabel: String
    let camLive: Bool
    let active: Bool
    let orientation: UIInterfaceOrientation

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { tl in
            GeometryReader { geo in
                let r = ARReadout(sources, memory: memory, now: tl.date, orientation: orientation)
                let elapsed = tl.date.timeIntervalSince(startDate)
                let anim = reduceMotion ? 0 : elapsed
                let width = max(200, min(geo.size.width - 24, 860))
                let s = max(0.85, min(1.35, width / 390, geo.size.height / 540))
                let paired = width >= 610 && geo.size.height < 480
                let layout = paired ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
                layout {
                    GeometryReader { inner in
                        let ctx = ARContext(r: r, memory: memory, elapsed: elapsed, anim: anim,
                                            reduceMotion: reduceMotion, clock: wallClock(tl.date),
                                            camLabel: camLabel, camLive: camLive,
                                            size: inner.size, accent: display.accent)
                        display.build(ctx)
                            .frame(width: inner.size.width, height: inner.size.height, alignment: .top)
                    }
                    .clipped()
                    VStack(spacing: 4) {
                        TargetGuidanceView(compact: true)
                        ARInstrumentStrip(r: r, accent: display.accent, anim: anim, s: s)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: paired ? width * 0.43 : nil)
                }
                .frame(width: width)
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .padding(.top, 58)
            .padding(.bottom, 10)
        }
        .contentShape(Rectangle())
        .soStage(accent: display.accent, toastInset: 62)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(display.title)
    }

    private func wallClock(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}

func metClock(_ t: TimeInterval) -> String {
    let s = Int(max(0, t))
    return String(format: "+%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
}

// MARK: - Dashboard launcher (sits under the Show-Off button)

/// Hero call-to-action on the Dashboard that opens the AR Sensor Suite.
struct DashboardARButton: View {
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var present = false
    @EnvironmentObject private var locManager: LocalizationManager

    private let accent = ARTheme.purple

    var body: some View {
        Button {
            present = true
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.white.opacity(0.18))
                    Image(systemName: "arkit")
                        .font(.title3.weight(.bold))
                        .symbolRenderingMode(.hierarchical)
                }
                .frame(width: heightClass == .compact ? 36 : 46, height: heightClass == .compact ? 36 : 46)

                VStack(alignment: .leading, spacing: 4) {
                    Text(locManager.t("ar.button.title"))
                        .font(.subheadline.weight(.heavy).width(.condensed))
                        .lineLimit(2).minimumScaleFactor(0.85)
                    if heightClass != .compact {
                        Text(locManager.t("ar.button.subtitle"))
                            .font(.footnote.weight(.medium))
                            .lineLimit(3).minimumScaleFactor(0.85)
                            .opacity(0.86)
                    }
                }

                Spacer(minLength: 2)

                Image(systemName: "chevron.forward")
                    .font(.headline.weight(.bold))
                    .opacity(0.74)
            }
            .padding(heightClass == .compact ? 8 : 12)
            .frame(maxWidth: .infinity, minHeight: heightClass == .compact ? 52 : 96)
            .background(
                LinearGradient(
                    colors: [accent, ARTheme.magenta],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(alignment: .topTrailing) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 54, weight: .bold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white.opacity(0.16))
                    .padding(.trailing, 16)
                    .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: accent.opacity(0.30), radius: 14, x: 0, y: 7)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dashboard.ar")
        .accessibilityLabel(locManager.t("ar.button.title"))
        .accessibilityHint(locManager.t("ar.button.subtitle"))
        .fullScreenCover(isPresented: $present) {
            ARSensorSuiteView()
        }
    }
}
