import SwiftUI
import SceneKit
import CoreMotion

struct SolarBody: Identifiable {
    let name: String
    let radius: Float
    let position: SIMD3<Float>
    let colors: [UInt32]
    var id: String { name }

    // Distances and sizes are compressed for a short flight. These are scene units.
    static let system: [SolarBody] = [
        .init(name: "Sun", radius: 8, position: [-11, 20, -55], colors: [0xff9a30, 0xffdc73, 0xffb139]),
        .init(name: "Mercury", radius: 1.3, position: [4, -13, -42], colors: [0x71665f, 0xb2a693, 0x998f88]),
        .init(name: "Venus", radius: 2.6, position: [-16, 2, -24], colors: [0xb56432, 0xffdba2, 0xe99d57]),
        .init(name: "Earth", radius: 3.8, position: [-3.3, 0, -16], colors: [0x144783, 0x2381ba, 0x659b74]),
        .init(name: "Mars", radius: 2.1, position: [5, -1, -30], colors: [0x903e2c, 0xe99962, 0xc65839]),
        .init(name: "Jupiter", radius: 7, position: [23, 1, -42], colors: [0xab6546, 0xffdfbb, 0xd9996d]),
        .init(name: "Saturn", radius: 5.8, position: [17, 3, -12], colors: [0xb98754, 0xf5dc98, 0xe6b777]),
        .init(name: "Uranus", radius: 4.5, position: [33, -4, 20], colors: [0x509eb5, 0xa8ecec, 0x7ccad8]),
        .init(name: "Neptune", radius: 4.3, position: [-24, 5, 37], colors: [0x264692, 0x6ca5fe, 0x3c68c1])
    ]
}

struct SolarPilot {
    var position = SIMD3<Float>.zero
    var velocity = SIMD3<Float>.zero
    var yaw: Float = 0
    var pitch: Float = 0
    var heading: simd_quatf {
        simd_quatf(angle: yaw, axis: [0,1,0]) * simd_quatf(angle: pitch, axis: [1,0,0])
    }

    mutating func aim(at target: SolarBody) {
        let axis = simd_normalize(target.position - position)
        yaw = atan2(-axis.x, -axis.z)
        pitch = asin(min(1, max(-1, axis.y)))
    }

    static func screenAcceleration(_ vector: SIMD3<Float>, orientation: UIInterfaceOrientation) -> SIMD3<Float> {
        switch orientation {
        case .landscapeLeft: [-vector.y, vector.x, vector.z]
        case .landscapeRight: [vector.y, -vector.x, vector.z]
        case .portraitUpsideDown: [-vector.x, -vector.y, vector.z]
        default: vector
        }
    }

    mutating func advance(seconds: Float, steering: SIMD2<Float>, acceleration: SIMD3<Float>,
                          thrust: Bool, brake: Bool) {
        guard seconds > 0, seconds.isFinite else { return }
        let dt = min(seconds, 0.06)
        func axis(_ value: Float, deadZone: Float, range: Float) -> Float {
            guard value.isFinite else { return 0 }
            return min(1, max(0, (abs(value) - deadZone) / range)) * (value < 0 ? -1 : 1)
        }
        yaw += axis(steering.x, deadZone: 0.04, range: 0.48) * 1.55 * dt
        pitch = min(1.55, max(-1.55, pitch + axis(steering.y, deadZone: 0.04, range: 0.48) * 1.2 * dt))
        let old = velocity
        if brake {
            let speed = simd_length(velocity)
            velocity *= max(0, 1 - 14 * dt / max(0.001, speed))
        } else if thrust {
            // Local -Z points through the rear camera. Gated linear acceleration
            // controls the thrusters. The speedometer measures simulated motion.
            let input = SIMD3<Float>(axis(acceleration.x, deadZone: 0.035, range: 0.32),
                                     axis(acceleration.y, deadZone: 0.035, range: 0.32),
                                     axis(acceleration.z, deadZone: 0.035, range: 0.32))
            let force = SIMD3<Float>(0, 0, -3.2) + input * 14
            velocity += heading.act(force) * dt
            let speed = simd_length(velocity)
            if speed > 12 { velocity *= 12 / speed }
        }
        position += (old + velocity) * (0.5 * dt)
        for planet in SolarBody.system {
            let radial = position - planet.position
            let distance = simd_length(radial)
            let clearance = planet.radius + 1.1
            if distance < clearance {
                let normal = distance > 0.001 ? radial / distance : SIMD3<Float>(0, 0, 1)
                position = planet.position + normal * clearance
                velocity -= normal * min(0, simd_dot(normal, velocity))
            }
        }
        if simd_length(position) > 110 {
            let normal = simd_normalize(position)
            position = normal * 110
            velocity -= normal * max(0, simd_dot(normal, velocity))
        }
    }
}

