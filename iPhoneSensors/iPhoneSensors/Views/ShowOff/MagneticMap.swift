import SwiftUI
import RealityKit
import ARKit
import AVFoundation
import CoreMotion

/// Record only measured positions. LiDAR describes the room, never a field source.
struct MagneticTrail {
    struct Point {
        let position: SIMD3<Float>
        let delta: Double
    }
    static let limit = 240
    private(set) var baseline: Double?
    private var last: SIMD3<Float>?
    private var timestamp = -Double.infinity

    mutating func add(position: SIMD3<Float>, field: Double, measured: Double, frame: Double) -> Point? {
        guard measured > timestamp, abs(measured - frame) <= 0.15,
              field.isFinite, field > 0, simd_length(position).isFinite else { return nil }
        timestamp = measured
        if let last, simd_distance(position, last) < 0.04 { return nil }
        if baseline == nil { baseline = field }
        last = position
        return Point(position: position, delta: field - (baseline ?? field))
    }
}

struct MagneticMap: View {
    let motion: MotionSensorManager
    @Environment(\.scenePhase) private var phase
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    @State private var active = false
    @State private var asking = false
    @State private var issue: String?
    @State private var reset = 0
    @State private var status = "Move slowly to start tracking"
    @State private var reading = "—"
    private let lidar = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)

    var body: some View {
        SOVariant(sensor: "MAG", accent: SO.magAccent) {
            if active && phase == .active {
                VStack(spacing: 4) {
                    HStack {
                        Text(lidar ? "LiDAR + IMU" : "Camera + IMU")
                        Spacer()
                        Text(reading).monospacedDigit()
                    }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.6)
                    MagneticCamera(motion: motion, lidar: lidar, reset: reset, status: $status,
                                   reading: $reading, failure: { error in active = false; issue = error })
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(alignment: .bottom) {
                            Text("Blue −10   •   Mint 0   •   Red +10 µT")
                                .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6)
                                .padding(7).background(.black.opacity(0.75), in: Capsule()).padding(6)
                        }
                    Text(status).font(.caption).lineLimit(1).minimumScaleFactor(0.65)
                    HStack {
                        Button("Reset baseline") { reset += 1 }
                        Button("Stop") { active = false }
                    }.buttonStyle(.bordered).tint(.mint).frame(minHeight: 44)
                }
            } else {
                ViewThatFits(in: .vertical) {
                    introduction
                    ScrollView { introduction }.soInteractive()
                }
            }
        }
        .foregroundStyle(.white)
        .onChange(of: phase) { _, next in if next == .background { active = false } }
        .task(id: asking) {
            guard asking else { return }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            asking = false
            if allowed {
                reading = "—"
                status = "Move slowly to start tracking"
                active = true
            } else {
                issue = "Allow camera access in Settings to map readings."
            }
        }
    }

    private var introduction: some View {
        VStack(spacing: 14) {
            Image(systemName: "cube.transparent").font(.largeTitle).foregroundStyle(.mint)
            Text("Magnetic field map").font(.title2.bold())
            if !motion.isMagnetometerAvailable || !motion.isDeviceMotionAvailable || DemoSensorFeed.isEnabled {
                Text("A live magnetometer and device motion are required.")
            } else if !ARWorldTrackingConfiguration.isSupported {
                Text("AR world tracking is unavailable on this device.")
            } else {
                Text(lidar ? "LiDAR mesh · Camera · Gyro · Accelerometer" : "Camera · Gyro · Accelerometer · No LiDAR")
                    .font(.caption.bold()).foregroundStyle(.mint)
                Text("Start away from magnets. Sweep slowly, then step back to see the trail. Each dot shows the change from the first reading at the phone’s position.")
                Text("The dots don’t locate hidden objects.").font(.footnote)
                if let issue { Text(issue).foregroundStyle(.orange) }
                Button("Start mapping") { stopPlayback(); issue = nil; asking = true }
                    .buttonStyle(.borderedProminent).tint(SO.magAccent).disabled(asking)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 440).padding(.horizontal, 10)
    }
}

private struct MagneticCamera: UIViewRepresentable {
    let motion: MotionSensorManager
    let lidar: Bool
    let reset: Int
    @Binding var status: String
    @Binding var reading: String
    let failure: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let config = ARWorldTrackingConfiguration()
        if lidar {
            config.sceneReconstruction = .mesh
            view.debugOptions.insert(.showSceneUnderstanding)
            view.environment.sceneUnderstanding.options.insert(.occlusion)
        }
        let coordinator = context.coordinator
        coordinator.view = view
        view.scene.addAnchor(coordinator.anchor)
        view.session.delegate = coordinator
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        coordinator.task = Task { @MainActor [weak coordinator] in
            while !Task.isCancelled {
                coordinator?.sample()
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        if context.coordinator.parent.reset != reset { context.coordinator.clear() }
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.task?.cancel()
        coordinator.view = nil
        view.session.delegate = nil
        view.session.pause()
        coordinator.anchor.removeFromParent()
    }

    @MainActor final class Coordinator: NSObject, ARSessionDelegate {
        weak var view: ARView?
        var parent: MagneticCamera
        var task: Task<Void, Never>?
        let anchor = AnchorEntity(world: .zero)
        let mesh = MeshResource.generateSphere(radius: 0.013)
        var dots = [ModelEntity]()
        var trail = MagneticTrail()
        init(_ parent: MagneticCamera) { self.parent = parent }

        func clear() {
            trail = MagneticTrail()
            for dot in dots { dot.removeFromParent() }
            dots.removeAll()
        }

        func sample() {
            guard let frame = view?.session.currentFrame,
                  abs(ProcessInfo.processInfo.systemUptime - frame.timestamp) < 0.5,
                  case .normal = frame.camera.trackingState else {
                parent.reading = "—"
                parent.status = "Tracking paused · Move slowly in good light"
                return
            }
            guard let data = parent.motion.lastDeviceMotion,
                  data.magneticField.accuracy != .uncalibrated,
                  abs(data.timestamp - frame.timestamp) <= 0.15 else {
                parent.reading = "—"
                parent.status = "Waiting for calibration · Move in a figure eight"
                return
            }
            let b = data.magneticField.field
            let field = simd_length(SIMD3(b.x,b.y,b.z))
            guard field.isFinite, field > 0 else {
                parent.status = "Waiting for a field reading"
                parent.reading = "—"
                return
            }
            let p = frame.camera.transform.columns.3
            if let point = trail.add(position: [p.x,p.y,p.z], field: field, measured: data.timestamp, frame: frame.timestamp) {
                let color = UIColor.systemMint.mixedForField(point.delta)
                let dot = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
                dot.position = point.position
                anchor.addChild(dot)
                dots.append(dot)
                if dots.count > MagneticTrail.limit { dots.removeFirst().removeFromParent() }
            }
            parent.reading = String(format: "%.1f µT  Δ%+.1f", field, field - (trail.baseline ?? field))
            parent.status = "\(dots.count) points · Step back to see your trail"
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
                parent.failure("Tracking was interrupted. Start a new map.")
            }
        }
    }
}

private extension UIColor {
    func mixedForField(_ delta: Double) -> UIColor {
        let t = CGFloat(min(1, abs(delta) / 10))
        let end: UIColor = delta < 0 ? .systemBlue : .systemRed
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        var x: CGFloat = 0, y: CGFloat = 0, z: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: nil)
        end.getRed(&x, green: &y, blue: &z, alpha: nil)
        return UIColor(red: r+(x-r)*t, green: g+(y-g)*t, blue: b+(z-b)*t, alpha: 1)
    }
}
