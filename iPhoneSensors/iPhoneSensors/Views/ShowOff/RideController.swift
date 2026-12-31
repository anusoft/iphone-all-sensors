import Combine
import SwiftUI
import simd
import CoreMotion

enum SteeringMode: String, CaseIterable {
    case wheel = "Wheel", aim = "Aim", touch = "Touch"

    var icon: String {
        switch self {
        case .wheel: "steeringwheel"
        case .aim: "scope"
        case .touch: "hand.draw.fill"
        }
    }

    var instruction: String {
        switch self {
        case .wheel: L("Turn your device like a steering wheel.")
        case .aim: L("Point the rear camera left or right.")
        case .touch: L("Drag on the scene to steer. Device motion has no effect on controls.")
        }
    }
}

struct RideController {
    private var pose = MotionPose()
    private var filtered = SIMD2<Float>.zero
    private var orientation = UIInterfaceOrientation.unknown

    static func axis(_ angle: Float, sensitivity: Double) -> Float {
        guard angle.isFinite, sensitivity.isFinite else { return 0 }
        let dead: Float = 0.04
        let full = Float(0.52 / min(1.8, max(0.65, sensitivity)))
        let amount = min(1, max(0, (abs(angle) - dead) / (full - dead)))
        return copysign(amount * (0.55 + 0.45 * amount), angle)
    }

    /// Rotation since neutral, in the device's own axes at neutral.
    private(set) var attitude = simd_quatf(angle: 0, axis: [0,1,0])
    /// Relative roll (Wheel) or heading (Aim) before dead zone, sensitivity or prediction.
    private(set) var steeringDegrees: Float?
    /// Seconds of gyro look-ahead. It cancels most of the smoothing delay.
    static let lead: Float = 0.05

    // Output is screen right and up. Keep roll and yaw separate so a wrist
    // twist can't cancel a turn. Re-establish neutral after a signal gap.
    // `rate` is the gyro's rotation rate in rad/s, in device axes.
    mutating func steer(_ rotation: simd_quatf?, screen: UIInterfaceOrientation, mode: SteeringMode,
                        sensitivity: Double, dt: Float, rate: SIMD3<Float>? = nil) -> SIMD2<Float> {
        if screen != orientation { self = RideController(); orientation = screen }
        guard let rotation, rotation.length.isFinite, rotation.length > 0.001, mode != .touch else {
            self = RideController()
            return .zero
        }
        let q = pose.rotation(rotation)
        attitude = q
        let direction = MotionFlightCamera.steering(q, orientation: screen)
        var roll = -2 * atan2(q.imag.z, q.real)
        roll = atan2(sin(roll), cos(roll))
        steeringDegrees = (mode == .wheel ? roll : -direction.x) * 180 / .pi
        if let spin = rate?.z, spin.isFinite { roll -= min(4, max(-4, spin)) * Self.lead }
        let horizontal = mode == .wheel ? roll : -direction.x
        let target = SIMD2(Self.axis(horizontal, sensitivity: sensitivity), Self.axis(direction.y, sensitivity: sensitivity))
        let blend: Float = 1 - exp(-min(0.06, max(0, dt)) * 18)
        filtered += (target - filtered) * blend
        if simd_length_squared(filtered) < 0.00001 { filtered = .zero }
        return filtered
    }
}

struct SteeringGauge: Equatable {
    var input = SIMD2<Float>.zero
    var degrees: Float?
    var hits = 0
    var progress: Float = 0
    var celebration: Float = 0
    var touch = false
    var target: Float { [-0.55, 0.55, -0.32, 0.72, -0.72, 0.32][hits % 6] }
    static let tolerance: Float = 0.16

    mutating func update(_ steering: SIMD2<Float>, touch: Bool, moving: Bool, enabled: Bool, dt: Float) {
        input = simd_clamp(steering, SIMD2(repeating: -1), SIMD2(repeating: 1))
        self.touch = touch
        let step = min(0.06, max(0, dt))
        celebration = max(0, celebration - step)
        guard enabled, moving, abs(input.x - target) <= Self.tolerance else {
            progress = 0
            return
        }
        progress += step / 0.42
        if progress >= 1 {
            hits += 1
            progress = 0
            celebration = 0.75
        }
    }
}

