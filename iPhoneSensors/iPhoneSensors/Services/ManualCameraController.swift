// Manual camera engine — full AVFoundation control surface (owned by the Camera work package).
//
// Split in two halves:
//  • `ManualCameraEngine` owns every AV object (session, inputs, outputs, delegates, Camera
//    Control controls) and is confined to one serial `queue`. Frame analysis runs on its own
//    `dataQueue`.
//  • `ManualCameraController` is the thin `@MainActor` ObservableObject the SwiftUI screen binds
//    to. It only holds value-type snapshots and forwards commands to the engine.
//
// Every setter is guarded by the matching `isXSupported` check and clamped to the active
// format's limits — AVFoundation raises Objective-C exceptions (uncatchable in Swift) on
// out-of-range or unsupported values. Newer APIs are gated by `#available` (deployment target 17).

import Foundation
import AVFoundation
import CoreMedia
import CoreMotion
import Photos
import UIKit

// MARK: - Value snapshots (main-actor facing)

struct MCDeviceInfo: Identifiable, Hashable {
    let id: String              // uniqueID
    let name: String
    let typeName: String
    let position: String
    let isVirtual: Bool
    let constituents: [String]
    let switchOverZooms: [Double]
    let switchingBehavior: String
}

struct MCDepthFormatInfo: Identifiable, Hashable {
    let id: Int                 // index into activeFormat.supportedDepthDataFormats
    let title: String           // "640×480"
    let detail: String          // "Disparity 16-bit (1/m) · 30 fps"
    let active: Bool
}

struct MCFormatInfo: Identifiable, Hashable {
    let id: Int                 // index into device.formats
    let title: String           // "4032×3024 · 1–30 fps"
    let detail: String          // flags line
    let isActive: Bool
}

struct MCInfoSection: Identifiable {
    let id: String
    let rows: [(String, String)]
}

enum MCRawMode: String, CaseIterable, Identifiable {
    case off = "Off", bayer = "Bayer RAW", proRAW = "Apple ProRAW"
    var id: String { rawValue }
}

enum MCExposurePriority: String, CaseIterable, Identifiable {
    case manual = "Full manual"
    case shutter = "Shutter priority"
    case iso = "ISO priority"
    case aperture = "Aperture priority"
    var id: String { rawValue }
}

/// Static limits / capability flags rebuilt on device or format change.
struct MCLimits {
    var minISO: Float = 0, maxISO: Float = 0
    var minDuration: Double = 0, maxDuration: Double = 0
    var minBias: Float = 0, maxBias: Float = 0
    var minZoom: Double = 1, maxZoom: Double = 1
    var switchOverZooms: [Double] = []
    var secondaryNativeZooms: [Double] = []
    var maxWBGain: Float = 1
    var customExposure = false
    var exposurePOI = false
    var focusPOI = false
    var lockLensPosition = false
    var lockCustomWB = false
    var focusModes: [AVCaptureDevice.FocusMode] = []
    var afRangeRestriction = false
    var smoothAF = false
    var torch = false
    var flashModes: [AVCaptureDevice.FlashMode] = []
    var lowLightBoost = false
    var videoHDR = false
    var toneMapping = false
    var gdc = false
    var stabilizationModes: [AVCaptureVideoStabilizationMode] = []
    var colorSpaces: [AVCaptureColorSpace] = []
    var fpsMin: Double = 0, fpsMax: Double = 0
    var autoFrameRate = false               // iOS 18
    var apertureStops: [Float] = []         // iOS 27
    var priorityModes: Set<MCExposurePriority> = [.manual]
    var smudgeDetection = false             // iOS 26
    var cafTracking = false                 // iOS 27
    var lowLightNR = false                  // iOS 27 (session)
    var lockConstituent = false             // iOS 27
    var constituents: [(id: String, name: String)] = []
    var exposureSignals: [String] = []      // iOS 27 supported signals
    var wbPresets = false                   // iOS 26 temperature/tint presets
    var bayerRAW = false
    var proRAW = false
    var maxPhotoDims: [String] = []
    var depth = false
    var matte = false
    var constantColor = false               // iOS 18
    var zeroShutterLag = false              // iOS 17
    var responsive = false                  // iOS 17
    var fastCapture = false                 // iOS 17
    var deferred = false                    // iOS 17
    var shutterSuppression = false          // iOS 18
    var bracketMax = 0
    var photoCodecs: [AVVideoCodecType] = []
    var movieCodecs: [AVVideoCodecType] = []
    var controlsSupported = false           // iOS 18 Camera Control
    var maxControls = 0
    var photoBlockedByLog = false
    var cinematicVideo = false              // iOS 26
}

/// Live device state, sampled ~10 Hz on the session queue.
struct MCLive: Equatable {
    var iso: Float = 0
    var duration: Double = 0
    var bias: Float = 0
    var offset: Float = 0
    var lensPosition: Float = 0
    var zoom: Double = 1
    var temperature: Float = 0
    var tint: Float = 0
    var aperture: Float = 0
    var fov: Float = 0
    var focal35: Float = 0
    var exposureMode = "—"
    var focusMode = "—"
    var wbMode = "—"
    var adjustingExposure = false
    var adjustingFocus = false
    var adjustingWB = false
    var torchActive = false
    var torchLevel: Float = 0
    var configuredFPS: Double = 0
    var measuredFPS: Double = 0
    var pressure = "—"
    var smudge = "—"
    var activeConstituent = "—"
    var activeSignals: [String] = []
    var cafAcquired = false
    var lowLightBoostOn = false
    var colorSpace = "—"
    var centerStageActive = false
    var portraitEffectActive = false
    var studioLightActive = false
    var backgroundReplacementActive = false
    var reactionsInProgress = 0
    var isRecording = false
    var recordedSeconds: Double = 0
    var sceneStatus = "—"
    var stabilization = "—"
    // Actual enabled state of every toggle the UI shows (never a local guess).
    var smoothAFOn = false
    var afRange: AVCaptureDevice.AutoFocusRangeRestriction = .none
    var lowLightBoostAuto = false
    var cafTrackingOn = false
    var enabledSignals: [String] = []
    var signalsAuto = true
    var hdrAuto = true
    var hdrOn = false
    var toneMappingOn = false
    var gdcOn = false
    var smudgeDetectionOn = false
    var lowLightNROn = false
    var autoFPSOn = false
    var switching = "—"
    var activeConstituentID = ""
}

/// Downsampled luminance analysis of the most recent frame.
struct MCAnalysis {
    var bins: [Float] = []          // 64 bins, normalized to max = 1
    var clipHigh: Double = 0        // fraction of samples ≥ 98 %
    var clipLow: Double = 0         // fraction ≤ 2 %
    var gridW = 0, gridH = 0
    var flags: [UInt8] = []         // bit0 = zebra (clipped), bit1 = focus peak
    var timestamp = Date.distantPast
}

/// User-chosen capture options (owned by the controller, copied to the engine).
struct MCOptions: Equatable {
    var photoCodec: AVVideoCodecType = .hevc
    var raw: MCRawMode = .off
    var maxDimIndex: Int = -1               // -1 = largest
    var quality: AVCapturePhotoOutput.QualityPrioritization = .balanced
    var flash: AVCaptureDevice.FlashMode = .off
    var depth = false
    /// Live depth stream (AVCaptureDepthDataOutput) for the overlay + frame export. Off by default:
    /// with it off the capture session graph is exactly what it was before depth support.
    var depthStream = false
    /// true = system hole-filling (smooth, good for effects); false = raw map with holes (computer vision).
    var depthFiltered = true
    var matte = false
    var constantColor = false
    var zeroShutterLag = true
    var responsive = true
    var fastCapture = false
    var deferred = false
    var suppressShutterSound = false
    var bracket = false
    var movieCodec: AVVideoCodecType = .hevc
    var stabilization: AVCaptureVideoStabilizationMode = .auto
}

enum MCMode: String, CaseIterable, Identifiable {
    case photo = "Photo", video = "Video"
    var id: String { rawValue }
}

// MARK: - Main-actor façade

