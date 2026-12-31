import SwiftUI
import SceneKit
import CoreMotion

struct SolarBody: Identifiable {
    let name: String
    let radius: Float
    let position: SIMD3<Float>
    let tint: UInt32
    let tilt: Float
    let polarRatio: Float
    let rotationHours: Float
    var id: String { name }

    // Positions and equatorial radii use the existing compressed flight scale.
    // NASA Planetary Fact Sheets, rounded. A tilt > 90° already gives retrograde spin.
    static let system: [SolarBody] = [
        .init(name: "Sun", radius: 8, position: [-11, 20, -55], tint: 0xffbc51, tilt: 7.25, polarRatio: 1, rotationHours: 609),
        .init(name: "Mercury", radius: 1.3, position: [4, -13, -42], tint: 0x998f88, tilt: 0.034, polarRatio: 1, rotationHours: 1407.6),
        .init(name: "Venus", radius: 2.6, position: [-16, 2, -24], tint: 0xffdba2, tilt: 177.4, polarRatio: 1, rotationHours: 5832.5),
        .init(name: "Earth", radius: 3.8, position: [-3.3, 0, -16], tint: 0x2381ba, tilt: 23.4, polarRatio: 0.9966, rotationHours: 23.9),
        .init(name: "Mars", radius: 2.1, position: [5, -1, -30], tint: 0xc65839, tilt: 25.2, polarRatio: 0.9941, rotationHours: 24.6),
        .init(name: "Jupiter", radius: 7, position: [23, 1, -42], tint: 0xd9996d, tilt: 3.1, polarRatio: 0.9351, rotationHours: 9.9),
        .init(name: "Saturn", radius: 5.8, position: [17, 3, -12], tint: 0xe6b777, tilt: 26.7, polarRatio: 0.902, rotationHours: 10.7),
        .init(name: "Uranus", radius: 4.5, position: [33, -4, 20], tint: 0xa8ecec, tilt: 97.8, polarRatio: 0.9771, rotationHours: 17.2),
        .init(name: "Neptune", radius: 4.3, position: [-24, 5, 37], tint: 0x3c68c1, tilt: 28.3, polarRatio: 0.9829, rotationHours: 16.1)
    ]
}

struct SolarPilot {
    var position = SIMD3<Float>.zero
    var velocity = SIMD3<Float>.zero
    var yaw: Float = 0
    var pitch: Float = 0
    /// Yaw and pitch rate in rad/s.
    var spin = SIMD2<Float>.zero
    /// Size of the last powered change in velocity, in units per second squared.
    private(set) var applied: Float = 0
    var heading: simd_quatf {
        simd_quatf(angle: yaw, axis: [0,1,0]) * simd_quatf(angle: pitch, axis: [1,0,0])
    }

    mutating func aim(at target: SolarBody) {
        let axis = simd_normalize(target.position - position)
        yaw = atan2(-axis.x, -axis.z)
        pitch = asin(min(1, max(-1, axis.y)))
        spin = .zero
    }

    static func screenAcceleration(_ vector: SIMD3<Float>, orientation: UIInterfaceOrientation) -> SIMD3<Float> {
        switch orientation {
        case .landscapeLeft: [-vector.y, vector.x, vector.z]
        case .landscapeRight: [vector.y, -vector.x, vector.z]
        case .portraitUpsideDown: [-vector.x, -vector.y, vector.z]
        default: vector
        }
    }