struct ControlOptions: View {
    @Binding var mode: SteeringMode
    @Binding var sensitivity: Double
    @Binding var challenge: Bool
    @Binding var feedback: Bool
    @Binding var choice: ScaleChoice
    let scale: ControlScale
    let unit: String
    let subject: String
    let vertical: Bool
    let action: String
    var hasGates = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(L("Steering")) {
                    LiveSegments(L("Steering"), selection: $mode, options: SteeringMode.allCases) { LS($0.rawValue) }
                    PracticePad(mode: mode, sensitivity: sensitivity)
                    Label(mode.instruction, systemImage: mode.icon)
                    if mode == .touch {
                        Text(L("The scene follows your finger: its travel on the glass, times the drag scale."))
                    }
                    if mode != .touch {

                        if vertical { Text(L("Tip the device up or down to change height.")) }
                        HStack {
                            Text(L("Sensitivity"))
                            Spacer()
                            Text(L("\(Int((30 / sensitivity).rounded()))° for full turn")).monospacedDigit()
                        }
                        Slider(value: $sensitivity, in: 0.65...1.8, step: 0.05) {
                            Text(L("Steering sensitivity"))
                        } minimumValueLabel: { Text(L("Gentle")) } maximumValueLabel: { Text(L("Quick")) }
                        Text(L("Hold your device comfortably when closing this panel. Tap Center anytime to set a new neutral position."))
                    }
                }
                ScaleOptions(choice: $choice, scale: scale, unit: unit, subject: subject)
                NavigationLink { SceneDownloadsView() } label: {
                    Label(L("3D Downloads"), systemImage: "arrow.down.circle")
                }
                Section(L("Speed control")) {
                    Text(L("Hold \(action) or Brake. Slide up for more power or down for a softer response. Release to coast."))
                    if mode != .touch {
                        Text(L("For an extra burst, gently push away while holding \(action). Pull back while holding Brake for a stronger stop."))
                    }
                }
                Section(L("Challenges")) {
                    Toggle(L("Target steering"), isOn: $challenge)
                    Text(L("While moving, keep the white dot in the mint zone for a moment to earn 25 points. Reach 30% speed and brake to a stop for 100."))
                    if hasGates {
                        Text(L("Pass through a gold ring for 50 points. The arrow shows which way to steer. Cruise keeps the ride moving until you tap it again or brake."))
                    }
                    Toggle(L("Haptic feedback"), isOn: $feedback)
                }
            }
            .navigationTitle(L("Controller"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(L("Done")) { dismiss() } }
        }.preferredColorScheme(.dark)
    }
}

/// A target is an input angle. The gold course rings instead use the
/// simulated position, which can lag behind the input on a fast turn.
struct ControllerStrip: View {
    let gauge: SteeringGauge
    let live: Bool
    let mode: SteeringMode
    let challenge: Bool
    var pushG: Float?
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var source: String {
        if gauge.touch || mode == .touch || !live {
            return gauge.touch ? LF("Drag %+.0f%%", gauge.input.x * 100) : L("Touch")
        }
        let name = mode == .wheel ? L("Tilt") : L("Aim")
        return name + (gauge.degrees.map { String(format: " %+.0f°", $0) } ?? "")
    }

    var body: some View {
        let control = live && !gauge.touch ? mode : .touch
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: control.icon)
                    .rotationEffect(.degrees(reduce || control != .wheel ? 0 : Double(gauge.input.x) * 48))
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(.cyan)
                VStack(spacing: 3) {
                    HStack(spacing: 6) {
                        Text(source).frame(minWidth: 52, alignment: .leading)
                        SteeringTrack(gauge: gauge, challenge: challenge)
                        if challenge {
                            Text(gauge.celebration > 0 ? "+25" : "×\(gauge.hits)").foregroundStyle(.mint)
                        }
                    }
                    if live, mode != .touch, let pushG {
                        ThrustMeter(g: pushG)
                    }
                }
                Image(systemName: "slider.horizontal.3").font(.system(size: 15))
            }
            .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.84)
            .padding(.horizontal, 12).frame(maxWidth: 430, minHeight: 44)
            .hudGlass(radius: 16, accent: gauge.celebration > 0 ? .mint : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Controller, \(LS(control.rawValue))"))
        .accessibilityValue(source + (pushG.map { LF(", push %+.2f g", $0) } ?? ""))
        .accessibilityIdentifier("controller.options")
        .accessibilityHint(L("Choose steering mode and sensitivity"))
    }
}