@MainActor
final class ManualCameraController: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle, starting, live
        case denied
        case unavailable(String)
        case interrupted(String)
        case failed(String)
    }

    @Published var status: Status = .idle
    @Published var devices: [MCDeviceInfo] = []
    @Published var selectedDeviceID: String = ""
    @Published var limits = MCLimits()
    @Published var live = MCLive()
    @Published var formats: [MCFormatInfo] = []
    @Published var infoSections: [MCInfoSection] = []
    @Published var analysis = MCAnalysis()
    @Published var histogramPaused = false
    @Published var options = MCOptions() { didSet { if oldValue != options { engine.updateOptions(options) } } }
    @Published var mode: MCMode = .photo
    @Published var readiness = "—"
    @Published var shutterEnabled = true
    @Published var lastMessage = ""
    @Published var log: [String] = []
    @Published var controlsState = "—"
    @Published var capturing = false
    @Published var rollDegrees: Double = 0
    @Published var pitchDegrees: Double = 0
    @Published var micDenied = false

    // Depth (TrueDepth / LiDAR / dual-camera). Kept out of `live`, `limits` and `options` on purpose:
    // `live` is compared 10×/s and all three are dumped by the copy menu's raw JSON.
    @Published var depthLive: DepthLiveFrame?
    @Published var depthStatus = "Off"
    @Published var depthFormats: [MCDepthFormatInfo] = []
    @Published var lastDepthCapture: DepthCapture?
    @Published var depthExport: DepthExportResult?
    @Published var depthExporting = false
    @Published var depthExportError: String?
    @Published var depthStyle: DepthStyle = .heat { didSet { pushDepthRender() } }
    @Published var depthOpacity = 0.65
    @Published var depthAutoRange = true { didSet { pushDepthRender() } }
    @Published var depthNear: Float = 0.2 { didSet { pushDepthRender() } }
    @Published var depthFar: Float = 4 { didSet { pushDepthRender() } }
    var depthRenderSettings: DepthRenderSettings {
        DepthRenderSettings(style: depthStyle, autoRange: depthAutoRange, near: depthNear, far: depthFar)
    }
    private func pushDepthRender() { engine.setDepthRender(depthRenderSettings) }
    private(set) var depthDemoActive = false
    private var depthDemoTask: Task<Void, Never>?

    // Manual state mirrored by the UI (what the user asked for).
    @Published var exposureManual = false
    @Published var priority: MCExposurePriority = .manual
    @Published var focusManual = false
    @Published var wbManual = false

    let engine = ManualCameraEngine()
    private var readinessCoordinator: AnyObject?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var notificationTokens: [NSObjectProtocol] = []
    private let motion = CMMotionManager()
    weak var previewLayer: AVCaptureVideoPreviewLayer? {
        didSet { rebuildRotationCoordinator() }
    }

    var session: AVCaptureSession { engine.session }

    override init() {
        super.init()
        engine.owner = self
        observeSessionNotifications()
    }

    // MARK: Lifecycle

    func start() {
        guard status != .starting, status != .live else { return }
        if ProcessInfo.processInfo.arguments.contains("--depth-demo") {   // simulator / UI tests: synthetic depth, no camera
            infoSections = ManualCameraEngine.sdkFeatureSections()
            startDepthDemo()
            return
        }
        // Static SDK/capability info is useful even without a camera (Simulator).
        infoSections = ManualCameraEngine.sdkFeatureSections()
        // Discovery needs no permission: with no hardware, say so without a permission prompt.
        let hardware = AVCaptureDevice.DiscoverySession(deviceTypes: ManualCameraEngine.allDeviceTypes, mediaType: .video, position: .unspecified).devices
        guard !hardware.isEmpty else {
            #if targetEnvironment(simulator)
            status = .unavailable("The iOS Simulator has no camera hardware. SDK and system-effect information is still listed in the Info tab; run on a real iPhone or iPad for live capture.")
            #else
            status = .unavailable("No camera was found on this device.")
            #endif
            return
        }
        status = .starting
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            engine.startSession(options: options)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if granted { self.engine.startSession(options: self.options) } else { self.status = .denied }
                }
            }
        default:
            status = .denied
            engine.discoverOnly()
        }
        startMotion()
    }

    func stop() {
        depthDemoTask?.cancel(); depthDemoTask = nil
        engine.stopSession()
        motion.stopDeviceMotionUpdates()
        if status == .live || status == .starting { status = .idle }
    }

    func appendLog(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.append("[\(f.string(from: Date()))] \(line)")
        if log.count > 120 { log.removeFirst(log.count - 120) }
    }

    // MARK: Engine → UI

    func engineDidConfigure(device: AVCaptureDevice?) {
        rebuildRotationCoordinator()
        if #available(iOS 17.0, *), let output = engine.photoOutputIfConfigured {
            let coordinator = AVCapturePhotoOutputReadinessCoordinator(photoOutput: output)
            coordinator.delegate = self
            readinessCoordinator = coordinator
            updateReadiness(coordinator.captureReadiness)
        }
    }

    fileprivate func updateReadiness(_ r: AVCapturePhotoOutput.CaptureReadiness) {
        switch r {
        case .ready: readiness = "Ready"; shutterEnabled = true
        case .notReadyMomentarily: readiness = "Busy (momentary)"; shutterEnabled = false
        case .notReadyWaitingForCapture: readiness = "Waiting for capture"; shutterEnabled = false
        case .notReadyWaitingForProcessing: readiness = "Processing"; shutterEnabled = true
        case .sessionNotRunning: readiness = "Session not running"; shutterEnabled = false
        @unknown default: readiness = "Unknown"; shutterEnabled = true
        }
    }

    // MARK: Commands (forwarded to the session queue)

    func selectDevice(_ id: String) {
        selectedDeviceID = id
        exposureManual = false; focusManual = false; wbManual = false; priority = .manual
        engine.selectDevice(id: id, options: options)
    }

    func selectFormat(index: Int) { engine.selectFormat(index: index, options: options) }

    func setExposureAuto() {
        exposureManual = false
        engine.setExposureAuto()
    }

    func setExposureLocked() { engine.setExposureLocked() }

    /// `iso` / `duration` / `aperture` nil = keep current (or "auto" in priority modes).
    func setManualExposure(iso: Float?, duration: Double?, aperture: Float? = nil) {
        exposureManual = true
        engine.setCustomExposure(priority: priority, iso: iso, duration: duration, aperture: aperture)
    }

    func setBias(_ v: Float) { engine.setBias(v) }

    func tapPOI(devicePoint: CGPoint, focus: Bool, expose: Bool) {
        if focus { focusManual = false }
        if expose { exposureManual = false }
        engine.setPointOfInterest(devicePoint, focus: focus, expose: expose)
    }

    func setFocusMode(_ m: AVCaptureDevice.FocusMode) {
        focusManual = false
        engine.setFocusMode(m)
    }

    func setLensPosition(_ p: Float) {
        focusManual = true
        engine.setLensPosition(p)
    }

    func setAFRange(_ r: AVCaptureDevice.AutoFocusRangeRestriction) { engine.setAFRange(r) }
    func setSmoothAF(_ on: Bool) { engine.setSmoothAF(on) }
    func setCAFTracking(_ on: Bool) { engine.setCAFTracking(on) }

    func setWBAuto() {
        wbManual = false
        engine.setWBAuto()
    }

    func setWBLocked() { engine.setWBLocked() }
    func setWBGrayWorld() { wbManual = true; engine.setWBGrayWorld() }

    func setWB(temperature: Float, tint: Float) {
        wbManual = true
        engine.setWB(temperature: temperature, tint: tint)
    }

    func setWBPreset(_ name: String) {
        wbManual = true
        engine.setWBPreset(name)
    }

    func setZoom(_ z: Double, ramp: Bool) { engine.setZoom(z, ramp: ramp) }
    func setTorch(_ level: Float) { engine.setTorch(level) }
    func setLowLightBoost(_ on: Bool) { engine.setLowLightBoost(on) }
    func setVideoHDR(_ on: Bool?) { engine.setVideoHDR(on) }
    func setToneMapping(_ on: Bool) { engine.setToneMapping(on) }
    func setGDC(_ on: Bool) { engine.setGDC(on) }
    func setColorSpace(_ cs: AVCaptureColorSpace) { engine.setColorSpace(cs) }
    func setFrameRate(_ fps: Double?) { engine.setFrameRate(fps) }
    func setAutoFrameRate(_ on: Bool) { engine.setAutoFrameRate(on) }
    func setSmudgeDetection(_ on: Bool) { engine.setSmudgeDetection(on) }
    func setLowLightNR(_ on: Bool) { engine.setLowLightNR(on) }
    func lockConstituent(_ id: String?) { engine.lockConstituent(id) }
    func setExposureSignal(_ name: String, enabled: Bool) { engine.setExposureSignal(name, enabled: enabled) }
    func setExposureSignalsAuto() { engine.setExposureSignalsAuto() }

    func setMode(_ m: MCMode) {
        guard m != mode else { return }
        mode = m
        if m == .video {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.micDenied = !granted
                        self.engine.setMode(.video, withAudio: granted, options: self.options)
                    }
                }
                return
            case .authorized: micDenied = false
            default: micDenied = true
            }
        }
        engine.setMode(m, withAudio: !micDenied, options: options)
    }

    func shutter() {
        if mode == .video {
            engine.toggleRecording(rotation: rotationCoordinator?.videoRotationAngleForHorizonLevelCapture)
            return
        }
        guard shutterEnabled, !limits.photoBlockedByLog else { return }
        // Bayer RAW requires zoom 1.0 and speed prioritization (see capturePhoto header rules).
        if options.raw == .bayer && abs(live.zoom - 1) > 0.001 { engine.setZoom(1, ramp: false) }
        guard let settings = engine.makePhotoSettings(options: options, exposureManual: exposureManual) else {
            appendLog("Photo settings rejected by the active configuration")
            return
        }
        if #available(iOS 17.0, *), let c = readinessCoordinator as? AVCapturePhotoOutputReadinessCoordinator {
            c.startTrackingCaptureRequest(using: settings)
        }
        capturing = true
        engine.capturePhoto(settings: settings, rotation: rotationCoordinator?.videoRotationAngleForHorizonLevelCapture)
    }

    func refreshInfo() { engine.rebuildSnapshot() }

    // MARK: Depth

    func selectDepthFormat(_ index: Int) { engine.selectDepthFormat(index: index) }

    /// Publishes one prepared frame (colouring happened on the depth queue).
    func receiveDepthFrame(_ frame: DepthLiveFrame) {
        guard options.depthStream else { return }
        depthLive = frame
    }

    /// `photo == true`: the last photo's depth map (+ the photo itself); otherwise the current stream frame.
    func exportDepth(photo: Bool) {
        guard !depthExporting else { return }
        depthExportError = nil
        if photo {
            guard let cap = lastDepthCapture else {
                depthExportError = "No photo depth yet — turn on “Depth data delivery”, then take a photo with a depth camera."
                return
            }
            runDepthExport(grid: cap.grid, rgb: cap.rgb, photoData: cap.photoData, ext: cap.photoExtension, label: cap.label)
            return
        }
        let label = DepthExporter.label(prefix: "frame")
        if depthDemoActive {
            guard let g = depthLive?.grid else { depthExportError = "No depth frame yet."; return }
            runDepthExport(grid: g, rgb: nil, photoData: nil, ext: "heic", label: label)
            return
        }
        depthExporting = true
        engine.currentDepthForExport { [weak self] grid in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.depthExporting = false
                guard let grid else {
                    self.depthExportError = "No depth frame yet — turn on “Live depth” on a LiDAR / TrueDepth / dual camera."
                    return
                }
                self.runDepthExport(grid: grid, rgb: nil, photoData: nil, ext: "heic", label: label)
            }
        }
    }

    private func runDepthExport(grid: DepthGrid, rgb: [UInt8]?, photoData: Data?, ext: String, label: String) {
        depthExporting = true
        let style = depthStyle
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome: Result<DepthExportResult, Error> = Result {
                try DepthExporter.export(grid, rgb: rgb, photoData: photoData, photoExtension: ext, label: label, style: style)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.depthExporting = false
                switch outcome {
                case .success(let r):
                    self.depthExport = r
                    self.appendLog("Depth export: \(r.summary)")
                case .failure(let e):
                    self.depthExportError = L("Export failed: \(e.localizedDescription)")
                }
            }
        }
    }

    /// Synthetic scene so the depth UI, overlay and exports can be exercised without hardware.
    private func startDepthDemo() {
        depthDemoActive = true
        status = .live
        options.depthStream = true
        depthStatus = "Demo · synthetic scene (no camera)"
        // `--depth-demo-large` mimics a TrueDepth-sized (640×480) map for performance checks.
        let large = ProcessInfo.processInfo.arguments.contains("--depth-demo-large")
        let (dw, dh) = large ? (640, 480) : (160, 120)
        depthFormats = [MCDepthFormatInfo(id: 0, title: "\(dw)×\(dh)", detail: "Synthetic · 10 fps", active: true)]
        lastDepthCapture = DepthCapture(grid: DepthDemo.grid(width: dw, height: dh), rgb: DepthDemo.rgb(width: dw, height: dh), photoData: nil,
                                        photoExtension: "heic", label: DepthExporter.label(prefix: "photo"), capturedAt: Date())
        depthDemoTask?.cancel()
        depthDemoTask = Task { @MainActor [weak self] in
            var phase = 0.0
            var previous: (near: Float, far: Float)?
            while !Task.isCancelled {
                guard let self else { return }
                let settings = self.depthRenderSettings, prev = previous, ph = phase
                // Same path as the camera: build + colour off the main thread, publish on it.
                let frame = await Task.detached(priority: .utility) {
                    DepthLive.build(DepthDemo.grid(width: dw, height: dh, phase: ph), settings: settings, previousRange: prev)
                }.value
                previous = (frame.near, frame.far)
                self.receiveDepthFrame(frame)
                phase += 0.15
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func captureDropped(uniqueID: Int64, reason: String) {
        capturing = false
        lastMessage = reason
        if #available(iOS 17.0, *), let c = readinessCoordinator as? AVCapturePhotoOutputReadinessCoordinator {
            c.stopTrackingCaptureRequest(using: uniqueID)
        }
    }

    // MARK: Private

    /// Setting an unsupported angle on a connection raises an exception, so check first.
    private static func applyPreviewRotation(_ angle: CGFloat, to layer: AVCaptureVideoPreviewLayer?) {
        guard let conn = layer?.connection, conn.isVideoRotationAngleSupported(angle) else { return }
        conn.videoRotationAngle = angle
    }

    private func rebuildRotationCoordinator() {
        rotationObservation = nil
        rotationCoordinator = nil
        guard let device = engine.currentDeviceForUI else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        Self.applyPreviewRotation(coordinator.videoRotationAngleForHorizonLevelPreview, to: previewLayer)
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] c, _ in
            let angle = c.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor [weak self] in
                Self.applyPreviewRotation(angle, to: self?.previewLayer)
                // Analysis frames follow the *preview* angle so zebra/peaking line up on screen.
                self?.engine.setAnalysisRotation(angle)
            }
        }
        engine.setAnalysisRotation(coordinator.videoRotationAngleForHorizonLevelPreview)
    }

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 15.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let g = m?.gravity else { return }
            Task { @MainActor [weak self] in
                // Roll relative to the horizon for a portrait-held device; pitch = tilt toward the scene.
                self?.rollDegrees = atan2(g.x, -g.y) * 180 / .pi
                self?.pitchDegrees = asin(max(-1, min(1, -g.z))) * 180 / .pi
            }
        }
    }

    private func observeSessionNotifications() {
        let nc = NotificationCenter.default
        notificationTokens.append(nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: engine.session, queue: .main) { [weak self] note in
            var reason = "Interrupted"
            if let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
               let r = AVCaptureSession.InterruptionReason(rawValue: raw) {
                switch r {
                case .videoDeviceNotAvailableInBackground: reason = "Camera unavailable in background"
                case .audioDeviceInUseByAnotherClient: reason = "Microphone in use by another app"
                case .videoDeviceInUseByAnotherClient: reason = "Camera in use by another app"
                case .videoDeviceNotAvailableWithMultipleForegroundApps: reason = "Camera unavailable in Split View / Slide Over / Stage Manager"
                case .videoDeviceNotAvailableDueToSystemPressure: reason = "Stopped due to thermal/system pressure"
                case .sensitiveContentMitigationActivated: reason = "Sensitive content mitigation active"
                @unknown default: reason = L("Interrupted (\(raw))")
                }
            }
            Task { @MainActor [weak self] in
                self?.status = .interrupted(reason)
                self?.appendLog("Session interrupted: \(reason)")
            }
        })
        notificationTokens.append(nc.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: engine.session, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.appendLog("Interruption ended")
                self.engine.restartAfterError()   // re-checks isRunning and publishes the real status
            }
        })
        notificationTokens.append(nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: engine.session, queue: .main) { [weak self] note in
            let err = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "Unknown runtime error"
            Task { @MainActor [weak self] in
                guard self?.depthDemoActive != true else { return }   // demo mode has no real session to fail
                self?.status = .failed(err)
                self?.appendLog("Runtime error: \(err)")
                self?.engine.restartAfterError()
            }
        })
    }
}

@available(iOS 17.0, *)
extension ManualCameraController: AVCapturePhotoOutputReadinessCoordinatorDelegate {
    nonisolated func readinessCoordinator(_ coordinator: AVCapturePhotoOutputReadinessCoordinator,
                                          captureReadinessDidChange captureReadiness: AVCapturePhotoOutput.CaptureReadiness) {
        Task { @MainActor [weak self] in self?.updateReadiness(captureReadiness) }
    }
}

// MARK: - Engine (session-queue confined)

