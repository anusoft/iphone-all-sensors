import SwiftUI
import RealityKit
import ARKit
import AVFoundation
import CoreMotion

/// The trail records camera positions, an approximation of the phone's sample
/// positions. Depth is used to hide dots behind surfaces.
struct MagneticTrail {
    struct Point {
        let position: SIMD3<Float>
        let delta: Double
    }

    static let limit = 240
    private(set) var baseline: Double?
    private var baselineWindow = MagneticBaselineWindow()
    private var origin: SIMD3<Float>?
    private var last: SIMD3<Float>?
    private var timestamp = -Double.infinity

    mutating func add(position: SIMD3<Float>, field: Double, measured: Double, frame: Double,
                      steady: Bool = true) -> Point? {
        guard measured > timestamp, abs(measured - frame) <= 0.12,
              field.isFinite, field > 0, simd_length_squared(position).isFinite else { return nil }
        timestamp = measured
        if baseline == nil {
            if !steady || origin.map({ simd_distance($0, position) > 0.025 }) == true { pauseBaseline() }
            guard steady else { return nil }
            if origin == nil { origin = position }
            baseline = baselineWindow.add([field, 0, 0], at: measured)?.value.x
        }
        guard let baseline else { return nil }
        if let last, simd_distance(position, last) < 0.025 { return nil }
        last = position
        return Point(position: position, delta: field - baseline)
    }

    mutating func pauseBaseline() {
        guard baseline == nil else { return }
        baselineWindow = MagneticBaselineWindow()
        origin = nil
    }
}

enum MagneticMarkerGeometry {
    static let radius: CGFloat = 3.5
    static let spacing: CGFloat = 11

    static func visible(depth: Float, sceneDepth: Float?) -> Bool {
        guard depth.isFinite, depth >= 0.16 else { return false }
        guard let sceneDepth, sceneDepth.isFinite, sceneDepth > 0 else { return true }
        return depth <= sceneDepth + max(0.09, sceneDepth * 0.07)
    }
}

struct MagneticMap: View {
    private enum Mode: Hashable { case trail, close }