private struct SteeringTrack: View {
    let gauge: SteeringGauge
    let challenge: Bool

    var body: some View {
        GeometryReader { geo in
            let half = max(0, (geo.size.width - 12) / 2)
            ZStack {
                Capsule().fill(.white.opacity(0.21)).frame(height: 4)
                ForEach(-2...2, id: \.self) { i in
                    Capsule().fill(.white.opacity(0.6)).frame(width: 1, height: i == 0 ? 16 : 8)
                        .offset(x: CGFloat(i) * half / 2)
                }
                if challenge {
                    Capsule().fill(.mint.opacity(0.4 + 0.6 * Double(gauge.progress)))
                        .overlay(Capsule().stroke(.mint, lineWidth: 1.2))
                        .frame(width: max(10, half * CGFloat(SteeringGauge.tolerance) * 2), height: 14)
                        .offset(x: half * CGFloat(gauge.target))
                }
                Circle().fill(.white).frame(width: 10, height: 10).shadow(color: .black, radius: 2)
                    .offset(x: half * CGFloat(gauge.input.x))
            }.frame(width: geo.size.width, height: geo.size.height)
        }.frame(minWidth: 40, maxWidth: .infinity, minHeight: 16, maxHeight: 16)
    }
}

private struct ThrustMeter: View {
    let g: Float

    var body: some View {
        let tint: Color = abs(g) <= ControlScale.quiet ? .white : g > 0 ? .cyan : .orange
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                Text(L("Pull")).font(.system(size: 12, weight: .bold)).foregroundStyle(g < -ControlScale.quiet ? Color.orange : .secondary)
                track.frame(minWidth: 52)
                Text(L("Push")).font(.system(size: 12, weight: .bold)).foregroundStyle(g > ControlScale.quiet ? Color.cyan : .secondary)
                Text(String(format: "%+.2f g", g)).foregroundStyle(tint)
            }
            HStack(spacing: 4) {
                track
                Text(String(format: "%+.2f g", g)).foregroundStyle(tint)
            }
        }
    }

    private var track: some View {
        GeometryReader { geo in
            let magnitude = min(1, CGFloat(abs(g)) / 0.35) * geo.size.width / 2
            Capsule().fill(.white.opacity(0.15)).frame(height: 5)
            Capsule().fill(g > 0 ? Color.cyan : .orange)
                .frame(width: magnitude, height: 5)
                .offset(x: geo.size.width / 2 - (g > 0 ? 0 : magnitude))
            Rectangle().fill(.white).frame(width: 1, height: 9).offset(x: geo.size.width / 2, y: -2)
        }
        .frame(height: 5)
    }
}

struct Pedal: View {
    let label: String
    let id: String
    let braking: Bool
    let level: GestureState<Float>
    var highlight = false
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    static func amount(_ translation: CGFloat) -> Float {
        min(1.65, max(0.2, 1 - Float(translation) / (translation > 0 ? 42 : 82)))
    }

    var body: some View {
        let tint: Color = braking ? .orange : .cyan
        let value = level.wrappedValue
        let down = value > 0
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        VStack(spacing: compact ? 2 : 4) {
            Image(systemName: braking ? "arrow.down.to.line" : "chevron.up.2")
                .font(.system(size: compact ? 17 : 21, weight: .heavy)).foregroundStyle(down ? .white : tint)
            Text(label).font(.system(size: compact ? 14 : 17, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.62)
            Text(down ? "\(Int((value * 100).rounded()))%" : L("HOLD"))
                .font(.system(size: 10, weight: .bold).monospacedDigit()).tracking(ScreenText.spacing(1)).opacity(down ? 1 : 0.55)
        }
        .padding(.horizontal, 8).frame(maxWidth: 160, minHeight: compact ? 70 : 88)
        .foregroundStyle(.white)
        .background {
            // The pedal fills from the bottom with its strength, 20% to 165%.
            GeometryReader { geo in
                Rectangle().fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.45)], startPoint: .bottom, endPoint: .top))
                    .frame(height: geo.size.height * CGFloat(min(1, value / 1.65)))
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .hudGlass(radius: 26, accent: tint)
        .clipShape(shape)
        .shadow(color: tint.opacity(down ? 0.55 : 0), radius: 12)
        .scaleEffect(down && !reduce ? 0.97 : 1)
        .animation(reduce ? nil : .spring(duration: 0.18), value: down)
        .overlay { if highlight { PulseCue(reduceMotion: reduce).allowsHitTesting(false) } }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating(level) { drag, pressure, _ in
            pressure = Self.amount(drag.translation.height)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(L("Hold and slide up for more power or down for less"))
        .accessibilityIdentifier(id)
    }
}