struct SolarFlightButton: View {
    @State private var open = false
    @Environment(\.stopShowOffPlayback) private var stop
    var body: some View {
        Button {
            stop()
            open = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "globe.americas.fill").font(.title2).foregroundStyle(.cyan)
                Text("Solar Flight").font(.headline)
                Spacer()
                Image(systemName: "chevron.forward").font(.caption)
            }
            .padding(.horizontal, 16).frame(minHeight: 52)
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [Color(red: 0.04, green: 0.12, blue: 0.24), .indigo],
                                       startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("solar.open")
        .fullScreenCover(isPresented: $open) { SolarFlight() }
    }
}

private enum FlightPOV: String, CaseIterable {
    case chase = "Chase", helmet = "Helmet", front = "Front", starship = "Starship"
}

struct SolarFlight: View {
    private let starship: Bool

    init(starship: Bool = false) {
        self.starship = starship
        _pov = State(initialValue: starship ? .starship : .chase)
    }

    @EnvironmentObject var motion: MotionSensorManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var pov: FlightPOV
    @State private var paused = false
    @State private var reset = 0
    @State private var center = 0
    @State private var target = SolarBody.system[3]
    @State private var aim = 0
    @GestureState private var thrust = false
    @GestureState private var brake = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var telemetry = FlightReadout()

    var body: some View {
        ZStack {
            FlightViewport(motion: motion, reduceMotion: reduceMotion, starship: starship, pov: pov, active: phase == .active && !paused,
                           thrust: thrust, brake: brake, reset: reset, center: center,
                           target: target, aim: aim, telemetry: $telemetry)
                .ignoresSafeArea()
            VStack(spacing: 6) {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close flight")
                    Spacer()
                    Picker("Camera", selection: $pov) {
                        ForEach([FlightPOV.chase, starship ? .starship : .helmet, .front], id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).frame(maxWidth: 285)
                    Spacer()
                    Button { paused.toggle(); center += 1 } label: {
                        Image(systemName: paused ? "play.fill" : "pause.fill")
                    }.accessibilityLabel(paused ? "Resume" : "Pause")
                }
                .buttonStyle(.bordered).tint(.white)
                HStack {
                    Menu {
                        ForEach(SolarBody.system) { planet in
                            Button(planet.name) { target = planet; aim += 1; center += 1 }
                        }
                    } label: {
                        Label(target.name, systemImage: "scope").font(.subheadline.bold())
                    }
                    .accessibilityIdentifier("solar.target")
                    Spacer()
                    Text(telemetry.text).font(.caption.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7).accessibilityIdentifier("solar.speed")
                }
                .padding(10).background(.black.opacity(0.55), in: Capsule())
                AccelerationHUD(state: telemetry.vector, scaled: true).frame(maxWidth: 440)
                Spacer(minLength: 0)
                Text(paused ? "Paused" : telemetry.motion ? "Tilt to turn · Hold and push, pull or slide" : "Drag to steer · Hold thrust to move")
                    .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.68)
                HStack(spacing: 10) {
                    hold("Brake", active: $brake, tint: .orange)
                    VStack(spacing: 2) {
                        Button("Center") { center += 1 }
                        Button("Reset") { reset += 1; center += 1; target = SolarBody.system[3] }
                    }.font(.caption.bold()).buttonStyle(.bordered)
                    hold("Thrust", active: $thrust, tint: .cyan)
                }
                Text("Simulation · Compressed distances · Release to coast")
                    .font(.caption2).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .onChange(of: phase) { _, next in if next != .active { paused = true } }
    }

    private func hold(_ label: String, active: GestureState<Bool>, tint: Color) -> some View {
        Text(label).font(.headline).frame(maxWidth: 180, minHeight: 58)
            .background(tint.opacity(active.wrappedValue ? 0.8 : 0.24), in: Capsule())
            .overlay(Capsule().stroke(tint, lineWidth: 1.5))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).updating(active) { _, held, _ in held = true })
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("solar." + label.lowercased())
            .disabled(paused)
    }
}

