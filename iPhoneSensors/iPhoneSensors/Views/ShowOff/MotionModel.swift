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
    @State private var picking = false
    @State private var selection: URL?
    @State private var model: SCNNode?
    @State private var name = ""
    @State private var problem: String?
    @State private var reset = 0
    @State private var flipped = false

    var body: some View {
        SOVariant(sensor: "MOTION", accent: SO.motionAccent) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let demo = DemoSensorFeed.isEnabled
                let live = demo || motion.lastDeviceMotion.map {
                    abs(ProcessInfo.processInfo.systemUptime - $0.timestamp) < 2
                } == true
                let q = simd_quatf(ix: Float(motion.quatX), iy: Float(motion.quatY),
                                   iz: Float(motion.quatZ), r: Float(motion.quatW))
                VStack(spacing: 4) {
                    Text(model == nil ? UIDevice.current.model : name)
                        .font(.headline).lineLimit(1).truncationMode(.middle)
                    ModelStage(asset: model, sample: live ? q : nil,
                               acceleration: SIMD2(Float(motion.userAccX), Float(motion.userAccY)),
                               reset: reset, flipped: flipped)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .overlay { if selection != nil { ProgressView() } }
                    if live {
                        Text(String(format: "Roll %.0f°   Pitch %.0f°   Yaw %.0f°",
                                    motion.roll * 180 / .pi, motion.pitch * 180 / .pi, motion.yaw * 180 / .pi))
                            .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                        let spin = simd_length(SIMD3(motion.rotX, motion.rotY, motion.rotZ))
                        let acc = simd_length(SIMD3(motion.userAccX, motion.userAccY, motion.userAccZ))
                        Text((demo ? "DEMO  " : "") + String(format: "Gyro %.1f°/s   Accel %.2f g", spin * 180 / .pi, acc))
                            .font(.system(.caption, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.65)
                    } else {
                        Text("Static preview · No motion data").font(.caption)
                    }
                    HStack(spacing: 6) {
                        Button("Load 3D") { stop(); picking = true }.disabled(selection != nil)
                        Button("Center") { stop(); reset += 1; flipped = false }.disabled(!live)
                        Button("Flip") { stop(); flipped.toggle() }
                        if model != nil {
                            Button { model = nil; flipped = false; reset += 1 } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }.accessibilityLabel("Restore device")
                        }
                    }
                    .buttonStyle(.bordered).tint(.cyan).font(.subheadline.bold())
                    .lineLimit(1).minimumScaleFactor(0.65).frame(minHeight: 44)
                }
            }
        }
        .foregroundStyle(.white)
        .fileImporter(isPresented: $picking, allowedContentTypes: ["usdz","obj"].compactMap { UTType(filenameExtension: $0) }) { result in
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
                name = url.lastPathComponent
                reset += 1
                flipped = false
            case .failure(MotionAsset.Failure.tooLarge):
                problem = "Choose a model under 50 MB with at most two million vertices."
            case .failure:
                problem = "Choose a readable USDZ or standalone OBJ file with a visible mesh."
            }
        }
        .alert("Couldn’t load model", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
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
            let item = asset ?? view.deviceNode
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
