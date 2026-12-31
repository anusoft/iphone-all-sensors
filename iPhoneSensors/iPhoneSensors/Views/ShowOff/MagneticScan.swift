import CoreMotion
import SwiftUI
import simd

/// A short baseline window rejects spikes and reports typical sample-to-sample
/// variation. Its vector can hold XYZ, or a field magnitude along the first axis.
struct MagneticBaselineWindow {
    struct Baseline {
        let value: SIMD3<Double>
        let noise: Double
    }

    private var samples: [(time: TimeInterval, field: SIMD3<Double>)] = []

    mutating func add(_ field: SIMD3<Double>, at time: TimeInterval) -> Baseline? {
        guard time.isFinite, simd_length_squared(field).isFinite,
              samples.last.map({ $0.time < time }) ?? true else { return nil }
        samples.removeAll { time - $0.time > 2.4 }
        samples.append((time, field))
        if samples.count > 16 { samples.removeFirst() }
        guard let first = samples.first, samples.count >= 5, time - first.time >= 0.55 else { return nil }
        let fields = samples.map(\.field)
        let center = Self.median(fields)
        let errors = fields.map { simd_distance($0, center) }.sorted()
        let noise = errors[errors.count / 2]
        // A single spike cannot set the baseline. Sustained drift keeps zeroing open.
        guard errors[(errors.count - 1) * 3 / 4] <= 2.0 else { return nil }
        return Baseline(value: center, noise: noise)
    }

    static func median(_ fields: [SIMD3<Double>]) -> SIMD3<Double> {
        func middle(_ axis: Int) -> Double {
            let sorted = fields.map { $0[axis] }.sorted()
            let half = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[half - 1] + sorted[half]) / 2 : sorted[half]
        }
        return [middle(0), middle(1), middle(2)]
    }
}

/// Tracks small orientation changes without a compass heading. A nearby
/// magnet can disturb a magnetic-north attitude even while the phone is still.
struct MagneticInertialPose {
    struct Pose {
        let gravity: SIMD3<Double>
        let turn: Double

        func angle(from other: Self) -> Double {
            let tilt = acos(min(1, max(-1, simd_dot(gravity, other.gravity))))
            let twist = turn - other.turn
            return hypot(tilt, atan2(sin(twist), cos(twist)))
        }
    }

    private var last: (time: TimeInterval, rate: Double)?
    private var turn = 0.0

    mutating func update(time: TimeInterval, gravity: SIMD3<Double>, rate: SIMD3<Double>) -> Pose? {
        let strength = simd_length(gravity)
        guard time.isFinite, strength.isFinite, strength > 0.5, simd_length_squared(rate).isFinite else { return nil }
        let down = gravity / strength
        let aroundGravity = simd_dot(down, rate)
        let speed = abs(aroundGravity) < 0.008 ? 0 : aroundGravity
        if let last {
            let elapsed = time - last.time
            guard (0...0.6).contains(elapsed) else { return nil }
            turn += elapsed * (speed + last.rate) * 0.5
        }
        last = (time, speed)
        return Pose(gravity: down, turn: turn)
    }
}

struct MagneticCloseDetector {
    private static let poseLimit = 2.0 * Double.pi / 180

    enum State: Equatable {
        case idle, zeroing, waiting, changedAngle, rezero
        case reading(delta: Double, peak: Double, threshold: Double)
    }

    private(set) var started = false
    private var window = MagneticBaselineWindow()
    private var baseline: MagneticBaselineWindow.Baseline?
    private var orientation: MagneticInertialPose.Pose?
    private var lastTime = -Double.infinity
    private var recent: [SIMD3<Double>] = []
    private var peak = 0.0

    mutating func zero() {
        self = Self()
        started = true
    }

    mutating func sample(_ raw: SIMD3<Double>, measured: TimeInterval,
                         pose: MagneticInertialPose.Pose, angularSpeed: Double) -> State? {
        guard started, measured > lastTime, measured.isFinite, simd_length_squared(raw).isFinite,
              simd_length_squared(raw) > 0 else { return nil }
        let gap = measured - lastTime
        lastTime = measured
        if orientation == nil { orientation = pose }
        guard let orientation else { return nil }
        let angularError = pose.angle(from: orientation)
        guard angularError <= Self.poseLimit, angularSpeed.isFinite, abs(angularSpeed) < 0.18 else {
            recent.removeAll()
            if baseline == nil {
                window = MagneticBaselineWindow()
                self.orientation = nil
            }
            return baseline == nil ? .zeroing : .changedAngle
        }

        if baseline == nil {
            baseline = window.add(raw, at: measured)
            if baseline == nil { return .zeroing }
        }

        guard let baseline else { return .zeroing }
        if gap > 0.6 { recent.removeAll() }
        recent.append(raw)
        if recent.count > 3 { recent.removeFirst() }
        guard recent.count == 3 else { return .waiting }
        let delta = simd_distance(MagneticBaselineWindow.median(recent), baseline.value)
        // Account for both the observed noise and slight rotation of the ambient field.
        let threshold = max(1.0, 3 * baseline.noise, 0.9 + simd_length(baseline.value) * angularError)
        if delta >= threshold { peak = max(peak, delta) }
        return .reading(delta: delta, peak: peak, threshold: threshold)
    }