private struct FlightReadout: Equatable {
    var vector = AccelerationState()
    var text = "0.0 u/s"
    var motion = false
}

private struct FlightViewport: UIViewRepresentable {
    let motion: MotionSensorManager
    let reduceMotion: Bool
    let starship: Bool
    let pov: FlightPOV
    let active: Bool
    let thrust: Bool
    let brake: Bool
    let reset: Int
    let center: Int
    let target: SolarBody
    let aim: Int
    @Binding var telemetry: FlightReadout

    func makeUIView(context: Context) -> FlightView { FlightView(input: self) }
    func updateUIView(_ view: FlightView, context: Context) { view.apply(self) }
    static func dismantleUIView(_ view: FlightView, coordinator: Void) { view.stop() }

    final class FlightView: SCNView {
        private var input: FlightViewport
        private var pilot = SolarPilot()
        private var pose = MotionPose()
        private let cameraNode = SCNNode()
        private lazy var fx = AccelerationFX(camera: cameraNode)
        private var vector = AccelerationState()
        private let deck: SCNNode
        private let vehicle: SCNNode
        private var link: CADisplayLink?
        private var lastFrame: Double?
        private var lastHUD = 0.0
        private var orientation = UIInterfaceOrientation.unknown

        init(input: FlightViewport) {
            self.input = input
            deck = input.starship ? RideCourse.starshipPanel() : SCNNode()
            vehicle = input.starship ? RideCourse.starshipExterior() : SolarArt.explorer()
            super.init(frame: .zero, options: nil)
            scene = SolarArt.scene()
            antialiasingMode = .multisampling2X
            let camera = SCNCamera()
            camera.fieldOfView = 64
            camera.zNear = 0.025
            camera.zFar = 550
            cameraNode.camera = camera
            cameraNode.addChildNode(deck)
            scene?.rootNode.addChildNode(cameraNode)
            scene?.rootNode.addChildNode(vehicle)
            pointOfView = cameraNode
            addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))
            render()
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            fx.fit(bounds.size, fov: 64)
            let aspect = Float(bounds.width / max(1,bounds.height))
            deck.childNode(withName: "canopy", recursively: false)?.simdScale.y =
                min(1.42, max(1, 0.65 / max(0.01,aspect)))
            deck.simdScale = SIMD3(repeating: min(1.12, aspect * 1.13) * 0.1)
            deck.simdPosition = [0,aspect > 1.3 ? -0.01 : -0.021,-0.1]
        }

        func apply(_ next: FlightViewport) {
            if input.reset != next.reset {
                pilot = SolarPilot()
                vector = AccelerationState()
                fx.update(vector, aspect: 1, dt: 0, reduce: true)
            }
            if input.center != next.center { pose = MotionPose() }
            if input.aim != next.aim { pilot.aim(at: next.target) }
            let changed = input.pov != next.pov || input.aim != next.aim || input.reset != next.reset
            input = next
            if changed {
                lastHUD = 0
                if !next.active {
                    DispatchQueue.main.async { [weak self] in self?.publishSpeed() }
                }
            }
            if next.active && link == nil {
                let timer = CADisplayLink(target: self, selector: #selector(tick(_:)))
                timer.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                timer.add(to: .main, forMode: .common)
                link = timer
            } else if !next.active { stop() }
            render()
        }

        func stop() {
            link?.invalidate()
            link = nil
            lastFrame = nil
        }

        @objc private func drag(_ pan: UIPanGestureRecognizer) {
            guard input.active else { return }
            let delta = pan.translation(in: self)
            pan.setTranslation(.zero, in: self)
            pilot.yaw -= Float(delta.x) * 0.005
            pilot.pitch -= Float(delta.y) * 0.005
        }

        @objc private func tick(_ timer: CADisplayLink) {
            let dt = Float(timer.timestamp - (lastFrame ?? timer.timestamp))
            lastFrame = timer.timestamp
            let screen = window?.windowScene?.interfaceOrientation ?? .portrait
            if orientation != screen { orientation = screen; pose = MotionPose() }
            var steer = SIMD2<Float>.zero
            var acceleration = SIMD3<Float>.zero
            let data = input.motion.lastDeviceMotion
            let live = data.map { abs(ProcessInfo.processInfo.systemUptime - $0.timestamp) < 0.28 } ?? false
            if let data, live {
                let q = data.attitude.quaternion
                let relative = pose.rotation(simd_quatf(ix: Float(q.x), iy: Float(q.y), iz: Float(q.z), r: Float(q.w)))
                steer = MotionFlightCamera.steering(relative, orientation: screen)
                let a = data.userAcceleration
                acceleration = SolarPilot.screenAcceleration([Float(a.x), Float(a.y), Float(a.z)], orientation: screen)
            } else { pose = MotionPose() }
            let before = simd_length(pilot.velocity)
            pilot.advance(seconds: dt, steering: steer, acceleration: acceleration, thrust: input.thrust, brake: input.brake)
            let speed = simd_length(pilot.velocity)
            let wasMoving = vector.rate != 0 || vector.device != nil || vector.rewardTime > 0
            vector.update(old: before, speed: speed, limit: 12, dt: min(0.06,dt),
                          power: input.thrust, brake: input.brake, measured: live ? acceleration : nil)
            if wasMoving || live || before != speed {
                fx.update(vector, aspect: Float(bounds.width / max(1,bounds.height)), dt: dt, reduce: input.reduceMotion)
            }
            render()
            if timer.timestamp - lastHUD >= 0.1 {
                lastHUD = timer.timestamp
                publishSpeed(live: live)
            }
        }

        private func publishSpeed(live: Bool = false) {
            let distance = simd_distance(input.target.position, pilot.position) - input.target.radius
            let info = String(format: "%.1f u/s  ·  %.1f u away", simd_length(pilot.velocity), distance)
            let readout = FlightReadout(vector: vector, text: info, motion: live)
            if input.telemetry != readout { input.telemetry = readout }
        }

        private func render() {
            vehicle.simdPosition = pilot.position
            let bank = min(0.24, max(-0.24, pilot.heading.inverse.act(pilot.velocity).x * -0.045))
            vehicle.simdOrientation = pilot.heading * simd_quatf(angle: bank, axis: [0,0,1])
            deck.isHidden = input.pov != .starship
            vehicle.isHidden = input.pov == .helmet || input.pov == .starship
            let powered = input.thrust && !input.brake && input.active
            vehicle.childNode(withName: "jets", recursively: false)?.isHidden = !powered
            for arm in vehicle.childNodes where arm.name == "arm" {
                arm.eulerAngles.x = powered ? 0.87 : 0.35
            }
            let offset: SIMD3<Float>
            switch input.pov {
            case .chase: offset = [0, 0.235, 2.3]
            case .helmet, .starship: offset = [0, 0.16, -0.08]
            case .front: offset = [0, 0.08, -1.65]
            }
            let desired = pilot.heading.act(offset)
            var fraction: Float = 1
            for body in SolarBody.system {
                let toBody = body.position - pilot.position
                let projected = simd_dot(toBody, simd_normalize(desired))
                let gap = simd_length_squared(toBody) - projected * projected
                let radius = body.radius + 0.1
                if projected > 0 && gap < radius * radius {
                    fraction = min(fraction, (projected - sqrt(radius * radius - gap)) / simd_length(desired))
                }
            }
            cameraNode.simdPosition = pilot.position + desired * fraction
            cameraNode.simdOrientation = pilot.heading * simd_quatf(angle: input.pov == .front ? .pi : 0, axis: [0,1,0])
        }
    }
}