final class ManualCameraEngine: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "com.1moby.allsensors.manualcamera.session")
    private let dataQueue = DispatchQueue(label: "com.1moby.allsensors.manualcamera.analysis", qos: .userInitiated)

    weak var owner: ManualCameraController?

    private var deviceInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let dataOutput = AVCaptureVideoDataOutput()
    // Depth (TrueDepth / LiDAR / dual-camera) — only attached while `options.depthStream` is on.
    private let depthOutput = AVCaptureDepthDataOutput()
    private let depthQueue = DispatchQueue(label: "com.1moby.allsensors.manualcamera.depth", qos: .userInitiated)
    private let depthShared = MCDepthShared()
    private var lastDepthPost: CFTimeInterval = 0          // depthQueue only
    private var lastLiveRange: (near: Float, far: Float)?  // depthQueue only
    private let latestDepthLock = NSLock()
    private var latestDepthData: AVDepthData?
    private var configured = false
    private var options = MCOptions()
    private var mode: MCMode = .photo
    private var discovered: [AVCaptureDevice] = []
    private var sampler: DispatchSourceTimer?
    private var inFlight: [Int64: MCPhotoProcessor] = [:]
    private var recordingStart: Date?
    private var controlsDelegate: AnyObject?

    private var analysisAngle: CGFloat = 90   // session queue
    // Analysis state (dataQueue only).
    private var lastAnalysis: CFTimeInterval = 0
    private var frameTimes: [CFTimeInterval] = []
    private var lastFrameAt: CFTimeInterval = 0

    /// Read-only conveniences for the main actor (AVCaptureDevice getters are thread-safe).
    var currentDeviceForUI: AVCaptureDevice? { deviceInput?.device }
    var photoOutputIfConfigured: AVCapturePhotoOutput? { configured ? photoOutput : nil }

    private func post(_ body: @escaping @MainActor (ManualCameraController) -> Void) {
        Task { @MainActor [weak self] in
            guard let owner = self?.owner else { return }
            body(owner)
        }
    }

    private func log(_ s: String) {
        appLog("[ManualCamera] \(s)")
        post { $0.appendLog(s) }
    }

    // MARK: Discovery

    static var allDeviceTypes: [AVCaptureDevice.DeviceType] {
        var types: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
            .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera,
            .builtInTrueDepthCamera, .builtInLiDARDepthCamera,
            .continuityCamera, .external,
        ]
        if #available(iOS 27.1, *) {
            types += [.builtInOuterUltraWideCamera, .builtInInnerUltraWideCamera]
        }
        return types
    }

    static func typeName(_ t: AVCaptureDevice.DeviceType) -> String {
        switch t {
        case .builtInWideAngleCamera: return "Wide"
        case .builtInUltraWideCamera: return "Ultra Wide"
        case .builtInTelephotoCamera: return "Telephoto"
        case .builtInDualCamera: return "Dual (virtual)"
        case .builtInDualWideCamera: return "Dual Wide (virtual)"
        case .builtInTripleCamera: return "Triple (virtual)"
        case .builtInTrueDepthCamera: return "TrueDepth"
        case .builtInLiDARDepthCamera: return "LiDAR Depth"
        case .continuityCamera: return "Continuity Camera"
        case .external: return "External (USB-C/UVC)"
        default:
            if #available(iOS 27.1, *) {
                if t == .builtInOuterUltraWideCamera { return "Outer Ultra Wide" }
                if t == .builtInInnerUltraWideCamera { return "Inner Ultra Wide" }
            }
            return t.rawValue.replacingOccurrences(of: "AVCaptureDeviceType", with: "")
        }
    }

    static func positionName(_ p: AVCaptureDevice.Position) -> String {
        switch p {
        case .back: return "Back"
        case .front: return "Front"
        case .unspecified: return "External"
        @unknown default: return "?"
        }
    }

    static func switchingName(_ b: AVCaptureDevice.PrimaryConstituentDeviceSwitchingBehavior) -> String {
        switch b {
        case .unsupported: return "Unsupported"
        case .auto: return "Auto"
        case .restricted: return "Restricted"
        case .locked: return "Locked"
        @unknown default: return "Unknown"
        }
    }

    private func discover() -> [AVCaptureDevice] {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: Self.allDeviceTypes, mediaType: .video, position: .unspecified)
        return session.devices
    }

    private func deviceInfo(_ d: AVCaptureDevice) -> MCDeviceInfo {
        MCDeviceInfo(
            id: d.uniqueID,
            name: d.localizedName,
            typeName: Self.typeName(d.deviceType),
            position: Self.positionName(d.position),
            isVirtual: d.isVirtualDevice,
            constituents: d.constituentDevices.map { Self.typeName($0.deviceType) },
            switchOverZooms: d.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue },
            switchingBehavior: Self.switchingName(d.primaryConstituentDeviceSwitchingBehavior)
        )
    }

    /// Permission denied: still enumerate hardware so the capability tab has content.
    func discoverOnly() {
        queue.async { [self] in
            discovered = discover()
            let infos = discovered.map(deviceInfo)
            let sections = Self.sdkFeatureSections() + discovered.flatMap(Self.deviceSections)
            post { c in
                c.devices = infos
                c.infoSections = sections
            }
        }
    }

    // MARK: Session lifecycle

    func startSession(options: MCOptions) {
        queue.async { [self] in
            self.options = options
            if !configured {
                discovered = discover()
                let infos = discovered.map(deviceInfo)
                post { $0.devices = infos }
                // Prefer the most capable back camera: triple → dual wide → dual → wide.
                let preferred: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
                let device = preferred.lazy.compactMap { t in self.discovered.first { $0.deviceType == t && $0.position == .back } }.first
                    ?? discovered.first
                guard let device else {
                    #if targetEnvironment(simulator)
                    let why = "The iOS Simulator has no camera hardware. Capability and SDK information is still listed below; run on a real iPhone or iPad for live capture."
                    #else
                    let why = "No camera was found on this device."
                    #endif
                    post { c in
                        c.status = .unavailable(why)
                        c.infoSections = Self.sdkFeatureSections()
                    }
                    return
                }
                session.beginConfiguration()
                if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
                guard attachInput(device) else {
                    session.commitConfiguration()
                    post { $0.status = .failed(L("Could not open \(device.localizedName)")) }
                    return
                }
                if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
                if session.canAddOutput(dataOutput) {
                    session.addOutput(dataOutput)
                    dataOutput.alwaysDiscardsLateVideoFrames = true
                    if dataOutput.availableVideoPixelFormatTypes.contains(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
                        dataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
                    }
                    dataOutput.setSampleBufferDelegate(self, queue: dataQueue)
                }
                session.commitConfiguration()
                reapplyOutputs()
                configureControls()
                configured = true
                let id = device.uniqueID
                post { c in
                    c.selectedDeviceID = id
                    c.engineDidConfigure(device: device)
                }
            }
            if !session.isRunning { session.startRunning() }
            startSampler()
            rebuildSnapshotOnQueue()
            let running = session.isRunning
            post { $0.status = running ? .live : .failed("Session failed to start") }
        }
    }

    func stopSession() {
        queue.async { [self] in
            sampler?.cancel()
            sampler = nil
            if movieOutput.isRecording { movieOutput.stopRecording() }
            if let d = deviceInput?.device, d.hasTorch, d.torchMode != .off, (try? d.lockForConfiguration()) != nil {
                d.torchMode = .off
                d.unlockForConfiguration()
            }
            if session.isRunning { session.stopRunning() }
        }
    }

    func restartAfterError() {
        queue.async { [self] in
            guard configured else { return }
            if !session.isRunning { session.startRunning() }
            let running = session.isRunning
            post { $0.status = running ? .live : .failed("Restart failed") }
        }
    }

    @discardableResult
    private func attachInput(_ device: AVCaptureDevice) -> Bool {
        if let old = deviceInput { session.removeInput(old) }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            if let old = deviceInput, session.canAddInput(old) { session.addInput(old) }
            return false
        }
        session.addInput(input)
        deviceInput = input
        return true
    }

    func selectDevice(id: String, options: MCOptions) {
        queue.async { [self] in
            guard let device = discovered.first(where: { $0.uniqueID == id }), configured else { return }
            session.beginConfiguration()
            let ok = attachInput(device)
            if mode == .photo, session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
            if mode == .video, session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            self.options = options
            session.commitConfiguration()
            reapplyOutputs()   // second pass: reads the new device's settled activeFormat
            configureControls()
            log(ok ? "Switched to \(device.localizedName)" : "Could not switch to \(device.localizedName)")
            rebuildSnapshotOnQueue()
            post { $0.engineDidConfigure(device: device) }
        }
    }

    func selectFormat(index: Int, options: MCOptions) {
        withDevice("format") { d in
            guard d.formats.indices.contains(index) else { return }
            d.activeFormat = d.formats[index]   // session switches to .inputPriority automatically
        } after: { [self] in
            reapplyOutputs()
            configureControls()
            log("Active format → #\(index)")
        }
    }

    func updateOptions(_ o: MCOptions) {
        queue.async { [self] in
            let needsReconfig = o.raw != options.raw || o.depth != options.depth || o.matte != options.matte
                || o.constantColor != options.constantColor || o.zeroShutterLag != options.zeroShutterLag
                || o.responsive != options.responsive || o.fastCapture != options.fastCapture
                || o.deferred != options.deferred || o.maxDimIndex != options.maxDimIndex
                || o.movieCodec != options.movieCodec || o.stabilization != options.stabilization
                || o.depthStream != options.depthStream || o.depthFiltered != options.depthFiltered
            options = o
            guard configured, needsReconfig else { return }
            reapplyOutputs()
            rebuildSnapshotOnQueue()
        }
    }

    func setMode(_ m: MCMode, withAudio: Bool, options: MCOptions) {
        queue.async { [self] in
            guard configured else { mode = m; return }
            mode = m
            self.options = options
            session.beginConfiguration()
            if m == .video {
                if session.sessionPreset != .inputPriority, session.canSetSessionPreset(.high) { session.sessionPreset = .high }
                if !session.outputs.contains(movieOutput) {
                    if !session.canAddOutput(movieOutput), session.outputs.contains(dataOutput) {
                        // Some devices can't run a movie output next to a video data output:
                        // drop the analysis output (histogram pauses) rather than lose recording.
                        session.removeOutput(dataOutput)
                    }
                    if !session.canAddOutput(movieOutput), session.outputs.contains(depthOutput) {
                        // Recording wins over the depth overlay on cameras that can't do both.
                        session.removeOutput(depthOutput)
                        post { $0.depthStatus = "Depth overlay paused: this camera can't stream depth while recording video"; $0.depthLive = nil }
                    }
                    if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
                }
                if #available(iOS 26.0, *), withAudio {
                    session.configuresApplicationAudioSessionForBluetoothHighQualityRecording = true
                }
                if withAudio, audioInput == nil, let mic = AVCaptureDevice.default(for: .audio),
                   let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
                    session.addInput(input)
                    audioInput = input
                }
            } else {
                if movieOutput.isRecording { movieOutput.stopRecording() }
                if session.outputs.contains(movieOutput) { session.removeOutput(movieOutput) }
                if !session.outputs.contains(dataOutput), session.canAddOutput(dataOutput) { session.addOutput(dataOutput) }
                if let a = audioInput { session.removeInput(a); audioInput = nil }
                if session.sessionPreset != .inputPriority, session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
            }
            session.commitConfiguration()
            reapplyOutputs()
            configureControls()
            log("Mode → \(m.rawValue)\(m == .video && !withAudio ? " (no microphone access — silent video)" : "")")
            rebuildSnapshotOnQueue()
        }
    }

    private func reapplyOutputs() {
        session.beginConfiguration()
        applyOutputConfiguration()
        session.commitConfiguration()
    }

    /// Re-applied after every device / format / option change — many output properties reset
    /// or become unsupported when the active format changes.
    private func applyOutputConfiguration() {
        guard let device = deviceInput?.device else { return }
        let format = device.activeFormat

        // Photo output -------------------------------------------------------------------
        if session.outputs.contains(photoOutput) {
            let dims = format.supportedMaxPhotoDimensions
            if !dims.isEmpty {
                let sorted = dims.sorted { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
                let i = options.maxDimIndex < 0 ? sorted.count - 1 : min(options.maxDimIndex, sorted.count - 1)
                photoOutput.maxPhotoDimensions = sorted[i]
            }
            photoOutput.maxPhotoQualityPrioritization = .quality
            if photoOutput.isAppleProRAWSupported {
                photoOutput.isAppleProRAWEnabled = options.raw == .proRAW
            }
            if photoOutput.isDepthDataDeliverySupported {
                if options.depth { ensureDepthCompatibleZoom(device) }
                photoOutput.isDepthDataDeliveryEnabled = options.depth
            }
            if photoOutput.isPortraitEffectsMatteDeliverySupported {
                photoOutput.isPortraitEffectsMatteDeliveryEnabled = options.matte && photoOutput.isDepthDataDeliveryEnabled
            }
            if photoOutput.isZeroShutterLagSupported {
                photoOutput.isZeroShutterLagEnabled = options.zeroShutterLag
            }
            if photoOutput.isResponsiveCaptureSupported {
                photoOutput.isResponsiveCaptureEnabled = options.responsive
            }
            if photoOutput.isFastCapturePrioritizationSupported {
                photoOutput.isFastCapturePrioritizationEnabled = options.fastCapture && photoOutput.isResponsiveCaptureEnabled
            }
            if photoOutput.isAutoDeferredPhotoDeliverySupported {
                photoOutput.isAutoDeferredPhotoDeliveryEnabled = options.deferred
            }
            if #available(iOS 18.0, *), photoOutput.isConstantColorSupported {
                photoOutput.isConstantColorEnabled = options.constantColor
            }
        }

        // Movie output ---------------------------------------------------------------------
        if session.outputs.contains(movieOutput), let conn = movieOutput.connection(with: .video) {
            if movieOutput.availableVideoCodecTypes.contains(options.movieCodec) {
                movieOutput.setOutputSettings([AVVideoCodecKey: options.movieCodec], for: conn)
            }
            if conn.isVideoStabilizationSupported {
                let mode = format.isVideoStabilizationModeSupported(options.stabilization) || options.stabilization == .auto
                    ? options.stabilization : .auto
                conn.preferredVideoStabilizationMode = mode
            }
        }

        // Analysis output ------------------------------------------------------------------
        if let conn = dataOutput.connection(with: .video) {
            if conn.isVideoRotationAngleSupported(analysisAngle) { conn.videoRotationAngle = analysisAngle }
            if conn.isVideoMirroringSupported {
                conn.automaticallyAdjustsVideoMirroring = false
                conn.isVideoMirrored = device.position == .front   // match the preview layer's mirroring
            }
        }

        applyDepthStream(device: device, format: format)
    }

    // MARK: Depth stream

    static func depthSourceName(_ d: AVCaptureDevice) -> String {
        switch d.deviceType {
        case .builtInLiDARDepthCamera: return "LiDAR"
        case .builtInTrueDepthCamera: return "TrueDepth"
        case .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera: return "Dual-camera disparity"
        default: return d.localizedName
        }
    }

    static func depthTypeName(_ sub: FourCharCode) -> String {
        switch sub {
        case kCVPixelFormatType_DepthFloat32: return "Depth 32-bit (m)"
        case kCVPixelFormatType_DepthFloat16: return "Depth 16-bit (m)"
        case kCVPixelFormatType_DisparityFloat32: return "Disparity 32-bit (1/m)"
        case kCVPixelFormatType_DisparityFloat16: return "Disparity 16-bit (1/m)"
        default: return fourCC(sub)
        }
    }

    /// Adds / removes the depth output so the session graph only changes when the user asks.
    /// Runs inside begin/commitConfiguration (via `applyOutputConfiguration`).
    private func applyDepthStream(device: AVCaptureDevice, format: AVCaptureDevice.Format) {
        let supported = !format.supportedDepthDataFormats.isEmpty
        depthShared.update(mirrored: device.position == .front, source: Self.depthSourceName(device))
        if options.depthStream, supported { ensureDepthCompatibleZoom(device) }
        func detach() {
            if session.outputs.contains(depthOutput) { session.removeOutput(depthOutput) }
            latestDepthLock.lock(); latestDepthData = nil; latestDepthLock.unlock()
        }
        guard options.depthStream else {
            detach()
            post { $0.depthStatus = supported ? "Off" : "This camera has no depth sensor"; $0.depthLive = nil }
            return
        }
        guard supported else {
            detach()
            post { $0.depthStatus = "This camera has no depth sensor — pick LiDAR, TrueDepth or a dual / triple camera"; $0.depthLive = nil }
            return
        }
        if !session.outputs.contains(depthOutput) {
            guard session.canAddOutput(depthOutput) else {
                post { $0.depthStatus = "Depth can't run next to the current outputs on this camera (try Photo mode)"; $0.depthLive = nil }
                return
            }
            session.addOutput(depthOutput)
            depthOutput.alwaysDiscardsLateDepthData = true
            depthOutput.setDelegate(self, callbackQueue: depthQueue)
        }
        depthOutput.isFilteringEnabled = options.depthFiltered
        let source = Self.depthSourceName(device)
        var text = L("Waiting for depth frames · \(LS(source))")
        if let active = device.activeDepthDataFormat {
            let dims = CMVideoFormatDescriptionGetDimensions(active.formatDescription)
            text = L("Live · \(LS(source)) · \(dims.width)×\(dims.height) · \(Self.depthTypeName(CMFormatDescriptionGetMediaSubType(active.formatDescription)))")
        }
        post { $0.depthStatus = text }
    }

    /// Chooses a depth map format for the active video format (must be one of its supported formats).
    func setDepthRender(_ settings: DepthRenderSettings) { depthShared.update(render: settings) }

    func selectDepthFormat(index: Int) {
        withDevice("depth format") { d in
            let list = d.activeFormat.supportedDepthDataFormats
            guard list.indices.contains(index) else { return }
            d.activeDepthDataFormat = list[index]
        } after: { [self] in
            reapplyOutputs()
            rebuildSnapshotOnQueue()
        }
    }

    /// Latest streamed depth frame, upright (EXIF orientation of the current rotation, not mirrored).
    func currentDepthForExport(_ done: @escaping (DepthGrid?) -> Void) {
        depthQueue.async { [self] in
            latestDepthLock.lock(); let data = latestDepthData; latestDepthLock.unlock()
            let shared = depthShared.snapshot()
            guard let data, let grid = DepthGrid.make(from: data, source: shared.source) else { done(nil); return }
            done(grid.oriented(DepthOrientation.exif(angle: shared.angle, mirrored: false)))
        }
    }

    func setAnalysisRotation(_ angle: CGFloat) {
        depthShared.update(angle: angle)
        queue.async { [self] in
            analysisAngle = angle
            if let conn = dataOutput.connection(with: .video), conn.isVideoRotationAngleSupported(angle) {
                conn.videoRotationAngle = angle
            }
        }
    }

    // MARK: Device control helpers

    /// Runs `body` with the configuration lock held, then rebuilds the limits snapshot.
    private func withDevice(_ what: String, _ body: @escaping (AVCaptureDevice) -> Void, after: (() -> Void)? = nil) {
        queue.async { [self] in
            guard let d = deviceInput?.device else { return }
            do {
                try d.lockForConfiguration()
                body(d)
                d.unlockForConfiguration()
                after?()
                rebuildSnapshotOnQueue()
            } catch {
                log("lockForConfiguration failed (\(what)): \(error.localizedDescription)")
            }
        }
    }

    /// Same as `withDevice` but without the (comparatively expensive) snapshot rebuild — for
    /// continuously dragged sliders.
    private func quick(_ body: @escaping (AVCaptureDevice) -> Void) {
        queue.async { [self] in
            guard let d = deviceInput?.device, (try? d.lockForConfiguration()) != nil else { return }
            body(d)
            d.unlockForConfiguration()
        }
    }

    // MARK: Exposure

    func setExposureAuto() {
        quick { d in
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        }
    }

    func setExposureLocked() {
        quick { d in
            if d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
        }
    }

    func setCustomExposure(priority: MCExposurePriority, iso: Float?, duration: Double?, aperture: Float?) {
        quick { d in
            guard d.isExposureModeSupported(.custom) else { return }
            let f = d.activeFormat
            let isoValue: Float = iso.map { max(f.minISO, min(f.maxISO, $0)) } ?? AVCaptureDevice.currentISO
            let durValue: CMTime = duration.map {
                let s = max(f.minExposureDuration.seconds, min(f.maxExposureDuration.seconds, $0))
                return CMTime(seconds: s, preferredTimescale: 1_000_000_000)
            } ?? AVCaptureDevice.currentExposureDuration

            if #available(iOS 27.0, *), priority != .manual || aperture != nil {
                let ap: Float = {
                    if priority == .aperture, let a = aperture {
                        return max(f.minLensAperture, min(f.maxLensAperture, a))
                    }
                    return priority == .aperture ? AVCaptureDevice.currentLensAperture : AVCaptureDevice.autoLensAperture
                }()
                let du: CMTime = priority == .shutter ? durValue : (priority == .manual ? durValue : AVCaptureDevice.autoExposureDuration)
                let io: Float = priority == .iso ? isoValue : (priority == .manual ? isoValue : AVCaptureDevice.autoISO)
                let apUse: Float = priority == .manual ? (aperture.map { max(f.minLensAperture, min(f.maxLensAperture, $0)) } ?? AVCaptureDevice.currentLensAperture) : ap
                if f.supportsExposureModeCustom(lensAperture: apUse, duration: du, iso: io) {
                    d.setExposureModeCustom(lensAperture: apUse, duration: du, iso: io, completionHandler: nil)
                    return
                }
            }
            d.setExposureModeCustom(duration: durValue, iso: isoValue, completionHandler: nil)
        }
    }

    func setBias(_ v: Float) {
        quick { d in
            d.setExposureTargetBias(max(d.minExposureTargetBias, min(d.maxExposureTargetBias, v)), completionHandler: nil)
        }
    }

    func setPointOfInterest(_ p: CGPoint, focus: Bool, expose: Bool) {
        let point = CGPoint(x: max(0, min(1, p.x)), y: max(0, min(1, p.y)))
        quick { d in
            if focus, d.isFocusPointOfInterestSupported {
                d.focusPointOfInterest = point
                if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                else if d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus }
            }
            if expose, d.isExposurePointOfInterestSupported {
                d.exposurePointOfInterest = point
                if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            }
            d.isSubjectAreaChangeMonitoringEnabled = true
        }
    }

    // MARK: Focus

    func setFocusMode(_ m: AVCaptureDevice.FocusMode) {
        quick { d in if d.isFocusModeSupported(m) { d.focusMode = m } }
    }

    func setLensPosition(_ p: Float) {
        quick { d in
            guard d.isLockingFocusWithCustomLensPositionSupported else { return }
            d.setFocusModeLocked(lensPosition: max(0, min(1, p)), completionHandler: nil)
        }
    }

    func setAFRange(_ r: AVCaptureDevice.AutoFocusRangeRestriction) {
        quick { d in if d.isAutoFocusRangeRestrictionSupported { d.autoFocusRangeRestriction = r } }
    }

    func setSmoothAF(_ on: Bool) {
        quick { d in if d.isSmoothAutoFocusSupported { d.isSmoothAutoFocusEnabled = on } }
    }

    func setCAFTracking(_ on: Bool) {
        guard #available(iOS 27.0, *) else { return }
        quick { d in
            if d.activeFormat.isContinuousAutoFocusTrackingSupported { d.isContinuousAutoFocusTrackingEnabled = on }
        }
    }

    // MARK: White balance

    func setWBAuto() {
        quick { d in
            if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
        }
    }

    func setWBLocked() {
        quick { d in if d.isWhiteBalanceModeSupported(.locked) { d.whiteBalanceMode = .locked } }
    }

    func setWBGrayWorld() {
        quick { d in
            guard d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            d.setWhiteBalanceModeLocked(with: Self.clamp(d.grayWorldDeviceWhiteBalanceGains, max: d.maxWhiteBalanceGain), completionHandler: nil)
        }
    }

    func setWB(temperature: Float, tint: Float) {
        quick { d in
            guard d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            let tt = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: temperature, tint: max(-150, min(150, tint)))
            let gains = d.deviceWhiteBalanceGains(for: tt)
            d.setWhiteBalanceModeLocked(with: Self.clamp(gains, max: d.maxWhiteBalanceGain), completionHandler: nil)
        }
    }

    /// iOS 26 named presets — converted through gains and clamped (the dedicated
    /// temperature/tint setter throws on out-of-range values).
    func setWBPreset(_ name: String) {
        guard #available(iOS 26.0, *) else { return }
        let tt: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues
        switch name {
        case "Tungsten": tt = .tungsten
        case "Fluorescent": tt = .fluorescent
        case "Daylight": tt = .daylight
        case "Cloudy": tt = .cloudy
        default: tt = .shadow
        }
        setWB(temperature: tt.temperature, tint: tt.tint)
    }

    static func clamp(_ g: AVCaptureDevice.WhiteBalanceGains, max m: Float) -> AVCaptureDevice.WhiteBalanceGains {
        func c(_ v: Float) -> Float { Swift.max(1, Swift.min(m, v.isFinite ? v : 1)) }
        return AVCaptureDevice.WhiteBalanceGains(redGain: c(g.redGain), greenGain: c(g.greenGain), blueGain: c(g.blueGain))
    }

    // MARK: Zoom / torch / image pipeline

    /// While depth is being delivered (depth stream attached, or photo depth enabled) virtual
    /// devices only accept the zoom ranges in `supportedVideoZoomRangesForDepthDataDelivery`;
    /// any other value raises an (uncatchable) exception unless the format allows zoom outside them.
    /// Returns the nearest allowed zoom factor.
    func depthSafeZoom(_ z: CGFloat, _ d: AVCaptureDevice, assumeDepth: Bool = false) -> CGFloat {
        let depthActive = assumeDepth || session.outputs.contains(depthOutput) || photoOutput.isDepthDataDeliveryEnabled
        guard depthActive else { return z }
        let f = d.activeFormat
        var ranges: [ClosedRange<CGFloat>] = []
        if #available(iOS 17.2, *) {
            guard !f.zoomFactorsOutsideOfVideoZoomRangesForDepthDeliverySupported else { return z }
            ranges = f.supportedVideoZoomRangesForDepthDataDelivery
        } else {
            // iOS 17.0–17.1: a list of discrete factors.
            ranges = f.supportedVideoZoomFactorsForDepthDataDelivery.map { $0...$0 }
        }
        guard !ranges.isEmpty else { return z }
        var best = z, bestDistance = CGFloat.greatestFiniteMagnitude
        for r in ranges {
            let c = min(max(z, r.lowerBound), r.upperBound)
            if abs(c - z) < bestDistance { best = c; bestDistance = abs(c - z) }
        }
        return best
    }

    /// Called when depth delivery is about to be enabled: the current zoom must already be allowed.
    private func ensureDepthCompatibleZoom(_ device: AVCaptureDevice) {
        let current = device.videoZoomFactor
        let safe = depthSafeZoom(current, device, assumeDepth: true)
        guard abs(safe - current) > 0.0001, (try? device.lockForConfiguration()) != nil else { return }
        if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
        device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, min(device.maxAvailableVideoZoomFactor, safe))
        device.unlockForConfiguration()
        log("Zoom moved to \(String(format: "%.2f", Double(safe)))× — the nearest zoom this camera allows while delivering depth")
    }

    func setZoom(_ z: Double, ramp: Bool) {
        quick { [self] d in
            let clamped = CGFloat(max(Double(d.minAvailableVideoZoomFactor), min(Double(d.maxAvailableVideoZoomFactor), z)))
            let v = depthSafeZoom(clamped, d)
            if ramp { d.ramp(toVideoZoomFactor: v, withRate: 4) } else {
                if d.isRampingVideoZoom { d.cancelVideoZoomRamp() }
                d.videoZoomFactor = v
            }
        }
    }

    func setTorch(_ level: Float) {
        quick { [weak self] d in
            guard d.hasTorch else { return }
            if level <= 0.001 {
                if d.isTorchModeSupported(.off) { d.torchMode = .off }
            } else if d.isTorchModeSupported(.on) {
                do { try d.setTorchModeOn(level: min(level, AVCaptureDevice.maxAvailableTorchLevel)) }
                catch { self?.log("Torch: \(error.localizedDescription)") }
            }
        }
    }

    func setLowLightBoost(_ on: Bool) {
        withDevice("low light boost") { d in
            if d.isLowLightBoostSupported { d.automaticallyEnablesLowLightBoostWhenAvailable = on }
        }
    }

    /// nil = automatic.
    func setVideoHDR(_ on: Bool?) {
        withDevice("video HDR") { d in
            guard d.activeFormat.isVideoHDRSupported else { return }
            if let on {
                d.automaticallyAdjustsVideoHDREnabled = false
                d.isVideoHDREnabled = on
            } else {
                d.automaticallyAdjustsVideoHDREnabled = true
            }
        }
    }

    func setToneMapping(_ on: Bool) {
        withDevice("tone mapping") { d in
            if d.activeFormat.isGlobalToneMappingSupported { d.isGlobalToneMappingEnabled = on }
        }
    }

    func setGDC(_ on: Bool) {
        withDevice("GDC") { d in
            if d.isGeometricDistortionCorrectionSupported { d.isGeometricDistortionCorrectionEnabled = on }
        }
    }

    func setColorSpace(_ cs: AVCaptureColorSpace) {
        queue.async { [self] in
            session.automaticallyConfiguresCaptureDeviceForWideColor = false
        }
        withDevice("color space") { d in
            if d.activeFormat.supportedColorSpaces.contains(cs) { d.activeColorSpace = cs }
        }
    }

    /// nil = reset to the format default.
    func setFrameRate(_ fps: Double?) {
        withDevice("frame rate") { d in
            if #available(iOS 18.0, *), d.isAutoVideoFrameRateEnabled { d.isAutoVideoFrameRateEnabled = false }
            guard let fps else {
                d.activeVideoMinFrameDuration = .invalid
                d.activeVideoMaxFrameDuration = .invalid
                return
            }
            guard let range = d.activeFormat.videoSupportedFrameRateRanges.first(where: { fps >= $0.minFrameRate - 0.001 && fps <= $0.maxFrameRate + 0.001 }) else { return }
            let clamped = max(range.minFrameRate, min(range.maxFrameRate, fps))
            var duration = CMTime(value: 1000, timescale: CMTimeScale((clamped * 1000).rounded()))
            if clamped >= range.maxFrameRate - 0.001 { duration = range.minFrameDuration }
            if clamped <= range.minFrameRate + 0.001 { duration = range.maxFrameDuration }
            d.activeVideoMinFrameDuration = duration
            d.activeVideoMaxFrameDuration = duration
        }
    }

    func setAutoFrameRate(_ on: Bool) {
        guard #available(iOS 18.0, *) else { return }
        withDevice("auto frame rate") { d in
            if d.activeFormat.isAutoVideoFrameRateSupported { d.isAutoVideoFrameRateEnabled = on }
        }
    }

    func setSmudgeDetection(_ on: Bool) {
        guard #available(iOS 26.0, *) else { return }
        queue.async { [self] in
            guard let d = deviceInput?.device, d.activeFormat.isCameraLensSmudgeDetectionSupported else { return }
            session.beginConfiguration()
            if (try? d.lockForConfiguration()) != nil {
                d.setCameraLensSmudgeDetectionEnabled(on, detectionInterval: CMTime(seconds: 10, preferredTimescale: 600))
                d.unlockForConfiguration()
            }
            session.commitConfiguration()
            rebuildSnapshotOnQueue()
        }
    }

    func setLowLightNR(_ on: Bool) {
        guard #available(iOS 27.0, *) else { return }
        queue.async { [self] in
            // iOS 27: a per-connection setting — applied to every video connection that supports it.
            session.beginConfiguration()
            for conn in session.connections where conn.isLowLightVideoNoiseReductionSupported {
                conn.automaticallyEnablesLowLightVideoNoiseReduction = false
                conn.isLowLightVideoNoiseReductionEnabled = on
            }
            session.commitConfiguration()
            rebuildSnapshotOnQueue()
        }
    }

    /// iOS 27: lock a virtual device to one constituent (nil = back to auto switching).
    func lockConstituent(_ id: String?) {
        withDevice("constituent lock") { d in
            guard d.isVirtualDevice else { return }
            if let id {
                guard #available(iOS 27.0, *), d.isPrimaryConstituentDeviceSwitchingBehaviorLockedWithDeviceSupported,
                      let c = d.constituentDevices.first(where: { $0.uniqueID == id }) else { return }
                d.setPrimaryConstituentDeviceSwitchingBehaviorLockedWith(c)
            } else if d.primaryConstituentDeviceSwitchingBehavior != .unsupported {
                d.setPrimaryConstituentDeviceSwitchingBehavior(.auto, restrictedSwitchingBehaviorConditions: [])
            }
        }
    }

    func setExposureSignal(_ name: String, enabled: Bool) {
        guard #available(iOS 27.0, *) else { return }
        withDevice("exposure signals") { d in
            let sig = AVCaptureDeviceExposureSignal(rawValue: name)
            guard d.supportedExposureSignals.contains(sig) else { return }
            var set = d.enabledExposureSignals
            d.automaticallyEnablesExposureSignals = false
            if enabled { set.insert(sig) } else { set.remove(sig) }
            d.enabledExposureSignals = set.intersection(d.supportedExposureSignals)
        }
    }

    func setExposureSignalsAuto() {
        guard #available(iOS 27.0, *) else { return }
        withDevice("exposure signals") { d in d.automaticallyEnablesExposureSignals = true }
    }

    // MARK: Photo capture

    /// Built on the main actor (needed by the readiness coordinator); only reads output state.
    func makePhotoSettings(options o: MCOptions, exposureManual: Bool) -> AVCapturePhotoSettings? {
        guard configured, session.outputs.contains(photoOutput) else { return nil }
        let codec: AVVideoCodecType = photoOutput.availablePhotoCodecTypes.contains(o.photoCodec) ? o.photoCodec
            : (photoOutput.availablePhotoCodecTypes.first ?? .jpeg)
        var settings: AVCapturePhotoSettings
        var isBayer = false

        if o.raw != .off {
            let types = photoOutput.availableRawPhotoPixelFormatTypes
            let pick = types.first { o.raw == .proRAW ? AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) : AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            guard let raw = pick else { return nil }
            isBayer = AVCapturePhotoOutput.isBayerRAWPixelFormat(raw)
            settings = AVCapturePhotoSettings(rawPixelFormatType: raw, processedFormat: [AVVideoCodecKey: codec])
        } else if o.bracket, photoOutput.maxBracketedCapturePhotoCount >= 3 {
            let lo = deviceInput?.device.minExposureTargetBias ?? 0, hi = deviceInput?.device.maxExposureTargetBias ?? 0
            let brackets = [Float(-2), 0, 2].map { AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: max(lo, min(hi, $0))) }
            settings = AVCapturePhotoBracketSettings(rawPixelFormatType: 0, processedFormat: [AVVideoCodecKey: codec], bracketedSettings: brackets)
        } else {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
        }

        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        // Bracket settings don't support flashMode (header rule).
        if !(settings is AVCapturePhotoBracketSettings), photoOutput.supportedFlashModes.contains(o.flash) { settings.flashMode = o.flash }

        // Custom exposure is only honored at .speed; Bayer RAW requires .speed too.
        var q = o.quality
        if exposureManual || isBayer { q = .speed }
        if q.rawValue > photoOutput.maxPhotoQualityPrioritization.rawValue { q = photoOutput.maxPhotoQualityPrioritization }
        if !(settings is AVCapturePhotoBracketSettings) { settings.photoQualityPrioritization = q }

        if photoOutput.isDepthDataDeliveryEnabled && !isBayer && !(settings is AVCapturePhotoBracketSettings) {
            settings.isDepthDataDeliveryEnabled = true
            settings.isDepthDataFiltered = o.depthFiltered
            if photoOutput.isPortraitEffectsMatteDeliveryEnabled { settings.isPortraitEffectsMatteDeliveryEnabled = true }
        }
        if #available(iOS 18.0, *) {
            if photoOutput.isConstantColorEnabled, o.constantColor, o.raw == .off,
               settings.flashMode == .on || settings.flashMode == .auto,
               !(settings is AVCapturePhotoBracketSettings) {
                settings.isConstantColorEnabled = true
                settings.isConstantColorFallbackPhotoDeliveryEnabled = true
            }
            if photoOutput.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = o.suppressShutterSound }
        }
        return settings
    }

    /// Settings were built on the main actor; option / lens / format changes may have reached the
    /// output since. Re-check every rule `capturePhoto` enforces with an (uncatchable) exception,
    /// fixing what can be fixed. Returns a reason when the shot must be dropped.
    private func revalidate(_ s: AVCapturePhotoSettings) -> String? {
        guard session.outputs.contains(photoOutput), let device = deviceInput?.device,
              let conn = photoOutput.connection(with: .video), conn.isActive, conn.isEnabled else {
            return "Camera not ready — shot skipped"
        }
        if device.activeColorSpace == .appleLog { return "Photo capture is unavailable in Apple Log" }
        if #available(iOS 26.0, *), device.activeColorSpace == .appleLog2 { return "Photo capture is unavailable in Apple Log 2" }
        let raw = s.rawPhotoPixelFormatType
        if raw != 0 {
            guard photoOutput.availableRawPhotoPixelFormatTypes.contains(raw) else { return "RAW format changed — shot skipped" }
            if AVCapturePhotoOutput.isBayerRAWPixelFormat(raw) {
                if s.photoQualityPrioritization != .speed { s.photoQualityPrioritization = .speed }
                if abs(device.videoZoomFactor - 1) > 0.0001 {
                    guard (try? device.lockForConfiguration()) != nil else { return "Could not reset zoom for Bayer RAW" }
                    if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
                    device.videoZoomFactor = depthSafeZoom(1, device)
                    device.unlockForConfiguration()
                }
            }
        }
        if let codec = s.format?[AVVideoCodecKey] as? String,
           !photoOutput.availablePhotoCodecTypes.map(\.rawValue).contains(codec) {
            return "Photo codec unavailable in this configuration — shot skipped"
        }
        let out = photoOutput.maxPhotoDimensions
        if s.maxPhotoDimensions.width != out.width || s.maxPhotoDimensions.height != out.height {
            s.maxPhotoDimensions = out
        }
        if s.photoQualityPrioritization.rawValue > photoOutput.maxPhotoQualityPrioritization.rawValue {
            s.photoQualityPrioritization = photoOutput.maxPhotoQualityPrioritization
        }
        if s.isDepthDataDeliveryEnabled && !photoOutput.isDepthDataDeliveryEnabled { s.isDepthDataDeliveryEnabled = false }
        if s.isPortraitEffectsMatteDeliveryEnabled && (!photoOutput.isPortraitEffectsMatteDeliveryEnabled || !s.isDepthDataDeliveryEnabled) {
            s.isPortraitEffectsMatteDeliveryEnabled = false
        }
        if !(s is AVCapturePhotoBracketSettings), !photoOutput.supportedFlashModes.contains(s.flashMode) {
            guard photoOutput.supportedFlashModes.contains(.off) else { return "Flash configuration changed — shot skipped" }
            s.flashMode = .off
        }
        if #available(iOS 18.0, *), s.isConstantColorEnabled {
            if !photoOutput.isConstantColorEnabled || !(s.flashMode == .on || s.flashMode == .auto) {
                s.isConstantColorEnabled = false
                s.isConstantColorFallbackPhotoDeliveryEnabled = false
            }
        }
        return nil
    }

    func capturePhoto(settings: AVCapturePhotoSettings, rotation: CGFloat?) {
        queue.async { [self] in
            if let reason = revalidate(settings) {
                let id = settings.uniqueID
                log(reason)
                post { $0.captureDropped(uniqueID: id, reason: reason) }
                return
            }
            if let rotation, let conn = photoOutput.connection(with: .video), conn.isVideoRotationAngleSupported(rotation) {
                conn.videoRotationAngle = rotation
            }
            let depthSource = deviceInput.map { Self.depthSourceName($0.device) } ?? "Depth camera"
            let processor = MCPhotoProcessor(settings: settings, depthSource: depthSource) { [weak self] proc, message, depth in
                guard let self else { return }
                self.queue.async { self.inFlight[proc.uniqueID] = nil }
                self.log(message)
                self.post { c in
                    c.capturing = false
                    c.lastMessage = message
                    if let depth { c.lastDepthCapture = depth }
                }
            }
            inFlight[settings.uniqueID] = processor
            photoOutput.capturePhoto(with: settings, delegate: processor)
        }
    }

    // MARK: Video recording

    func toggleRecording(rotation: CGFloat?) {
        queue.async { [self] in
            guard session.outputs.contains(movieOutput) else { log("Movie output not attached"); return }
            if movieOutput.isRecording {
                movieOutput.stopRecording()
                return
            }
            guard let conn = movieOutput.connection(with: .video), conn.isActive, conn.isEnabled else {
                log("Movie output has no active video connection — not recording")
                return
            }
            if let rotation, conn.isVideoRotationAngleSupported(rotation) {
                conn.videoRotationAngle = rotation
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("allsensors-\(UUID().uuidString).mov")
            movieOutput.startRecording(to: url, recordingDelegate: self)
            recordingStart = Date()
            post { $0.lastMessage = "Recording…" }
        }
    }

    // MARK: Camera Control (iOS 18)

    private func configureControls() {
        guard #available(iOS 18.0, *) else { return }
        guard session.supportsControls, let device = deviceInput?.device else {
            post { $0.controlsState = "Not supported on this device" }
            return
        }
        if controlsDelegate == nil {
            let delegate = MCControlsDelegate { [weak self] state in self?.post { $0.controlsState = state } }
            controlsDelegate = delegate
            session.setControlsDelegate(delegate, queue: queue)
        }
        session.beginConfiguration()
        for c in session.controls { session.removeControl(c) }
        var candidates: [AVCaptureControl] = [
            AVCaptureSystemZoomSlider(device: device),
            AVCaptureSystemExposureBiasSlider(device: device),
        ]
        let f = device.activeFormat
        if device.isExposureModeSupported(.custom), f.maxISO > f.minISO {
            let iso = AVCaptureSlider("ISO", symbolName: "camera.aperture", in: f.minISO...f.maxISO)
            iso.value = max(f.minISO, min(f.maxISO, device.iso))
            iso.localizedValueFormat = "%.0f"
            iso.setActionQueue(queue) { [weak self] v in
                self?.setCustomExposure(priority: .manual, iso: v, duration: nil, aperture: nil)
                self?.post { $0.exposureManual = true }
            }
            candidates.append(iso)

            let all: [Float] = [8000, 4000, 2000, 1000, 500, 250, 125, 60, 30, 15, 8, 4, 2, 1]
            let minS = f.minExposureDuration.seconds, maxS = f.maxExposureDuration.seconds
            let values = all.filter { 1 / Double($0) >= minS && 1 / Double($0) <= maxS }.sorted()
            if values.count >= 2 {
                let shutter = AVCaptureSlider(L("Shutter"), symbolName: "timer", values: values)
                shutter.value = values.last ?? 60
                shutter.localizedValueFormat = "1/%.0f"
                shutter.setActionQueue(queue) { [weak self] v in
                    self?.setCustomExposure(priority: .manual, iso: nil, duration: 1 / Double(max(v, 1)), aperture: nil)
                    self?.post { $0.exposureManual = true }
                }
                candidates.append(shutter)
            }
        }
        if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            let wb = AVCaptureSlider(L("White Balance"), symbolName: "thermometer.sun", in: 2500...9000, step: 100)
            wb.value = 5500
            wb.localizedValueFormat = "%.0f K"
            wb.setActionQueue(queue) { [weak self] v in
                self?.setWB(temperature: v, tint: 0)
                self?.post { $0.wbManual = true }
            }
            candidates.append(wb)

            // Index picker: white-balance presets (iOS 26 named temperature/tint constants when
            // available, otherwise fixed Kelvin values).
            let presets: [(title: String, kelvin: Float)] = [
                ("Auto", 0), ("Tungsten", 3200), ("Fluorescent", 4000), ("Daylight", 5500), ("Cloudy", 6500), ("Shadow", 7500),
            ]
            let picker = AVCaptureIndexPicker(L("WB Preset"), symbolName: "sun.max", localizedIndexTitles: presets.map { LS($0.title) })
            picker.setActionQueue(queue) { [weak self] index in
                guard let self, presets.indices.contains(index) else { return }
                let p = presets[index]
                if p.kelvin == 0 {
                    self.setWBAuto()
                    self.post { $0.wbManual = false }
                } else {
                    if #available(iOS 26.0, *) { self.setWBPreset(p.title) } else { self.setWB(temperature: p.kelvin, tint: 0) }
                    self.post { $0.wbManual = true }
                }
            }
            candidates.append(picker)
        }
        if device.isLockingFocusWithCustomLensPositionSupported {
            let focus = AVCaptureSlider(L("Focus"), symbolName: "scope", in: 0...1)
            focus.value = device.lensPosition
            focus.localizedValueFormat = "%.2f"
            focus.setActionQueue(queue) { [weak self] v in
                self?.setLensPosition(v)
                self?.post { $0.focusManual = true }
            }
            candidates.append(focus)
        }
        var added = 0
        for c in candidates where session.canAddControl(c) {
            session.addControl(c)
            added += 1
        }
        session.commitConfiguration()
        let max = session.maxControlsCount
        post { $0.controlsState = L("\(added) of max \(max) controls installed — press Camera Control lightly to open the overlay") }
    }

    // MARK: Live sampling

    private func startSampler() {
        sampler?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(100))
        t.setEventHandler { [weak self] in self?.sample() }
        t.resume()
        sampler = t
    }

    private func sample() {
        // Only read live values from a running session on a connected device.
        guard session.isRunning, let d = deviceInput?.device, d.isConnected else { return }
        var s = MCLive()
        s.iso = d.iso
        s.duration = d.exposureDuration.seconds
        s.bias = d.exposureTargetBias
        s.offset = d.exposureTargetOffset
        s.lensPosition = d.lensPosition
        s.zoom = Double(d.videoZoomFactor)
        // `temperatureAndTintValues(for:)` raises an Objective-C exception (an instant crash,
        // uncatchable from Swift) when any gain is outside 1…maxWhiteBalanceGain. The raw gains
        // read back from the device can be 0 / out of range in the first frames after the
        // session starts or while white balance is converging, so clamp before converting.
        let rawGains = d.deviceWhiteBalanceGains
        let maxGain = d.maxWhiteBalanceGain
        if maxGain >= 1, maxGain.isFinite {
            let tt = d.temperatureAndTintValues(for: Self.clamp(rawGains, max: maxGain))
            if tt.temperature.isFinite { s.temperature = tt.temperature }
            if tt.tint.isFinite { s.tint = tt.tint }
        }
        s.aperture = d.lensAperture
        s.fov = d.activeFormat.videoFieldOfView
        if #available(iOS 26.0, *) { s.focal35 = d.nominalFocalLengthIn35mmFilm }
        s.exposureMode = Self.name(d.exposureMode)
        s.focusMode = Self.name(d.focusMode)
        s.wbMode = Self.name(d.whiteBalanceMode)
        s.adjustingExposure = d.isAdjustingExposure
        s.adjustingFocus = d.isAdjustingFocus
        s.adjustingWB = d.isAdjustingWhiteBalance
        s.torchActive = d.isTorchActive
        s.torchLevel = d.torchLevel
        let minDur = d.activeVideoMinFrameDuration
        s.configuredFPS = minDur.isValid && minDur.seconds > 0 ? 1 / minDur.seconds : 0
        s.pressure = Self.name(d.systemPressureState.level)
        s.lowLightBoostOn = d.isLowLightBoostEnabled
        s.lowLightBoostAuto = d.isLowLightBoostSupported && d.automaticallyEnablesLowLightBoostWhenAvailable
        s.smoothAFOn = d.isSmoothAutoFocusSupported && d.isSmoothAutoFocusEnabled
        s.afRange = d.isAutoFocusRangeRestrictionSupported ? d.autoFocusRangeRestriction : .none
        s.hdrAuto = d.automaticallyAdjustsVideoHDREnabled
        s.hdrOn = d.activeFormat.isVideoHDRSupported && d.isVideoHDREnabled
        s.toneMappingOn = d.activeFormat.isGlobalToneMappingSupported && d.isGlobalToneMappingEnabled
        s.gdcOn = d.isGeometricDistortionCorrectionSupported && d.isGeometricDistortionCorrectionEnabled
        s.switching = Self.switchingName(d.primaryConstituentDeviceSwitchingBehavior)
        s.activeConstituentID = d.activePrimaryConstituent?.uniqueID ?? ""
        if #available(iOS 18.0, *) { s.autoFPSOn = d.activeFormat.isAutoVideoFrameRateSupported && d.isAutoVideoFrameRateEnabled }
        if #available(iOS 26.0, *) { s.smudgeDetectionOn = d.isCameraLensSmudgeDetectionEnabled }
        if #available(iOS 27.0, *) {
            s.enabledSignals = d.enabledExposureSignals.map(\.rawValue).sorted()
            s.signalsAuto = d.automaticallyEnablesExposureSignals
            s.cafTrackingOn = d.activeFormat.isContinuousAutoFocusTrackingSupported && d.isContinuousAutoFocusTrackingEnabled
            s.lowLightNROn = session.connections.contains { $0.isLowLightVideoNoiseReductionSupported && $0.isLowLightVideoNoiseReductionEnabled }
        }
        s.colorSpace = Self.name(d.activeColorSpace)
        s.centerStageActive = d.isCenterStageActive
        s.portraitEffectActive = d.isPortraitEffectActive
        s.studioLightActive = d.isStudioLightActive
        s.reactionsInProgress = d.reactionEffectsInProgress.count
        if #available(iOS 18.0, *) { s.backgroundReplacementActive = d.isBackgroundReplacementActive }
        if d.isVirtualDevice, let a = d.activePrimaryConstituent { s.activeConstituent = Self.typeName(a.deviceType) }
        if #available(iOS 26.0, *) {
            switch d.cameraLensSmudgeDetectionStatus {
            case .disabled: s.smudge = "Off"
            case .smudgeNotDetected: s.smudge = "Clean"
            case .smudged: s.smudge = "SMUDGED"
            case .unknown: s.smudge = "Unsettled"
            @unknown default: s.smudge = "?"
            }
            let st = d.cinematicVideoCaptureSceneMonitoringStatuses
            s.sceneStatus = st.isEmpty ? "OK" : st.map { $0.rawValue }.joined(separator: ", ")
        }
        if #available(iOS 27.0, *) {
            s.activeSignals = d.activeExposureSignals.map { Self.signalName($0.rawValue) }.sorted()
            if d.activeFormat.isContinuousAutoFocusTrackingSupported { s.cafAcquired = d.isContinuousAutoFocusTrackingSubjectAcquired }
        }
        if session.outputs.contains(movieOutput), let conn = movieOutput.connection(with: .video) {
            s.stabilization = Self.name(conn.activeVideoStabilizationMode)
        }
        s.isRecording = movieOutput.isRecording
        if s.isRecording, let start = recordingStart { s.recordedSeconds = Date().timeIntervalSince(start) }
        let measured: Double = dataQueue.sync {
            guard frameTimes.count > 2, let first = frameTimes.first, let last = frameTimes.last, last > first else { return 0 }
            return Double(frameTimes.count - 1) / (last - first)
        }
        s.measuredFPS = measured
        let stale = dataQueue.sync { CACurrentMediaTime() - lastFrameAt > 1.0 }
        post { c in
            if c.live != s { c.live = s }
            if c.histogramPaused != stale { c.histogramPaused = stale }
        }
    }

    // MARK: Snapshot (limits + info)

    func rebuildSnapshot() { queue.async { [self] in rebuildSnapshotOnQueue() } }

    private func rebuildSnapshotOnQueue() {
        guard let d = deviceInput?.device else { return }
        let f = d.activeFormat
        var l = MCLimits()
        l.minISO = f.minISO; l.maxISO = f.maxISO
        l.minDuration = f.minExposureDuration.seconds; l.maxDuration = f.maxExposureDuration.seconds
        l.minBias = d.minExposureTargetBias; l.maxBias = d.maxExposureTargetBias
        l.minZoom = Double(d.minAvailableVideoZoomFactor); l.maxZoom = Double(d.maxAvailableVideoZoomFactor)
        l.switchOverZooms = d.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue }
        l.secondaryNativeZooms = f.secondaryNativeResolutionZoomFactors.map { Double($0) }
        l.maxWBGain = d.maxWhiteBalanceGain
        l.customExposure = d.isExposureModeSupported(.custom)
        l.exposurePOI = d.isExposurePointOfInterestSupported
        l.focusPOI = d.isFocusPointOfInterestSupported
        l.lockLensPosition = d.isLockingFocusWithCustomLensPositionSupported
        l.lockCustomWB = d.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        l.focusModes = [.locked, .autoFocus, .continuousAutoFocus].filter { d.isFocusModeSupported($0) }
        l.afRangeRestriction = d.isAutoFocusRangeRestrictionSupported
        l.smoothAF = d.isSmoothAutoFocusSupported
        l.torch = d.hasTorch && d.isTorchModeSupported(.on)
        l.flashModes = photoOutput.supportedFlashModes
        l.lowLightBoost = d.isLowLightBoostSupported
        l.videoHDR = f.isVideoHDRSupported
        l.toneMapping = f.isGlobalToneMappingSupported
        l.gdc = d.isGeometricDistortionCorrectionSupported
        var stab: [AVCaptureVideoStabilizationMode] = [.off, .standard, .cinematic, .cinematicExtended, .previewOptimized]
        if #available(iOS 18.0, *) { stab.append(.cinematicExtendedEnhanced) }
        if #available(iOS 26.0, *) { stab.append(.lowLatency) }
        l.stabilizationModes = [.auto] + stab.filter { f.isVideoStabilizationModeSupported($0) }
        l.colorSpaces = f.supportedColorSpaces
        l.fpsMin = f.videoSupportedFrameRateRanges.map(\.minFrameRate).min() ?? 0
        l.fpsMax = f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        if #available(iOS 18.0, *) { l.autoFrameRate = f.isAutoVideoFrameRateSupported }
        if #available(iOS 26.0, *) {
            l.smudgeDetection = f.isCameraLensSmudgeDetectionSupported
            l.wbPresets = true
            l.cinematicVideo = f.isCinematicVideoCaptureSupported
        }
        if l.customExposure {
            l.priorityModes = [.manual]
            if #available(iOS 27.0, *) {
                l.apertureStops = f.recommendedLensApertureStops
                if f.supportsExposureModeCustom(lensAperture: AVCaptureDevice.autoLensAperture, duration: AVCaptureDevice.currentExposureDuration, iso: AVCaptureDevice.autoISO) { l.priorityModes.insert(.shutter) }
                if f.supportsExposureModeCustom(lensAperture: AVCaptureDevice.autoLensAperture, duration: AVCaptureDevice.autoExposureDuration, iso: AVCaptureDevice.currentISO) { l.priorityModes.insert(.iso) }
                if f.maxLensAperture > f.minLensAperture,
                   f.supportsExposureModeCustom(lensAperture: AVCaptureDevice.currentLensAperture, duration: AVCaptureDevice.autoExposureDuration, iso: AVCaptureDevice.autoISO) { l.priorityModes.insert(.aperture) }
            }
        }
        if #available(iOS 27.0, *) {
            l.cafTracking = f.isContinuousAutoFocusTrackingSupported
            l.lowLightNR = session.connections.contains { $0.isLowLightVideoNoiseReductionSupported }
            l.lockConstituent = d.isVirtualDevice && d.isPrimaryConstituentDeviceSwitchingBehaviorLockedWithDeviceSupported
            l.exposureSignals = d.supportedExposureSignals.map(\.rawValue).sorted()
        }
        l.constituents = d.constituentDevices.map { ($0.uniqueID, Self.typeName($0.deviceType)) }
        let rawTypes = photoOutput.availableRawPhotoPixelFormatTypes
        l.bayerRAW = rawTypes.contains { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
        l.proRAW = photoOutput.isAppleProRAWSupported
        let dims = f.supportedMaxPhotoDimensions.sorted { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
        l.maxPhotoDims = dims.map { "\($0.width)×\($0.height) (\(String(format: "%.0f", Double($0.width) * Double($0.height) / 1_000_000)) MP)" }
        l.depth = photoOutput.isDepthDataDeliverySupported
        l.matte = photoOutput.isPortraitEffectsMatteDeliverySupported
        l.zeroShutterLag = photoOutput.isZeroShutterLagSupported
        l.responsive = photoOutput.isResponsiveCaptureSupported
        l.fastCapture = photoOutput.isFastCapturePrioritizationSupported
        l.deferred = photoOutput.isAutoDeferredPhotoDeliverySupported
        if #available(iOS 18.0, *) {
            l.constantColor = photoOutput.isConstantColorSupported
            l.shutterSuppression = photoOutput.isShutterSoundSuppressionSupported
            l.controlsSupported = session.supportsControls
            l.maxControls = session.maxControlsCount
        }
        l.bracketMax = photoOutput.maxBracketedCapturePhotoCount
        l.photoCodecs = photoOutput.availablePhotoCodecTypes
        l.movieCodecs = session.outputs.contains(movieOutput) ? movieOutput.availableVideoCodecTypes : []
        l.photoBlockedByLog = d.activeColorSpace == .appleLog
        if #available(iOS 26.0, *), d.activeColorSpace == .appleLog2 { l.photoBlockedByLog = true }

        let activeIndex = d.formats.firstIndex(of: f) ?? -1
        let formats = d.formats.enumerated().map { i, fmt in Self.formatInfo(fmt, index: i, active: i == activeIndex) }
        let sections = Self.sdkFeatureSections() + Self.deviceSections(d) + Self.outputSections(photo: photoOutput, movie: session.outputs.contains(movieOutput) ? movieOutput : nil, session: session)
        let deviceInfos = discovered.map(deviceInfo)
        let limits = l
        let activeDepth = d.activeDepthDataFormat
        let depthFormats = f.supportedDepthDataFormats.enumerated().map { i, df -> MCDepthFormatInfo in
            let dims = CMVideoFormatDescriptionGetDimensions(df.formatDescription)
            let fps = df.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            return MCDepthFormatInfo(id: i, title: "\(dims.width)×\(dims.height)",
                                     detail: L("\(Self.depthTypeName(CMFormatDescriptionGetMediaSubType(df.formatDescription))) · \(String(format: "%.0f", fps)) fps"),
                                     active: activeDepth == df)
        }
        post { c in
            c.depthFormats = depthFormats
            c.limits = limits
            c.formats = formats
            c.infoSections = sections
            c.devices = deviceInfos
        }
    }

    // MARK: Descriptions

    static func formatInfo(_ f: AVCaptureDevice.Format, index: Int, active: Bool) -> MCFormatInfo {
        let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
        let fps = f.videoSupportedFrameRateRanges.map { r in
            r.minFrameRate == r.maxFrameRate ? String(format: "%.0f", r.maxFrameRate) : String(format: "%.0f–%.0f", r.minFrameRate, r.maxFrameRate)
        }.joined(separator: ",")
        var flags: [String] = [fourCC(sub)]
        if f.isVideoHDRSupported { flags.append("HDR") }
        if f.isVideoBinned { flags.append("binned") }
        if f.isHighPhotoQualitySupported { flags.append("HQ photo") }
        if f.isMultiCamSupported { flags.append("multicam") }
        if f.supportedColorSpaces.contains(.HLG_BT2020) { flags.append("HLG") }
        if f.supportedColorSpaces.contains(.appleLog) { flags.append("Apple Log") }
        if #available(iOS 26.0, *), f.supportedColorSpaces.contains(.appleLog2) { flags.append("Apple Log 2") }
        if !f.supportedDepthDataFormats.isEmpty { flags.append("depth×\(f.supportedDepthDataFormats.count)") }
        if f.isGlobalToneMappingSupported { flags.append("GTM") }
        if #available(iOS 18.0, *) {
            if f.isAutoVideoFrameRateSupported { flags.append("auto-fps") }
            if f.isSpatialVideoCaptureSupported { flags.append("spatial") }
        }
        if #available(iOS 26.0, *) {
            if f.isCinematicVideoCaptureSupported { flags.append("cinematic") }
            if f.isCameraLensSmudgeDetectionSupported { flags.append("smudge-det") }
            if f.isSmartFramingSupported { flags.append("smart framing") }
        }
        if #available(iOS 27.0, *) {
            if f.isLowLightVideoNoiseReductionSupported { flags.append("low-light NR") }
            if f.isContinuousAutoFocusTrackingSupported { flags.append("CAF tracking") }
            if f.maxLensAperture > f.minLensAperture { flags.append(String(format: "f/%.1f–%.1f", f.minLensAperture, f.maxLensAperture)) }
        }
        let maxPhoto = f.supportedMaxPhotoDimensions.max { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
        if let maxPhoto { flags.append("photo \(maxPhoto.width)×\(maxPhoto.height)") }
        flags.append(String(format: "FOV %.1f°", f.videoFieldOfView))
        flags.append(String(format: "ISO %.0f–%.0f", f.minISO, f.maxISO))
        return MCFormatInfo(id: index, title: "\(dims.width)×\(dims.height) · \(fps) fps", detail: flags.joined(separator: " · "), isActive: active)
    }

    static func fourCC(_ v: FourCharCode) -> String {
        let bytes = [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "\(v)"
    }

    static func yesNo(_ b: Bool) -> String { b ? L("Yes") : L("No") }

    /// SDK / OS-level feature table — no hardware required (shown on Simulator too).
    static func sdkFeatureSections() -> [MCInfoSection] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var rows: [(String, String)] = [
            ("Running iOS", "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"),
            ("Camera permission", authName(AVCaptureDevice.authorizationStatus(for: .video))),
            ("Microphone permission", authName(AVCaptureDevice.authorizationStatus(for: .audio))),
            ("Photos add-only permission", photoAuthName(PHPhotoLibrary.authorizationStatus(for: .addOnly))),
        ]
        func api(_ name: String, _ ok: Bool) { rows.append((name, ok ? "Available" : "Needs newer iOS")) }
        api("iOS 17 · Zero shutter lag / responsive / deferred / readiness", true)
        if #available(iOS 18.0, *) { api("iOS 18 · Camera Control (AVCaptureControl)", true) } else { api("iOS 18 · Camera Control (AVCaptureControl)", false) }
        if #available(iOS 26.0, *) { api("iOS 26 · Smudge detection · Cinematic Video · Apple Log 2 · WB presets", true) } else { api("iOS 26 · Smudge detection · Cinematic Video · Apple Log 2 · WB presets", false) }
        if #available(iOS 26.2, *) { api("iOS 26.2 · Edge Light", true) } else { api("iOS 26.2 · Edge Light", false) }
        if #available(iOS 27.0, *) { api("iOS 27 · Variable aperture · priority AE · exposure signals · CAF tracking · low-light NR", true) } else { api("iOS 27 · Variable aperture · priority AE · exposure signals · CAF tracking · low-light NR", false) }

        // System (Control Center) video effects — class properties, app can only report them.
        var effects: [(String, String)] = [
            ("Center Stage enabled", yesNo(AVCaptureDevice.isCenterStageEnabled)),
            ("Center Stage control mode", { switch AVCaptureDevice.centerStageControlMode {
                case .user: return "User"
                case .app: return "App"
                case .cooperative: return "Cooperative"
                @unknown default: return "?" } }()),
            ("Portrait effect enabled", yesNo(AVCaptureDevice.isPortraitEffectEnabled)),
            ("Studio Light enabled", yesNo(AVCaptureDevice.isStudioLightEnabled)),
            ("Reactions enabled", yesNo(AVCaptureDevice.reactionEffectsEnabled)),
            ("Reaction gestures enabled", yesNo(AVCaptureDevice.reactionEffectGesturesEnabled)),
            ("Mic mode (preferred / active)", "\(micName(AVCaptureDevice.preferredMicrophoneMode)) / \(micName(AVCaptureDevice.activeMicrophoneMode))"),
        ]
        if #available(iOS 18.0, *) { effects.append(("Background replacement enabled", yesNo(AVCaptureDevice.isBackgroundReplacementEnabled))) }
        if #available(iOS 26.2, *) {
            effects.append(("Edge Light enabled / active", "\(yesNo(AVCaptureDevice.isEdgeLightEnabled)) / \(yesNo(AVCaptureDevice.isEdgeLightActive))"))
        }
        return [MCInfoSection(id: "SDK & OS", rows: rows), MCInfoSection(id: "System video effects (Control Center)", rows: effects)]
    }

    static func deviceSections(_ d: AVCaptureDevice) -> [MCInfoSection] {
        let f = d.activeFormat
        var rows: [(String, String)] = [
            ("Name", d.localizedName),
            ("Type", typeName(d.deviceType)),
            ("Position", positionName(d.position)),
            ("Model ID", d.modelID),
            ("Virtual", yesNo(d.isVirtualDevice)),
            ("Formats", "\(d.formats.count)"),
            ("Active format", formatInfo(f, index: d.formats.firstIndex(of: f) ?? 0, active: true).title),
            ("Field of view", String(format: "%.1f°", f.videoFieldOfView)),
            ("Lens aperture", String(format: "f/%.2f", d.lensAperture)),
            ("ISO range", String(format: "%.0f – %.0f", f.minISO, f.maxISO)),
            ("Shutter range", "\(shutterString(f.minExposureDuration.seconds)) – \(shutterString(f.maxExposureDuration.seconds))"),
            ("EV bias range", String(format: "%+.1f … %+.1f", d.minExposureTargetBias, d.maxExposureTargetBias)),
            ("Zoom range", String(format: "%.2f× – %.1f×", d.minAvailableVideoZoomFactor, d.maxAvailableVideoZoomFactor)),
            ("Max WB gain", String(format: "%.2f", d.maxWhiteBalanceGain)),
            ("Flash / torch", "\(yesNo(d.hasFlash)) / \(yesNo(d.hasTorch))"),
            ("Custom exposure", yesNo(d.isExposureModeSupported(.custom))),
            ("Manual lens position", yesNo(d.isLockingFocusWithCustomLensPositionSupported)),
            ("Custom WB gains", yesNo(d.isLockingWhiteBalanceWithCustomDeviceGainsSupported)),
            ("AF range restriction", yesNo(d.isAutoFocusRangeRestrictionSupported)),
            ("Smooth AF", yesNo(d.isSmoothAutoFocusSupported)),
            ("Low-light boost", yesNo(d.isLowLightBoostSupported)),
            ("Geometric distortion correction", yesNo(d.isGeometricDistortionCorrectionSupported)),
            ("Minimum focus distance", d.minimumFocusDistance >= 0 ? "\(d.minimumFocusDistance) mm" : "Unknown"),
            ("Center Stage active", yesNo(d.isCenterStageActive)),
            ("Portrait effect active", yesNo(d.isPortraitEffectActive)),
            ("Studio Light active", yesNo(d.isStudioLightActive)),
            ("Can perform reactions", yesNo(d.canPerformReactionEffects)),
        ]
        if d.isVirtualDevice {
            rows.append(("Constituents", d.constituentDevices.map { typeName($0.deviceType) }.joined(separator: ", ")))
            rows.append(("Switch-over zooms", d.virtualDeviceSwitchOverVideoZoomFactors.map { String(format: "%.2f×", $0.doubleValue) }.joined(separator: ", ")))
            rows.append(("Primary constituent switching", switchingName(d.primaryConstituentDeviceSwitchingBehavior)))
            rows.append(("Fallback constituents", d.supportedFallbackPrimaryConstituentDevices.map { typeName($0.deviceType) }.joined(separator: ", ")))
        }
        if !f.secondaryNativeResolutionZoomFactors.isEmpty {
            rows.append(("Secondary native-res zooms", f.secondaryNativeResolutionZoomFactors.map { String(format: "%.1f×", $0) }.joined(separator: ", ")))
        }
        if #available(iOS 18.0, *) {
            if let z = f.systemRecommendedVideoZoomRange { rows.append(("Recommended zoom range", String(format: "%.2f× – %.1f×", z.lowerBound, z.upperBound))) }
            rows.append(("Background replacement active", yesNo(d.isBackgroundReplacementActive)))
            rows.append(("Spatial video capture", yesNo(f.isSpatialVideoCaptureSupported)))
        }
        if #available(iOS 26.0, *) {
            rows.append(("35 mm equiv. focal length", String(format: "%.0f mm", d.nominalFocalLengthIn35mmFilm)))
            rows.append(("Focus / exposure rect of interest", "\(yesNo(d.isFocusRectOfInterestSupported)) / \(yesNo(d.isExposureRectOfInterestSupported))"))
            rows.append(("Cinematic Video", yesNo(f.isCinematicVideoCaptureSupported)))
            if f.isCinematicVideoCaptureSupported {
                rows.append(("Simulated aperture", LF("f/%.1f – f/%.1f (default f/%.1f)", f.minSimulatedAperture, f.maxSimulatedAperture, f.defaultSimulatedAperture)))
            }
            rows.append(("Lens smudge detection", yesNo(f.isCameraLensSmudgeDetectionSupported)))
            rows.append(("Dynamic aspect ratios", f.supportedDynamicAspectRatios.map { $0.rawValue.replacingOccurrences(of: "AVCaptureAspectRatio", with: "") }.joined(separator: ", ").ifEmpty("None")))
            rows.append(("Smart framing", yesNo(f.isSmartFramingSupported)))
        }
        if #available(iOS 26.2, *) { rows.append(("Edge Light (format)", yesNo(f.isEdgeLightSupported))) }
        if #available(iOS 27.0, *) {
            rows.append(("Aperture range", LF("f/%.2f – f/%.2f (default f/%.2f)", f.minLensAperture, f.maxLensAperture, f.defaultLensAperture)))
            rows.append(("Recommended f-stops", f.recommendedLensApertureStops.map { String(format: "%.1f", $0) }.joined(separator: ", ").ifEmpty("—")))
            rows.append(("Exposure signals", d.supportedExposureSignals.map { signalName($0.rawValue) }.sorted().joined(separator: ", ").ifEmpty("None")))
            rows.append(("CAF tracking", yesNo(f.isContinuousAutoFocusTrackingSupported)))
            rows.append(("Low-light video NR (format)", yesNo(f.isLowLightVideoNoiseReductionSupported)))
            rows.append(("Lock constituent", yesNo(d.isPrimaryConstituentDeviceSwitchingBehaviorLockedWithDeviceSupported)))
        }
        let depth = f.supportedDepthDataFormats.map { df -> String in
            let dd = CMVideoFormatDescriptionGetDimensions(df.formatDescription)
            return "\(dd.width)×\(dd.height) \(fourCC(CMFormatDescriptionGetMediaSubType(df.formatDescription)))"
        }
        if !depth.isEmpty { rows.append(("Depth formats", depth.joined(separator: ", "))) }
        return [MCInfoSection(id: L("Device · \(d.localizedName)"), rows: rows)]
    }

    static func outputSections(photo p: AVCapturePhotoOutput, movie: AVCaptureMovieFileOutput?, session: AVCaptureSession) -> [MCInfoSection] {
        var rows: [(String, String)] = [
            ("Photo codecs", p.availablePhotoCodecTypes.map { $0.rawValue }.joined(separator: ", ")),
            ("RAW formats", p.availableRawPhotoPixelFormatTypes.map { t in "\(fourCC(t))\(AVCapturePhotoOutput.isAppleProRAWPixelFormat(t) ? " (ProRAW)" : AVCapturePhotoOutput.isBayerRAWPixelFormat(t) ? " (Bayer)" : "")" }.joined(separator: ", ").ifEmpty("None")),
            ("Apple ProRAW supported / enabled", "\(yesNo(p.isAppleProRAWSupported)) / \(yesNo(p.isAppleProRAWEnabled))"),
            ("Max photo dimensions", "\(p.maxPhotoDimensions.width)×\(p.maxPhotoDimensions.height)"),
            ("Max quality prioritization", qualityName(p.maxPhotoQualityPrioritization)),
            ("Flash modes", p.supportedFlashModes.map(name).joined(separator: ", ").ifEmpty("None")),
            ("Depth / matte", "\(yesNo(p.isDepthDataDeliverySupported)) / \(yesNo(p.isPortraitEffectsMatteDeliverySupported))"),
            ("Live Photo supported", L("\(yesNo(p.isLivePhotoCaptureSupported)) (kept off)")),
            ("Zero shutter lag", L("\(yesNo(p.isZeroShutterLagSupported)) / on: \(yesNo(p.isZeroShutterLagEnabled))")),
            ("Responsive capture", L("\(yesNo(p.isResponsiveCaptureSupported)) / on: \(yesNo(p.isResponsiveCaptureEnabled))")),
            ("Fast capture prioritization", L("\(yesNo(p.isFastCapturePrioritizationSupported)) / on: \(yesNo(p.isFastCapturePrioritizationEnabled))")),
            ("Deferred photo delivery", L("\(yesNo(p.isAutoDeferredPhotoDeliverySupported)) / on: \(yesNo(p.isAutoDeferredPhotoDeliveryEnabled))")),
            ("Max bracket count", "\(p.maxBracketedCapturePhotoCount)"),
            ("Virtual device fusion / constituent delivery", "\(yesNo(p.isVirtualDeviceFusionSupported)) / \(yesNo(p.isVirtualDeviceConstituentPhotoDeliverySupported))"),
            ("Content-aware distortion correction", yesNo(p.isContentAwareDistortionCorrectionSupported)),
            ("Session preset", session.sessionPreset.rawValue.replacingOccurrences(of: "AVCaptureSessionPreset", with: "")),
            ("Multitasking camera access", L("\(yesNo(session.isMultitaskingCameraAccessSupported)) / on: \(yesNo(session.isMultitaskingCameraAccessEnabled))")),
            ("Wide color auto-config", yesNo(session.automaticallyConfiguresCaptureDeviceForWideColor)),
        ]
        if #available(iOS 18.0, *) {
            rows.append(("Constant color", L("\(yesNo(p.isConstantColorSupported)) / on: \(yesNo(p.isConstantColorEnabled))")))
            rows.append(("Shutter sound suppression", yesNo(p.isShutterSoundSuppressionSupported)))
            rows.append(("Camera Control (session)", L("\(yesNo(session.supportsControls)) · max \(session.maxControlsCount)")))
        }
        if #available(iOS 26.0, *) {
            rows.append(("Sensor orientation compensation", L("\(yesNo(p.isCameraSensorOrientationCompensationSupported)) / on: \(yesNo(p.isCameraSensorOrientationCompensationEnabled))")))
            rows.append(("Manual deferred start", yesNo(session.isManualDeferredStartSupported)))
            rows.append(("AirPods HQ BT recording opted in", yesNo(session.configuresApplicationAudioSessionForBluetoothHighQualityRecording)))
        }
        if #available(iOS 27.0, *) {
            rows.append(("Low-light video NR (connections)", session.connections.filter { $0.isLowLightVideoNoiseReductionSupported }.map { "\(yesNo($0.isLowLightVideoNoiseReductionEnabled))" }.joined(separator: ", ").ifEmpty("Unsupported")))
        }
        if let movie {
            rows.append(("Movie codecs", movie.availableVideoCodecTypes.map { $0.rawValue }.joined(separator: ", ")))
            if #available(iOS 27.0, *) { rows.append(("Pro video storage", yesNo(movie.isProVideoStorageSupported))) }
        }
        return [MCInfoSection(id: "Outputs & session", rows: rows)]
    }

    // MARK: Naming helpers

    static func shutterString(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "—" }
        if s >= 0.5 { return String(format: "%.1f s", s) }
        return "1/\(Int((1 / s).rounded()))"
    }

    static func name(_ m: AVCaptureDevice.ExposureMode) -> String {
        switch m {
        case .locked: return "Locked"
        case .autoExpose: return "Auto"
        case .continuousAutoExposure: return "Continuous"
        case .custom: return "Custom"
        @unknown default: return "?"
        }
    }

    static func name(_ m: AVCaptureDevice.FocusMode) -> String {
        switch m {
        case .locked: return "Locked"
        case .autoFocus: return "Single AF"
        case .continuousAutoFocus: return "Continuous AF"
        @unknown default: return "?"
        }
    }

    static func name(_ m: AVCaptureDevice.WhiteBalanceMode) -> String {
        switch m {
        case .locked: return "Locked"
        case .autoWhiteBalance: return "Auto"
        case .continuousAutoWhiteBalance: return "Continuous"
        @unknown default: return "?"
        }
    }

    static func name(_ m: AVCaptureDevice.FlashMode) -> String {
        switch m {
        case .off: return "Off"
        case .on: return "On"
        case .auto: return "Auto"
        @unknown default: return "?"
        }
    }

    static func name(_ m: AVCaptureVideoStabilizationMode) -> String {
        switch m {
        case .off: return "Off"
        case .standard: return "Standard"
        case .cinematic: return "Cinematic"
        case .cinematicExtended: return "Cinematic Extended"
        case .previewOptimized: return "Preview Optimized"
        case .auto: return "Auto"
        default:
            if #available(iOS 18.0, *), m == .cinematicExtendedEnhanced { return "Cinematic Ext. Enhanced" }
            if #available(iOS 26.0, *), m == .lowLatency { return "Low Latency" }
            return L("Mode \(m.rawValue)")
        }
    }

    static func name(_ cs: AVCaptureColorSpace) -> String {
        switch cs {
        case .sRGB: return "sRGB"
        case .P3_D65: return "Display P3"
        case .HLG_BT2020: return "HLG BT.2020"
        case .appleLog: return "Apple Log"
        default:
            if #available(iOS 26.0, *), cs == .appleLog2 { return "Apple Log 2" }
            return L("Color space \(cs.rawValue)")
        }
    }

    static func name(_ l: AVCaptureDevice.SystemPressureState.Level) -> String {
        switch l {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        case .shutdown: return "Shutdown"
        default: return l.rawValue
        }
    }

    static func qualityName(_ q: AVCapturePhotoOutput.QualityPrioritization) -> String {
        switch q {
        case .speed: return "Speed"
        case .balanced: return "Balanced"
        case .quality: return "Quality"
        @unknown default: return "?"
        }
    }

    static func signalName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "AVCaptureDeviceExposureSignal", with: "")
    }

    static func authName(_ s: AVAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "Granted"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked"
        @unknown default: return "?"
        }
    }

    static func photoAuthName(_ s: PHAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "Granted"
        case .limited: return "Limited"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked"
        @unknown default: return "?"
        }
    }

    static func micName(_ m: AVCaptureDevice.MicrophoneMode) -> String {
        switch m {
        case .standard: return "Standard"
        case .wideSpectrum: return "Wide Spectrum"
        case .voiceIsolation: return "Voice Isolation"
        @unknown default: return "?"
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

// MARK: - Frame analysis (histogram / zebra / focus peaking)

extension ManualCameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        lastFrameAt = now
        frameTimes.append(now)
        if frameTimes.count > 30 { frameTimes.removeFirst(frameTimes.count - 30) }
        guard now - lastAnalysis >= 0.1, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now
        let result = Self.analyze(pb)
        post { $0.analysis = result }
    }

    /// Reads plane 0 (luma) of a bi-planar YUV buffer on a coarse grid. Handles 8- and 10/16-bit.
    static func analyze(_ pb: CVPixelBuffer) -> MCAnalysis {
        guard CVPixelBufferGetPlaneCount(pb) >= 1 else { return MCAnalysis() }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return MCAnalysis() }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0)
        let h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        let wide = fmt == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange || fmt == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || fmt == kCVPixelFormatType_422YpCbCr10BiPlanarFullRange || fmt == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        let bpp = wide ? 2 : 1
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        @inline(__always) func luma(_ x: Int, _ y: Int) -> Int {
            let off = y * rowBytes + x * bpp
            return wide ? Int(ptr[off + 1]) : Int(ptr[off])   // little-endian high byte for 10-bit
        }

        // Grid sized to ~64 cells on the long edge (cheap: ~2–3k samples).
        let long = max(w, h)
        let step = max(4, long / 64)
        let gw = max(1, w / step), gh = max(1, h / step)
        var bins = [Float](repeating: 0, count: 64)
        var flags = [UInt8](repeating: 0, count: gw * gh)
        var high = 0, low = 0, total = 0
        for gy in 0..<gh {
            let y = min(h - 2, gy * step + step / 2)
            for gx in 0..<gw {
                let x = min(w - 2, gx * step + step / 2)
                let v = luma(x, y)
                bins[v >> 2] += 1
                total += 1
                var f: UInt8 = 0
                if v >= 250 { high += 1; f |= 1 }
                if v <= 5 { low += 1 }
                let gx2 = abs(luma(x + 1, y) - v) + abs(luma(x, y + 1) - v)
                if gx2 > 28 { f |= 2 }
                flags[gy * gw + gx] = f
            }
        }
        let peak = bins.max() ?? 1
        if peak > 0 { bins = bins.map { $0 / peak } }
        return MCAnalysis(bins: bins,
                          clipHigh: total > 0 ? Double(high) / Double(total) : 0,
                          clipLow: total > 0 ? Double(low) / Double(total) : 0,
                          gridW: gw, gridH: gh, flags: flags, timestamp: Date())
    }
}