    mutating func suspend() {
        recent.removeAll()
        if baseline == nil {
            window = MagneticBaselineWindow()
            orientation = nil
        }
    }
}

struct MagneticCloseScan: View {
    @ObservedObject var motion: MotionSensorManager
    @Environment(\.scenePhase) private var phase
    @Environment(\.stopShowOffPlayback) private var stopPlayback
    @State private var detector = MagneticCloseDetector()
    @State private var tracker = MagneticInertialPose()
    @State private var lastRaw = -Double.infinity
    @State private var offset: Double?
    @State private var reading: MagneticCloseDetector.State = .idle

    var body: some View {
        ViewThatFits(in: .vertical) {
            meter
            ScrollView { meter }.scrollBounceBehavior(.basedOnSize).soInteractive()
        }
        .task(id: phase) {
            guard phase == .active else {
                if detector.started { invalidateBaseline() }
                return
            }
            while !Task.isCancelled {
                update()
                do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
            }
        }
    }

    private var meter: some View {
        VStack(spacing: 12) {
            Text(L("Close Scan")).font(.title2.bold())
            if motion.isMagnetometerAvailable && motion.isDeviceMotionAvailable && !DemoSensorFeed.isEnabled {
                let details = meterDetails
                MagneticTelemetry(motion: motion, offset: offset)
                VStack(spacing: 3) {
                    Text(details.value).font(.system(.largeTitle, design: .monospaced).weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .foregroundStyle(details.signal ? Color.mint : .white)
                        .accessibilityIdentifier("magnetic.close.value")
                    Text(details.status).font(.subheadline.weight(.medium))
                    if let peak = details.peak { Text(peak).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.72)) }
                }
                Text(L("Zero away from the object. Keep the same angle and sweep slowly within a few centimeters."))
                    .font(.footnote)
                Button(reading == .idle ? L("Zero away") : L("Re-zero")) {
                    stopPlayback()
                    lastRaw = ProcessInfo.processInfo.systemUptime
                    detector.zero()
                    tracker = MagneticInertialPose()
                    reading = .zeroing
                }
                .buttonStyle(.borderedProminent).tint(SO.magAccent)
                .soControl()
                .accessibilityIdentifier("magnetic.close.zero")
            } else {
                Text(L("A live magnetometer and device motion are required.")).font(.subheadline)
            }
            Text(L("Works with objects that measurably change the magnetic field, such as magnets and some steel objects."))
                .font(.footnote).foregroundStyle(.white.opacity(0.72))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 425)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 6)
        .foregroundStyle(.white)
    }

    private var meterDetails: (value: String, status: String, peak: String?, signal: Bool) {
        switch reading {
        case .idle: ("—", L("Set a background reading"), nil, false)
        case .zeroing: ("—", L("Hold still to set the baseline"), nil, false)
        case .waiting: ("—", L("Waiting for a stable reading"), nil, false)
        case .changedAngle: ("—", L("Return to the angle used to zero"), nil, false)
        case .rezero: ("—", L("Motion tracking paused · Re-zero to scan"), nil, false)
        case .reading(let delta, let peak, let threshold):
            ("Δ " + SOU.text(Double(delta), .field, delta: true), delta >= threshold ? L("Field change") : L("Near baseline"),
             L("Peak \(SOU.text(Double(peak), .field, delta: true)) · Threshold \(SOU.text(Double(threshold), .field, delta: true))"),
             delta >= threshold)
        }
    }

    private func update() {
        let now = ProcessInfo.processInfo.systemUptime
        let timing = motion.magneticTiming
        guard timing.fresh(at: now) else {
            offset = nil
            if detector.started {
                detector.suspend()
                reading = .waiting
            }
            return
        }
        for raw in motion.magneticHistory.samples where raw.time > lastRaw {
            guard now - raw.time <= timing.timeout else { continue }
            if now - raw.time < 0.12, (motion.motionHistory.samples.last?.time ?? 0) < raw.time { break }
            lastRaw = raw.time
            guard let matched = motion.motionHistory.nearest(to: raw.time, tolerance: 0.12) else {
                offset = nil
                if detector.started {
                    detector.suspend()
                    reading = .waiting
                }
                continue
            }
            offset = abs(matched.time - raw.time)
            if detector.started { consume(raw.value, live: matched.value) }
        }
    }

    private func consume(_ raw: CMMagnetometerData, live: CMDeviceMotion) {
        let field = raw.magneticField
        let g = live.gravity
        let rate = live.rotationRate
        let rotation = SIMD3(rate.x, rate.y, rate.z)
        guard let pose = tracker.update(time: live.timestamp, gravity: [g.x, g.y, g.z], rate: rotation) else {
            invalidateBaseline()
            return
        }
        if let value = detector.sample([field.x, field.y, field.z], measured: raw.timestamp, pose: pose,
                                       angularSpeed: simd_length(rotation)),
           value != reading {
            reading = value
        }
    }

    private func invalidateBaseline() {
        detector = MagneticCloseDetector()
        tracker = MagneticInertialPose()
        reading = .rezero
    }
}

