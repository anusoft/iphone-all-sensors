import SwiftUI
import SceneKit
import SceneKit.ModelIO
import UniformTypeIdentifiers
import AVFoundation
import CoreMotion

private enum StopPlayback: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var stopShowOffPlayback: () -> Void {
        get { self[StopPlayback.self] }
        set { self[StopPlayback.self] = newValue }
    }
}

struct MotionPose {
    var origin: simd_quatf?

    mutating func rotation(_ sample: simd_quatf) -> simd_quatf {
        guard sample.length.isFinite, sample.length > 0.001 else { return simd_quatf(angle: 0, axis: [0,1,0]) }
        let q = sample.normalized
        if origin == nil { origin = q }
        return (origin ?? q).inverse * q
    }
}

enum MotionAsset {
    enum Failure: Error { case invalid, tooLarge }
    static func load(_ url: URL) throws -> SCNNode {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let bytes = info.fileSize, bytes > 0 else { throw Failure.invalid }
        guard bytes <= 50 * 1024 * 1024 else { throw Failure.tooLarge }
        let scene: SCNScene
        switch url.pathExtension.lowercased() {
        case "usdz":
            scene = try SCNScene(url: url, options: [.checkConsistency: true])
        case "obj":
            scene = SCNScene(mdlAsset: MDLAsset(url: url))
        default: throw Failure.invalid
        }
        let root = scene.rootNode
        var vertices = 0
        root.enumerateChildNodes { node, _ in
            node.camera = nil
            node.light = nil
            node.removeAllAnimations()
            vertices += node.geometry?.sources(for: .vertex).first?.vectorCount ?? 0
        }
        guard vertices > 0 else { throw Failure.invalid }
        guard vertices <= 2_000_000 else { throw Failure.tooLarge }
        let container = SCNNode()
        for child in root.childNodes { container.addChildNode(child) }
        return try fit(container)
    }

    static func fit(_ container: SCNNode) throws -> SCNNode {
        let (center, radius) = container.boundingSphere
        guard radius.isFinite, radius > 0, center.x.isFinite, center.y.isFinite, center.z.isFinite else {
            throw Failure.invalid
        }
        container.simdPivot = float4x4(translationForModel: SIMD3(center.x, center.y, center.z))
        container.simdScale = .init(repeating: 1 / Float(radius))
        return container
    }
}

private extension float4x4 {
    init(translationForModel t: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4(t, 1)
    }
}

struct Motion3DPhone: View {
    @ObservedObject var motion: MotionSensorManager
    @Environment(\.stopShowOffPlayback) private var stop
    @Environment(\.scenePhase) private var phase
    @State private var library = false
    @State private var importAfterLibrary = false
    @State private var picking = false
    @State private var selection: URL?
    @State private var model: SCNNode?
    @State private var exhibit: MotionExhibit? = .phone
    @State private var importedName = ""
    @State private var problem: String?
    @State private var generation = 0
    @State private var center = 0
    @State private var resetFlight = 0
    @State private var flipped = false
    @State private var flyMode = false
    @State private var flying = false