// MARK: - Movie recording delegate

extension ManualCameraEngine: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let finishedOK = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false)
        queue.async { [weak self] in self?.recordingStart = nil }
        guard finishedOK else {
            log("Recording failed: \(error?.localizedDescription ?? L("unknown"))")
            try? FileManager.default.removeItem(at: outputFileURL)
            return
        }
        MCPhotoSaver.saveVideo(outputFileURL) { [weak self] message in
            self?.log(message)
            self?.post { $0.lastMessage = message }
        }
    }
}

// MARK: - Camera Control delegate (iOS 18)

@available(iOS 18.0, *)
private final class MCControlsDelegate: NSObject, AVCaptureSessionControlsDelegate {
    let report: (String) -> Void
    init(report: @escaping (String) -> Void) { self.report = report }
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) { report("Active — Camera Control overlay engaged") }
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) { report("Full-screen overlay (hide on-screen UI)") }
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) { report("Active — overlay minimised") }
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) { report("Installed — inactive") }
}

// MARK: - Per-capture photo delegate

final class MCPhotoProcessor: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let uniqueID: Int64
    private var processed: [Data] = []
    private var raw: Data?
    private var proxy: Data?
    private var errors: [String] = []
    private let depthRequested: Bool
    private let depthSource: String
    private var depthData: AVDepthData?
    private var depthOrientation = 1
    private let completion: (MCPhotoProcessor, String, DepthCapture?) -> Void

    init(settings: AVCapturePhotoSettings, depthSource: String, completion: @escaping (MCPhotoProcessor, String, DepthCapture?) -> Void) {
        self.uniqueID = settings.uniqueID
        self.depthRequested = settings.isDepthDataDeliveryEnabled
        self.depthSource = depthSource
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { errors.append(error.localizedDescription); return }
        guard let data = photo.fileDataRepresentation() else { return }
        if photo.isRawPhoto { raw = data } else {
            processed.append(data)
            // Keep the first processed photo's depth map; its EXIF orientation says how the (sensor-
            // oriented) map must be rotated to match the upright image.
            if depthData == nil, let dd = photo.depthData {
                depthData = dd
                depthOrientation = (photo.metadata[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCapturingDeferredPhotoProxy deferredPhotoProxy: AVCaptureDeferredPhotoProxy?, error: Error?) {
        if let error { errors.append(error.localizedDescription); return }
        proxy = deferredPhotoProxy?.fileDataRepresentation()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { errors.append(error.localizedDescription) }
        let dims = resolvedSettings.photoDimensions
        let summary = "\(dims.width)×\(dims.height)"
        if processed.isEmpty && raw == nil && proxy == nil {
            completion(self, L("Capture failed: \(errors.first ?? L("no image data"))"), nil)
            return
        }
        var capture: DepthCapture?
        var depthNote = ""
        if let dd = depthData, let first = processed.first, var grid = DepthGrid.make(from: dd, source: depthSource) {
            grid = grid.oriented(depthOrientation)
            let rgb = DepthEncode.rgbSample(fromImageData: first, width: grid.width, height: grid.height)
            let isHEIC = first.count > 12 && first.subdata(in: 4..<8) == Data("ftyp".utf8)
            capture = DepthCapture(grid: grid, rgb: rgb, photoData: first, photoExtension: isHEIC ? "heic" : "jpg",
                                   label: DepthExporter.label(prefix: "photo"), capturedAt: Date())
            depthNote = L(" · depth \(grid.width)×\(grid.height) ready to export")
        } else if depthRequested {
            depthNote = proxy != nil ? L(" · no depth (deferred photos carry none)") : L(" · no depth data came back with this shot")
        }
        MCPhotoSaver.savePhotos(processed: processed, raw: raw, proxy: proxy) { [self] message in
            completion(self, "\(summary) — \(message)\(depthNote)", capture)
        }
    }
}

// MARK: - Photos (add-only)

enum MCPhotoSaver {
    static func withAddPermission(_ body: @escaping () -> Void, denied: @escaping () -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            status == .authorized || status == .limited ? body() : denied()
        }
    }

    static func savePhotos(processed: [Data], raw: Data?, proxy: Data?, done: @escaping (String) -> Void) {
        withAddPermission({
            PHPhotoLibrary.shared().performChanges({
                if let proxy {
                    PHAssetCreationRequest.forAsset().addResource(with: .photoProxy, data: proxy, options: nil)
                    return
                }
                if processed.isEmpty, let raw {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: raw, options: nil)
                    return
                }
                for (i, data) in processed.enumerated() {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, data: data, options: nil)
                    if i == 0, let raw {
                        req.addResource(with: .alternatePhoto, data: raw, options: nil)
                    }
                }
            }, completionHandler: { ok, error in
                let what = proxy != nil ? "deferred proxy" : (raw != nil ? (processed.isEmpty ? "RAW DNG" : "RAW + processed") : (processed.count > 1 ? L("\(processed.count)-shot bracket") : "photo"))
                done(ok ? L("Saved \(LS(what)) to Photos") : L("Save failed: \(error?.localizedDescription ?? L("unknown"))"))
            })
        }, denied: { done(L("Captured, but Photos add access is denied — not saved")) })
    }

    static func saveVideo(_ url: URL, done: @escaping (String) -> Void) {
        withAddPermission({
            PHPhotoLibrary.shared().performChanges({
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
            }, completionHandler: { ok, error in
                if !ok { try? FileManager.default.removeItem(at: url) }
                done(ok ? "Saved video to Photos" : L("Video save failed: \(error?.localizedDescription ?? L("unknown"))"))
            })
        }, denied: {
            try? FileManager.default.removeItem(at: url)
            done("Recorded, but Photos add access is denied — not saved")
        })
    }
}


