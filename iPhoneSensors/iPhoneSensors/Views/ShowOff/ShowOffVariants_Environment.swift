import SwiftUI
import CoreMotion
import Combine

// ════════════════════════════════════════════════════════════
// Live-data helpers shared by the audited Show-Off variants
// ════════════════════════════════════════════════════════════
//
// Every Show-Off number must come from a sensor, an OS API, or statistics
// accumulated while the screen is visible ("session"). Where iOS has no API
// the variant says so instead of inventing a value.

/// Bounded, timestamped rolling series plus whole-session statistics.
struct SOLiveSeries {
    let capacity: Int
    private(set) var values: [Double] = []
    private(set) var times: [Date] = []
    private(set) var min: Double?
    private(set) var max: Double?
    private(set) var firstValue: Double?
    private(set) var count = 0
    private(set) var sum = 0.0
    private(set) var sumSquares = 0.0
    private(set) var startedAt = Date()

    init(capacity: Int = 120) { self.capacity = capacity }

    mutating func add(_ v: Double, at t: Date = Date()) {
        guard v.isFinite else { return }
        values.append(v)
        times.append(t)
        if values.count > capacity {
            values.removeFirst(values.count - capacity)
            times.removeFirst(times.count - capacity)
        }
        if firstValue == nil { firstValue = v }
        min = Swift.min(min ?? v, v)
        max = Swift.max(max ?? v, v)
        count += 1
        sum += v
        sumSquares += v * v
    }

    mutating func reset() { self = SOLiveSeries(capacity: capacity) }

    var last: Double? { values.last }
    var mean: Double? { count > 0 ? sum / Double(count) : nil }
    var rms: Double? { count > 0 ? (sumSquares / Double(count)).squareRoot() : nil }

    /// Change per second over the trailing `window` seconds; nil until at least
    /// `minSpan` seconds of samples exist inside the window.
    func ratePerSecond(window: TimeInterval, minSpan: TimeInterval = 2) -> Double? {
        guard let lastT = times.last, let lastV = values.last,
              let i = times.firstIndex(where: { lastT.timeIntervalSince($0) <= window }) else { return nil }
        let dt = lastT.timeIntervalSince(times[i])
        guard dt >= minSpan else { return nil }
        return (lastV - values[i]) / dt
    }
}

/// Line chart over a real history array (no synthetic waves).
struct SOLiveChart: View {
    let values: [Double]
    let accent: Color
    var range: ClosedRange<Double>? = nil
    /// Minimum vertical span so a flat signal isn't blown up into noise.
    var minSpan: Double = 0
    var fill = true
    var placeholder = "Collecting samples…"

    var body: some View {
        Canvas { ctx, size in
            guard values.count >= 2 else { return }
            var lo = range?.lowerBound ?? (values.min() ?? 0)
            var hi = range?.upperBound ?? (values.max() ?? 1)
            if hi - lo < minSpan {
                let mid = (hi + lo) / 2
                lo = mid - minSpan / 2
                hi = mid + minSpan / 2
            }
            let span = Swift.max(hi - lo, 1e-9)
            let n = values.count
            var path = Path()
            for (i, v) in values.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(n - 1)
                let c = Swift.min(hi, Swift.max(lo, v))
                let y = size.height - 3 - (size.height - 6) * CGFloat((c - lo) / span)
                if i == 0 { path.move(to: .init(x: x, y: y)) } else { path.addLine(to: .init(x: x, y: y)) }
            }
            if fill {
                var area = path
                area.addLine(to: .init(x: size.width, y: size.height))
                area.addLine(to: .init(x: 0, y: size.height))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [accent.opacity(0.35), accent.opacity(0)]),
                                                      startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
            }
            ctx.stroke(path, with: .color(accent), lineWidth: 1.5)
        }
        .overlay {
            if values.count < 2 { SOLiveCaption(placeholder) }
        }
        .accessibilityHidden(true)
    }
}

/// Small honest caption (limits, provenance, "session" scope).
struct SOLiveCaption: View {
    let text: String
    @EnvironmentObject private var locManager: LocalizationManager
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(SOText.localized(text, language: locManager.currentLanguage))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// ≥44 pt capsule action button in the Show-Off style.
struct SOLiveButton: View {
    let title: String
    var icon: String? = nil
    let accent: Color
    var active = false
    let action: () -> Void