    var body: some View {
        SOVariant(sensor: "MOTION", accent: SO.motionAccent) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let demo = DemoSensorFeed.isEnabled
                let live = demo || motion.lastDeviceMotion.map {
                    abs(ProcessInfo.processInfo.systemUptime - $0.timestamp) < 2
                } == true
                let rotation = simd_quatf(ix: Float(motion.quatX), iy: Float(motion.quatY),
                                          iz: Float(motion.quatZ), r: Float(motion.quatW))
                GeometryReader { proxy in
                    let paired = proxy.size.width >= 600 && proxy.size.width > proxy.size.height
                    let layout = paired ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 4))
                    layout {
                        if flyMode {
                            MotionFlightStage(asset: model, room: exhibit == .livingRoom,
                                              sample: live ? rotation : nil, flying: flying && phase == .active,
                                              center: center, reset: resetFlight)
                            .id(generation)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .soInteractive()
                            .overlay(alignment: .top) { title.background(.black.opacity(0.5), in: Capsule()).padding(5) }
                        } else {
                            VStack(spacing: 0) {
                                title
                                ModelStage(asset: model, sample: live ? rotation : nil,
                                           acceleration: SIMD2(Float(motion.userAccX), Float(motion.userAccY)),
                                           reset: center, flipped: flipped)
                                .allowsHitTesting(false)
                                .overlay { if selection != nil { ProgressView() } }
                            }
                        }
                        VStack(spacing: 5) {
                            controls(live: live)
                            if flyMode {
                                Text(live ? (demo ? L("Demo motion · Drag to look") : L("Tilt to steer · Drag to look")) : L("Drag to look · Touch controls"))
                                    .font(.caption).foregroundStyle(.white.opacity(0.78))
                                    .lineLimit(1).minimumScaleFactor(0.65)
                            } else if live {
                                let spin = simd_length(SIMD3(motion.rotX, motion.rotY, motion.rotZ))
                                let acc = simd_length(SIMD3(motion.userAccX, motion.userAccY, motion.userAccZ))
                                Text(L("Roll \(SOU.text(motion.roll * 180 / .pi, .angle, digits: 0))   Pitch \(SOU.text(motion.pitch * 180 / .pi, .angle, digits: 0))   Yaw \(SOU.text(motion.yaw * 180 / .pi, .angle, digits: 0))"))
                                    .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                                    .soUnitReading(.angle, value: motion.roll * 180 / .pi, digits: 0)
                                Text((demo ? L("DEMO  ") : "") + L("Gyro \(SOU.text(Double(spin), .rotation))   Accel \(SOU.text(Double(acc), .acceleration, digits: 2))"))
                                    .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                                    .soUnitReading(.rotation, value: Double(spin))
                            } else {
                                Text(L("Static preview · No motion data")).font(.caption)
                            }
                        }
                        .frame(width: paired ? min(350, proxy.size.width * 0.46) : nil)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .foregroundStyle(.white)
        .onChange(of: phase) { _, phase in if phase != .active { flying = false } }
        .sheet(isPresented: $library, onDismiss: {
            if importAfterLibrary {
                importAfterLibrary = false
                picking = true
            }
        }) {
            MotionLibrary(selected: exhibit, select: show) {
                importAfterLibrary = true
                library = false
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: ["usdz", "obj"].compactMap { UTType(filenameExtension: $0) }) { result in
            do { selection = try result.get() } catch { problem = error.localizedDescription }
        }
        .task(id: selection) {
            guard let url = selection else { return }
            let result = await Task.detached(priority: .userInitiated) { try MotionAsset.load(url) }.result
            guard !Task.isCancelled else { return }
            selection = nil
            switch result {
            case .success(let node):
                model = node
                exhibit = nil
                importedName = url.lastPathComponent
                resetView(flyMode: false)
            case .failure(MotionAsset.Failure.tooLarge):
                problem = L("Choose a model under 50 MB with at most two million vertices.")
            case .failure:
                problem = L("Choose a readable USDZ or standalone OBJ file with a visible mesh.")
            }
        }
        .alert(L("Couldn’t load model"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button(L("OK")) { problem = nil }
        } message: { Text(problem ?? "") }
    }

    private var title: some View {
        Text(exhibit?.title ?? importedName)
            .font(.headline).lineLimit(1).truncationMode(.middle).padding(.horizontal, 8)
            .accessibilityIdentifier("motion.exhibit.title")
    }

    private func controls(live: Bool) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                Button(L("Library")) { stop(); flying = false; library = true }
                Button(L("Load 3D")) { stop(); flying = false; picking = true }.disabled(selection != nil)
                if exhibit != .livingRoom {
                    Button(flyMode ? L("Inspect") : L("Fly")) {
                        stop()
                        resetView(flyMode: !flyMode)
                    }
                }
            }
            HStack(spacing: 5) {
                if flyMode {
                    Button(flying ? L("Pause") : L("Start Flight")) {
                        stop()
                        if !flying { center += 1 }
                        flying.toggle()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("motion.flight.play")
                    Button(L("Reset")) {
                        flying = false
                        resetFlight += 1
                        center += 1
                    }
                } else {
                    Button(L("Center")) { stop(); center += 1; flipped = false }.disabled(!live)
                    Button(L("Flip")) { stop(); flipped.toggle() }
                }
            }
        }
        .buttonStyle(.bordered).tint(.cyan).font(.subheadline.weight(.semibold))
        .lineLimit(1).minimumScaleFactor(0.65)
        .soControl()
    }

    private func show(_ scene: MotionExhibit) {
        exhibit = scene
        switch scene {
        case .phone: model = nil
        case .livingRoom: model = scene.makeNode()
        default: model = try? MotionAsset.fit(scene.makeNode())
        }
        library = false
        resetView(flyMode: scene == .livingRoom)
    }

    private func resetView(flyMode: Bool) {
        flying = false
        self.flyMode = flyMode
        flipped = false
        center += 1
        resetFlight += 1
        generation += 1
    }
}

private struct ModelStage: UIViewRepresentable {
    let asset: SCNNode?
    let sample: simd_quatf?
    let acceleration: SIMD2<Float>
    let reset: Int
    let flipped: Bool

    final class Stage: SCNView {
        let turntable = SCNNode()
        let marker = SCNNode(geometry: SCNSphere(radius: 0.032))
        var ringRadius: Float = 0
        let lens = SCNCamera()
        var pose = MotionPose()
        var generation = -1
        var displayed: SCNNode?
        lazy var deviceNode = makeDevice()