    /// `acceleration` is gravity-free device acceleration in g, in screen axes.
    /// The scale turns it into scene units per second squared.
    mutating func advance(seconds: Float, steering: SIMD2<Float>, acceleration: SIMD3<Float>,
                          thrust: Bool, brake: Bool, pedal: Float = 1,
                          scale: ControlScale = .flight(.auto)) {
        guard seconds > 0, seconds.isFinite else { return }
        let dt = min(seconds, 0.06)
        func axis(_ value: Float, deadZone: Float, range: Float) -> Float {
            guard value.isFinite else { return 0 }
            return min(1, max(0, (abs(value) - deadZone) / range)) * (value < 0 ? -1 : 1)
        }
        // Turning has inertia: the commanded rate is approached, not set.
        let wanted = SIMD2<Float>(axis(steering.x, deadZone: 0.04, range: 0.48) * 1.55,
                                  axis(steering.y, deadZone: 0.04, range: 0.48) * 1.2)
        spin += (wanted - spin) * (1 - exp(-dt * 9))
        if simd_length_squared(wanted) == 0 && simd_length_squared(spin) < 1e-6 { spin = .zero }
        yaw += spin.x * dt
        pitch = min(1.55, max(-1.55, pitch + spin.y * dt))
        let strength = min(1.65, max(0.2, pedal))
        let limit = scale.flightLimit
        let push = scale.acceleration(acceleration)
        let old = velocity
        if brake {
            let speed = simd_length(velocity)
            velocity *= max(0, 1 - (14 * strength * limit / 12 + max(0, push.z)) * dt / max(0.001, speed))
        } else if thrust {
            // Local -Z points through the rear camera. The pedal is a steady
            // engine. Device acceleration adds to it on all three axes.
            let force = SIMD3<Float>(0, 0, -3.2 * strength * limit / 12) + push
            velocity += heading.act(force) * dt
            let speed = simd_length(velocity)
            if speed > limit { velocity *= limit / speed }
        }
        applied = brake || thrust ? simd_length(velocity - old) / dt : 0
        // Sub-step so a fast pass cannot skip through a small planet.
        let steps = max(1, Int((simd_length(velocity) * dt / 0.5).rounded(.up)))
        let slice = dt / Float(steps)
        for index in 0..<steps {
            let t = (Float(index) + 0.5) / Float(steps)
            position += (old + (velocity - old) * t) * slice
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
    @AppStorage("controller.mode") private var mode = SteeringMode.wheel
    @AppStorage("controller.sensitivity") private var sensitivity = 1.0
    @AppStorage("controller.targets") private var challenge = true
    @AppStorage("controller.haptics") private var feedback = true
    @State private var options = false
    @State private var motionClient = UUID()
    @GestureState private var throttle: Float = 0
    @GestureState private var braking: Float = 0
    private var brake: Bool { braking > 0 }
    private var pedal: Float { brake ? braking : throttle }
    private var thrust: Bool { throttle > 0 && !brake }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var telemetry = FlightReadout()

    @AppStorage("controller.scale.solar") private var scaleChoice = ScaleChoice.auto
    private var scale: ControlScale { .flight(scaleChoice) }

    var body: some View {
        ZStack {
            FlightViewport(motion: motion, mode: mode, sensitivity: sensitivity, challenge: challenge, pedal: pedal,
                           reduceMotion: reduceMotion, starship: starship, pov: pov, active: phase == .active && !paused && !options,
                           thrust: thrust, brake: brake, reset: reset, center: center,
                           target: target, aim: aim, scale: scale, telemetry: $telemetry)
                .ignoresSafeArea()
            HUDScrim()
            GeometryReader { geo in
                let wide = geo.size.width > 530
                let compact = geo.size.height < 480
                let pedalWidth: CGFloat = wide ? min(160, geo.size.width * 0.16) : .infinity
                let row = wide ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        HUDIconButton(icon: "xmark", label: "Close flight") { dismiss() }
                        Picker("Camera", selection: $pov) {
                            ForEach([FlightPOV.chase, starship ? .starship : .helmet, .front], id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 285).frame(maxWidth: .infinity)
                        ScaleChip(scale: scale) { options = true }
                        HUDIconButton(icon: paused ? "play.fill" : "pause.fill", label: paused ? "Resume" : "Pause") {
                            paused.toggle()
                            center += 1
                        }
                    }
                    .frame(maxWidth: wide ? 615 : 460)
                    row {
                        FlightTracking(target: $target, aim: $aim, center: $center, speed: telemetry.text)
                        AccelerationHUD(state: telemetry.vector, scaled: true)
                    }
                    .frame(maxWidth: wide ? 760 : 460)
                    if !wide { RideGuide(text: guide) }
                    Spacer(minLength: 0)
                    if !wide { steering }
                    HStack(spacing: 6) {
                        Pedal(label: "Brake", id: "solar.brake", braking: true, level: $braking, compact: compact)
                            .frame(maxWidth: pedalWidth)
                            .disabled(paused)
                        if wide {
                            VStack(spacing: 4) {
                                HStack(spacing: 4) {
                                    steering
                                    actions
                                }
                                RideGuide(text: guide)
                            }.frame(maxWidth: .infinity)
                        } else {
                            actions
                        }
                        Pedal(label: "Thrust", id: "solar.thrust", braking: false, level: $throttle, compact: compact)
                            .frame(maxWidth: pedalWidth)
                            .disabled(paused)
                    }.frame(maxWidth: wide ? .infinity : 460)
                    if !compact {
                        Text("Simulation · Compressed distances · Release to coast")
                            .font(.caption2).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .padding(.horizontal, compact ? 8 : 12).padding(.vertical, compact ? 2 : 6)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .statusBarHidden()
        .onChange(of: (phase == .active && (options || !paused)) && mode != .touch, initial: true) { _, active in
            motion.setControllerActive(active, id: motionClient)
        }
        .onDisappear { motion.setControllerActive(false, id: motionClient) }
        .sheet(isPresented: $options, onDismiss: { center += 1 }) {
            ControlOptions(mode: $mode, sensitivity: $sensitivity, challenge: $challenge, feedback: $feedback,
                           choice: $scaleChoice, scale: scale, unit: "u", subject: starship ? "ship" : "explorer",
                           vertical: true, action: "Thrust")
        }
        .sensoryFeedback(.success, trigger: telemetry.vector.stops) { old, new in feedback && new > old }
        .sensoryFeedback(.impact(weight: .light), trigger: telemetry.vector.gauge.hits) { old, new in feedback && new > old }
        .onChange(of: phase) { _, next in if next != .active { paused = true } }
    }

    private var guide: String {
        if paused { return "Paused" }
        if mode == .touch { return "Drag to steer · Hold Thrust to move" }
        if !telemetry.motion { return "Motion unavailable · Drag to steer · Hold Thrust to move" }
        return "Hold Thrust and push · Hold Brake and pull back"
    }

    private var steering: some View {
        ControllerStrip(gauge: telemetry.vector.gauge, live: telemetry.motion, mode: mode,
                        challenge: challenge, pushG: telemetry.vector.pushG) { options = true }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            HUDIconButton(icon: "scope", label: "Center") { center += 1 }
            HUDIconButton(icon: "arrow.counterclockwise", label: "Reset") {
                reset += 1
                center += 1
                target = SolarBody.system[3]
            }
        }
    }
}

private struct FlightTracking: View {
    @Binding var target: SolarBody
    @Binding var aim: Int
    @Binding var center: Int
    let speed: String

    var body: some View {
        HStack(spacing: 5) {
            Steady(key: target.name) {
                Menu {
                    ForEach(SolarBody.system) { planet in
                        Button(planet.name) {
                            target = planet
                            aim += 1
                            center += 1
                        }
                    }
                } label: {
                    Label(target.name, systemImage: "scope")
                        .font(.system(size: 14, weight: .bold))
                }
                .accessibilityIdentifier("solar.target")
            }
            Spacer(minLength: 0)
            Text(speed).font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .accessibilityIdentifier("solar.speed")
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 12).frame(minHeight: 44).hudGlass(radius: 16)
    }
}

private struct FlightReadout: Equatable {
    var vector = AccelerationState()
    var text = "0.0 u/s"
    var motion = false
}

private struct FlightViewport: UIViewRepresentable {
    let motion: MotionSensorManager
    let mode: SteeringMode
    let sensitivity: Double
    let challenge: Bool
    let pedal: Float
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
    let scale: ControlScale
    @Binding var telemetry: FlightReadout

    func makeUIView(context: Context) -> FlightView { FlightView(input: self) }
    func updateUIView(_ view: FlightView, context: Context) { view.apply(self) }
    static func dismantleUIView(_ view: FlightView, coordinator: Void) { view.stop() }

    final class FlightView: SCNView {
        private var input: FlightViewport
        private var pilot = SolarPilot()
        private var controller = RideController()
        private var touch: SIMD2<Float>?
        private let cameraNode = SCNNode()
        private lazy var fx = AccelerationFX(camera: cameraNode)
        private var vector = AccelerationState()
        private let deck: SCNNode
        private let yoke: SCNNode?
        private let vehicle: SCNNode
        private var link: CADisplayLink?
        private var lastFrame: Double?
        private var lastHUD = 0.0
        private var orientation = UIInterfaceOrientation.unknown
        private var rotations = [(node: SCNNode, radiansPerSecond: Float)]()

        init(input: FlightViewport) {
            self.input = input
            deck = input.starship ? RideCourse.starshipPanel() : SCNNode()
            yoke = deck.childNode(withName: "yoke", recursively: false)
            vehicle = input.starship ? RideCourse.starshipExterior() : SolarArt.explorer()
            super.init(frame: .zero, options: nil)
            scene = SolarArt.scene()
            antialiasingMode = .multisampling2X
            cameraNode.camera = SolarArt.lens()
            // Advance the textured surfaces around their fixed axes. The chosen
            // time scale gives Earth about one turn in three minutes.
            for body in SolarBody.system {
                guard let axis = scene?.rootNode.childNode(withName: body.name, recursively: false),
                      let surface = axis.childNode(withName: "surface", recursively: false) else { continue }
                rotations.append((surface, 0.84 / body.rotationHours))
                if let clouds = surface.childNode(withName: "clouds", recursively: false) {
                    rotations.append((clouds, 0.002))
                }
            }
            cameraNode.addChildNode(deck)
            scene?.rootNode.addChildNode(cameraNode)
            scene?.rootNode.addChildNode(vehicle)
            pointOfView = cameraNode
            addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))
            if let scene { prepare([scene], completionHandler: nil) }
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
            if input.center != next.center || input.mode != next.mode || input.active != next.active {
                controller = RideController()
                touch = nil
            }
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
            if pan.state == .changed && input.active {
                let delta = pan.translation(in: self)
                touch = [Float(delta.x / max(40, bounds.width * 0.25)),
                         -Float(delta.y / max(40, bounds.height * 0.18))]
            } else { touch = nil }
        }

        @objc private func tick(_ timer: CADisplayLink) {
            let dt = Float(timer.timestamp - (lastFrame ?? timer.timestamp))
            lastFrame = timer.timestamp
            let screen = window?.windowScene?.interfaceOrientation ?? .portrait
            if orientation != screen { orientation = screen; touch = nil }
            var acceleration = SIMD3<Float>.zero
            let data = input.motion.lastDeviceMotion
            let live = input.mode != .touch && (data.map { abs(ProcessInfo.processInfo.systemUptime - $0.timestamp) < 0.28 } ?? false)
            let q = live ? data?.attitude.quaternion : nil
            let rotation = q.map { simd_quatf(ix: Float($0.x), iy: Float($0.y), iz: Float($0.z), r: Float($0.w)) }
            let spin = live ? data.map { SIMD3<Float>(Float($0.rotationRate.x), Float($0.rotationRate.y), Float($0.rotationRate.z)) } : nil
            let axes = controller.steer(rotation, screen: screen, mode: input.mode, sensitivity: input.sensitivity, dt: dt, rate: spin)
            let steering = simd_clamp(touch ?? axes, SIMD2(repeating: -1), SIMD2(repeating: 1))
            if let data, live {
                let a = data.userAcceleration
                acceleration = SolarPilot.screenAcceleration([Float(a.x), Float(a.y), Float(a.z)], orientation: screen)
            }
            if !input.reduceMotion {
                for (node, rate) in rotations { node.eulerAngles.y += min(0.06, dt) * rate }
            }
            let before = simd_length(pilot.velocity)
            pilot.advance(seconds: dt, steering: [-steering.x * 0.52, steering.y * 0.52],
                          acceleration: input.mode == .touch ? .zero : acceleration,
                          thrust: input.thrust, brake: input.brake, pedal: input.pedal, scale: input.scale)
            vector.gauge.degrees = controller.steeringDegrees
            vector.gauge.update(steering, touch: touch != nil, moving: before > 0.36,
                                enabled: input.challenge, dt: dt)
            let speed = simd_length(pilot.velocity)
            let wasMoving = vector.rate != 0 || vector.device != nil || vector.rewardTime > 0
            vector.update(old: before, speed: speed, limit: input.scale.flightLimit, dt: min(0.06,dt),
                          power: input.thrust, brake: input.brake, measured: live ? acceleration : nil)
            if wasMoving || live || before != speed || speed > 0 {
                fx.update(vector, aspect: Float(bounds.width / max(1,bounds.height)), dt: dt, reduce: input.reduceMotion)
            }
            render()
            if timer.timestamp - lastHUD >= (live || touch != nil ? 0.05 : 0.1) {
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
            yoke?.eulerAngles.z = -vector.gauge.input.x * 0.48
            yoke?.eulerAngles.x = vector.gauge.input.y * 0.21
            deck.eulerAngles.z = input.reduceMotion ? 0 : bank * 0.34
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
                let radius = body.radius * SolarArt.atmosphereScale + 0.1
                if projected > 0 && gap < radius * radius {
                    fraction = min(fraction, (projected - sqrt(radius * radius - gap)) / simd_length(desired))
                }
            }
            cameraNode.simdPosition = pilot.position + desired * fraction
            cameraNode.simdOrientation = pilot.heading * simd_quatf(angle: input.pov == .front ? .pi : 0, axis: [0,1,0])
        }
    }
}