private struct PracticePad: View {
    let mode: SteeringMode
    let sensitivity: Double
    @EnvironmentObject private var motion: MotionSensorManager
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var controller = RideController()
    @State private var axes = SIMD2<Float>.zero
    @State private var acceleration: Float?
    @State private var screen = UIInterfaceOrientation.portrait
    @GestureState private var drag: CGFloat?
    private let timer = Timer.publish(every: 1.0 / 24, on: .main, in: .common).autoconnect()

    var body: some View {
        let x = drag.map { Float($0) } ?? axes.x
        let touch = drag != nil || mode == .touch || acceleration == nil
        VStack(spacing: 8) {
            HStack {
                Label(touch ? L("Drag to try") : L("Live motion"), systemImage: touch ? "hand.draw" : "gyroscope")
                Spacer()
                Text(LF("%+.0f%% steer", x * 100))
            }.font(.caption.bold().monospacedDigit())
            GeometryReader { geo in
                ZStack {
                    Capsule().fill(.white.opacity(0.18)).frame(height: 2)
                    ForEach(-4...4, id: \.self) { i in
                        Capsule().fill(.white.opacity(0.45)).frame(width: 2, height: i%2 == 0 ? 16 : 8)
                            .offset(x: CGFloat(i) * (geo.size.width - 56) / 8)
                    }
                    Image(systemName: "iphone").font(.system(size: 37, weight: .semibold))
                        .foregroundStyle(.cyan).padding(5)
                        .background(.black, in: RoundedRectangle(cornerRadius: 12))
                        .rotation3DEffect(.degrees(reduce ? 0 : Double(axes.y) * 30), axis: (1,0,0))
                        .rotation3DEffect(.degrees(reduce || mode != .aim ? 0 : Double(x) * 45), axis: (0,1,0))
                        .rotationEffect(.degrees(reduce || mode == .aim ? 0 : Double(x) * 40))
                        .offset(x: CGFloat(x) * (geo.size.width - 56) / 2)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 5).updating($drag) { value, state, _ in
                    state = min(1, max(-1, value.translation.width / max(1, geo.size.width * 0.4)))
                })
            }.frame(height: 58)
            if let acceleration, mode != .touch {
                ThrustMeter(g: acceleration).font(.subheadline.monospacedDigit())
            } else {
                Text(mode == .touch ? L("Touch steering only") : L("Motion unavailable · Touch steering active"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(red: 0.03, green: 0.09, blue: 0.16), in: RoundedRectangle(cornerRadius: 16))
        .background(OrientationProbe(orientation: $screen))
        .onReceive(timer) { _ in
            let data = motion.lastDeviceMotion
            let live = data.map { abs(ProcessInfo.processInfo.systemUptime - $0.timestamp) < 0.3 } ?? false
            let q = live ? data?.attitude.quaternion : nil
            let rotation = q.map { simd_quatf(ix: Float($0.x), iy: Float($0.y), iz: Float($0.z), r: Float($0.w)) }
            axes = controller.steer(rotation, screen: screen, mode: mode, sensitivity: sensitivity, dt: 1 / 24)
            acceleration = live ? data.map { -Float($0.userAcceleration.z) } : nil
        }
        .onChange(of: mode) { _, _ in controller = RideController() }
    }
}

private struct OrientationProbe: UIViewRepresentable {
    @Binding var orientation: UIInterfaceOrientation

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.report = { orientation = $0 }
    }

    final class Probe: UIView {
        var report: ((UIInterfaceOrientation) -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let value = window?.windowScene?.interfaceOrientation else { return }
            DispatchQueue.main.async { [weak self] in self?.report?(value) }
        }
    }
}