        override func layoutSubviews() {
            super.layoutSubviews()
            lens.orthographicScale = 1.13 * max(1, bounds.height / max(1, bounds.width))
        }

        // Device axes: +X right, +Y toward the top edge, +Z out of the glass.
        private func makeDevice() -> SCNNode {
            let root = SCNNode()
            let size = window?.windowScene?.screen.nativeBounds.size ?? UIScreen.main.nativeBounds.size
            let ratio = Float(min(size.width, size.height) / max(size.width, size.height))
            let h: Float = 1.92 / sqrt(1 + ratio * ratio)
            let w = h * ratio
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            let d = w * (pad ? 0.045 : 0.11)
            func part(_ shape: SCNGeometry, _ color: UIColor, _ x: Float, _ y: Float, _ z: Float) {
                let material = SCNMaterial()
                material.diffuse.contents = color
                material.specular.contents = UIColor(white: 0.32, alpha: 1)
                shape.materials = [material]
                let node = SCNNode(geometry: shape)
                node.simdPosition = [x,y,z]
                root.addChildNode(node)
            }
            func slab(_ width: Float, _ height: Float, _ depth: Float, _ radius: Float) -> SCNGeometry {
                let rect = CGRect(x: CGFloat(-width/2), y: CGFloat(-height/2), width: CGFloat(width), height: CGFloat(height))
                let path = UIBezierPath(roundedRect: rect, cornerRadius: CGFloat(radius))
                path.flatness = 0.002
                let shape = SCNShape(path: path, extrusionDepth: CGFloat(depth))
                shape.chamferRadius = CGFloat(min(depth / 3, 0.008))
                return shape
            }
            let r = w * (pad ? 0.06 : 0.14)
            part(slab(w,h,d,r), .lightGray, 0,0,0)
            part(slab(w * 0.985,h - 0.015,0.009,r), .black, 0,0,d/2)
            part(slab(w * 0.92,h - 0.08,0.006,r * 0.78), UIColor(red: 0.02, green: 0.42, blue: 0.58, alpha: 1), 0,0,d/2 + 0.009)
            if !pad { part(slab(w * 0.28,0.055,0.007,0.027), .black, 0,h/2 - 0.095,d/2 + 0.017) }
            part(slab(w * 0.34,0.013,0.005,0.006), .white, 0,-h/2 + 0.075,d/2 + 0.016)
            ringRadius = 0.32 * w
            for factor: CGFloat in [0.5, 1] {
                let ring = SCNTorus(ringRadius: CGFloat(ringRadius) * factor, pipeRadius: 0.005)
                part(ring, .cyan, 0,0,d/2 + 0.018)
                root.childNodes.last?.eulerAngles.x = .pi/2
            }
            marker.geometry?.firstMaterial?.emission.contents = UIColor.white
            marker.simdPosition.z = d/2 + 0.032
            root.addChildNode(marker)
            let cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera], mediaType: .video, position: .back).devices
            for i in 0..<max(1, cameras.count) {
                let lens = SCNCylinder(radius: CGFloat(w * (pad ? 0.04 : 0.085)), height: 0.035)
                part(lens, .black, w * (i == 2 ? 0.17 : 0.36), h/2 - w * (i == 2 ? 0.25 : 0.14 + Float(i)*0.22), -d/2)
                root.childNodes.last?.eulerAngles.x = .pi/2
            }
            return root
        }
    }

    func makeUIView(context: Context) -> Stage {
        let view = Stage(frame: .zero)
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling2X
        view.scene = SCNScene()
        view.autoenablesDefaultLighting = true
        view.lens.usesOrthographicProjection = true
        let camera = SCNNode()
        camera.camera = view.lens
        camera.simdPosition = [0,0,4]
        view.scene?.rootNode.addChildNode(camera)
        view.pointOfView = camera
        view.scene?.rootNode.addChildNode(view.turntable)
        return view
    }

    func updateUIView(_ view: Stage, context: Context) {
        if view.generation != reset {
            view.generation = reset
            view.pose = MotionPose()
            view.displayed?.removeFromParentNode()
            let item = asset?.clone() ?? view.deviceNode
            view.turntable.addChildNode(item)
            view.displayed = item
        }
        // Show in-plane user acceleration without integrating it into drifting position.
        let length = simd_length(acceleration)
        view.marker.isHidden = sample == nil || !length.isFinite
        if length.isFinite {
            let offset = acceleration * (view.ringRadius / max(1, length))
            view.marker.simdPosition.x = offset.x
            view.marker.simdPosition.y = offset.y
        }
        let rotation = sample.map { view.pose.rotation($0) } ?? simd_quatf(angle: 0.32, axis: [0,1,0])
        if sample == nil { view.pose.origin = nil }
        view.turntable.simdOrientation = rotation * simd_quatf(angle: flipped ? .pi : 0, axis: [0,1,0])
    }
}