    let motion: MotionSensorManager
    @Environment(\.scenePhase) private var phase
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    @State private var mode: Mode = .trail
    @State private var active = false
    @State private var asking = false
    @State private var issue: String?
    @State private var reset = 0
    @State private var readout = MapReadout.waiting
    private let lidar = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)

    var body: some View {
        SOVariant(sensor: "MAG", accent: SO.magAccent) {
            VStack(spacing: 6) {
                Picker(L("Magnetic view"), selection: $mode) {
                    Text(L("3D Trail")).tag(Mode.trail)
                    Text(L("Close Scan")).tag(Mode.close)
                }
                .pickerStyle(.segmented)
                .soControl()
                .accessibilityIdentifier("magnetic.mode")
                .onChange(of: mode) { _, _ in
                    stopPlayback()
                    active = false
                    asking = false
                }

                if mode == .close {
                    MagneticCloseScan(motion: motion)
                } else if active && phase == .active {
                    activeTrail
                } else {
                    ViewThatFits(in: .vertical) {
                        introduction
                        ScrollView { introduction }.scrollBounceBehavior(.basedOnSize).soInteractive()
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .onChange(of: phase) { _, next in if next == .background { active = false } }
        .task(id: asking) {
            guard asking else { return }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled, mode == .trail else { return }
            asking = false
            if allowed {
                readout = .waiting
                active = true
            } else {
                issue = L("Allow camera access in Settings to map readings.")
            }
        }
    }

    private var activeTrail: some View {
        VStack(spacing: 4) {
            HStack {
                Text(lidar ? L("LiDAR · Cal.") : L("AR · Cal."))
                Spacer()
                Text(readout.reading).monospacedDigit()
            }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.6)
            MagneticTelemetry(motion: motion, offset: readout.offset)
            MagneticCamera(motion: motion, lidar: lidar, reset: reset, readout: $readout,
                           failure: { error in active = false; issue = error })
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(alignment: .bottom) {
                    Text(L("Blue −\(SOU.value(10, .field, digits: 0))  ·  Mint 0  ·  Red +\(SOU.text(10, .field, digits: 0))"))
                        .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                        .padding(7).background(.black.opacity(0.75), in: Capsule()).padding(6)
                        .allowsHitTesting(false)
                }
            Text(readout.status).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(readout.warning ? Color.orange : .white)
            if let detail = readout.detail {
                Text(detail).font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            }
            HStack {
                Button(L("Re-zero")) {
                    readout = .waiting
                    reset += 1
                }
                Button(L("Stop")) { active = false }
            }.buttonStyle(.bordered).tint(.mint).frame(minHeight: 44).soControl()
        }
    }

    private var introduction: some View {
        VStack(spacing: 12) {
            Image(systemName: "cube.transparent").font(.largeTitle).foregroundStyle(.mint)
            Text(L("Magnetic field map")).font(.title2.bold())
            if !motion.isMagnetometerAvailable || !motion.isDeviceMotionAvailable || DemoSensorFeed.isEnabled {
                Text(L("A live magnetometer and device motion are required."))
            } else if !ARWorldTrackingConfiguration.isSupported {
                Text(L("AR world tracking is unavailable. Use Close Scan for nearby objects."))
            } else {
                Text(L("Start away from the object and hold still to zero. Sweep slowly, then step back to see where the phone took readings."))
                Text(L("Move slowly between magnetic readings. Delay measures delivery time, age measures time since capture, and sync shows the timing mismatch.")).font(.footnote)
                Text(L("Use Close Scan for small objects.")).font(.footnote)
                if let issue { Text(issue).foregroundStyle(.orange) }
                Button(L("Start mapping")) { stopPlayback(); issue = nil; asking = true }
                    .buttonStyle(.borderedProminent).tint(SO.magAccent).disabled(asking)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 10)
    }
}

private struct MapReadout: Equatable {
    var reading = "—"
    let status: String
    var offset: Double?
    var detail: String?
    var warning = false
    static var waiting: Self { Self(status: L("Move slowly to start tracking")) }
}

private struct MagneticCamera: UIViewRepresentable {
    let motion: MotionSensorManager
    let lidar: Bool
    let reset: Int
    @Binding var readout: MapReadout
    let failure: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MagneticPreview {
        let view = MagneticPreview()
        let config = ARWorldTrackingConfiguration()
        if lidar { config.frameSemantics.insert(.sceneDepth) }
        let coordinator = context.coordinator
        coordinator.view = view
        view.camera.session.delegate = coordinator
        view.camera.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        coordinator.task = Task { @MainActor [weak coordinator] in
            while !Task.isCancelled {
                coordinator?.update()
                do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
            }
        }
        return view
    }

    func updateUIView(_ view: MagneticPreview, context: Context) {
        if context.coordinator.parent.reset != reset { context.coordinator.clear() }
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ view: MagneticPreview, coordinator: Coordinator) {
        coordinator.task?.cancel()
        coordinator.view = nil
        view.camera.session.delegate = nil
        view.camera.session.pause()
    }

    @MainActor final class Coordinator: NSObject, ARSessionDelegate {
        weak var view: MagneticPreview?
        var parent: MagneticCamera
        var task: Task<Void, Never>?
        var points: [MagneticTrail.Point] = []
        var trail = MagneticTrail()
        private var lastMeasured = ProcessInfo.processInfo.systemUptime
        private var positions = MagneticHistory<SIMD3<Float>>()
        private var previous: (time: Double, position: SIMD3<Float>)?
        private var slowUntil = -Double.infinity
        init(_ parent: MagneticCamera) { self.parent = parent }

        func clear() {
            trail = MagneticTrail()
            lastMeasured = ProcessInfo.processInfo.systemUptime
            positions = MagneticHistory()
            previous = nil
            slowUntil = -Double.infinity
            points.removeAll()
            view?.markers.show([])
        }

        func update() {
            guard let view else { return }
            guard let frame = view.camera.session.currentFrame,
                  abs(ProcessInfo.processInfo.systemUptime - frame.timestamp) < 0.35,
                  case .normal = frame.camera.trackingState else {
                trail.pauseBaseline()
                positions = MagneticHistory()
                previous = nil
                lastMeasured = ProcessInfo.processInfo.systemUptime
                view.markers.show([])
                publish(MapReadout(status: L("Tracking paused · Move in good light")))
                return
            }
            let p = frame.camera.transform.columns.3
            positions.append([p.x, p.y, p.z], at: frame.timestamp)
            view.project(points, in: frame)
            let now = ProcessInfo.processInfo.systemUptime
            let timing = parent.motion.magneticTiming
            guard timing.fresh(at: now) else {
                trail.pauseBaseline()
                previous = nil
                publish(MapReadout(status: L("Magnetic reading delayed · Hold still"), warning: true))
                return
            }

            // Consume the magnetometer clock, never repeat a measurement at camera cadence.
            for raw in parent.motion.magneticHistory.samples where raw.time > lastMeasured {
                guard now - raw.time <= timing.timeout else { continue }
                // Allow the next frame and motion callback to arrive before picking the closest.
                if now - raw.time < 0.12,
                   frame.timestamp < raw.time || (parent.motion.motionHistory.samples.last?.time ?? 0) < raw.time { break }
                lastMeasured = raw.time
                guard let pose = parent.motion.motionHistory.nearest(to: raw.time, tolerance: 0.12),
                      let camera = positions.nearest(to: raw.time, tolerance: 0.065) else {
                    trail.pauseBaseline()
                    previous = nil
                    publish(MapReadout(status: L("Waiting for matching samples · Move slowly"), warning: true))
                    continue
                }
                sample(pose.value, time: raw.time, camera: camera, timing: timing)
            }
        }

        private func sample(_ data: CMDeviceMotion, time: Double,
                            camera: (time: Double, value: SIMD3<Float>), timing: MagneticTiming) {
            let field = data.magneticField.field
            let level = simd_length(SIMD3(field.x, field.y, field.z))
            guard data.magneticField.accuracy != .uncalibrated, level.isFinite, level > 0 else {
                trail.pauseBaseline()
                publish(MapReadout(status: L("Waiting for compass calibration")))
                return
            }
            let offset = max(abs(time - camera.time), abs(time - data.timestamp))
            let rate = data.rotationRate
            let spin = simd_length(SIMD3(rate.x, rate.y, rate.z))
            var speed: Float?
            var fast = spin > 0.6
            if let previous, time > previous.time {
                let distance = simd_distance(previous.position, camera.value)
                let elapsed = time - previous.time
                speed = distance / Float(elapsed)
                fast = fast || timing.tooFast(distance: distance, elapsed: elapsed)
            }
            previous = (time, camera.value)
            if fast { slowUntil = time + 0.6 }
            if !fast, let point = trail.add(position: camera.value, field: level, measured: time,
                                            frame: camera.time, steady: spin < 0.13) {
                points.append(point)
                if points.count > MagneticTrail.limit { points.removeFirst() }
            } else if fast {
                trail.pauseBaseline()
            }
            let movingFast = time < slowUntil
            let speedText = speed.map { String(format: "%.0f cm/s", $0 * 100) } ?? "—"
            let baseText = SOU.text(trail.baseline.map { Double($0) }, .field)
            let delta = trail.baseline.map { "  Δ" + SOU.value(Double(level - $0), .field, signed: true, delta: true) } ?? ""
            let guidance = trail.baseline == nil ? L("Hold still away from the object to zero") : L("Move slowly · Step back to see the trail")
            publish(MapReadout(reading: SOU.text(Double(level), .field) + delta,
                               status: movingFast ? L("Slow down · Fast samples skipped") : guidance,
                               offset: offset, detail: L("Base \(baseText)  ·  \(speedText)  ·  \(points.count) points"),
                               warning: movingFast))
        }

        private func publish(_ value: MapReadout) {
            if value != parent.readout { parent.readout = value }
        }

        nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
            let message = error.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, view != nil else { return }
                parent.failure(message)
            }
        }

        nonisolated func sessionWasInterrupted(_ session: ARSession) {
            Task { @MainActor [weak self] in
                guard let self, view != nil else { return }
                parent.failure(L("Tracking was interrupted. Start a new map."))
            }
        }
    }
}

private final class MagneticPreview: UIView {
    let camera = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    let markers = MagneticMarkerOverlay()

    init() {
        super.init(frame: .zero)
        addSubview(camera)
        addSubview(markers)
        markers.isUserInteractionEnabled = false
        markers.isOpaque = false
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        camera.frame = bounds
        markers.frame = bounds
    }

    func project(_ points: [MagneticTrail.Point], in frame: ARFrame) {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
        let worldToCamera = frame.camera.transform.inverse
        let toImage = frame.displayTransform(for: orientation, viewportSize: size).inverted()
        let depthMap = frame.sceneDepth?.depthMap
        let lock = depthMap.map { CVPixelBufferLockBaseAddress($0, .readOnly) } == kCVReturnSuccess
        defer { if lock, let depthMap { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) } }

        var visible: [MagneticMarkerOverlay.Dot] = []
        visible.reserveCapacity(min(points.count, 96))
        let margin = MagneticMarkerGeometry.radius + 1
        for sample in points.reversed() {
            let p = sample.position
            let depth = -(worldToCamera * SIMD4<Float>(p, 1)).z
            guard MagneticMarkerGeometry.visible(depth: depth, sceneDepth: nil) else { continue }
            let xy = frame.camera.projectPoint(p, orientation: orientation, viewportSize: size)
            guard xy.x.isFinite, xy.y.isFinite, bounds.insetBy(dx: margin, dy: margin).contains(xy) else { continue }
            if lock, let depthMap {
                let normalized = CGPoint(x: xy.x / size.width, y: xy.y / size.height).applying(toImage)
                if !MagneticMarkerGeometry.visible(depth: depth, sceneDepth: depthAt(normalized, map: depthMap)) { continue }
            }
            let spacing = MagneticMarkerGeometry.spacing
            guard !visible.contains(where: { hypot($0.position.x - xy.x, $0.position.y - xy.y) < spacing }) else { continue }
            visible.append(.init(position: xy, delta: sample.delta))
            if visible.count == 96 { break }
        }
        markers.show(visible)
    }

    private func depthAt(_ position: CGPoint, map: CVPixelBuffer) -> Float? {
        guard (0..<1).contains(position.x), (0..<1).contains(position.y),
              CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32,
              let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let x = Int(position.x * CGFloat(CVPixelBufferGetWidth(map)))
        let y = Int(position.y * CGFloat(CVPixelBufferGetHeight(map)))
        return base.advanced(by: y * CVPixelBufferGetBytesPerRow(map))
            .assumingMemoryBound(to: Float.self)[x]
    }
}