    var body: some View {
        Button {
            SOHaptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .heavy).width(.condensed))
                    .tracking(1.2)
                    .lineLimit(1)
            }
            .foregroundStyle(active ? Color.black : Color.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Capsule().fill(active ? accent : Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(accent.opacity(0.5), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(SOPressStyle())
        .accessibilityLabel(title)
    }
}

/// Full-canvas "this hardware / data isn't available" state.
struct SOLiveUnavailable: View {
    let icon: String
    let title: String
    let detail: String
    var accent: Color = .white

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(accent.opacity(0.7))
            Text(title.uppercased())
                .font(.system(size: 18, weight: .heavy)).tracking(2)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            SOLiveCaption(detail).padding(.horizontal, 30)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Shows `content` when `available`, an honest unavailable state otherwise.
struct SOLiveGate<Content: View>: View {
    let available: Bool
    let icon: String
    let title: String
    let detail: String
    var accent: Color = .white
    @ViewBuilder var content: () -> Content

    var body: some View {
        if available {
            content()
        } else {
            SOLiveUnavailable(icon: icon, title: title, detail: detail, accent: accent)
        }
    }
}

enum SOLiveFormat {
    /// "m:ss" or "h:mm:ss".
    static func clock(_ seconds: TimeInterval) -> String {
        let t = Int(Swift.max(0, seconds))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
    static func opt(_ v: Double?, _ format: String) -> String {
        v.map { String(format: format, $0) } ?? "—"
    }
    static let timeHM: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

// MARK: - Touch helpers (private to this file)

/// Tiny "what can I touch" caption; `unit` (never upper-cased) shows the unit in use.
private struct EnvHint: View {
    let text: String
    var unit: String? = nil
    @EnvironmentObject private var locManager: LocalizationManager
    init(_ text: String, unit: String? = nil) {
        self.text = text
        self.unit = unit
    }
    var body: some View {
        let hint = SOText.localized(text, language: locManager.currentLanguage).uppercased()
        Text(unit.map { "\($0) · \(hint)" } ?? hint)
            .font(.system(size: 9, weight: .semibold).width(.condensed))
            .tracking(1.4)
            .foregroundStyle(.white.opacity(0.45))
            .lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Tap with the `SOPressStyle` look (dip + brighten) that does NOT fire when the
/// touch turns into a navigation swipe. A plain `Button` would: the page follows
/// the finger, so the touch still ends "inside" it and a swipe across a big dial
/// would also flip its units. Movement is measured in global space for that reason.
private struct EnvTapModifier: ViewModifier {
    var haptic = true
    let action: () -> Void
    /// Furthest the current touch has travelled; nil when no finger is down.
    /// Gesture state resets by itself even if the system cancels the touch.
    @GestureState private var travel: CGFloat?
    private static let slop: CGFloat = 10

    func body(content: Content) -> some View {
        let pressed = travel.map { $0 <= Self.slop } ?? false
        content
            .scaleEffect(pressed ? 0.95 : 1)
            .brightness(pressed ? 0.12 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: pressed)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($travel) { g, travel, _ in
                        travel = max(travel ?? 0, hypot(g.translation.width, g.translation.height))
                    }
                    .onEnded { g in
                        guard hypot(g.translation.width, g.translation.height) <= Self.slop else { return }
                        if haptic { SOHaptics.tap() }
                        action()
                    }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

private extension View {
    /// Whole-frame tap target with Show-Off press feedback + haptic; swipes pass through.
    func envTap(haptic: Bool = true, _ action: @escaping () -> Void) -> some View {
        modifier(EnvTapModifier(haptic: haptic, action: action))
    }
}

private enum EnvPressureUnit: Int {
    case kPa, hPa, inHg
    var symbol: String {
        switch self {
        case .kPa: return "kPa"
        case .hPa: return "hPa"
        case .inHg: return "inHg"
        }
    }
    /// Multiplier from kPa (what Core Motion reports).
    var factor: Double {
        switch self {
        case .kPa: return 1
        case .hPa: return 10
        case .inHg: return 0.2952998
        }
    }
    var format: String { self == .hPa ? "%.1f" : "%.2f" }
    var next: EnvPressureUnit { EnvPressureUnit(rawValue: rawValue + 1) ?? .kPa }
    func text(_ kPa: Double?) -> String { SOLiveFormat.opt(kPa.map { $0 * factor }, format) }
}

private enum EnvLengthUnit: Int {
    case metres, feet
    var symbol: String { self == .metres ? "m" : "ft" }
    var factor: Double { self == .metres ? 1 : 3.280839895 }
    var next: EnvLengthUnit { self == .metres ? .feet : .metres }
}

private enum EnvFieldUnit: Int {
    case microTesla, milliGauss
    var symbol: String { self == .microTesla ? "μT" : "mG" }
    /// 1 μT = 10 mG.
    var factor: Double { self == .microTesla ? 1 : 10 }
    var next: EnvFieldUnit { self == .microTesla ? .milliGauss : .microTesla }
}

private let envPressureUnitKey = "so.env.pressureUnit"
private let envLengthUnitKey = "so.env.lengthUnit"
private let envFieldUnitKey = "so.env.fieldUnit"
private let envMilesKey = "so.env.miles"

/// `SOLiveChart` the user can drag across: a cursor plus the real sample under
/// the finger (value and how long ago it was taken). The series is frozen while
/// the finger is down so the cursor doesn't slide off its sample.
private struct EnvScrubChart: View {
    let series: SOLiveSeries
    let accent: Color
    var range: ClosedRange<Double>? = nil
    var minSpan: Double = 0
    /// Formats a raw series value for the read-out.
    let format: (Double) -> String
    @State private var heldValues: [Double]?
    @State private var heldTimes: [Date] = []
    @State private var cursor: CGFloat = 0
    @State private var index: Int?

    var body: some View {
        let values = heldValues ?? series.values
        GeometryReader { geo in
            SOLiveChart(values: values, accent: accent, range: range, minSpan: minSpan)
                .overlay(alignment: .topLeading) {
                    if index != nil {
                        Rectangle().fill(.white.opacity(0.7))
                            .frame(width: 1, height: geo.size.height)
                            .offset(x: cursor)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let i = index, values.indices.contains(i) {
                        Text(readout(values[i], at: i))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(.black.opacity(0.7)))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if index == nil && values.count >= 2 { EnvHint("DRAG TO SCRUB") }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in scrub(to: g.location.x, width: geo.size.width) }
                        .onEnded { _ in
                            heldValues = nil
                            heldTimes = []
                            index = nil
                        }
                )
        }
        .soInteractive()   // a drag here scrubs; it never changes screen / sensor
    }

    private func scrub(to x: CGFloat, width: CGFloat) {
        if heldValues == nil {
            guard series.values.count >= 2 else { return }
            heldValues = series.values
            heldTimes = series.times
            SOHaptics.tick()
        }
        guard let n = heldValues?.count, n >= 2, width > 0 else { return }
        let i = Swift.min(n - 1, Swift.max(0, Int((x / width * CGFloat(n - 1)).rounded())))
        cursor = width * CGFloat(i) / CGFloat(n - 1)
        if i != index { index = i }
    }

    private func readout(_ v: Double, at i: Int) -> String {
        guard heldTimes.indices.contains(i), let last = heldTimes.last else { return format(v) }
        return "\(format(v)) · −\(SOLiveFormat.clock(last.timeIntervalSince(heldTimes[i])))"
    }
}

// MARK: - Magnetometer helpers

fileprivate extension MotionSensorManager {
    /// Core Motion's calibrated (bias-removed) field once it has a calibration.
    var soMagCalibrated: Bool {
        ["magaccuracy.low", "magaccuracy.medium", "magaccuracy.high"].contains(calMagAccuracy)
            && (calMagX != 0 || calMagY != 0 || calMagZ != 0)
    }
    /// Calibrated field when available, raw magnetometer otherwise.
    var soField: (x: Double, y: Double, z: Double, magnitude: Double, calibrated: Bool) {
        let cal = soMagCalibrated
        let x = cal ? calMagX : magX, y = cal ? calMagY : magY, z = cal ? calMagZ : magZ
        return (x, y, z, (x * x + y * y + z * z).squareRoot(), cal)
    }
    var soCalibrationLabel: String {
        switch calMagAccuracy {
        case "magaccuracy.high": return "CALIBRATION · HIGH"
        case "magaccuracy.medium": return "CALIBRATION · MEDIUM"
        case "magaccuracy.low": return "CALIBRATION · LOW"
        case "magaccuracy.uncalibrated": return "UNCALIBRATED · RAW"
        default: return "CALIBRATION —"
        }
    }
}

private let soNoMagDetail = "This device (or the Simulator) has no magnetometer, so there is no field to show."
private let soNoDMDetail = "Device motion (sensor fusion) isn't available on this device or the Simulator."

// ════════════════════════════════════════════════════════════
// Sensor 05 — MAGNETOMETER
// ════════════════════════════════════════════════════════════

struct SOMag: View {
    let variant: Int
    @EnvironmentObject var motion: MotionSensorManager
    var body: some View {
        switch variant {
        case 0: MagStrength(motion: motion)
        case 1: MagFieldAR(motion: motion)
        case 2: MagMetalDetector(motion: motion)
        default: MagVector(motion: motion)
        }
    }
}

private struct MagStrength: View {
    @ObservedObject var motion: MotionSensorManager
    @AppStorage(envFieldUnitKey) private var unit = EnvFieldUnit.microTesla
    var body: some View {
        let f = motion.soField
        let k = unit.factor
        let axisFormat = unit == .microTesla ? "%+.1f" : "%+.0f"
        SOVariant(sensor: "MAG", accent: SO.magAccent) {
            SOLiveGate(available: motion.isMagnetometerAvailable, icon: "magnet",
                       title: "No magnetometer", detail: soNoMagDetail, accent: SO.magAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: unit == .microTesla ? "Field Strength · μT" : "Field Strength · mG")
                    Spacer().frame(height: 16)
                    SORadialGauge(value: min(1, f.magnitude / 100),
                                  label: f.calibrated ? "calibrated" : "raw",
                                  valueText: String(format: unit == .microTesla ? "%.1f" : "%.0f", f.magnitude * k),
                                  accent: SO.magAccent, ticks: 16, size: 260)
                        // The 270° arc is open at the bottom — the hint sits in the gap.
                        .overlay(alignment: .bottom) { EnvHint("TAP TO CHANGE UNITS", unit: unit.symbol) }
                        .envTap { unit = unit.next }
                    Spacer().frame(height: 12)
                    Text(motion.soCalibrationLabel)
                        .font(.system(size: 11, weight: .heavy))
                        .tracking(2)
                        .foregroundStyle(SO.magAccent)
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(Capsule().fill(SO.magAccent.opacity(0.15)))
                    SOLiveCaption("Earth's field is roughly 25–65 μT. Raw readings include the phone's own magnetic bias until Core Motion calibrates.")
                        .padding(.horizontal, 24).padding(.top, 8)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.magAccent, items: [
                        .init(label: "X", value: String(format: axisFormat, f.x * k)),
                        .init(label: "Y", value: String(format: axisFormat, f.y * k)),
                        .init(label: "Z", value: String(format: axisFormat, f.z * k), accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
}

private struct MagFieldAR: View {
    /// A reading the user froze by tapping the rings.
    private struct Held {
        let magnitude: Double
        let angle: Double
        let calibrated: Bool
    }
    @ObservedObject var motion: MotionSensorManager
    @State private var held: Held?
    var body: some View {
        let live = motion.soField
        // Screen-plane direction: device +x right, +y toward the top edge.
        let f = held ?? Held(magnitude: live.magnitude, angle: atan2(live.x, live.y), calibrated: live.calibrated)
        let angle = f.angle
        let deg = (angle * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        SOVariant(sensor: "MAG", accent: SO.magAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.05, green: 0.02, blue: 0.10),
                                    Color(red: 0.02, green: 0.0, blue: 0.05)],
                           startPoint: .top, endPoint: .bottom))) {
            SOLiveGate(available: motion.isMagnetometerAvailable, icon: "magnet",
                       title: "No magnetometer", detail: soNoMagDetail, accent: SO.magAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Magnetic Ghosts · field rings")
                    Spacer().frame(height: 16)
                    fieldGhosts(magnitude: f.magnitude, angle: angle).frame(width: 320, height: 330)
                        .overlay(alignment: .bottom) {
                            EnvHint(held == nil ? "TAP TO FREEZE" : "FROZEN · TAP TO RESUME")
                        }
                        .envTap { held = held == nil ? f : nil }
                    Spacer().frame(height: 12)
                    SOLiveCaption("Rings tighten as |B| rises; the arrow is the field direction in the screen plane. Rotate the phone to watch it swing.")
                        .padding(.horizontal, 24)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.magAccent, items: [
                        .init(label: "|B| μT", value: String(format: "%.1f", f.magnitude), accent: true),
                        .init(label: "DIR",    value: String(format: "%.0f°", deg)),
                        .init(label: "SOURCE", value: f.calibrated ? "CAL" : "RAW"),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
    private func fieldGhosts(magnitude: Double, angle: Double) -> some View {
        let spacing = 14 + 16 * (1 - min(1, magnitude / 150))
        return SOTick { t in
            ZStack {
                ForEach(0..<10, id: \.self) { i in
                    let phase = Double(i) * 0.6 + t * 0.5
                    Circle()
                        .strokeBorder(SO.magAccent.opacity(0.16 + 0.05 * sin(phase)), lineWidth: 1.5)
                        .frame(width: CGFloat(60 + Double(i) * spacing),
                               height: CGFloat(60 + Double(i) * spacing))
                        .blur(radius: 0.5)
                }
                // Field arrow (real direction)
                VStack(spacing: 0) {
                    Triangle().fill(SO.magAccent).frame(width: 16, height: 14)
                    Capsule().fill(SO.magAccent).frame(width: 4, height: 120)
                        .shadow(color: SO.magAccent, radius: 8)
                    Spacer().frame(height: 134)
                }
                .rotationEffect(.radians(angle))
                Circle().fill(.white).frame(width: 8, height: 8)
            }
        }
    }
}

private struct MagMetalDetector: View {
    @ObservedObject var motion: MotionSensorManager
    @State private var baseline: Double?
    @State private var warmup: [Double] = []
    @State private var current: Double = 0
    @State private var deltas = SOLiveSeries(capacity: 90)

    var body: some View {
        let delta = baseline.map { abs(current - $0) } ?? 0
        SOVariant(sensor: "MAG", accent: SO.magAccent) {
            SOLiveGate(available: motion.isMagnetometerAvailable, icon: "magnet",
                       title: "No magnetometer", detail: soNoMagDetail, accent: SO.magAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Metal Detector · ΔμT")
                    SOHero(text: baseline == nil ? "…" : String(format: "%.0f", delta), size: 120, color: .white)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.top, 4)
                    Spacer().frame(height: 12)
                    detectorBars(level: min(1, delta / 30))
                    Spacer().frame(height: 12)
                    EnvScrubChart(series: deltas, accent: SO.magAccent,
                                  range: 0...max(30, deltas.max ?? 0)) { String(format: "Δ %.1f μT", $0) }
                        .frame(height: 60)
                        .padding(.horizontal, 18)
                    SOLiveCaption("Δ from the field measured when this screen opened (raw μT). Bring the phone near steel to see it jump. No audio tone.")
                        .padding(.horizontal, 24).padding(.top, 6)
                    Spacer(minLength: 10)
                    SOLiveButton(title: "Re-zero", icon: "scope", accent: SO.magAccent) {
                        baseline = current
                        deltas.reset()
                    }
                    Spacer().frame(height: 10)
                    SOTickerBar(accent: SO.magAccent, items: [
                        .init(label: "BASE",  value: SOLiveFormat.opt(baseline, "%.1f")),
                        .init(label: "DELTA", value: String(format: "%.1f", delta), accent: delta > 5),
                        .init(label: "PEAK",  value: SOLiveFormat.opt(deltas.max, "%.1f")),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .onReceive(motion.samplePublisher) { s in
            guard s.sensorID == .magnetometer, case let .magneticField(x, y, z, _) = s.payload else { return }
            let m = (x * x + y * y + z * z).squareRoot()
            current = m
            if let b = baseline {
                deltas.add(abs(m - b), at: s.wallTime)
            } else {
                warmup.append(m)
                if warmup.count >= 10 {
                    baseline = warmup.reduce(0, +) / Double(warmup.count)
                    warmup = []
                }
            }
        }
    }
    private func detectorBars(level: Double) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<24, id: \.self) { i in
                let active = Double(i) / 24 < level
                Capsule()
                    .fill(active ? SO.magAccent : Color.white.opacity(0.08))
                    .frame(width: 10, height: 26 + CGFloat(i) * 1.5)
                    .shadow(color: active ? SO.magAccent : .clear, radius: 6)
            }
        }
        .padding(.horizontal, 18)
        .accessibilityHidden(true)
    }
}

private struct MagVector: View {
    @ObservedObject var motion: MotionSensorManager
    /// Axis the user isolated by tapping the vector (0 x, 1 y, 2 z); nil = all.
    @State private var solo: Int?
    var body: some View {
        let f = motion.soField
        SOVariant(sensor: "MAG", accent: SO.magAccent) {
            SOLiveGate(available: motion.isMagnetometerAvailable, icon: "magnet",
                       title: "No magnetometer", detail: soNoMagDetail, accent: SO.magAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "3-Axis Vector Decomposition")
                    SOLabel(text: f.calibrated ? "calibrated μT" : "raw μT · incl. device bias", size: 8, opacity: 0.4)
                        .padding(.top, 2)
                    Spacer().frame(height: 16)
                    vectorView(f).frame(width: 280, height: 280)
                        .overlay(alignment: .bottom) {
                            EnvHint(solo == nil ? "TAP TO ISOLATE AN AXIS" : "TAP FOR NEXT AXIS")
                        }
                        .envTap { solo = solo.map { $0 < 2 ? $0 + 1 : nil } ?? 0 }
                    Spacer().frame(height: 16)
                    Group {
                        axisRow("X", f.x, color: .red).opacity(dim(0))
                        axisRow("Y", f.y, color: .green).opacity(dim(1))
                        axisRow("Z", f.z, color: SO.magAccent).opacity(dim(2))
                    }
                    .padding(.horizontal, 30)
                    Spacer(minLength: 12)
                }
            }
        }
    }
    private func vectorView(_ f: (x: Double, y: Double, z: Double, magnitude: Double, calibrated: Bool)) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(.white.opacity(0.06))
                    .frame(width: 200, height: 1)
                    .rotationEffect(.degrees(Double(i) * 60))
            }
            // 3D-ish projected axes, length ∝ component
            arrow(angle: -45, length: f.x * 2, color: .red).opacity(dim(0))
            arrow(angle: 90, length: f.y * 2, color: .green).opacity(dim(1))
            arrow(angle: 180, length: f.z * 2, color: SO.magAccent).opacity(dim(2))
        }
        .accessibilityHidden(true)
    }
    private func dim(_ axis: Int) -> Double { solo == nil || solo == axis ? 1 : 0.18 }
    private func arrow(angle: Double, length: Double, color: Color) -> some View {
        let len = min(120, max(2, abs(length)))
        return Rectangle().fill(color)
            .frame(width: 3, height: CGFloat(len))
            .shadow(color: color, radius: 6)
            .offset(y: -CGFloat(len) / 2)
            .rotationEffect(.degrees(angle + (length < 0 ? 180 : 0)))
    }
    private func axisRow(_ l: String, _ v: Double, color: Color) -> some View {
        HStack {
            Text(l).font(.system(size: 11, weight: .heavy)).foregroundStyle(color).frame(width: 18)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.06))
                    RoundedRectangle(cornerRadius: 3).fill(color)
                        .frame(width: max(2, CGFloat(min(1, abs(v) / 100)) * geo.size.width))
                }
            }
            .frame(height: 8)
            Text(String(format: "%+.1f μT", v))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(.white).frame(width: 96, alignment: .trailing)
        }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 06 — DEVICE MOTION
// ════════════════════════════════════════════════════════════

struct SODeviceMotion: View {
    let variant: Int
    @EnvironmentObject var motion: MotionSensorManager
    var body: some View {
        switch variant {
        case 0: MotionFlight(motion: motion)
        case 1: Motion3DPhone(motion: motion)
        case 2: MotionGravity(motion: motion)
        default: MotionQuat(motion: motion)
        }
    }
}

/// Difference of two angles in radians, wrapped to ±π.
private func envAngleDelta(_ a: Double, _ b: Double) -> Double {
    atan2(sin(a - b), cos(a - b))
}

private struct MotionFlight: View {
    private struct Attitude { let pitch, roll, yaw: Double }
    @ObservedObject var motion: MotionSensorManager
    /// Attitude the user pinned as "level"; read-outs are relative to it.
    @State private var zero: Attitude?
    var body: some View {
        let pitch = zero.map { envAngleDelta(motion.pitch, $0.pitch) } ?? motion.pitch
        let roll = zero.map { envAngleDelta(motion.roll, $0.roll) } ?? motion.roll
        let yaw = zero.map { envAngleDelta(motion.yaw, $0.yaw) } ?? motion.yaw
        SOVariant(sensor: "MOTION", accent: SO.motionAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No device motion", detail: soNoDMDetail, accent: SO.motionAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Flight Horizon")
                    Spacer().frame(height: 16)
                    horizon(pitch: pitch, roll: roll).frame(width: 300, height: 280).clipShape(Circle())
                        .envTap {
                            zero = zero == nil ? Attitude(pitch: motion.pitch, roll: motion.roll, yaw: motion.yaw) : nil
                        }
                    EnvHint(zero == nil ? "TAP TO ZERO HERE" : "ZEROED · TAP TO CLEAR").padding(.top, 6)
                    Spacer().frame(height: 12)
                    HStack {
                        metric("PITCH", pitch * 180 / .pi)
                        Spacer()
                        metric("ROLL",  roll  * 180 / .pi)
                        Spacer()
                        metric("YAW",   yaw   * 180 / .pi)
                    }
                    .padding(.horizontal, 28)
                    Spacer(minLength: 12)
                }
            }
        }
    }
    private func horizon(pitch: Double, roll: Double) -> some View {
        ZStack {
            Rectangle().fill(LinearGradient(colors: [
                Color(red: 0.30, green: 0.55, blue: 0.78),
                Color(red: 0.30, green: 0.55, blue: 0.78),
                Color(red: 0.55, green: 0.40, blue: 0.20),
                Color(red: 0.55, green: 0.40, blue: 0.20)
            ], startPoint: .top, endPoint: .bottom))
                .rotationEffect(.degrees(roll * 180 / .pi))
                .offset(y: CGFloat(pitch) * 80)
            Rectangle().fill(.white.opacity(0.6)).frame(width: 300, height: 2)
            Triangle().fill(SO.motionAccent).frame(width: 16, height: 14).offset(y: -130)
            Rectangle().fill(.white).frame(width: 80, height: 3)
            Circle().fill(.white).frame(width: 8, height: 8)
        }
        .accessibilityHidden(true)
    }
    private func metric(_ l: String, _ v: Double) -> some View {
        VStack(spacing: 2) {
            SOLabel(text: l, size: 9)
            Text(String(format: "%+.0f°", v))
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SO.motionAccent)
        }
    }
}

private struct Motion3DPhone: View {
    @ObservedObject var motion: MotionSensorManager
    /// Yaw the user pinned as "facing me"; the model and YAW read-out are relative to it.
    @State private var yawZero: Double?
    var body: some View {
        let yaw = yawZero.map { envAngleDelta(motion.yaw, $0) } ?? motion.yaw
        SOVariant(sensor: "MOTION", accent: SO.motionAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No device motion", detail: soNoDMDetail, accent: SO.motionAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Live 3D · Rim Light")
                    Spacer().frame(height: 30)
                    phone(yaw: yaw).frame(width: 220, height: 320)
                        .envTap { yawZero = yawZero == nil ? motion.yaw : nil }
                    Spacer(minLength: 24)
                    EnvHint(yawZero == nil ? "TAP TO ZERO YAW" : "YAW ZEROED · TAP TO CLEAR")
                    Spacer().frame(height: 8)
                    SOTickerBar(accent: SO.motionAccent, items: [
                        .init(label: "ROLL",  value: String(format: "%.1f°", motion.roll * 180 / .pi)),
                        .init(label: "PITCH", value: String(format: "%.1f°", motion.pitch * 180 / .pi)),
                        .init(label: "YAW",   value: String(format: "%.1f°", yaw * 180 / .pi), accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
    private func phone(yaw: Double) -> some View {
        let r = max(-45, min(45, motion.roll * 180 / .pi))
        let p = max(-45, min(45, motion.pitch * 180 / .pi))
        let y = yaw * 180 / .pi
        return RoundedRectangle(cornerRadius: 28)
            .fill(LinearGradient(colors: [
                Color(white: 0.18), Color(white: 0.06)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(SO.motionAccent.opacity(0.6), lineWidth: 2))
            .overlay(
                RoundedRectangle(cornerRadius: 22)
                    .strokeBorder(.white.opacity(0.4), lineWidth: 1)
                    .padding(8)
            )
            .shadow(color: SO.motionAccent.opacity(0.6), radius: 24)
            .rotation3DEffect(.degrees(p), axis: (1, 0, 0))
            .rotation3DEffect(.degrees(y), axis: (0, 1, 0))
            .rotation3DEffect(.degrees(r), axis: (0, 0, 1))
            .accessibilityHidden(true)
    }
}

private struct MotionGravity: View {
    @ObservedObject var motion: MotionSensorManager
    @AppStorage("so.env.gravityMS2") private var ms2 = false
    var body: some View {
        // Core Motion reports gravity in g; 1 g = 9.80665 m/s².
        let k = ms2 ? 9.80665 : 1.0
        SOVariant(sensor: "MOTION", accent: SO.motionAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No device motion", detail: soNoDMDetail, accent: SO.motionAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Gravity Well")
                    Spacer().frame(height: 24)
                    ZStack {
                        Circle().strokeBorder(.white.opacity(0.06), lineWidth: 1)
                            .frame(width: 280, height: 280)
                        Circle().strokeBorder(.white.opacity(0.04), lineWidth: 1)
                            .frame(width: 200, height: 200)
                        let gx = max(-1, min(1, motion.gravX)) * 100
                        let gy = max(-1, min(1, motion.gravY)) * 100
                        Circle()
                            .fill(RadialGradient(colors: [SO.motionAccent.opacity(0.7),
                                                          SO.motionAccent.opacity(0)],
                                                  center: .center, startRadius: 0, endRadius: 80))
                            .frame(width: 160, height: 160)
                            .offset(x: -CGFloat(gx), y: -CGFloat(gy))
                        Circle()
                            .fill(.white)
                            .frame(width: 22, height: 22)
                            .shadow(color: SO.motionAccent, radius: 18)
                            .offset(x: -CGFloat(gx), y: -CGFloat(gy))
                    }
                    .frame(width: 300, height: 300)
                    .accessibilityHidden(true)
                    .overlay(alignment: .bottom) {
                        EnvHint("TAP TO CHANGE UNITS", unit: ms2 ? "m/s²" : "g")
                    }
                    .envTap { ms2.toggle() }
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.motionAccent, items: [
                        .init(label: "Gx", value: String(format: "%+.2f", motion.gravX * k)),
                        .init(label: "Gy", value: String(format: "%+.2f", motion.gravY * k)),
                        .init(label: "Gz", value: String(format: "%+.2f", motion.gravZ * k), accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
}

private struct MotionQuat: View {
    @ObservedObject var motion: MotionSensorManager
    @State private var trail: [CGPoint] = []
    /// Quaternion (w, x, y, z) frozen by a tap; the trail stops growing while set.
    @State private var held: [Double]?
    private let trailLength = 48

    var body: some View {
        SOVariant(sensor: "MOTION", accent: SO.motionAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No device motion", detail: soNoDMDetail, accent: SO.motionAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Quaternion · Trail")
                    Spacer().frame(height: 16)
                    quat.frame(width: 300, height: 280)
                        .overlay(alignment: .bottom) {
                            EnvHint(held == nil ? "TAP TO FREEZE" : "FROZEN · TAP TO RESUME")
                        }
                        .envTap {
                            held = held == nil ? [motion.quatW, motion.quatX, motion.quatY, motion.quatZ] : nil
                        }
                    SOLiveCaption("Trail = the last \(trailLength) attitude quaternion (x, y) samples; the ring is |q| = 1.")
                        .padding(.horizontal, 24).padding(.top, 6)
                    Spacer().frame(height: 14)
                    quaternionRow
                    Spacer(minLength: 12)
                }
            }
        }
        .onReceive(motion.samplePublisher) { s in
            guard held == nil, s.sensorID == .deviceMotion, case let .deviceMotion(p) = s.payload else { return }
            trail.append(CGPoint(x: p.quatX, y: p.quatY))
            if trail.count > trailLength { trail.removeFirst(trail.count - trailLength) }
        }
    }
    private var quat: some View {
        let r: CGFloat = 130
        return ZStack {
            Circle().strokeBorder(.white.opacity(0.08), lineWidth: 1).frame(width: r * 2, height: r * 2)
            Rectangle().fill(.white.opacity(0.06)).frame(width: r * 2, height: 0.5)
            Rectangle().fill(.white.opacity(0.06)).frame(width: 0.5, height: r * 2)
            ForEach(Array(trail.enumerated()), id: \.offset) { i, p in
                let age = Double(i + 1) / Double(max(1, trail.count))
                Circle()
                    .fill(SO.motionAccent.opacity(0.15 + age * 0.75))
                    .frame(width: 4 + 6 * age, height: 4 + 6 * age)
                    .offset(x: p.x * r, y: -p.y * r)
            }
        }
        .accessibilityHidden(true)
    }
    private var quaternionRow: some View {
        HStack(spacing: 10) {
            qBlock("W", held?[0] ?? motion.quatW)
            qBlock("X", held?[1] ?? motion.quatX)
            qBlock("Y", held?[2] ?? motion.quatY)
            qBlock("Z", held?[3] ?? motion.quatZ)
        }
        .padding(.horizontal, 18)
    }
    private func qBlock(_ l: String, _ v: Double) -> some View {
        VStack(spacing: 2) {
            SOLabel(text: l, size: 8)
            Text(String(format: "%+.3f", v))
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.white.opacity(0.05))
        .cornerRadius(8)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 07 — ALTIMETER
// ════════════════════════════════════════════════════════════

private let soNoAltDetail = "This device (or the Simulator) has no barometric altimeter."

struct SOAlt: View {
    let variant: Int
    @EnvironmentObject var motion: MotionSensorManager
    @EnvironmentObject var env: EnvironmentSensorManager
    @EnvironmentObject var loc: LocationSensorManager
    var body: some View {
        switch variant {
        case 0: AltTape(motion: motion)
        case 1: AltElevator(motion: motion)
        case 2: AltPressure(env: env, motion: motion)
        case 3: AltStairs(motion: motion)
        default: AltGeoAlt(loc: loc, motion: motion, env: env)
        }
    }
}

/// Collects relative-altitude + pressure samples from the shared altimeter stream.
private struct AltSampler: ViewModifier {
    @ObservedObject var motion: MotionSensorManager
    @Binding var altitude: SOLiveSeries
    @Binding var pressure: SOLiveSeries
    func body(content: Content) -> some View {
        content.onReceive(motion.samplePublisher) { s in
            guard s.sensorID == .altimeter, case let .altitude(rel, p) = s.payload else { return }
            altitude.add(rel, at: s.wallTime)
            if p > 0 { pressure.add(p, at: s.wallTime) }
        }
    }
}

private struct AltTape: View {
    @ObservedObject var motion: MotionSensorManager
    @AppStorage(envLengthUnitKey) private var unit = EnvLengthUnit.metres
    /// Relative altitude (m) the user pinned as zero.
    @State private var zero: Double?
    @State private var alt = SOLiveSeries(capacity: 300)
    @State private var press = SOLiveSeries(capacity: 2)
    var body: some View {
        let k = unit.factor
        let base = zero ?? 0
        let shown = (motion.relativeAltitude - base) * k
        SOVariant(sensor: "ALT", accent: SO.altAccent) {
            SOLiveGate(available: motion.isAltimeterAvailable, icon: "barometer",
                       title: "No altimeter", detail: soNoAltDetail, accent: SO.altAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: unit == .metres ? "Relative Altitude · m" : "Relative Altitude · ft")
                    SOHero(text: String(format: "%+.1f", shown), size: 120, color: .white)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        // Digits have no descenders — the hint sits in that gap.
                        .overlay(alignment: .bottom) { EnvHint("TAP TO CHANGE UNITS") }
                        .envTap { unit = unit.next }
                        .padding(.top, 6)
                    Spacer().frame(height: 12)
                    altTape(shown).frame(height: 220)
                        .overlay(alignment: .bottomTrailing) {
                            EnvHint(zero == nil ? "TAP TO ZERO HERE" : "ZEROED · TAP TO CLEAR").padding(8)
                        }
                        .envTap {
                            if zero == nil {
                                zero = motion.relativeAltitude
                                alt.reset()   // MIN / MAX restart at the new zero
                            } else {
                                zero = nil
                            }
                        }
                    SOLiveCaption(zero == nil
                                  ? "Relative to where the altimeter started. MIN / MAX / RATE are for this session."
                                  : "Relative to the point you zeroed. MIN / MAX / RATE are since then.")
                        .padding(.horizontal, 24).padding(.top, 6)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.altAccent, items: [
                        .init(label: "RATE", value: SOLiveFormat.opt(alt.ratePerSecond(window: 10).map { $0 * k },
                                                                     "%+.2f \(unit.symbol)/s"), accent: true),
                        .init(label: "MIN",  value: SOLiveFormat.opt(alt.min.map { ($0 - base) * k }, "%+.1f \(unit.symbol)")),
                        .init(label: "MAX",  value: SOLiveFormat.opt(alt.max.map { ($0 - base) * k }, "%+.1f \(unit.symbol)")),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .modifier(AltSampler(motion: motion, altitude: $alt, pressure: $press))
    }
    /// `shown` is the reading in the selected unit.
    private func altTape(_ shown: Double) -> some View {
        // The labels follow the reading, so the tape never runs out: `centre` is
        // the nearest multiple of 10 units and only the remainder scrolls.
        let centre = shown.isFinite ? Int((max(-1e6, min(1e6, shown)) / 10).rounded()) * 10 : 0
        return ZStack(alignment: .center) {
            VStack(spacing: 0) {
                ForEach(-10...10, id: \.self) { tick in
                    HStack {
                        Text("\(centre - tick * 5)")
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(tick % 2 == 0 ? 0.6 : 0.2))
                            .frame(width: 30, alignment: .trailing)
                        Rectangle().fill(.white.opacity(tick % 2 == 0 ? 0.3 : 0.1))
                            .frame(width: tick % 2 == 0 ? 60 : 40, height: 1)
                        Spacer()
                    }
                    .frame(height: 20)
                }
            }
            // Each row is exactly 20 pt per 5 units → 4 pt / unit.
            .offset(y: CGFloat(shown - Double(centre)) * 4)
            .frame(maxWidth: .infinity)
            HStack(spacing: 0) {
                Spacer()
                Triangle().fill(SO.altAccent).frame(width: 14, height: 12)
                    .rotationEffect(.degrees(-90))
                    .offset(x: 4)
            }
            .frame(maxWidth: .infinity)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct AltElevator: View {
    @ObservedObject var motion: MotionSensorManager
    @State private var alt = SOLiveSeries(capacity: 120)
    @State private var press = SOLiveSeries(capacity: 2)
    /// Relative altitude (m) the user pinned as "this floor".
    @State private var zero: Double?
    var body: some View {
        let rel = motion.relativeAltitude - (zero ?? 0)
        let floor = Int(rel / 3.0)  // truncates toward zero
        SOVariant(sensor: "ALT", accent: SO.altAccent) {
            SOLiveGate(available: motion.isAltimeterAvailable, icon: "barometer",
                       title: "No altimeter", detail: soNoAltDetail, accent: SO.altAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Elevator · Floors")
                    Spacer().frame(height: 14)
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(0..<3, id: \.self) { d in
                            digitTile("\(min(999, abs(floor)) / Int(pow(10.0, Double(2 - d))) % 10)")
                        }
                    }
                    .padding(.top, 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(floor) floors from start")
                    .envTap { zero = zero == nil ? motion.relativeAltitude : nil }
                    Text(zero == nil
                         ? (floor < 0 ? "FLOORS BELOW START" : "FLOORS ABOVE START")
                         : (floor < 0 ? "FLOORS BELOW ZERO POINT" : "FLOORS ABOVE ZERO POINT"))
                        .font(.system(size: 12, weight: .heavy)).tracking(3)
                        .foregroundStyle(.white.opacity(0.4))
                        .padding(.top, 12)
                    SOLiveCaption("Estimate: relative altitude ÷ 3 m per floor.")
                        .padding(.top, 4)
                    EnvHint(zero == nil ? "TAP TO ZERO HERE" : "ZEROED · TAP TO CLEAR").padding(.top, 6)
                    Spacer().frame(height: 16)
                    SOLabel(text: "ASCENT · of 100 m", size: 9)
                    ProgressView(value: min(1.0, max(0, rel) / 100))
                        .progressViewStyle(.linear)
                        .tint(SO.altAccent)
                        .frame(maxWidth: 280)
                        .padding(.top, 6)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.altAccent, items: [
                        .init(label: "ALT", value: String(format: "%+.1f m", rel)),
                        .init(label: "FLR", value: "\(floor)", accent: true),
                        .init(label: "VEL", value: SOLiveFormat.opt(alt.ratePerSecond(window: 5), "%+.2f m/s")),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .modifier(AltSampler(motion: motion, altitude: $alt, pressure: $press))
    }
    private func digitTile(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 100, weight: .black, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(SO.altAccent)
            .frame(width: 68, height: 120)
            .background(.black.opacity(0.5))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SO.altAccent.opacity(0.3), lineWidth: 1))
            .cornerRadius(8)
            .shadow(color: SO.altAccent.opacity(0.4), radius: 16)
    }
}

private struct AltPressure: View {
    @ObservedObject var env: EnvironmentSensorManager
    @ObservedObject var motion: MotionSensorManager
    @State private var alt = SOLiveSeries(capacity: 2)
    @State private var press = SOLiveSeries(capacity: 600)
    @AppStorage(envPressureUnitKey) private var unit = EnvPressureUnit.kPa
    var body: some View {
        SOVariant(sensor: "ALT", accent: SO.altAccent) {
            SOLiveGate(available: motion.isAltimeterAvailable, icon: "barometer",
                       title: "No altimeter", detail: soNoAltDetail, accent: SO.altAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: unit == .kPa ? "Pressure · kPa" : unit == .hPa ? "Pressure · hPa" : "Pressure · inHg")
                    Spacer().frame(height: 16)
                    // Gauge spans 80–110 kPa (sea level ≈ 101.3).
                    SORadialGauge(value: max(0, min(1, (env.pressure - 80) / 30)),
                                  label: unit.symbol,
                                  valueText: env.pressure > 0 ? unit.text(env.pressure) : "—",
                                  accent: SO.altAccent, ticks: 18, size: 250)
                        .overlay(alignment: .bottom) { EnvHint("TAP TO CHANGE UNITS") }
                        .envTap { unit = unit.next }
                    Spacer().frame(height: 14)
                    SOLabel(text: "Pressure · this session", size: 9)
                    EnvScrubChart(series: press, accent: SO.altAccent, minSpan: 0.02) {
                        "\(unit.text($0)) \(unit.symbol)"
                    }
                    .frame(height: 70).padding(.horizontal, 18).padding(.top, 6)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.altAccent, items: [
                        .init(label: "LOW",  value: unit.text(press.min)),
                        .init(label: "HIGH", value: unit.text(press.max)),
                        .init(label: "SAMPLES", value: "\(press.count)", accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .modifier(AltSampler(motion: motion, altitude: $alt, pressure: $press))
    }
}

/// Which real floor count a stairs screen shows.
private enum EnvFloorScope { case today, week, app }

/// Real per-day pedometer totals for the last 7 days (CMPedometer keeps 7 days).
@MainActor
private final class SOPedometerDays: ObservableObject {
    struct Day: Identifiable {
        var id: Date { start }
        let start: Date
        let steps: Int
        let distance: Double?
        let floorsUp: Int?
    }
    @Published private(set) var byDay: [Date: Day] = [:]
    @Published private(set) var error: String?
    private let pedometer = CMPedometer()
    private var timer: Timer?
    /// Past days fetched after they ended — their totals can't change, so the
    /// 15 s refresh only re-queries today.
    private var settled: Set<Date> = []

    var days: [Day] { byDay.values.sorted { $0.start < $1.start } }
    var today: Day? { byDay[Calendar.current.startOfDay(for: Date())] }

    /// Flights climbed over the stored week; nil when no day reports floors.
    var weekFloorsUp: Int? {
        let floors = byDay.values.compactMap(\.floorsUp)
        return floors.isEmpty ? nil : floors.reduce(0, +)
    }
    /// Periods that have a real floor count right now ("since app start" always does).
    var floorScopes: [EnvFloorScope] {
        var scopes: [EnvFloorScope] = []
        if today?.floorsUp != nil { scopes.append(.today) }
        if weekFloorsUp != nil { scopes.append(.week) }
        scopes.append(.app)
        return scopes
    }
    func floorsUp(_ scope: EnvFloorScope, sinceAppStart: Int) -> Int {
        switch scope {
        case .today: return today?.floorsUp ?? sinceAppStart
        case .week: return weekFloorsUp ?? sinceAppStart
        case .app: return sinceAppStart
        }
    }

    func start() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard CMPedometer.isStepCountingAvailable() else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        if let oldest = cal.date(byAdding: .day, value: -6, to: today), byDay.keys.contains(where: { $0 < oldest }) {
            byDay = byDay.filter { $0.key >= oldest }
            settled = settled.filter { $0 >= oldest }
        }
        for offset in 0..<7 {
            guard let start = cal.date(byAdding: .day, value: -offset, to: today),
                  let nextDay = cal.date(byAdding: .day, value: 1, to: start) else { continue }
            if offset > 0 && settled.contains(start) { continue }
            let end = offset == 0 ? Date() : nextDay
            pedometer.queryPedometerData(from: start, to: end) { [weak self] data, error in
                let message = error?.localizedDescription
                let day = data.map {
                    Day(start: start, steps: $0.numberOfSteps.intValue,
                        distance: $0.distance?.doubleValue, floorsUp: $0.floorsAscended?.intValue)
                }
                Task { @MainActor in
                    guard let self else { return }
                    if let day {
                        self.byDay[start] = day
                        self.error = nil
                        if offset > 0 { self.settled.insert(start) }
                    } else if let message, offset == 0 {
                        self.error = message
                    }
                }
            }
        }
    }
}

private struct AltStairs: View {
    @ObservedObject var motion: MotionSensorManager
    @StateObject private var days = SOPedometerDays()
    /// Tapping the staircase steps through the periods that have real data.
    @State private var scopeIndex = 0
    var body: some View {
        let scopes = days.floorScopes
        let scope = scopes[scopeIndex % scopes.count]
        let up = days.floorsUp(scope, sinceAppStart: motion.floorsAscended)
        SOVariant(sensor: "ALT", accent: SO.altAccent) {
            SOLiveGate(available: CMPedometer.isFloorCountingAvailable(), icon: "figure.stairs",
                       title: "No floor counting", detail: "Floor counting needs the barometer + pedometer, which this device (or the Simulator) doesn't have.",
                       accent: SO.altAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: scope == .today ? "Flights Climbed · today"
                                  : scope == .week ? "Flights Climbed · last 7 days" : "Flights Climbed · since app start")
                    SOHero(text: "\(up)", size: 140, color: SO.altAccent, glow: SO.altAccent)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.top, 8)
                    SOTextLabel("FLIGHTS UP")
                        .font(.system(size: 12, weight: .heavy)).tracking(3)
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer().frame(height: 20)
                    stairs(lit: min(14, up)).frame(width: 280, height: 190)
                        // The steps rise to the right, so the top-left corner is free.
                        .overlay(alignment: .topLeading) {
                            if scopes.count > 1 { EnvHint("TAP TO CHANGE PERIOD") }
                        }
                        .envTap { scopeIndex += 1 }
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.altAccent, items: [
                        .init(label: "UP · APP",   value: "\(motion.floorsAscended)", accent: true),
                        .init(label: "DOWN · APP", value: "\(motion.floorsDescended)"),
                        .init(label: "NET",        value: "\(motion.floorsAscended - motion.floorsDescended)"),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .onAppear { days.start() }
        .onDisappear { days.stop() }
    }
    /// One lit step per flight (up to 14).
    private func stairs(lit: Int) -> some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<14, id: \.self) { i in
                Rectangle()
                    .fill(i < lit ? SO.altAccent.opacity(0.85 - Double(13 - i) * 0.03) : Color.white.opacity(0.08))
                    .frame(width: 16, height: CGFloat(20 + i * 12))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct AltGeoAlt: View {
    @ObservedObject var loc: LocationSensorManager
    @ObservedObject var motion: MotionSensorManager
    @ObservedObject var env: EnvironmentSensorManager
    @State private var alt = SOLiveSeries(capacity: 60)
    @State private var press = SOLiveSeries(capacity: 2)
    @AppStorage(envLengthUnitKey) private var unit = EnvLengthUnit.metres

    private var hAccValid: Bool { loc.showsFix && loc.horizontalAccuracy >= 0 }

    var body: some View {
        let k = unit.factor
        SOVariant(sensor: "ALT", accent: SO.altAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)

                SOHero(text: loc.verticalValid ? String(format: "%+.1f", loc.altitude * k) : "—",
                       size: 96, color: SO.altAccent, glow: SO.altAccent)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .envTap { unit = unit.next }
                SOTextLabel(unit == .metres ? "METERS GPS" : "FEET GPS")
                    .font(.system(size: 12, weight: .heavy))
                    .tracking(3)
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.top, 4)
                if !loc.showsFix {
                    SOLiveCaption("Waiting for a GPS fix (needs Location permission).").padding(.top, 4)
                }
                EnvHint("TAP TO CHANGE UNITS").padding(.top, 4)

                Spacer().frame(height: 8)

                HStack(spacing: 20) {
                    altColumn("GPS ALT", value: loc.verticalValid
                              ? String(format: "%+.1f \(unit.symbol)", loc.altitude * k) : "—",
                              accent: true)
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 60)
                    altColumn(motion.absoluteAltitude != nil ? "BARO ABS" : "BARO Δ",
                              value: baroText, accent: false)
                }
                .padding(.horizontal, 24)

                Spacer().frame(height: 22)

                VStack(spacing: 12) {
                    SOLabel(text: "ACCURACY", size: 9)
                    HStack(spacing: 24) {
                        accColumn("HORIZONTAL", value: hAccValid ? loc.horizontalAccuracy : nil)
                        Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 44)
                        accColumn("VERTICAL", value: loc.verticalValid ? loc.verticalAccuracy : nil)
                    }
                    .padding(.horizontal, 24)
                }

                Spacer().frame(height: 22)

                VStack(spacing: 8) {
                    SOLabel(text: "LOCATION", size: 9)
                    HStack(spacing: 16) {
                        coordText(loc.showsFix ? String(format: "%.6f° %@", abs(loc.latitude), loc.latitude >= 0 ? "N" : "S") : "—")
                        coordText(loc.showsFix ? String(format: "%.6f° %@", abs(loc.longitude), loc.longitude >= 0 ? "E" : "W") : "—")
                    }
                    .padding(.horizontal, 24)
                }

                Spacer(minLength: 12)

                SOTickerBar(accent: SO.altAccent, items: [
                    .init(label: "PRESSURE", value: motion.isAltimeterAvailable && motion.pressure > 0
                          ? String(format: "%.1f kPa", motion.pressure) : "—"),
                    .init(label: "H.ACC",   value: hAccValid ? accLabel(loc.horizontalAccuracy) : "—",
                          accent: hAccValid && loc.horizontalAccuracy < 10),
                    .init(label: "TREND",   value: trendLabel),
                ])
                .padding(.horizontal, 18)

                Spacer().frame(height: 12)
            }
        }
        .modifier(AltSampler(motion: motion, altitude: $alt, pressure: $press))
    }

    private var baroText: String {
        guard motion.isAltimeterAvailable else { return "—" }
        let a = motion.absoluteAltitude ?? motion.relativeAltitude
        return String(format: "%+.1f \(unit.symbol)", a * unit.factor)
    }

    private func altColumn(_ label: String, value: String, accent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SOLabel(text: label, size: 8, opacity: 0.6)
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(accent ? SO.altAccent : .white)
        }
    }

    private func accColumn(_ label: String, value: Double?) -> some View {
        let color = value.map(accColor) ?? .gray
        return VStack(alignment: .leading, spacing: 4) {
            SOLabel(text: label, size: 8, opacity: 0.6)
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                    .shadow(color: color, radius: 4)
                Text(SOLiveFormat.opt(value.map { $0 * unit.factor }, "%.1f \(unit.symbol)"))
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
        }
    }

    private func coordText(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 17, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(.white.opacity(0.8))
    }

    private func accColor(_ v: Double) -> Color {
        if v < 5 { return .green }
        if v < 15 { return .yellow }
        return .red
    }

    private func accLabel(_ v: Double) -> String {
        if v < 5 { return "FINE" }
        if v < 15 { return "FAIR" }
        return "POOR"
    }

    /// Barometric vertical speed over the last 10 s of this session.
    private var trendLabel: String {
        guard motion.isAltimeterAvailable, let r = alt.ratePerSecond(window: 10, minSpan: 3) else { return "—" }
        if r > 0.1 { return "↑" }
        if r < -0.1 { return "↓" }
        return "LEVEL"
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 08 — BAROMETER
// ════════════════════════════════════════════════════════════

/// Pressure tendency over the trailing 10 min of this session (kPa/h).
private enum BaroTrend {
    case measuring, rising, falling, steady
    static func from(_ series: SOLiveSeries) -> (BaroTrend, Double?) {
        guard let r = series.ratePerSecond(window: 600, minSpan: 60) else { return (.measuring, nil) }
        let perHour = r * 3600
        if perHour > 0.05 { return (.rising, perHour) }
        if perHour < -0.05 { return (.falling, perHour) }
        return (.steady, perHour)
    }
    var label: String {
        switch self {
        case .measuring: return "MEASURING"
        case .rising: return "RISING"
        case .falling: return "FALLING"
        case .steady: return "STEADY"
        }
    }
}

private struct BaroSampler: ViewModifier {
    @ObservedObject var env: EnvironmentSensorManager
    @Binding var series: SOLiveSeries
    func body(content: Content) -> some View {
        content.onReceive(env.$pressure) { p in
            if p > 0 { series.add(p) }
        }
    }
}

struct SOBaro: View {
    let variant: Int
    @EnvironmentObject var env: EnvironmentSensorManager
    var body: some View {
        switch variant {
        case 0: BaroStation(env: env)
        case 1: BaroStormGlass(env: env)
        default: BaroElev(env: env)
        }
    }
}

private struct BaroStation: View {
    @ObservedObject var env: EnvironmentSensorManager
    @State private var series = SOLiveSeries(capacity: 900)
    @AppStorage(envPressureUnitKey) private var unit = EnvPressureUnit.kPa
    var body: some View {
        let (trend, perHour) = BaroTrend.from(series)
        SOVariant(sensor: "BARO", accent: SO.baroAccent) {
            SOLiveGate(available: env.isAltimeterAvailable, icon: "barometer",
                       title: "No barometer", detail: "This device (or the Simulator) has no pressure sensor.",
                       accent: SO.baroAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: unit == .kPa ? "Weather Station · kPa" : unit == .hPa ? "Weather Station · hPa" : "Weather Station · inHg")
                    SOHero(text: env.pressure > 0 ? unit.text(env.pressure) : "—", size: 110, color: .white)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .overlay(alignment: .bottom) { EnvHint("TAP TO CHANGE UNITS") }
                        .envTap { unit = unit.next }
                        .padding(.top, 6)
                    Spacer().frame(height: 14)
                    rollingBand(trend: trend, perHour: perHour)
                    SOLiveCaption("Station pressure this session. Moving up or down a floor changes it too (≈0.012 kPa per metre).")
                        .padding(.horizontal, 24).padding(.top, 6)
                    Spacer(minLength: 12)
                    EnvHint("TAP STATS TO RESET SESSION")
                    HStack(spacing: 16) {
                        statBlock("HIGH · SESS", unit.text(series.max), color: SO.baroAccent)
                        statBlock("LOW · SESS",  unit.text(series.min), color: .white)
                        statBlock("Δ · SESS", deltaText, color: SO.baroAccent)
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .envTap(haptic: false) {
                        SOHaptics.thud()
                        series.reset()
                    }
                    Spacer().frame(height: 8)
                }
            }
        }
        .modifier(BaroSampler(env: env, series: $series))
    }
    private var deltaText: String {
        guard let a = series.firstValue, let b = series.last else { return "—" }
        return String(format: "%+.2f", (b - a) * unit.factor)
    }
    private func rollingBand(trend: BaroTrend, perHour: Double?) -> some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05))
            EnvScrubChart(series: series, accent: SO.baroAccent, minSpan: 0.02) {
                "\(unit.text($0)) \(unit.symbol)"
            }
            .padding(8)
            Text(perHour.map { String(format: "%@ · %+.2f/h", trend.label, $0 * unit.factor) } ?? trend.label)
                .font(.system(size: 10, weight: .heavy)).tracking(1.5)
                .foregroundStyle(SO.baroAccent)
                .padding(8)
                .allowsHitTesting(false)
        }
        .frame(height: 100)
        .padding(.horizontal, 18)
    }
    private func statBlock(_ l: String, _ v: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SOLabel(text: l, size: 9)
            Text(v).font(.system(size: 16, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BaroStormGlass: View {
    @ObservedObject var env: EnvironmentSensorManager
    @State private var series = SOLiveSeries(capacity: 900)
    @AppStorage(envPressureUnitKey) private var unit = EnvPressureUnit.kPa
    var body: some View {
        let (trend, _) = BaroTrend.from(series)
        SOVariant(sensor: "BARO", accent: SO.baroAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.05, green: 0.08, blue: 0.18),
                                    Color(red: 0.02, green: 0.04, blue: 0.08)],
                           startPoint: .top, endPoint: .bottom))) {
            SOLiveGate(available: env.isAltimeterAvailable, icon: "barometer",
                       title: "No barometer", detail: "This device (or the Simulator) has no pressure sensor.",
                       accent: SO.baroAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Storm Glass")
                    Spacer().frame(height: 16)
                    stormGlass.frame(width: 220, height: 320)
                        .overlay(alignment: .bottom) { EnvHint("TAP TO CHANGE UNITS").padding(.bottom, 10) }
                        .envTap { unit = unit.next }
                    Spacer().frame(height: 14)
                    Text("\(trend.label) · \(outlook(trend))")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(SO.baroAccent)
                    Text(env.pressure > 0 ? "\(unit.text(env.pressure)) \(unit.symbol)" : "—")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.top, 4)
                    SOLiveCaption("Barometric tendency rule from this session's 10-minute trend — a hint, not a forecast. Crystals are decorative.")
                        .padding(.horizontal, 24).padding(.top, 6)
                    Spacer(minLength: 12)
                }
            }
        }
        .modifier(BaroSampler(env: env, series: $series))
    }
    private func outlook(_ t: BaroTrend) -> String {
        switch t {
        case .measuring: return "needs ~1 min"
        case .rising: return "improving"
        case .falling: return "worsening"
        case .steady: return "no change"
        }
    }
    private var stormGlass: some View {
        SOTick { t in
            ZStack {
                RoundedRectangle(cornerRadius: 36).fill(
                    LinearGradient(colors: [Color(red: 0.20, green: 0.30, blue: 0.50).opacity(0.4),
                                            Color(red: 0.05, green: 0.10, blue: 0.25).opacity(0.7)],
                                   startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 36).strokeBorder(.white.opacity(0.2), lineWidth: 2))
                ForEach(0..<40, id: \.self) { i in
                    let phase = Double(i) * 0.28 + t * 0.5
                    Circle()
                        .fill(.white.opacity(0.6))
                        .frame(width: 4, height: 4)
                        .offset(x: CGFloat(sin(phase) * 70 + Double(i % 5 - 2) * 18),
                                y: CGFloat(((cos(phase * 0.6) + 1) * 130) - 130))
                        .blur(radius: 0.8)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct BaroElev: View {
    @ObservedObject var env: EnvironmentSensorManager
    @State private var series = SOLiveSeries(capacity: 900)
    @AppStorage(envLengthUnitKey) private var unit = EnvLengthUnit.metres
    var body: some View {
        let shown = env.relativeAltitude * unit.factor
        SOVariant(sensor: "BARO", accent: SO.baroAccent) {
            SOLiveGate(available: env.isAltimeterAvailable, icon: "barometer",
                       title: "No barometer", detail: "This device (or the Simulator) has no pressure sensor.",
                       accent: SO.baroAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Elevation Δ · barometric")
                    SOHero(text: String(format: "%+.1f", shown), size: 120, color: SO.baroAccent,
                           glow: SO.baroAccent)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .envTap { unit = unit.next }
                    SOTextLabel(unit == .metres ? "METERS" : "FEET")
                        .font(.system(size: 12, weight: .heavy)).tracking(3)
                        .foregroundStyle(.white.opacity(0.5))
                    EnvHint("TAP TO CHANGE UNITS").padding(.top, 4)
                    Spacer().frame(height: 8)
                    SOLabel(text: "Pressure · this session", size: 9).padding(.horizontal, 18)
                    EnvScrubChart(series: series, accent: SO.baroAccent, minSpan: 0.02) {
                        String(format: "%.2f kPa", $0)
                    }
                    .frame(height: 80).padding(.horizontal, 18).padding(.top, 6)
                    Spacer(minLength: 12)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        SOTickerBar(accent: SO.baroAccent, items: [
                            .init(label: "P (kPa)", value: env.pressure > 0 ? String(format: "%.2f", env.pressure) : "—"),
                            .init(label: unit == .metres ? "ALT Δm" : "ALT Δft", value: String(format: "%+.1f", shown), accent: true),
                            .init(label: "SESSION", value: SOLiveFormat.clock(ctx.date.timeIntervalSince(series.startedAt))),
                        ])
                    }
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .modifier(BaroSampler(env: env, series: $series))
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 09 — PEDOMETER
// ════════════════════════════════════════════════════════════

private let soNoPedDetail = "Step counting isn't available on this device or the Simulator (or Motion & Fitness access is off)."
private let soStepGoal = 10_000

/// Metres → "1.23 km" / "0.76 mi".
private func envDistance(_ metres: Double, miles: Bool) -> String {
    String(format: miles ? "%.2f mi" : "%.2f km", metres / (miles ? 1609.344 : 1000))
}

struct SOPed: View {
    let variant: Int
    @EnvironmentObject var motion: MotionSensorManager
    var body: some View {
        switch variant {
        case 0: PedBig(motion: motion)
        case 1: PedPace(motion: motion)
        case 2: PedStreak(motion: motion)
        default: PedStairmaster(motion: motion)
        }
    }
}

private struct PedBig: View {
    @ObservedObject var motion: MotionSensorManager
    @StateObject private var days = SOPedometerDays()
    @AppStorage(envMilesKey) private var miles = false
    var body: some View {
        let today = days.today
        let steps = today?.steps ?? motion.steps
        let distance = today?.distance ?? motion.distance
        SOVariant(sensor: "STEPS", accent: SO.pedAccent) {
            SOLiveGate(available: motion.isPedometerAvailable, icon: "figure.walk",
                       title: "No pedometer", detail: soNoPedDetail, accent: SO.pedAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: today != nil ? "Steps · today" : "Steps · since app start")
                    Spacer().frame(height: 6)
                    SOHero(text: "\(steps)", size: 140, color: .white,
                           glow: SO.pedAccent.opacity(0.6))
                        .lineLimit(1).minimumScaleFactor(0.4)
                    SOTextLabel("OF 10,000 GOAL")
                        .font(.system(size: 12, weight: .heavy)).tracking(3)
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer().frame(height: 22)
                    progressArc(steps: steps, distance: distance)
                        .frame(width: 260, height: 260)
                        .envTap { miles.toggle() }
                    Spacer(minLength: 12)
                }
            }
        }
        .onAppear { days.start() }
        .onDisappear { days.stop() }
    }
    private func progressArc(steps: Int, distance: Double) -> some View {
        let progress = min(1.0, Double(steps) / Double(soStepGoal))
        return ZStack {
            Circle().strokeBorder(.white.opacity(0.06), lineWidth: 14)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(SO.pedAccent, style: .init(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: SO.pedAccent, radius: 12)
            VStack(spacing: 4) {
                SOLabel(text: "DISTANCE", size: 9)
                Text(envDistance(distance, miles: miles))
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                EnvHint("TAP TO CHANGE UNITS").padding(.top, 4)
            }
        }
    }
}

private struct PedPace: View {
    @ObservedObject var motion: MotionSensorManager
    @AppStorage(envMilesKey) private var miles = false
    var body: some View {
        // CMPedometerData.currentCadence is steps/s; currentPace is s/m.
        let spm = motion.currentCadence.map { $0 * 60 }
        SOVariant(sensor: "STEPS", accent: SO.pedAccent) {
            SOLiveGate(available: motion.isPedometerAvailable, icon: "figure.walk",
                       title: "No pedometer", detail: soNoPedDetail, accent: SO.pedAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Pace · steps/min")
                    Spacer().frame(height: 12)
                    SORadialGauge(value: min(1, (spm ?? 0) / 200),
                                  label: "cadence",
                                  valueText: SOLiveFormat.opt(spm, "%.0f"),
                                  accent: SO.pedAccent, ticks: 16, size: 240)
                    Spacer().frame(height: 14)
                    Text(motion.isWalking || motion.isRunning ? (motion.isRunning ? "RUNNING" : "WALKING") : "NOT WALKING")
                        .font(.system(size: 14, weight: .heavy)).tracking(2)
                        .foregroundStyle(motion.isWalking || motion.isRunning ? SO.pedAccent : .white.opacity(0.4))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill((motion.isWalking || motion.isRunning ? SO.pedAccent : Color.white).opacity(0.15)))
                    SOLiveCaption("Cadence and pace are reported by iOS only while you are moving.")
                        .padding(.horizontal, 24).padding(.top, 8)
                    Spacer(minLength: 12)
                    EnvHint("TAP TO CHANGE UNITS", unit: miles ? "mi" : "km")
                    Spacer().frame(height: 6)
                    SOTickerBar(accent: SO.pedAccent, items: [
                        .init(label: "STEPS · APP", value: "\(motion.steps)"),
                        .init(label: "DIST",  value: envDistance(motion.distance, miles: miles), accent: true),
                        .init(label: "PACE",  value: paceText),
                    ])
                    .envTap { miles.toggle() }
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
    /// s/m → min:ss per km (or per mile).
    private var paceText: String {
        guard let p = motion.currentPace, p > 0, p.isFinite else { return "—" }
        let secPerUnit = Int((p * (miles ? 1609.344 : 1000)).rounded())
        return String(format: miles ? "%d:%02d/mi" : "%d:%02d/km", secPerUnit / 60, secPerUnit % 60)
    }
}

private struct PedStreak: View {
    @ObservedObject var motion: MotionSensorManager
    @StateObject private var days = SOPedometerDays()
    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEEE")
        return f
    }()
    private static let dayLabel: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return f
    }()
    @AppStorage(envMilesKey) private var miles = false
    /// Day the user tapped in the week chart; nil = the most recent day.
    @State private var selected: Date?

    var body: some View {
        let list = days.days
        let shown = list.first { $0.start == selected } ?? list.last
        SOVariant(sensor: "STEPS", accent: SO.pedAccent) {
            SOLiveGate(available: motion.isPedometerAvailable, icon: "figure.walk",
                       title: "No pedometer", detail: soNoPedDetail, accent: SO.pedAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "7-Day Streak")
                    SOHero(text: list.isEmpty ? "—" : "\(streak(list))", size: 140, color: SO.pedAccent, glow: SO.pedAccent)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    SOTextLabel("DAYS HIT GOAL")
                        .font(.system(size: 12, weight: .heavy)).tracking(3)
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer().frame(height: 18)
                    weekChart(list, shown: shown?.start).frame(height: 140)
                    SOLiveCaption(days.error.map { "Pedometer history unavailable: \($0)" }
                                  ?? "Daily totals from Core Motion's 7-day pedometer history. Goal: 10,000 steps.")
                        .padding(.horizontal, 24).padding(.top, 8)
                    Spacer(minLength: 10)
                    if let shown {
                        EnvHint("TAP A DAY FOR ITS TOTALS", unit: Self.dayLabel.string(from: shown.start))
                        Spacer().frame(height: 6)
                        SOTickerBar(accent: SO.pedAccent, items: [
                            .init(label: "STEPS", value: "\(shown.steps)", accent: true),
                            .init(label: "DIST", value: shown.distance.map { envDistance($0, miles: miles) } ?? "—"),
                            .init(label: "FLOORS", value: shown.floorsUp.map { "\($0)" } ?? "—"),
                        ])
                        .padding(.horizontal, 18)
                        Spacer().frame(height: 12)
                    }
                }
            }
        }
        .onAppear { days.start() }
        .onDisappear { days.stop() }
    }
    /// Consecutive goal days ending today (or yesterday if today isn't done yet).
    private func streak(_ list: [SOPedometerDays.Day]) -> Int {
        var newestFirst = Array(list.reversed())
        if let first = newestFirst.first, first.steps < soStepGoal,
           Calendar.current.isDateInToday(first.start) {
            newestFirst.removeFirst()
        }
        var n = 0
        for d in newestFirst {
            if d.steps >= soStepGoal { n += 1 } else { break }
        }
        return n
    }
    private func weekChart(_ list: [SOPedometerDays.Day], shown: Date?) -> some View {
        let peak = Double(max(soStepGoal, list.map(\.steps).max() ?? 0))
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(list) { d in
                let isShown = d.start == shown
                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(d.steps >= soStepGoal ? SO.pedAccent : Color.white.opacity(isShown ? 0.4 : 0.18))
                        .overlay(Capsule().strokeBorder(.white.opacity(isShown ? 0.9 : 0), lineWidth: 1.5))
                        .frame(height: max(4, Double(d.steps) / peak * 110))
                    Text(Self.weekday.string(from: d.start))
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white.opacity(isShown ? 0.95 : 0.4))
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Self.weekday.string(from: d.start)): \(d.steps) steps")
                .envTap { selected = selected == d.start ? nil : d.start }
            }
            if list.isEmpty {
                SOLiveCaption("Loading pedometer history…").frame(maxWidth: .infinity)
            }
        }
    }
}

private struct PedStairmaster: View {
    @ObservedObject var motion: MotionSensorManager
    @StateObject private var days = SOPedometerDays()
    /// Tapping the staircase steps through the periods that have real data.
    @State private var scopeIndex = 0
    var body: some View {
        let scopes = days.floorScopes
        let scope = scopes[scopeIndex % scopes.count]
        let up = days.floorsUp(scope, sinceAppStart: motion.floorsAscended)
        SOVariant(sensor: "STEPS", accent: SO.pedAccent) {
            SOLiveGate(available: CMPedometer.isFloorCountingAvailable(), icon: "figure.stairs",
                       title: "No floor counting", detail: "Floor counting needs the barometer + pedometer, which this device (or the Simulator) doesn't have.",
                       accent: SO.pedAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: scope == .today ? "Stairs · ascended today"
                                  : scope == .week ? "Stairs · ascended last 7 days" : "Stairs · ascended since app start")
                    SOHero(text: "\(up)", size: 140, color: .white)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    SOTextLabel("FLIGHTS")
                        .font(.system(size: 12, weight: .heavy)).tracking(3)
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer().frame(height: 24)
                    stairs(lit: min(10, up)).frame(width: 280, height: 220)
                        // The steps rise to the right, so the top-left corner is free.
                        .overlay(alignment: .topLeading) {
                            if scopes.count > 1 { EnvHint("TAP TO CHANGE PERIOD") }
                        }
                        .envTap { scopeIndex += 1 }
                    SOLiveCaption("One lit step per flight (≈3 m climbed).")
                        .padding(.top, 6)
                    Spacer(minLength: 12)
                }
            }
        }
        .onAppear { days.start() }
        .onDisappear { days.stop() }
    }
    private func stairs(lit: Int) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<10, id: \.self) { i in
                Rectangle()
                    .fill(i < lit ? SO.pedAccent.opacity(0.85 - Double(9 - i) * 0.04) : Color.white.opacity(0.08))
                    .frame(width: 22, height: CGFloat(40 + i * 18))
                    .shadow(color: i < lit ? SO.pedAccent.opacity(0.4) : .clear, radius: 8)
            }
        }
        .accessibilityHidden(true)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 10 — ACTIVITY
// ════════════════════════════════════════════════════════════

private let soNoActivityDetail = "Motion activity isn't available on this device or the Simulator (or Motion & Fitness access is off)."

/// One continuous activity span reconstructed from the system's activity history.
private struct SOActivitySpan: Identifiable {
    var id: Date { start }
    let start: Date
    let end: Date
    let kind: String
    let confidence: Int
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

private enum SOActivityKind {
    static let kinds = ["stationary", "walking", "running", "cycling", "automotive", "unknown"]

    static func primary(_ types: [String]) -> String {
        for k in ["automotive", "cycling", "running", "walking", "stationary"] where types.contains(k) { return k }
        return "unknown"
    }

    static func color(_ k: String) -> Color {
        switch k {
        case "walking": return SO.activityAccent
        case "running": return .orange
        case "cycling": return .yellow
        case "automotive": return .blue
        case "stationary": return .gray
        default: return .white.opacity(0.25)
        }
    }

    static func short(_ k: String) -> String {
        switch k {
        case "walking": return "WALK"
        case "running": return "RUN"
        case "cycling": return "CYCLE"
        case "automotive": return "AUTO"
        case "stationary": return "STAT"
        default: return "UNK"
        }
    }

    static func spans(_ history: [MotionSensorManager.ActivitySegment], now: Date) -> [SOActivitySpan] {
        let asc = history.sorted { $0.startDate < $1.startDate }
        var out: [SOActivitySpan] = []
        for (i, s) in asc.enumerated() {
            let end = i + 1 < asc.count ? asc[i + 1].startDate : now
            guard end > s.startDate else { continue }
            out.append(SOActivitySpan(start: s.startDate, end: end, kind: primary(s.types), confidence: s.confidence))
        }
        return out
    }

    static func duration(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}

struct SOActivity: View {
    let variant: Int
    @EnvironmentObject var motion: MotionSensorManager
    var body: some View {
        switch variant {
        case 0: ActBadge(motion: motion)
        case 1: ActLifeLog(motion: motion)
        default: ActConfidence(motion: motion)
        }
    }
}

private struct ActBadge: View {
    @ObservedObject var motion: MotionSensorManager
    @EnvironmentObject private var locManager: LocalizationManager
    /// Tapping the badge swaps "since HH:mm" for a running time-in-state clock.
    @State private var showElapsed = false
    var body: some View {
        SOVariant(sensor: "ACTIVITY", accent: SO.activityAccent) {
            SOLiveGate(available: motion.isActivityAvailable, icon: "figure.walk.motion",
                       title: "No motion activity", detail: soNoActivityDetail, accent: SO.activityAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Current Activity")
                    Spacer().frame(height: 14)
                    Image(systemName: iconFor(motion.activityState))
                        .font(.system(size: 180, weight: .light))
                        .foregroundStyle(SO.activityAccent)
                        .shadow(color: SO.activityAccent, radius: 24)
                        .accessibilityHidden(true)
                        .envTap { showElapsed.toggle() }
                    Text(localizedActivityState.uppercased())
                        .font(.system(size: 34, weight: .heavy)).tracking(4)
                        .lineLimit(2).minimumScaleFactor(0.5)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.top, 14)
                    Text(confidenceText)
                        .font(.system(size: 11, weight: .heavy)).tracking(3)
                        .foregroundStyle(SO.activityAccent)
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(Capsule().fill(SO.activityAccent.opacity(0.15)))
                        .padding(.top, 6)
                    if let start = motion.activityStartDate {
                        if showElapsed {
                            // Self-updating system timer counting up from the activity's start.
                            Text(start, style: .timer)
                                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.top, 8)
                        } else {
                            SOLiveCaption("Since \(SOLiveFormat.timeHM.string(from: start)) · confidence as reported by Core Motion")
                                .padding(.top, 8)
                        }
                        EnvHint(showElapsed ? "TAP ICON FOR START TIME" : "TAP ICON FOR ELAPSED TIME").padding(.top, 6)
                    }
                    Spacer(minLength: 12)
                }
            }
        }
    }
    private var confidenceText: String {
        motion.activityConfidence < 0
            ? "WAITING FOR FIRST UPDATE"
            : "\(MotionSensorManager.confidenceName(motion.activityConfidence).uppercased()) CONFIDENCE"
    }
    private var localizedActivityState: String {
        motion.activityState
            .split(separator: ", ")
            .map { Translations.get(String($0), language: locManager.currentLanguage) }
            .joined(separator: ", ")
    }

    private func iconFor(_ s: String) -> String {
        switch s.lowercased() {
        case let v where v.contains("walk"):     return "figure.walk"
        case let v where v.contains("run"):      return "figure.run"
        case let v where v.contains("auto"):     return "car.fill"
        case let v where v.contains("cycl"):     return "bicycle"
        case let v where v.contains("station"):  return "figure.stand"
        default: return "questionmark.circle"
        }
    }
}

private struct ActLifeLog: View {
    @ObservedObject var motion: MotionSensorManager
    /// Finger position across the 24 h band (0 = 24 h ago, 1 = now) while scrubbing.
    @State private var scrub: CGFloat?
    var body: some View {
        let now = Date()
        let spans = SOActivityKind.spans(motion.activityHistory, now: now)
        SOVariant(sensor: "ACTIVITY", accent: SO.activityAccent) {
            SOLiveGate(available: motion.isActivityAvailable, icon: "figure.walk.motion",
                       title: "No motion activity", detail: soNoActivityDetail, accent: SO.activityAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Life Log · last 24 h")
                    Spacer().frame(height: 9)
                    // 34 pt band inside a 44 pt touch strip.
                    GeometryReader { geo in
                        dayBand(spans, now: now)
                            .overlay(alignment: .leading) {
                                if let scrub {
                                    Rectangle().fill(.white).frame(width: 2)
                                        .offset(x: geo.size.width * scrub - 1)
                                }
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { g in
                                        if scrub == nil { SOHaptics.tick() }
                                        scrub = min(1, max(0, g.location.x / max(1, geo.size.width)))
                                    }
                                    .onEnded { _ in scrub = nil }
                            )
                    }
                    .frame(height: 44)
                    .soInteractive()   // a drag here scrubs; it never changes screen / sensor
                    .padding(.horizontal, 18)
                    HStack {
                        SOLabel(text: "-24 h", size: 8)
                        Spacer()
                        if let scrub {
                            Text(scrubText(scrub, spans: spans, now: now))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(.white)
                        } else if !spans.isEmpty {
                            EnvHint("DRAG TO SCRUB")
                        }
                        Spacer()
                        SOLabel(text: "now", size: 8)
                    }
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 14)
                    if let err = motion.activityHistoryError {
                        SOLiveCaption("Activity history unavailable: \(err)").padding(.horizontal, 24)
                    } else if spans.isEmpty {
                        SOLiveCaption(motion.isLoadingActivityHistory ? "Loading activity history…" : "No activity recorded in the last 24 h.")
                            .padding(.horizontal, 24)
                    } else {
                        recentList(spans)
                            .padding(.horizontal, 18)
                    }
                    Spacer(minLength: 10)
                    HStack(spacing: 12) {
                        ForEach(["stationary", "walking", "running", "automotive"], id: \.self) { k in
                            legend(SOActivityKind.short(k), SOActivityKind.color(k))
                        }
                    }
                    Spacer().frame(height: 12)
                }
            }
        }
        .onAppear { motion.refreshActivityHistory() }
    }
    /// "HH:mm · WALK · 12m" for the real span under the finger ("—" where history has a gap).
    private func scrubText(_ f: CGFloat, spans: [SOActivitySpan], now: Date) -> String {
        let t = now.addingTimeInterval(-24 * 3600 * (1 - Double(f)))
        let time = SOLiveFormat.timeHM.string(from: t)
        guard let s = spans.last(where: { $0.start <= t && t <= $0.end }) else { return "\(time) · —" }
        return "\(time) · \(SOActivityKind.short(s.kind)) · \(SOActivityKind.duration(s.duration))"
    }
    private func dayBand(_ spans: [SOActivitySpan], now: Date) -> some View {
        Canvas { ctx, size in
            let start = now.addingTimeInterval(-24 * 3600)
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6),
                     with: .color(.white.opacity(0.05)))
            for s in spans where s.end > start {
                let a = max(0, s.start.timeIntervalSince(start)) / (24 * 3600)
                let b = min(1, s.end.timeIntervalSince(start) / (24 * 3600))
                guard b > a else { continue }
                let rect = CGRect(x: size.width * a, y: 0, width: max(1, size.width * (b - a)), height: size.height)
                ctx.fill(Path(rect), with: .color(SOActivityKind.color(s.kind)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
    private func recentList(_ spans: [SOActivitySpan]) -> some View {
        VStack(spacing: 6) {
            ForEach(Array(spans.suffix(8).reversed())) { s in
                HStack(spacing: 10) {
                    Text(SOLiveFormat.timeHM.string(from: s.start))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                    Capsule().fill(SOActivityKind.color(s.kind)).frame(width: 18, height: 6)
                    Text(SOActivityKind.short(s.kind))
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(SOActivityKind.color(s.kind))
                    Spacer()
                    Text(SOActivityKind.duration(s.duration))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                }
            }
        }
    }
    private func legend(_ l: String, _ c: Color) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(c).frame(width: 12, height: 4)
            Text(l).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white.opacity(0.6))
        }
    }
}

private struct ActConfidence: View {
    @ObservedObject var motion: MotionSensorManager
    /// Tapping the bars swaps each share (%) for the time it stands for.
    @State private var showDuration = false
    var body: some View {
        let spans = SOActivityKind.spans(motion.activityHistory, now: Date())
        let total = spans.reduce(0) { $0 + $1.duration }
        let seconds: [String: Double] = Dictionary(grouping: spans, by: \.kind)
            .mapValues { $0.reduce(0) { $0 + $1.duration } }
        let share: [String: Double] = seconds.mapValues { $0 / max(1, total) }
        SOVariant(sensor: "ACTIVITY", accent: SO.activityAccent) {
            SOLiveGate(available: motion.isActivityAvailable, icon: "figure.walk.motion",
                       title: "No motion activity", detail: soNoActivityDetail, accent: SO.activityAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Time Share · last 24 h")
                    Spacer().frame(height: 20)
                    VStack(spacing: 16) {
                        ForEach(["stationary", "walking", "running", "cycling", "automotive"], id: \.self) { k in
                            confBar(SOActivityKind.short(k), share[k] ?? 0,
                                    text: showDuration ? SOActivityKind.duration(seconds[k] ?? 0)
                                                       : "\(Int(((share[k] ?? 0) * 100).rounded()))%",
                                    color: SOActivityKind.color(k),
                                    accent: k == SOActivityKind.primary(currentTypes))
                        }
                    }
                    .padding(.horizontal, 18)
                    .envTap { showDuration.toggle() }
                    EnvHint(showDuration ? "TAP FOR PERCENT" : "TAP FOR DURATIONS").padding(.top, 10)
                    SOLiveCaption(spans.isEmpty
                                  ? (motion.isLoadingActivityHistory ? "Loading activity history…" : "No activity history yet.")
                                  : "Share of the \(SOActivityKind.duration(total)) covered by Core Motion's history. iOS reports one confidence level, not per-class probabilities.")
                        .padding(.horizontal, 24).padding(.top, 12)
                    Spacer(minLength: 12)
                    SOFormattedText("NOW %@ · CONFIDENCE %@", SOActivityKind.short(SOActivityKind.primary(currentTypes)), MotionSensorManager.confidenceName(motion.activityConfidence).uppercased())
                        .font(.system(size: 13, weight: .heavy)).tracking(3)
                        .foregroundStyle(SO.activityAccent)
                    Spacer().frame(height: 12)
                }
            }
        }
        .onAppear { motion.refreshActivityHistory() }
    }
    private var currentTypes: [String] {
        var t: [String] = []
        if motion.isStationary { t.append("stationary") }
        if motion.isWalking { t.append("walking") }
        if motion.isRunning { t.append("running") }
        if motion.isCycling { t.append("cycling") }
        if motion.isAutomotive { t.append("automotive") }
        return t
    }
    private func confBar(_ l: String, _ v: Double, text: String, color: Color, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(l).font(.system(size: 11, weight: .heavy)).tracking(1)
                    .foregroundStyle(color)
                Spacer()
                Text(text)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.06))
                    RoundedRectangle(cornerRadius: 4).fill(color)
                        .frame(width: geo.size.width * v)
                        .shadow(color: accent ? color : .clear, radius: 8)
                }
            }
            .frame(height: 12)
        }
        .accessibilityElement(children: .combine)
    }
}
