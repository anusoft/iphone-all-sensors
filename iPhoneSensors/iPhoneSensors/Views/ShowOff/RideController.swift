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
        case .wheel: "Turn your device like a steering wheel."
        case .aim: "Point the rear camera left or right."
        case .touch: "Drag on the scene to steer. Device motion has no effect on controls."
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

    // Output is screen right and up. Keep roll and yaw separate so a wrist
    // twist can't cancel a turn. Re-establish neutral after a signal gap.
    mutating func steer(_ rotation: simd_quatf?, screen: UIInterfaceOrientation, mode: SteeringMode,
                        sensitivity: Double, dt: Float) -> SIMD2<Float> {
        if screen != orientation { self = RideController(); orientation = screen }
        guard let rotation, rotation.length.isFinite, rotation.length > 0.001, mode != .touch else {
            self = RideController()
            return .zero
        }
        let q = pose.rotation(rotation)
        let direction = MotionFlightCamera.steering(q, orientation: screen)
        let roll = -2 * atan2(q.imag.z, q.real)
        let horizontal = mode == .wheel ? atan2(sin(roll), cos(roll)) : -direction.x
        let target = SIMD2(Self.axis(horizontal, sensitivity: sensitivity), Self.axis(direction.y, sensitivity: sensitivity))
        let blend: Float = 1 - exp(-min(0.06, max(0, dt)) * 18)
        filtered += (target - filtered) * blend
        if simd_length_squared(filtered) < 0.00001 { filtered = .zero }
        return filtered
    }
}

struct SteeringGauge: Equatable {
    var input = SIMD2<Float>.zero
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
    let vertical: Bool
    let action: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Steering") {
                    Picker("Steering", selection: $mode) {
                        ForEach(SteeringMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    PracticePad(mode: mode, sensitivity: sensitivity)
                    Label(mode.instruction, systemImage: mode.icon)
                    if mode != .touch {

                        if vertical { Text("Tip the device up or down to change height.") }
                        HStack {
                            Text("Sensitivity")
                            Spacer()
                            Text("\(Int((30 / sensitivity).rounded()))° for full turn").monospacedDigit()
                        }
                        Slider(value: $sensitivity, in: 0.65...1.8, step: 0.05) {
                            Text("Steering sensitivity")
                        } minimumValueLabel: { Text("Gentle") } maximumValueLabel: { Text("Quick") }
                        Text("Hold your device comfortably when closing this panel. Tap Center anytime to set a new neutral position.")
                    }
                }
                Section("Speed control") {
                    Text("Hold \(action) or Brake. Slide up for more power or down for a softer response. Release to coast.")
                    if mode != .touch {
                        Text("For an extra burst, gently push away while holding \(action). Pull back while holding Brake for a stronger stop.")
                    }
                }
                Section("Challenges") {
                    Toggle("Target steering", isOn: $challenge)
                    Text("While moving, keep the white dot in the mint zone for a moment to earn 25 points. Reach 30% speed and brake to a stop for 100.")
                    Toggle("Haptic feedback", isOn: $feedback)
                }
            }
            .navigationTitle("Controller")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }.preferredColorScheme(.dark)
    }
}

struct ControllerStrip: View {
    let gauge: SteeringGauge
    let live: Bool
    let mode: SteeringMode
    let challenge: Bool
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        let control = live && !gauge.touch ? mode : .touch
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: control.icon)
                    .rotationEffect(.degrees(reduce || control != .wheel ? 0 : Double(gauge.input.x) * 42))
                    .font(.body.bold()).foregroundStyle(.cyan)
                Text(control.rawValue).font(.caption.bold())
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
                                .frame(width: max(12, half * CGFloat(SteeringGauge.tolerance) * 2), height: 15)
                                .offset(x: half * CGFloat(gauge.target))
                        }
                        Circle().fill(.white).frame(width: 11, height: 11).shadow(color: .black, radius: 2)
                            .offset(x: half * CGFloat(gauge.input.x))
                    }.frame(width: geo.size.width, height: geo.size.height)
                }.frame(height: 22)
                if challenge {
                    Text(gauge.celebration > 0 ? "+25" : "×\(gauge.hits)")
                        .font(.caption.monospacedDigit().bold()).foregroundStyle(.mint)
                }
                Image(systemName: "slider.horizontal.3").font(.subheadline)
            }
            .padding(.horizontal, 14).frame(maxWidth: 400, minHeight: 38)
            .background(Color(red: 0.02, green: 0.05, blue: 0.10).opacity(0.93), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.23)))
            .padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Controller, " + control.rawValue)
        .accessibilityIdentifier("controller.options")
        .accessibilityHint("Choose steering mode and sensitivity")
    }
}

struct Pedal: View {
    let label: String
    let id: String
    let braking: Bool
    let level: GestureState<Float>
    var highlight = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    static func amount(_ translation: CGFloat) -> Float {
        min(1.65, max(0.2, 1 - Float(translation) / (translation > 0 ? 42 : 82)))
    }

    var body: some View {
        let tint: Color = braking ? .orange : .cyan
        let value = level.wrappedValue
        let down = value > 0
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: braking ? "arrow.down.to.line" : "chevron.up.2")
                Text(label)
            }.font(.headline.bold()).lineLimit(1).minimumScaleFactor(0.62)
            HStack(spacing: 3) {
                ForEach(0..<10, id: \.self) { i in
                    Capsule().fill(down && Float(i) < value * 6 ? Color.black : tint.opacity(down ? 0.38 : 0.45))
                        .frame(maxWidth: 9, maxHeight: 4)
                }
            }.frame(height: 4)
        }
        .padding(.horizontal, 8).frame(maxWidth: 216, minHeight: 65)
        .foregroundStyle(down ? .black : .white)
        .background {
            RoundedRectangle(cornerRadius: 22).fill(.black.opacity(0.89))
            RoundedRectangle(cornerRadius: 22).fill(tint.opacity(down ? 0.95 : 0.14))
        }
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(tint, lineWidth: 2))
        .overlay { if highlight { PulseCue(reduceMotion: reduce).allowsHitTesting(false) } }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating(level) { drag, pressure, _ in
            pressure = Self.amount(drag.translation.height)
        })
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Hold and slide up for more power or down for less")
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
                Label(touch ? "Drag to try" : "Live motion", systemImage: touch ? "hand.draw" : "gyroscope")
                Spacer()
                Text(String(format: "%+.0f%% steer", x * 100))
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
                HStack {
                    Text("Pull")
                    GeometryReader { geo in
                        let length = CGFloat(min(1, abs(acceleration) / 0.35)) * geo.size.width / 2
                        Capsule().fill(acceleration > 0 ? Color.cyan : .orange)
                            .frame(width: length)
                            .offset(x: geo.size.width / 2 - (acceleration > 0 ? 0 : length))
                    }.frame(height: 6).background(.white.opacity(0.14), in: Capsule())
                    Text("Push")
                    Text(String(format: "%+.2f g", acceleration)).monospacedDigit()
                }.font(.caption)
            } else {
                Text(mode == .touch ? "Touch steering only" : "Motion unavailable · Touch steering active")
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