// MARK: - Depth stream delegate

/// Rotation / mirroring / source name shared between the session queue and the depth queue.
final class MCDepthShared: @unchecked Sendable {
    struct Snapshot { var angle: CGFloat; var mirrored: Bool; var source: String; var render: DepthRenderSettings }
    private let lock = NSLock()
    private var value = Snapshot(angle: 90, mirrored: false, source: "Depth camera", render: DepthRenderSettings())
    func update(angle: CGFloat) { lock.lock(); value.angle = angle; lock.unlock() }
    func update(render: DepthRenderSettings) { lock.lock(); value.render = render; lock.unlock() }
    func update(mirrored: Bool, source: String) { lock.lock(); value.mirrored = mirrored; value.source = source; lock.unlock() }
    func snapshot() -> Snapshot { lock.lock(); defer { lock.unlock() }; return value }
}

extension ManualCameraEngine: AVCaptureDepthDataOutputDelegate {
    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData, timestamp: CMTime, connection: AVCaptureConnection) {
        latestDepthLock.lock(); latestDepthData = depthData; latestDepthLock.unlock()
        let now = CACurrentMediaTime()
        guard now - lastDepthPost >= 0.1 else { return }   // ~10 fps is plenty for a visualization
        lastDepthPost = now
        let shared = depthShared.snapshot()
        guard let grid = DepthGrid.make(from: depthData, source: shared.source) else { return }
        // Software rotation (no connection setters): matches the preview, mirrored for selfie cameras.
        // Orientation, decimation and colouring all happen here, off the main thread.
        let upright = grid.oriented(DepthOrientation.exif(angle: shared.angle, mirrored: shared.mirrored))
        let frame = DepthLive.build(upright, settings: shared.render, previousRange: lastLiveRange)
        lastLiveRange = (frame.near, frame.far)
        post { $0.receiveDepthFrame(frame) }
    }
}
