import SwiftUI
import SceneKit

/// Signed tangential acceleration is computed from the simulation's actual time step.
/// Device acceleration stays in screen coordinates, in g, and is never synthesized.
struct AccelerationState: Equatable {
    var gauge = SteeringGauge()
    var rate: Float = 0
    var device: SIMD3<Float>?
    var fraction: Float = 0
    var intensity: Float = 0
    var armed = false
    var stops = 0
    var rewardTime: Float = 0
    var braking = false

    mutating func update(old: Float, speed: Float, limit: Float, dt: Float, power: Bool, brake: Bool,
                         measured: SIMD3<Float>?) {
        device = measured.flatMap { simd_length_squared($0).isFinite ? $0 : nil }
        guard dt.isFinite, dt > 0, old.isFinite, speed.isFinite, limit.isFinite, limit > 0 else {
            rate = 0
            intensity = 0
            return
        }
        rate = (speed - old) / dt
        fraction = min(1, max(0, speed / limit))
        intensity = min(1, abs(rate) / limit)
        braking = brake && rate < 0
        rewardTime = max(0, rewardTime - dt)
        if power && !brake && rate > 0 && fraction >= 0.3 { armed = true }
        if speed <= 0.0001 {
            if armed && braking && old > 0.0001 {
                stops += 1
                rewardTime = 1.2
            }
            armed = false
        }
    }

    var status: String {
        if rewardTime > 0 && fraction < 0.01 { return "Clean stop  +100" }
        if rate > 0.005 { return "Accelerating" }
        if rate < -0.005 { return braking ? "Braking" : "Slowing" }
        return fraction > 0 ? "Cruising" : "Ready"
    }
}

struct AccelerationHUD: View {
    let state: AccelerationState
    let scaled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint: Color = state.rewardTime > 0 ? .mint : state.rate < 0 ? .orange : .cyan
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: state.rewardTime > 0 ? "star.fill" : abs(state.rate) < 0.005 ? "speedometer" : state.rate < 0 ? "arrow.down" : "arrow.up")
                Text(state.status)
                Text(String(format: "%+.2f", state.rate) + (scaled ? " u/s²" : " m/s²"))
                Spacer(minLength: 2)
                Text("\(state.stops * 100 + state.gauge.hits * 25) pts")
            }
            .foregroundStyle(tint).font(.caption.bold().monospacedDigit())
            HStack(spacing: 8) {
                Text(state.armed ? "Brake to stop" : "Reach 30% speed")
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.17))
                        Capsule().fill(tint).frame(width: bar.size.width * CGFloat(state.fraction))
                        Rectangle().fill(.white).frame(width: 2, height: 9)
                            .offset(x: bar.size.width * 0.30 - 1)
                    }
                    .frame(height: 4)
                }
                .frame(minWidth: 40, maxWidth: .infinity, minHeight: 4, maxHeight: 4)
                Text("\(Int(state.fraction * 100))%")
            }
            if let g = state.device {
                Text(String(format: "Device · X %+.2f  Y %+.2f  Z %+.2f g", g.x, g.y, g.z))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.caption2.monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color(red: 0.025, green: 0.055, blue: 0.11).opacity(0.92), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.55)))
        .shadow(color: tint.opacity(state.rewardTime > 0 ? 0.55 : 0), radius: 7)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.armed)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("motion.vector")
        .allowsHitTesting(false)
    }
}

/// Camera-space instruments use the existing renderer. All mesh allocation happens at setup.
final class AccelerationFX {
    private let root = SCNNode()
    private let dial = SCNNode()
    private let simArrow = SCNNode()
    private let deviceArrow = SCNNode()
    private let thrust = SCNMaterial()
    private let brake = SCNMaterial()
    private let white = SCNMaterial()
    private let rim = SCNMaterial()
    private var streaks: [SCNNode] = []
    private var phase: Float = 0