private final class MagneticMarkerOverlay: UIView {
    struct Dot: Equatable {
        let position: CGPoint
        let delta: Double
    }

    private var dots: [Dot] = []

    func show(_ next: [Dot]) {
        guard dots != next else { return }
        dots = next
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let radius = MagneticMarkerGeometry.radius
        for dot in dots.reversed() {
            let circle = CGRect(x: dot.position.x - radius, y: dot.position.y - radius,
                                width: 2 * radius, height: 2 * radius)
            context.setFillColor(UIColor.black.withAlphaComponent(0.75).cgColor)
            context.fillEllipse(in: circle.insetBy(dx: -1, dy: -1))
            context.setFillColor(UIColor.systemMint.mixedForField(dot.delta).withAlphaComponent(0.90).cgColor)
            context.fillEllipse(in: circle)
        }
    }
}

private extension UIColor {
    func mixedForField(_ delta: Double) -> UIColor {
        let t = CGFloat(min(1, abs(delta) / 10))
        let end: UIColor = delta < 0 ? .systemBlue : .systemRed
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        var x: CGFloat = 0, y: CGFloat = 0, z: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        end.getRed(&x, green: &y, blue: &z, alpha: nil)
        return UIColor(red: r + (x - r) * t, green: g + (y - g) * t, blue: b + (z - b) * t, alpha: 1)
    }
}