/// Core Motion and ARKit timestamp samples in seconds since boot. Keep a short
/// history so delayed callbacks can still be paired with the pose at capture.
struct MagneticHistory<Value> {
    private(set) var samples: [(time: Double, value: Value)] = []

    mutating func append(_ value: Value, at time: Double) {
        guard time.isFinite, time > (samples.last?.time ?? -.infinity) else { return }
        samples.append((time, value))
        while samples.count > 64 || time - samples[0].time > 1.5 { samples.removeFirst() }
    }

    func nearest(to time: Double, tolerance: Double) -> (time: Double, value: Value)? {
        guard let closest = samples.min(by: { abs($0.time - time) < abs($1.time - time) }),
              abs(closest.time - time) <= tolerance else { return nil }
        return closest
    }
}

struct MagneticTiming: Equatable {
    let timestamp: Double?
    let interval: Double?
    let delay: Double?

    init<T>(_ history: MagneticHistory<T>, received: Double?) {
        let samples = history.samples
        timestamp = samples.last?.time
        if let last = samples.last, samples.count > 1 {
            interval = last.time - samples[samples.count - 2].time
        } else { interval = nil }
        if let received, let timestamp { delay = max(0, received - timestamp) }
        else { delay = nil }
    }

    var timeout: Double { min(1.5, max(0.65, (interval ?? 0) * 2.5)) }

    func fresh(at now: Double) -> Bool {
        guard let timestamp else { return false }
        return (0...timeout).contains(now - timestamp)
    }

    func tooFast(distance: Float, elapsed: Double) -> Bool {
        guard elapsed > 0 else { return false }
        // Limit travel to roughly one trail spacing per magnetic sample.
        return Double(distance) / elapsed > min(0.2, 0.025 / max(0.05, interval ?? elapsed))
    }
}

struct MagneticTelemetry: View {
    let motion: MotionSensorManager
    let offset: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let timing = motion.magneticTiming
            let now = ProcessInfo.processInfo.systemUptime
            let age = timing.timestamp.map { max(0, now - $0) }
            let fresh = timing.fresh(at: now)
            VStack(spacing: 2) {
                HStack {
                    Text(rawLevel(fresh: fresh)).fontWeight(.bold).foregroundStyle(.mint)
                    Spacer()
                    if fresh, let gap = timing.interval, gap > 0 {
                        Text(LF("%.1f Hz · %.0f ms apart", 1 / gap, gap * 1000))
                    } else {
                        Text(fresh ? L("Measuring rate…") : L("Waiting for magnetometer"))
                    }
                }
                HStack {
                    Text(L("Delay \(milliseconds(timing.delay))"))
                    Spacer()
                    Text(L("Age \(milliseconds(age))"))
                    Spacer()
                    Text(L("Sync \(milliseconds(fresh ? offset : nil))"))
                }
            }
            .font(.caption.monospacedDigit()).foregroundStyle(fresh ? Color.white : .orange)
            .lineLimit(1).minimumScaleFactor(0.65)
        }
    }

    private func rawLevel(fresh: Bool) -> String {
        guard fresh, let b = motion.magneticHistory.samples.last?.value.magneticField else { return L("Raw —") }
        let level = simd_length(SIMD3(b.x, b.y, b.z))
        return level.isFinite && level > 0 ? L("Raw \(SOU.text(Double(level), .field))") : L("Raw —")
    }

    private func milliseconds(_ seconds: Double?) -> String {
        seconds.map { String(format: "%.0f ms", $0 * 1000) } ?? "—"
    }
}