    init(camera: SCNNode) {
        camera.addChildNode(root)
        root.addChildNode(dial)
        dial.isHidden = true
        for (material, color) in [(thrust, UIColor.systemCyan), (brake, UIColor.systemOrange),
                                  (white, UIColor.white), (rim, UIColor(white: 0.85, alpha: 0.58))] {
            material.diffuse.contents = color
            material.lightingModel = .constant
        }
        // Keep both signals legible when the physical vector points behind the dial.
        white.readsFromDepthBuffer = false
        let backing = SCNSphere(radius: 1)
        backing.segmentCount = 24
        backing.firstMaterial?.diffuse.contents = UIColor(red: 0.018, green: 0.04, blue: 0.10, alpha: 0.95)
        backing.firstMaterial?.lightingModel = .constant
        let disc = SCNNode(geometry: backing)
        disc.scale = SCNVector3(1, 1, 0.08)
        disc.position.z = -0.88
        dial.addChildNode(disc)
        for i in 0...2 {
            let ring = SCNTorus(ringRadius: 0.94, pipeRadius: i == 0 ? 0.023 : 0.012)
            ring.pipeSegmentCount = 6
            ring.materials = [rim]
            let node = SCNNode(geometry: ring)
            node.eulerAngles = SCNVector3(i == 0 ? Float.pi / 2 : 0.25, 0, i == 2 ? Float.pi / 2 : 0)
            dial.addChildNode(node)
        }
        for arrow in [simArrow, deviceArrow] {
            let shaft = SCNNode(geometry: SCNCylinder(radius: 0.064, height: 0.61))
            shaft.position.y = 0.305
            let head = SCNNode(geometry: SCNCone(topRadius: 0, bottomRadius: 0.19, height: 0.38))
            head.position.y = 0.79
            for piece in [shaft, head] {
                piece.geometry?.materials = [white]
                if arrow === deviceArrow { piece.renderingOrder = 5 }
                arrow.addChildNode(piece)
            }
            arrow.isHidden = true
            dial.addChildNode(arrow)
        }
        let center = SCNSphere(radius: 0.085)
        center.materials = [white]
        dial.addChildNode(SCNNode(geometry: center))
        for _ in 0..<22 {
            let node = SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0))
            node.isHidden = true
            root.addChildNode(node)
            streaks.append(node)
        }
    }

    func fit(_ size: CGSize, fov: CGFloat) {
        guard size.width > 0, size.height > 0 else { return }
        let aspect = Float(size.width / size.height)
        let half = tan(Float(fov) * .pi / 360) * 0.06
        root.simdPosition = [0, 0, -0.06]
        root.simdScale = SIMD3(repeating: half)
        let radius = min(0.19, min(0.22 * aspect, 84 / Float(size.height)))
        // Shear depth along the viewing ray so the instrument stays concentric
        // even near a wide viewport's edge.
        let x = aspect * 0.90 - radius
        let y: Float = aspect > 1 ? -0.04 : 0.08
        let depth = radius * 0.45
        dial.simdTransform = simd_float4x4(columns: (
            [radius,0,0,0], [0,radius,0,0],
            [-x * half * depth / 0.06, -y * half * depth / 0.06, depth, 0],
            [x,y,0,1]
        ))
    }

    func update(_ state: AccelerationState, aspect: Float, dt: Float, reduce: Bool) {
        let material = state.rate < 0 ? brake : thrust
        simArrow.isHidden = abs(state.rate) < 0.005
        if !simArrow.isHidden {
            let magnitude = 0.36 + 0.60 * sqrt(state.intensity)
            simArrow.simdScale = [1, magnitude, 1]
            simArrow.eulerAngles.x = state.rate < 0 ? .pi - 0.32 : -0.32
            for part in simArrow.childNodes where part.geometry?.firstMaterial !== material {
                part.geometry?.materials = [material]
            }
        }
        deviceArrow.isHidden = true
        if let g = state.device, simd_length(g) > 0.025 {
            // Tilt the local axes so a push through the screen is visible in projection.
            let tilt = simd_quatf(angle: -0.72, axis: [0,1,0]) * simd_quatf(angle: 0.42, axis: [1,0,0])
            deviceArrow.simdOrientation = simd_quatf(from: [0,1,0], to: tilt.act(simd_normalize(g)))
            deviceArrow.simdScale = [0.76, min(0.95, 0.45 + simd_length(g)), 0.76]
            deviceArrow.isHidden = false
        }
        dial.isHidden = deviceArrow.isHidden && simArrow.isHidden
        let reward = state.rewardTime > 0.7
        let show = !reduce && (reward || state.intensity > 0.08)
        guard show else {
            if streaks.first?.isHidden == false { for n in streaks { n.isHidden = true } }
            return
        }
        phase = (phase + min(dt, 0.06) * (0.8 + state.intensity)).truncatingRemainder(dividingBy: 1)
        let ink = reward ? white : material
        for (i, node) in streaks.enumerated() {
            node.isHidden = false
            if node.geometry?.firstMaterial !== ink { node.geometry?.materials = [ink] }
            let angle = Float(i) * 2.4
            let t = (phase + Float(i) * 0.38197).truncatingRemainder(dividingBy: 1)
            let depth = state.rate < 0 && !reward ? t : 1 - t
            let ray = SIMD3<Float>(aspect * cos(angle), sin(angle), 0)
            let radius = reward ? 0.25 + (1.2 - state.rewardTime) * 1.6 : 0.78
            // Vary depth along each ray so acceleration streams out and braking pulls in.
            node.simdPosition = ray * radius + [0,0,0.49 - depth * 0.92]
            node.eulerAngles.z = atan2(ray.y, ray.x)
            node.simdScale = [reward ? 0.045 : (0.05 + state.intensity * 0.12), 0.006, 0.006]
        }
    }
}
