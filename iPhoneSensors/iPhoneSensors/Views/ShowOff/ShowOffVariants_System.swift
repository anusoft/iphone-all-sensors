import SwiftUI
import Combine
import Darwin

// ════════════════════════════════════════════════════════════
// System Show-Off variants — real UIDevice / ProcessInfo / Mach data only.
// Rates, peaks and histories are accumulated while Show-Off is open and
// labelled "session"; anything iOS doesn't expose is shown as "—".
// ════════════════════════════════════════════════════════════

// MARK: - Session logs (shared across variant switches)

/// Battery level/state changes observed since Battery Show-Off was first opened.
@MainActor
private final class SOBatteryLog: ObservableObject {
    static let shared = SOBatteryLog()
    struct Sample { let t: Date; let level: Double; let state: UIDevice.BatteryState }
    @Published private(set) var samples: [Sample] = []
    private var cancellables = Set<AnyCancellable>()
    private(set) var startedAt: Date?

    func start(_ sys: SystemSensorManager) {
        guard startedAt == nil else { return }
        startedAt = Date()
        sys.$batteryLevel.combineLatest(sys.$batteryState)
            .receive(on: RunLoop.main)
            .sink { [weak self] level, state in self?.record(Double(level), state) }
            .store(in: &cancellables)
    }

    private func record(_ level: Double, _ state: UIDevice.BatteryState) {
        guard level >= 0, state != .unknown else { return }
        if let last = samples.last, last.level == level, last.state == state { return }
        samples.append(Sample(t: Date(), level: level, state: state))
        if samples.count > 500 { samples.removeFirst(samples.count - 500) }
    }

    /// %/h between the first and last level change seen in the current state
    /// (needs two steps so the start isn't mid-percent). nil until then.
    var ratePercentPerHour: Double? {
        guard let last = samples.last else { return nil }
        let segment = Array(samples.reversed().prefix { $0.state == last.state }.reversed())
        guard segment.count >= 3 else { return nil }
        let a = segment[1], b = segment[segment.count - 1]
        let dt = b.t.timeIntervalSince(a.t)
        guard dt > 30 else { return nil }
        return (b.level - a.level) * 100 / (dt / 3600)
    }
}

/// iOS memory-pressure events (DispatchSource) seen this session.
@MainActor
private final class SOMemoryPressureLog: ObservableObject {
    static let shared = SOMemoryPressureLog()
    enum Level: String { case normal = "NORMAL", warning = "WARNING", critical = "CRITICAL" }
    @Published private(set) var level: Level = .normal
    @Published private(set) var warnings = 0
    @Published private(set) var criticals = 0
    @Published private(set) var appWarnings = 0
    private var source: DispatchSourceMemoryPressure?
    private var observer: NSObjectProtocol?

    func start() {
        guard source == nil else { return }
        let s = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        s.setEventHandler { [weak self, weak s] in
            guard let ev = s?.data else { return }
            Task { @MainActor in
                guard let self else { return }
                if ev.contains(.critical) { self.level = .critical; self.criticals += 1 }
                else if ev.contains(.warning) { self.level = .warning; self.warnings += 1 }
                else if ev.contains(.normal) { self.level = .normal }
            }
        }
        s.resume()
        source = s
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appWarnings += 1 }
        }
    }
}

private enum SOCPUTopology {
    static func sysctlInt(_ name: String) -> Int? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : nil
    }
    /// Performance / efficiency logical CPU counts (Apple silicon perflevels), if exposed.
    static let levels: (perf: Int, eff: Int)? = {
        guard let n = sysctlInt("hw.nperflevels"), n >= 2,
              let p = sysctlInt("hw.perflevel0.logicalcpu"),
              let e = sysctlInt("hw.perflevel1.logicalcpu") else { return nil }
        return (p, e)
    }()
}

private func soBytes(_ b: Int64?) -> String {
    SOU.bytes(b)
}
private func soMem(_ b: UInt64?) -> String {
    SOU.bytes(b, binary: true)
}

// MARK: - Touch helpers (private to the System variants)

private let soSysClock: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
}()

/// One-line "what can I touch here" hint.
private struct SOSysHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "hand.tap.fill")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white.opacity(0.35))
                .accessibilityHidden(true)
            SOLabel(text: text, size: 8, opacity: 0.45)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// Fixed-height line under a chart: the scrubbed sample while a finger is on the
/// chart, the hint otherwise (so the layout never jumps).
private struct SOSysReadout: View {
    let hint: String
    let value: String?
    let accent: Color
    var body: some View {
        ZStack {
            if let value {
                Text(SOText.shown(value))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1).minimumScaleFactor(0.7)
            } else {
                SOSysHint(hint)
            }
        }
        .frame(height: 16)
    }
}

/// Transparent scrub layer for a chart. Reports the touched step (0..<steps)
/// while a finger is down and nil as soon as it lifts or the gesture is
/// cancelled. The host marks the same frame `.soInteractive()` so the drag is
/// never read as a navigation swipe.
private struct SOSysScrubber: View {
    let steps: Int
    @Binding var index: Int?
    let accent: Color
    @GestureState private var touchX: CGFloat?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                if let i = index, steps >= 2 {
                    Rectangle()
                        .fill(accent)
                        .frame(width: 1.5, height: geo.size.height)
                        .shadow(color: accent, radius: 4)
                        .offset(x: geo.size.width * CGFloat(i) / CGFloat(steps - 1) - 0.75)
                        .allowsHitTesting(false)
                }
            }
            .gesture(DragGesture(minimumDistance: 0).updating($touchX) { v, state, _ in
                state = v.location.x
            })
            .onChange(of: touchX) { _, x in
                guard steps >= 2 else { index = nil; return }
                let new = x.map { px -> Int in
                    let f = min(1, max(0, px / max(1, geo.size.width)))
                    return Int((f * CGFloat(steps - 1)).rounded())
                }
                guard new != index else { return }
                index = new
                if new != nil { SOHaptics.tick() }
            }
        }
    }
}

/// Ticker bar whose tiles can be tapped (same look as `SOTickerBar`; tappable
/// tiles carry an accent underline).
private struct SOSysTicker: View {
    struct Item {
        let label: String
        let value: String
        var accent = false
        var action: (() -> Void)? = nil
    }
    let accent: Color
    let items: [Item]

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if let action = item.action {
                    cell(item, tappable: true).soTappable(haptic: false) {
                        SOHaptics.thud()
                        action()
                    }
                } else {
                    cell(item, tappable: false)
                }
            }
        }
        .background(.white.opacity(0.06))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func cell(_ item: Item, tappable: Bool) -> some View {
        VStack(spacing: 4) {
            SOLabel(text: item.label, size: 8.5)
            Text(SOText.shown(item.value))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(item.accent ? accent : .white)
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.4))
        .overlay(alignment: .bottom) {
            if tappable { Rectangle().fill(accent.opacity(0.7)).frame(height: 2) }
        }
        .contentShape(Rectangle())
    }
}

/// ≥44 pt capsule button with press feedback.
private struct SOSysButton: View {
    let title: String
    let icon: String
    let accent: Color
    var active = false
    let action: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold))
            SOLabel(text: title, size: 11, opacity: 1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .background(Capsule().fill(active ? accent.opacity(0.45) : Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(accent.opacity(0.6), lineWidth: 0.5))
        .contentShape(Capsule())
        .soTappable(action: action)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 11 — BATTERY
// ════════════════════════════════════════════════════════════

struct SOBattery: View {
    let variant: Int
    @EnvironmentObject var sys: SystemSensorManager
    var body: some View {
        Group {
            switch variant {
            case 0: BatLiquid(sys: sys)
            case 1: BatRuntime(sys: sys)
            default: BatCharging(sys: sys)
            }
        }
        .onAppear { SOBatteryLog.shared.start(sys) }
    }
}

private extension SystemSensorManager {
    /// nil when iOS reports -1 (Simulator / monitoring off).
    var soBatteryLevel: Double? { batteryLevel < 0 ? nil : Double(batteryLevel) }
    var soBatteryPercent: String { soBatteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }
    var soBatteryStateText: String {
        switch batteryState {
        case .charging:  return "CHARGING"
        case .full:      return "FULL"
        case .unplugged: return "ON BATTERY"
        default:         return "UNKNOWN"
        }
    }
}

private let soNoBatteryCaption = "iOS reports the battery level as unknown here (Simulator, or battery monitoring unavailable)."

private struct BatLiquid: View {
    @ObservedObject var sys: SystemSensorManager
    @ObservedObject private var log = SOBatteryLog.shared
    /// false = current level, true = change since Battery Show-Off opened.
    @State private var showChange = false
    var body: some View {
        let level = sys.soBatteryLevel
        let first = log.samples.first
        SOVariant(sensor: "BATTERY", accent: SO.battAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Charge · Liquid")
                Spacer().frame(height: 14)
                liquid(level: level ?? 0).frame(width: 170, height: 340)
                    .contentShape(Rectangle())
                    .soTappable { showChange.toggle() }
                    .soModeFeedback(showChange ? "Session change" : "Battery level")
                    .accessibilityLabel(L("Battery"))
                    .accessibilityHint(L("Switches between level and session change"))
                Spacer().frame(height: 16)
                if let level {
                    (Text(showChange
                          ? (first.map { String(format: "%+d", Int(((level - $0.level) * 100).rounded())) } ?? "—")
                          : "\(Int((level * 100).rounded()))")
                        .font(.system(size: 80, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    + Text("%")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5)))
                        .monospacedDigit()
                    if showChange {
                        SOFormattedLabel(format: "CHANGE SINCE %@",
                                         value: first.map { SOLiveFormat.timeHM.string(from: $0.t) } ?? "—", size: 9)
                    } else {
                        SOLabel(text: SOText.shown(sys.soBatteryStateText) + (sys.isLowPowerModeEnabled ? " · " + L("LOW POWER") : ""), size: 9)
                    }
                    SOSysHint(showChange ? "Tap the battery · level" : "Tap the battery · session change")
                        .padding(.top, 6)
                } else {
                    Text("—")
                        .font(.system(size: 80, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                    SOLiveCaption(soNoBatteryCaption).padding(.horizontal, 24)
                }
                Spacer(minLength: 12)
            }
        }
    }
    private func liquid(level: Double) -> some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 34)
                .strokeBorder(.white.opacity(0.2), lineWidth: 2)
            RoundedRectangle(cornerRadius: 34)
                .fill(.white.opacity(0.04))
            RoundedRectangle(cornerRadius: 6)
                .fill(.white.opacity(0.15))
                .frame(width: 76, height: 16)
                .offset(y: -168)
            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(LinearGradient(colors: [SO.battAccent, SO.battAccent.opacity(0.7)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(height: 320 * level)
                    .clipShape(RoundedRectangle(cornerRadius: 30))
                    .padding(.horizontal, 8)
                    .shadow(color: SO.battAccent.opacity(0.5), radius: 18)
                // Slosh on the liquid surface (decorative; height = real level)
                if level > 0 {
                    SOTick(speed: 0.5) { t in
                        HStack(spacing: 0) {
                            ForEach(0..<6, id: \.self) { i in
                                Circle()
                                    .fill(SO.battAccent.opacity(0.3))
                                    .frame(width: 18, height: 18)
                                    .offset(y: sin(t + Double(i) * 0.7) * 4)
                            }
                        }
                        .offset(y: -320 * level + 6)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct BatRuntime: View {
    @ObservedObject var sys: SystemSensorManager
    @ObservedObject private var log = SOBatteryLog.shared
    @State private var scrub: Int?
    var body: some View {
        let level = sys.soBatteryLevel
        let rate = log.ratePercentPerHour
        let samples = log.samples
        let picked: String? = scrub.flatMap { i in
            guard samples.indices.contains(i) else { return nil }
            let s = samples[i]
            let state = SystemSensorManager.batteryStateName(s.state).uppercased()
            return "\(soSysClock.string(from: s.t)) · \(Int((s.level * 100).rounded()))% · \(state)"
        }
        let hours: Double? = {
            guard let level, let rate, rate < -0.1, sys.batteryState == .unplugged else { return nil }
            return level * 100 / -rate
        }()
        SOVariant(sensor: "BATTERY", accent: SO.battAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Estimated Runtime")
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    if let hours {
                        SOHero(text: "\(Int(hours))h", size: 120, color: .white)
                        Text(String(format: "%02dm", Int((hours - Double(Int(hours))) * 60)))
                            .font(.system(size: 40, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.5))
                    } else {
                        SOHero(text: "—", size: 120, color: .white.opacity(0.5))
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.5)
                Text(SOText.shown(hours != nil ? "REMAINING · ESTIMATE" : runtimeStatus(level: level)))
                    .font(.system(size: 12, weight: .heavy)).tracking(ScreenText.spacing(2))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 4).padding(.horizontal, 24)
                Spacer().frame(height: 22)
                SOLabel(text: "LEVEL · since Battery Show-Off opened", size: 9).padding(.horizontal, 18)
                SOLiveChart(values: samples.map { $0.level * 100 }, accent: SO.battAccent, minSpan: 4,
                            placeholder: "Waiting for the level to change…")
                    .frame(height: 100)
                    .overlay(SOSysScrubber(steps: samples.count, index: $scrub, accent: .white))
                    .soInteractive()
                    .padding(.horizontal, 18).padding(.top, 8)
                SOSysReadout(hint: "Drag across the chart to read a sample", value: picked, accent: SO.battAccent)
                SOLiveCaption("Estimate = level ÷ drain rate measured between battery-level changes this session. iOS has no battery-runtime API.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.battAccent, items: [
                    .init(label: L("LEVEL", meaning: "battery"), value: sys.soBatteryPercent),
                    .init(label: L("RATE", meaning: "battery change"), value: SOLiveFormat.opt(rate, "%+.1f%%/h"), accent: true),
                    .init(label: "STATE", value: sys.soBatteryStateText),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
    }
    private func runtimeStatus(level: Double?) -> String {
        if level == nil { return "BATTERY LEVEL UNKNOWN" }
        switch sys.batteryState {
        case .charging, .full: return "PLUGGED IN — UNPLUG TO MEASURE DRAIN"
        default: return "MEASURING — NEEDS TWO LEVEL CHANGES"
        }
    }
}

private struct BatCharging: View {
    @ObservedObject var sys: SystemSensorManager
    @ObservedObject private var log = SOBatteryLog.shared
    /// false = bolt, true = real level in the centre of the circuit.
    @State private var showLevel = false
    var body: some View {
        let charging = sys.batteryState == .charging
        let rate = log.ratePercentPerHour
        let toFull: String = {
            guard charging, let level = sys.soBatteryLevel, let rate, rate > 0.1 else { return "—" }
            let h = (100 - level * 100) / rate
            return String(format: "~%dh %02dm", Int(h), Int((h - Double(Int(h))) * 60))
        }()
        SOVariant(sensor: "BATTERY", accent: SO.battAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.02, green: 0.10, blue: 0.04),
                                    Color(red: 0.0, green: 0.04, blue: 0.02)],
                           startPoint: .top, endPoint: .bottom))) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Power Flow · Circuit")
                Spacer().frame(height: 24)
                Group {
                    if charging {
                        SOTick { t in circuit(t: t, live: true) }
                    } else {
                        circuit(t: 0, live: false)
                    }
                }
                .frame(width: 300, height: 300)
                .contentShape(Circle())
                .soTappable { showLevel.toggle() }
                .accessibilityLabel(L("Power flow"))
                .accessibilityHint(L("Switches the centre between the bolt and the battery level"))
                SOSysHint(showLevel ? "Tap the circuit · bolt" : "Tap the circuit · level")
                Spacer().frame(height: 10)
                Text(SOText.shown(charging ? "⚡ CHARGING" : sys.soBatteryStateText))
                    .font(.system(size: 22, weight: .heavy)).tracking(ScreenText.spacing(2))
                    .foregroundStyle(charging || sys.batteryState == .full ? SO.battAccent : .white.opacity(0.6))
                    .shadow(color: charging ? SO.battAccent : .clear, radius: 12)
                SOLiveCaption("iOS doesn't expose charger wattage or charge current. Time to full is estimated from the % gained this session.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.battAccent, items: [
                    .init(label: L("LEVEL", meaning: "battery"), value: sys.soBatteryPercent),
                    .init(label: "TO FULL", value: toFull),
                    .init(label: "INPUT",   value: "—", accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
    }
    private func circuit(t: Double, live: Bool) -> some View {
        ZStack {
            ForEach(0..<6, id: \.self) { i in
                let r = 55.0 + Double(i) * 24
                Circle()
                    .strokeBorder(SO.battAccent.opacity(live ? 0.3 : 0.12), style: .init(lineWidth: 1, dash: [3, 6]))
                    .frame(width: r * 2, height: r * 2)
                    .rotationEffect(.degrees(t * (10 + Double(i) * 5)))
            }
            if live {
                ForEach(0..<10, id: \.self) { i in
                    let phase = Double(i) * 0.6 + t * 1.2
                    Circle()
                        .fill(SO.battAccent)
                        .frame(width: 6, height: 6)
                        .shadow(color: SO.battAccent, radius: 8)
                        .offset(x: CGFloat(95 * cos(phase)), y: CGFloat(95 * sin(phase)))
                }
            }
            if showLevel {
                VStack(spacing: 2) {
                    Text(sys.soBatteryPercent)
                        .font(.system(size: 60, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(live ? SO.battAccent : .white.opacity(0.75))
                        .shadow(color: live ? SO.battAccent : .clear, radius: 14)
                    if let level = sys.soBatteryLevel, let first = log.samples.first {
                        SOFormattedLabel(format: "%@ since %@", values: [
                            String(format: "%+d%%", Int(((level - first.level) * 100).rounded())),
                            SOLiveFormat.timeHM.string(from: first.t),
                        ], size: 9)
                    }
                }
            } else {
                Image(systemName: live ? "bolt.fill" : "bolt.slash")
                    .font(.system(size: 76, weight: .black))
                    .foregroundStyle(live ? SO.battAccent : .white.opacity(0.3))
                    .shadow(color: live ? SO.battAccent : .clear, radius: 18)
            }
        }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 12 — THERMAL
// ════════════════════════════════════════════════════════════

struct SOThermal: View {
    let variant: Int
    @EnvironmentObject var sys: SystemSensorManager
    var body: some View {
        switch variant {
        case 0: ThermThermometer(sys: sys)
        case 1: ThermRadiator(sys: sys)
        default: ThermCooling(sys: sys)
        }
    }
}

private func soThermalText(_ s: ProcessInfo.ThermalState) -> String {
    switch s {
    case .nominal:  return "NOMINAL"
    case .fair:     return "FAIR"
    case .serious:  return "SERIOUS"
    case .critical: return "CRITICAL"
    @unknown default: return "—"
    }
}

private func soThermalRank(_ s: String) -> Int {
    switch s {
    case "fair": return 1
    case "serious": return 2
    case "critical": return 3
    default: return 0
    }
}

private struct ThermThermometer: View {
    @ObservedObject var sys: SystemSensorManager
    /// Names the four bands next to the scale.
    @State private var showBands = false
    var body: some View {
        let level = thermalLevel(sys.thermalState)
        SOVariant(sensor: "THERMAL", accent: SO.thermAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Thermal · State")
                Spacer().frame(height: 18)
                thermometer(level: level).frame(width: 100, height: 340)
                    .contentShape(Rectangle())
                    .soTappable { withAnimation(.easeOut(duration: 0.2)) { showBands.toggle() } }
                    .accessibilityLabel(L("Thermometer"))
                    .accessibilityHint(L("Shows or hides the thermal band names"))
                    .overlay(alignment: .topLeading) {
                        if showBands { bandLabels.offset(x: 136).transition(.opacity) }
                    }
                Spacer().frame(height: 14)
                Text(SOText.shown(soThermalText(sys.thermalState)))
                    .font(.system(size: 36, weight: .heavy)).tracking(ScreenText.spacing(3))
                    .foregroundStyle(SO.thermAccent)
                    .shadow(color: SO.thermAccent, radius: 12)
                SOTextLabel("ILLUSTRATIVE · iOS does not expose absolute °C")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 4)
                Group {
                    if showBands, let since = sys.thermalHistory.last?.date {
                        SOFormattedLabel(format: "Observed in this state since %@",
                                         value: soSysClock.string(from: since), size: 8)
                    } else {
                        SOSysHint("Tap the thermometer · band names")
                    }
                }
                .frame(height: 14)
                .padding(.top, 6)
                Spacer(minLength: 12)
            }
        }
    }
    /// The four real ProcessInfo.ThermalState bands, top = critical. Rows line
    /// up with the tick marks of the scale (4 × 65 pt starting 28 pt down).
    private var bandLabels: some View {
        let bands: [ProcessInfo.ThermalState] = [.critical, .serious, .fair, .nominal]
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(bands, id: \.rawValue) { b in
                Text(SOText.shown(soThermalText(b)))
                    .font(.system(size: 9, weight: .heavy)).tracking(ScreenText.spacing(1))
                    .foregroundStyle(b == sys.thermalState ? SO.thermAccent : .white.opacity(0.4))
                    .frame(height: 65)
            }
        }
        .fixedSize()
        .padding(.top, 28)
        .accessibilityHidden(true)
    }
    private func thermometer(level: Double) -> some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(.white.opacity(0.3), lineWidth: 2)
                    .frame(width: 36, height: 260)
                Circle()
                    .strokeBorder(.white.opacity(0.3), lineWidth: 2)
                    .frame(width: 60, height: 60)
                    .offset(y: -8)
            }
            VStack(spacing: 0) {
                Spacer()
                Capsule()
                    .fill(LinearGradient(colors: [SO.thermAccent.opacity(0.6), SO.thermAccent],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 28, height: max(20, 250 * level))
                    .shadow(color: SO.thermAccent, radius: 10)
                Circle()
                    .fill(SO.thermAccent)
                    .frame(width: 50, height: 50)
                    .shadow(color: SO.thermAccent, radius: 16)
            }
            // Four bands: nominal / fair / serious / critical
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<5, id: \.self) { i in
                        Rectangle().fill(.white.opacity(0.4)).frame(width: 12, height: 1)
                        if i < 4 { Spacer() }
                    }
                }
                .frame(height: 260)
                .offset(x: 30, y: -52)
            }
        }
        .accessibilityHidden(true)
    }
    private func thermalLevel(_ s: ProcessInfo.ThermalState) -> Double {
        switch s {
        case .nominal:  return 0.20
        case .fair:     return 0.45
        case .serious:  return 0.70
        case .critical: return 0.92
        @unknown default: return 0.20
        }
    }
}

private struct ThermRadiator: View {
    @ObservedObject var sys: SystemSensorManager
    /// Stops the ambient animation (and its 30 fps redraws) until tapped again.
    @State private var paused = false
    var body: some View {
        let st = sys.thermalState
        let base: Double = st == .nominal ? 0.15 : st == .fair ? 0.4 : st == .serious ? 0.65 : 0.85
        SOVariant(sensor: "THERMAL", accent: SO.thermAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Heat Radiator · 8×8 grid")
                Spacer().frame(height: 18)
                radiator(base: base).frame(width: 300, height: 300)
                    .contentShape(Rectangle())
                    .soTappable { paused.toggle() }
                    .accessibilityLabel(L("Heat radiator animation"))
                    .accessibilityHint(L("Pauses or resumes the animation"))
                SOSysHint(paused ? "Paused · tap the grid to resume" : "Tap the grid to pause")
                    .padding(.top, 6)
                Spacer().frame(height: 10)
                Text(SOText.shown(st == .nominal ? "STABLE" : st == .fair ? "WARM" : st == .serious ? "HOT" : "OVER"))
                    .font(.system(size: 14, weight: .heavy)).tracking(ScreenText.spacing(2))
                    .foregroundStyle(SO.thermAccent)
                SOLiveCaption(L("Ambient animation — glow intensity follows ProcessInfo.thermalState (\(SOText.shown(soThermalText(st)))), not a heat map."))
                    .padding(.horizontal, 24).padding(.top, 6)
                if let since = sys.thermalHistory.last?.date {
                    SOFormattedLabel(format: "Observed in this state since %@",
                                     value: soSysClock.string(from: since), size: 8)
                        .padding(.top, 6)
                }
                Spacer(minLength: 12)
            }
        }
    }
    private func radiator(base: Double) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let cell = (size.width - 7 * 4) / 8
                for row in 0..<8 {
                    for col in 0..<8 {
                        let phase = Double(row + col) * 0.5 + t * 0.7
                        let intensity = base + (1 - base) * 0.35 * (sin(phase) + 1) / 2
                        let rect = CGRect(x: CGFloat(col) * (cell + 4), y: CGFloat(row) * (cell + 4), width: cell, height: cell)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 4),
                                 with: .color(SO.thermAccent.opacity(0.1 + intensity * 0.8)))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ThermCooling: View {
    @ObservedObject var sys: SystemSensorManager
    @State private var scrub: Int?
    private static let scrubSteps = 121
    var body: some View {
        let history = sys.thermalHistory
        SOVariant(sensor: "THERMAL", accent: SO.thermAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Thermal State · transitions this session")
                Spacer().frame(height: 14)
                Text(SOText.shown(soThermalText(sys.thermalState)))
                    .font(.system(size: 60, weight: .heavy)).tracking(ScreenText.spacing(3))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(SO.thermAccent)
                Spacer().frame(height: 14)
                TimelineView(.periodic(from: .now, by: 5)) { ctx in
                    VStack(spacing: 2) {
                        stepTrace(history, now: ctx.date)
                            .frame(height: 164)
                            .overlay(SOSysScrubber(steps: Self.scrubSteps, index: $scrub, accent: .white))
                            .soInteractive()
                        SOSysReadout(hint: "Drag across the trace to read the state",
                                     value: scrubbed(history, now: ctx.date), accent: SO.thermAccent)
                    }
                }
                .frame(height: 182).padding(.horizontal, 18)
                HStack {
                    SOLabel(text: history.first.map { L("since \(SOLiveFormat.timeHM.string(from: $0.date))") } ?? "", size: 8)
                    Spacer()
                    SOLabel(text: "now", size: 8)
                }
                .padding(.horizontal, 18).padding(.top, 4)
                SOLiveCaption("Steps = real ProcessInfo thermal-state changes (nominal → critical) since the app started.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.thermAccent, items: [
                    .init(label: "STATE",  value: soThermalText(sys.thermalState)),
                    .init(label: "CHANGES", value: "\(max(0, history.count - 1))"),
                    .init(label: "TREND",  value: trend(history), accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
    }
    /// State that was in force at the scrubbed moment (same time axis as `stepTrace`).
    private func scrubbed(_ h: [SystemSensorManager.ThermalTransition], now: Date) -> String? {
        guard let i = scrub, let start = h.first?.date else { return nil }
        let span = max(60, now.timeIntervalSince(start))
        let t = start.addingTimeInterval(span * Double(i) / Double(Self.scrubSteps - 1))
        let clock = soSysClock.string(from: t)
        // The axis is padded to 60 s; anything right of "now" hasn't happened yet.
        guard t <= now.addingTimeInterval(0.5), let tr = h.last(where: { $0.date <= t }) else { return "\(clock) · —" }
        return "\(clock) · \(SOText.shown(tr.state.uppercased()))"
    }
    private func trend(_ h: [SystemSensorManager.ThermalTransition]) -> String {
        guard h.count >= 2 else { return L("STEADY", meaning: "trend") }
        let a = soThermalRank(h[h.count - 2].state), b = soThermalRank(h[h.count - 1].state)
        return b > a ? "↗ WARMING" : b < a ? "↘ COOLING" : L("STEADY", meaning: "trend")
    }
    private func stepTrace(_ h: [SystemSensorManager.ThermalTransition], now: Date) -> some View {
        Canvas { ctx, size in
            // band guides
            for i in 0...3 {
                let y = size.height - CGFloat(i) / 3 * (size.height - 4) - 2
                var g = Path(); g.move(to: .init(x: 0, y: y)); g.addLine(to: .init(x: size.width, y: y))
                ctx.stroke(g, with: .color(.white.opacity(0.08)), style: .init(lineWidth: 1, dash: [3, 4]))
            }
            guard let start = h.first?.date else { return }
            let span = max(60, now.timeIntervalSince(start))
            func x(_ d: Date) -> CGFloat { size.width * CGFloat(d.timeIntervalSince(start) / span) }
            func y(_ s: String) -> CGFloat { size.height - CGFloat(soThermalRank(s)) / 3 * (size.height - 4) - 2 }
            var path = Path()
            for (i, tr) in h.enumerated() {
                let px = x(tr.date), py = y(tr.state)
                if i == 0 { path.move(to: .init(x: px, y: py)) } else { path.addLine(to: .init(x: px, y: py)) }
                let nextX = i + 1 < h.count ? x(h[i + 1].date) : size.width
                path.addLine(to: .init(x: nextX, y: py))
            }
            ctx.stroke(path, with: .color(SO.thermAccent), lineWidth: 3)
        }
        .accessibilityHidden(true)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 13 — DISK
// ════════════════════════════════════════════════════════════

/// Real volume figures. iOS has no per-category (System / Apps / Media) API.
private struct SODiskFigures {
    let total: Int64
    let free: Int64
    /// Space iOS can reclaim on demand (important-usage capacity − free).
    let purgeable: Int64
    var used: Int64 { max(0, total - free - purgeable) }

    @MainActor init(_ sys: SystemSensorManager) {
        total = sys.volumeTotalCapacity ?? sys.totalDiskSpace
        free = sys.volumeAvailableCapacity ?? sys.freeDiskSpace
        if let important = sys.volumeAvailableForImportantUsage {
            purgeable = max(0, important - free)
        } else {
            purgeable = 0
        }
    }
    func ratio(_ v: Int64) -> Double { total > 0 ? Double(v) / Double(total) : 0 }
}

struct SODisk: View {
    let variant: Int
    @EnvironmentObject var sys: SystemSensorManager
    var body: some View {
        switch variant {
        case 0: DiskWheel(sys: sys)
        case 1: DiskTicker(sys: sys)
        default: DiskBlueprint(sys: sys)
        }
    }
}

private struct DiskWheel: View {
    @ObservedObject var sys: SystemSensorManager
    /// Slice the centre reads out: 0 = used, 1 = purgeable, 2 = free.
    @State private var focus = 0
    var body: some View {
        let d = SODiskFigures(sys)
        let focusBytes = focus == 0 ? d.used : focus == 1 ? d.purgeable : d.free
        SOVariant(sensor: "DISK", accent: SO.diskAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Storage · used / purgeable / free")
                Spacer().frame(height: 14)
                pieWheel(d, bytes: focusBytes).frame(width: 270, height: 270)
                    .contentShape(Circle())
                    .soTappable { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { focus = (focus + 1) % 3 } }
                    .soModeFeedback(["USED", "PURGEABLE", "FREE"][focus])
                    .soUnitReading(.data, value: Double(focusBytes), digits: 3)
                    .accessibilityHint(L("Switches between used, purgeable and free"))
                Spacer().frame(height: 14)
                Text(soBytes(focusBytes) + " / " + soBytes(d.total))
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .soReadout()
                SOSysHint("Tap the wheel or a legend to switch").padding(.top, 6)
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    legendDot("Used",      color: SO.diskAccent, index: 0)
                    legendDot("Purgeable", color: SO.diskAccent.opacity(0.5), index: 1)
                    legendDot("Free",      color: .white.opacity(0.2), index: 2)
                }
                SOLiveCaption("iOS doesn't break storage down by category. Purgeable = space iOS can free on demand.")
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer().frame(height: 12)
            }
        }
    }
    private func pieWheel(_ d: SODiskFigures, bytes: Int64) -> some View {
        let s1 = d.ratio(d.used)
        let s2 = s1 + d.ratio(d.purgeable)
        let shown = d.ratio(bytes)
        // The focused slice keeps the full 56 pt band; the others slim down.
        func width(_ i: Int) -> CGFloat { focus == i ? 56 : 40 }
        return ZStack {
            Circle().strokeBorder(.white.opacity(0.04), lineWidth: 56)
            Circle().trim(from: 0, to: s1)
                .stroke(SO.diskAccent, lineWidth: width(0))
                .rotationEffect(.degrees(-90))
                .padding(28)
            Circle().trim(from: s1, to: s2)
                .stroke(SO.diskAccent.opacity(0.5), lineWidth: width(1))
                .rotationEffect(.degrees(-90))
                .padding(28)
            if focus == 2 {
                Circle().trim(from: min(1, s2), to: 1)
                    .stroke(.white.opacity(0.28), lineWidth: 56)
                    .rotationEffect(.degrees(-90))
                    .padding(28)
            }
            VStack(spacing: 4) {
                Text(d.total > 0 ? "\(Int((shown * 100).rounded()))%" : "—")
                    .font(.system(size: 52, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                SOLabel(text: focus == 0 ? "USED" : focus == 1 ? "PURGEABLE" : "FREE", size: 9)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Storage \(Int((s1 * 100).rounded())) percent used"))
    }
    private func legendDot(_ s: String, color: Color, index: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(SOText.shown(s)).font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white.opacity(focus == index ? 1 : 0.6))
        }
        .padding(.horizontal, 8)
        .frame(minWidth: 44, minHeight: 44)
        .background(Capsule().fill(.white.opacity(focus == index ? 0.1 : 0)).frame(height: 26))
        .contentShape(Rectangle())
        .soTappable { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { focus = index } }
    }
}

private struct DiskTicker: View {
    @ObservedObject var sys: SystemSensorManager
    /// Free-byte count the user pinned as a reference.
    @State private var pinned: Int64?
    var body: some View {
        let d = SODiskFigures(sys)
        // The same free-byte count in each unit system: GB, raw bytes, GiB.
        let system = SOU.system
        let big = system == .imperial ? "\(d.free)"
            : String(format: "%.3f", Double(d.free) / (system == .metric ? 1_000_000_000 : 1_073_741_824))
        let unitName = system == .imperial ? "BYTES" : system == .metric ? "GB · 10⁹ BYTES" : "GiB · 2³⁰ BYTES"
        SOVariant(sensor: "DISK", accent: SO.diskAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Free Bytes · live")
                Spacer().frame(height: 14)
                VStack(spacing: 2) {
                    Text(big)
                        .font(.system(size: 56, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .soReadout()
                    Text(SOText.shown(unitName))
                        .font(.system(size: 10, weight: .heavy)).tracking(ScreenText.spacing(2))
                        .foregroundStyle(.white.opacity(0.5))
                        .soReadout(0.6)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 14)
                .soUnitsAction()
                .soUnitReading(.data, value: Double(d.free), digits: 3)
                Text(soBytes(d.free))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(SO.diskAccent)
                    .padding(.top, 4)
                    .soReadout()
                SOSysHint("Tap the number to change units").padding(.top, 6)
                Spacer().frame(height: 18)
                SOSysButton(title: pinned == nil ? "Pin free space" : "Unpin",
                            icon: pinned == nil ? "pin.fill" : "pin.slash.fill",
                            accent: SO.diskAccent, active: pinned != nil) {
                    pinned = pinned == nil ? d.free : nil
                }
                if let pinned {
                    let delta = d.free - pinned
                    SOLabel(text: "Change since pin", size: 9).padding(.top, 8)
                    Text((delta > 0 ? "+" : delta < 0 ? "−" : "±") + soBytes(abs(delta)))
                        .font(.system(size: 18, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.top, 2)
                        .soReadout()
                }
                Spacer().frame(height: 14)
                SOLabel(text: "REFRESHED EVERY 2 s", size: 9)
                if d.purgeable > 0 {
                    SOLiveCaption(L("+ \(soBytes(d.purgeable)) purgeable that iOS can free when needed"))
                        .padding(.top, 6)
                }
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.diskAccent, items: [
                    .init(label: "TOTAL", value: soBytes(d.total)),
                    .init(label: "USED",  value: soBytes(d.used)),
                    .init(label: "FREE",  value: soBytes(d.free), accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
    }
}

private struct DiskBlueprint: View {
    @ObservedObject var sys: SystemSensorManager
    /// Box the user tapped ("USED" / "PURGEABLE" / "FREE").
    @State private var selected: String?
    var body: some View {
        let d = SODiskFigures(sys)
        let picked: Int64? = selected == "USED" ? d.used : selected == "PURGEABLE" ? d.purgeable
            : selected == "FREE" ? d.free : nil
        SOVariant(sensor: "DISK", accent: SO.diskAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.06, green: 0.10, blue: 0.18),
                                    Color(red: 0.02, green: 0.04, blue: 0.10)],
                           startPoint: .top, endPoint: .bottom))) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Storage · Blueprint")
                Spacer().frame(height: 18)
                blueprint(d).frame(width: 300, height: 340)
                    .soModeFeedback(selected ?? "TOTAL")
                    .soUnitReading(.data, value: Double(picked ?? d.total), digits: 3)
                Spacer().frame(height: 14)
                Text(picked.map { "\($0.formatted()) B · " + String(format: "%.1f%%", d.ratio($0) * 100) } ?? soBytes(d.total))
                    .font(.system(size: picked == nil ? 22 : 15, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(height: 28)
                    .padding(.horizontal, 18)
                    .foregroundStyle(SO.diskAccent)
                SOSysHint(selected == nil ? "Tap a box for exact bytes" : "Tap the box again for the total")
                SOLiveCaption("Box heights are proportional to real volume capacity. No per-category breakdown exists on iOS.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
            }
        }
    }
    private func blueprint(_ d: SODiskFigures) -> some View {
        ZStack {
            Canvas { ctx, size in
                let step: CGFloat = 20
                ctx.opacity = 0.15
                var p = Path()
                var x: CGFloat = 0
                while x <= size.width { p.move(to: .init(x: x, y: 0)); p.addLine(to: .init(x: x, y: size.height)); x += step }
                var y: CGFloat = 0
                while y <= size.height { p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: size.width, y: y)); y += step }
                ctx.stroke(p, with: .color(SO.diskAccent), lineWidth: 0.5)
            }
            GeometryReader { geo in
                let avail = geo.size.height - 16
                VStack(spacing: 8) {
                    bpBox("USED",      soBytes(d.used),      height: boxH(d.ratio(d.used), avail))
                    if d.purgeable > 0 {
                        bpBox("PURGEABLE", soBytes(d.purgeable), height: boxH(d.ratio(d.purgeable), avail))
                    }
                    bpBox("FREE",      soBytes(d.free),      height: boxH(d.ratio(d.free), avail), dashed: true)
                }
            }
            .padding(20)
        }
    }
    private func boxH(_ r: Double, _ avail: CGFloat) -> CGFloat { max(44, avail * 0.8 * CGFloat(r)) }
    private func bpBox(_ name: String, _ size: String, height: CGFloat, dashed: Bool = false) -> some View {
        let on = selected == name
        return ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(SO.diskAccent.opacity(on ? 0.22 : 0))
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(on ? Color.white : SO.diskAccent,
                              style: .init(lineWidth: on ? 2 : 1.5, dash: dashed ? [4, 3] : []))
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SOText.shown(name)).font(.system(size: 11, weight: .heavy)).foregroundStyle(SO.diskAccent)
                    Text(size).font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .soTappable { selected = on ? nil : name }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 14 — MEMORY
// ════════════════════════════════════════════════════════════

struct SOMem: View {
    let variant: Int
    @EnvironmentObject var sys: SystemSensorManager
    var body: some View {
        switch variant {
        case 0: MemBars(sys: sys)
        case 1: MemMap(sys: sys)
        default: MemPressure(sys: sys)
        }
    }
}

private struct MemBars: View {
    @ObservedObject var sys: SystemSensorManager
    /// What the gauge measures against physical RAM.
    @State private var metric = 0
    private static let metricNames = ["USED", "WIRED", "COMPRESSED", "FREE", "THIS APP"]
    var body: some View {
        let total = Double(max(1, sys.physicalMemory))
        let vm = sys.vmStatistics
        let shown: UInt64? = metric == 0 ? vm?.used : metric == 1 ? vm?.wired : metric == 2 ? vm?.compressed
            : metric == 3 ? vm?.free : sys.appMemoryFootprint
        let level = shown.map { min(1, Double($0) / total) }
        let totalText = SOU.bytes(Double(total), binary: true)
        SOVariant(sensor: "MEM", accent: SO.memAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Memory · Fuel Gauge")
                Spacer().frame(height: 18)
                HStack(spacing: 6) {
                    ForEach(0..<5, id: \.self) { i in
                        let on = Double(i) / 5 < (level ?? 0)
                        RoundedRectangle(cornerRadius: 6)
                            .fill(on ? SO.memAccent : Color.white.opacity(0.06))
                            .frame(width: 50, height: 200)
                            .shadow(color: on ? SO.memAccent.opacity(0.6) : .clear, radius: 12)
                    }
                }
                .contentShape(Rectangle())
                .soTappable { metric = (metric + 1) % Self.metricNames.count }
                .soModeFeedback(Self.metricNames[metric])
                .accessibilityLabel(L("Memory gauge"))
                .accessibilityHint(L("Changes the metric"))
                SOSysHint("Tap the gauge to change metric").padding(.top, 6)
                Spacer().frame(height: 10)
                SOLabel(text: Self.metricNames[metric], size: 10, opacity: 0.8)
                Text(soMem(shown))
                    .soMemoryReading(shown)
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .soReadout()
                Group {
                    if metric == 0 {
                        SOFormattedText("USED OF %@", totalText)
                    } else {
                        SOFormattedText("%@ OF %@", SOLiveFormat.opt(level.map { $0 * 100 }, "%.1f%%"), totalText)
                    }
                }
                .font(.system(size: 11, weight: .heavy)).tracking(ScreenText.spacing(2))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.top, 4)
                SOLiveCaption(vm == nil ? "Mach VM statistics unavailable." :
                              "System-wide used = active + inactive + wired + compressed pages (Mach host VM stats).")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.memAccent, items: [
                    .init(label: "FREE",  value: soMem(vm?.free), accent: true),
                    .init(label: "WIRED", value: soMem(vm?.wired)),
                    .init(label: "THIS APP", value: soMem(sys.appMemoryFootprint)),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
    }
}

private struct MemMap: View {
    @ObservedObject var sys: SystemSensorManager
    private struct Cat { let name: String; let bytes: UInt64; let color: Color }
    /// Category isolated by a tap on the map or a legend entry.
    @State private var selected: String?
    var body: some View {
        let vm = sys.vmStatistics
        let total = max(1, sys.physicalMemory)
        let cats: [Cat] = vm.map { v in
            let known = v.wired + v.active + v.inactive + v.compressed + v.free
            return [
                Cat(name: "Wired", bytes: v.wired, color: .red),
                Cat(name: "Active", bytes: v.active, color: SO.memAccent),
                Cat(name: "Inactive", bytes: v.inactive, color: SO.memAccent.opacity(0.45)),
                Cat(name: "Compressed", bytes: v.compressed, color: .orange),
                Cat(name: "Free", bytes: v.free, color: .white.opacity(0.25)),
                Cat(name: "Other", bytes: total > known ? total - known : 0, color: .white.opacity(0.06)),
            ]
        } ?? []
        SOVariant(sensor: "MEM", accent: SO.memAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Allocation Map · 32×32")
                Spacer().frame(height: 18)
                if cats.isEmpty {
                    SOLiveCaption("Mach VM statistics unavailable.").frame(width: 300, height: 300)
                } else {
                    let bounds = cellBounds(cats, total: total)
                    memMap(bounds).frame(width: 300, height: 300)
                        .contentShape(Rectangle())
                        .onTapGesture { p in
                            // 32 × 32 cells with a 1 pt gutter over 300 pt.
                            let stride = 301.0 / 32
                            let col = min(31, max(0, Int(p.x / stride))), row = min(31, max(0, Int(p.y / stride)))
                            let i = row * 32 + col
                            guard let name = (bounds.first { i < $0.end } ?? bounds.last)?.name else { return }
                            SOHaptics.tap()
                            selected = selected == name ? nil : name
                        }
                        .soControl()
                        .accessibilityHidden(true)
                }
                SOSysReadout(hint: "Tap the map or a legend to isolate",
                             value: cats.first { $0.name == selected }.map {
                                 "\($0.name.uppercased()) · \(soMem($0.bytes)) · " +
                                 String(format: "%.1f%%", Double($0.bytes) / Double(total) * 100)
                             },
                             accent: .white)
                    .padding(.top, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 0) {
                    ForEach(cats.filter { $0.name != "Other" }, id: \.name) { c in
                        legend(c.name, soMem(c.bytes), c.color)
                            .soMemoryReading(c.bytes)
                            .opacity(selected == nil || selected == c.name ? 1 : 0.45)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            .soTappable { selected = selected == c.name ? nil : c.name }
                    }
                }
                .padding(.horizontal, 18)
                .soModeFeedback(selected ?? "TOTAL")
                SOLiveCaption(L("Cells are proportional to real page counts; each ≈ \(soMem(total / 1024)). Other = not reported by Mach."))
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer(minLength: 12)
            }
        }
    }
    private struct CellBound { let end: Int; let color: Color; let name: String }
    /// Cumulative category boundaries in cells (0…1024).
    private func cellBounds(_ cats: [Cat], total: UInt64) -> [CellBound] {
        var bounds: [CellBound] = []
        var acc = 0.0
        for c in cats {
            acc += Double(c.bytes) / Double(total) * 1024
            bounds.append(CellBound(end: min(1024, Int(acc.rounded())), color: c.color, name: c.name))
        }
        return bounds
    }
    private func memMap(_ bounds: [CellBound]) -> some View {
        let isolate = selected
        return Canvas { ctx, size in
            let cell = (size.width - 31) / 32
            var catIdx = 0
            for i in 0..<1024 {
                while catIdx < bounds.count - 1 && i >= bounds[catIdx].end { catIdx += 1 }
                var color = bounds.isEmpty ? Color.clear : bounds[catIdx].color
                if let isolate, !bounds.isEmpty, bounds[catIdx].name != isolate { color = color.opacity(0.15) }
                let rect = CGRect(x: CGFloat(i % 32) * (cell + 1), y: CGFloat(i / 32) * (cell + 1), width: cell, height: cell)
                ctx.fill(Path(rect), with: .color(color))
            }
        }
    }
    /// Name over size: a single line had no room for "Compressed 23.74 GiB" in a third of the width.
    private func legend(_ name: String, _ size: String, _ c: Color) -> some View {
        HStack(alignment: .center, spacing: 5) {
            Rectangle().fill(c).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(SOText.shown(name)).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white.opacity(0.6))
                Text(size).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                    .soReadout()
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
    }
}

private struct MemPressure: View {
    @ObservedObject var sys: SystemSensorManager
    @ObservedObject private var pressure = SOMemoryPressureLog.shared
    @State private var usedPct = SOLiveSeries(capacity: 90)
    @State private var scrub: Int?
    var body: some View {
        let picked: String? = scrub.flatMap { i in
            guard usedPct.values.indices.contains(i) else { return nil }
            return "\(soSysClock.string(from: usedPct.times[i])) · " + String(format: "%.1f%%", usedPct.values[i])
        }
        SOVariant(sensor: "MEM", accent: SO.memAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Memory Pressure · ECG")
                Spacer().frame(height: 14)
                Text(SOText.shown(pressure.level.rawValue))
                    .font(.system(size: 36, weight: .heavy)).tracking(ScreenText.spacing(3))
                    .foregroundStyle(pressure.level == .normal ? SO.memAccent : (pressure.level == .warning ? .orange : .red))
                SOLiveCaption("Level = latest iOS memory-pressure event (DispatchSource). Trace = system memory used, sampled every 2 s.")
                    .padding(.horizontal, 24).padding(.top, 4)
                Spacer().frame(height: 14)
                SOLiveChart(values: usedPct.values, accent: SO.memAccent, range: 0...100, fill: false)
                    .frame(height: 170)
                    .overlay(SOSysScrubber(steps: usedPct.values.count, index: $scrub, accent: .white))
                    .soInteractive()
                    .padding(.horizontal, 18)
                SOSysReadout(hint: "Drag the chart to read · tap PEAK to restart the trace", value: picked, accent: SO.memAccent)
                    .padding(.top, 4)
                Spacer(minLength: 12)
                SOSysTicker(accent: SO.memAccent, items: [
                    .init(label: "WARN", value: "\(pressure.warnings + pressure.appWarnings)"),
                    .init(label: "CRIT", value: "\(pressure.criticals)"),
                    .init(label: "PEAK", value: SOLiveFormat.opt(usedPct.max, "%.0f%%"), accent: true,
                          action: { scrub = nil; usedPct.reset() }),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onAppear { pressure.start() }
        .onReceive(sys.$vmStatistics) { vm in
            guard let vm, sys.physicalMemory > 0 else { return }
            usedPct.add(Double(vm.used) / Double(sys.physicalMemory) * 100)
        }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 15 — PROCESSOR
// ════════════════════════════════════════════════════════════

struct SOCPU: View {
    let variant: Int
    @EnvironmentObject var sys: SystemSensorManager
    var body: some View {
        switch variant {
        case 0: CpuCoreGrid(sys: sys)
        case 1: CpuSpike(sys: sys)
        default: CpuThreadDance(sys: sys)
        }
    }
}

private extension SystemSensorManager {
    /// Mean of per-core load (0…100), nil until two samples exist.
    var soCPUAverage: Double? {
        perCoreLoad.isEmpty ? nil : perCoreLoad.reduce(0, +) / Double(perCoreLoad.count) * 100
    }
}

private struct CpuCoreGrid: View {
    @ObservedObject var sys: SystemSensorManager
    /// Core the user pinned for a closer read-out.
    @State private var pinned: Int?
    /// Highest load seen per core while this screen is open.
    @State private var peaks: [Double] = []
    var body: some View {
        let loads = sys.perCoreLoad
        let n = loads.isEmpty ? sys.activeProcessorCount : loads.count
        let picked: String? = pinned.flatMap { i in
            guard i < loads.count else { return nil }
            let peak = i < peaks.count ? String(format: "%.0f%%", peaks[i] * 100) : "—"
            return L("C\(i) · NOW \(String(format: "%.1f%%", loads[i] * 100)) · PEAK \(peak)")
        }
        SOVariant(sensor: "CPU", accent: SO.cpuAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOFormattedLabel(format: "%d cores · per-core load", value: n)
                Spacer().frame(height: 18)
                grid(loads: loads, count: n).frame(maxWidth: 320)
                    .padding(.horizontal, 18)
                SOSysReadout(hint: "Tap a core to pin it · peak since this screen opened", value: picked, accent: SO.cpuAccent)
                    .padding(.top, 8)
                Spacer().frame(height: 8)
                if let lv = SOCPUTopology.levels {
                    SOFormattedText("%d PERFORMANCE · %d EFFICIENCY", lv.perf, lv.eff)
                        .font(.system(size: 11, weight: .heavy)).tracking(ScreenText.spacing(2))
                        .foregroundStyle(.white.opacity(0.5))
                }
                SOLiveCaption(loads.isEmpty ? "Measuring — per-core load needs two samples (2 s apart)." :
                              "System-wide load per core from host_processor_info, refreshed every 2 s.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.cpuAccent, items: [
                    .init(label: "ACTIVE", value: "\(sys.activeProcessorCount)"),
                    .init(label: "TOTAL",  value: "\(sys.processorCount)"),
                    .init(label: "AVG",    value: SOLiveFormat.opt(sys.soCPUAverage, "%.0f%%"), accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onReceive(sys.$perCoreLoad) { cores in
            guard !cores.isEmpty else { return }
            peaks = peaks.count == cores.count ? zip(peaks, cores).map { max($0, $1) } : cores
        }
    }
    private func grid(loads: [Double], count: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(0..<max(1, count), id: \.self) { i in
                let load: Double? = i < loads.count ? loads[i] : nil
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("C\(i)")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.5))
                        Spacer()
                        Text(load.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(SO.cpuAccent)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.06))
                            RoundedRectangle(cornerRadius: 3).fill(SO.cpuAccent)
                                .frame(width: geo.size.width * (load ?? 0))
                                .shadow(color: SO.cpuAccent, radius: 6)
                        }
                    }
                    .frame(height: 10)
                }
                .padding(10)
                .background(.white.opacity(pinned == i ? 0.12 : 0.04))
                .cornerRadius(8)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(SO.cpuAccent.opacity(pinned == i ? 0.9 : 0), lineWidth: 1.5))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .soTappable { pinned = pinned == i ? nil : i }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct CpuSpike: View {
    @ObservedObject var sys: SystemSensorManager
    @State private var load = SOLiveSeries(capacity: 60)
    @State private var scrub: Int?
    var body: some View {
        let now = sys.soCPUAverage
        let picked: String? = scrub.flatMap { i in
            guard load.values.indices.contains(i) else { return nil }
            return "\(soSysClock.string(from: load.times[i])) · " + String(format: "%.1f%%", load.values[i])
        }
        SOVariant(sensor: "CPU", accent: SO.cpuAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "CPU Load · session trace")
                Spacer().frame(height: 8)
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    SOHero(text: SOLiveFormat.opt(now, "%.0f"), size: 120, color: SO.cpuAccent, glow: SO.cpuAccent)
                    Text("%")
                        .font(.system(size: 50, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .lineLimit(1).minimumScaleFactor(0.5)
                Spacer().frame(height: 14)
                trace.frame(height: 180)
                    .overlay(SOSysScrubber(steps: load.values.count, index: $scrub, accent: .white))
                    .soInteractive()
                    .padding(.horizontal, 18)
                SOSysReadout(hint: "Drag the chart to read · tap PEAK to restart the trace", value: picked, accent: SO.cpuAccent)
                    .padding(.top, 4)
                SOLiveCaption("Average of all cores, sampled every 2 s while this screen is open. Dashed line = 80 %.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOSysTicker(accent: SO.cpuAccent, items: [
                    .init(label: "AVG",  value: SOLiveFormat.opt(load.mean, "%.0f%%")),
                    .init(label: "PEAK", value: SOLiveFormat.opt(load.max, "%.0f%%"), accent: true,
                          action: { scrub = nil; load.reset() }),
                    .init(label: "THIS APP", value: SOLiveFormat.opt(sys.appCPUUsage, "%.0f%%")),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onReceive(sys.$perCoreLoad) { cores in
            guard !cores.isEmpty else { return }
            load.add(cores.reduce(0, +) / Double(cores.count) * 100)
        }
    }
    private var trace: some View {
        ZStack {
            GeometryReader { geo in
                Path { p in
                    let y = geo.size.height * 0.2
                    p.move(to: .init(x: 0, y: y))
                    p.addLine(to: .init(x: geo.size.width, y: y))
                }
                .stroke(.red.opacity(0.4), style: .init(lineWidth: 1, dash: [3, 3]))
            }
            SOLiveChart(values: load.values, accent: SO.cpuAccent, range: 0...100,
                        placeholder: "Measuring — first sample in ~2 s…")
        }
    }
}

private struct CpuThreadDance: View {
    @ObservedObject var sys: SystemSensorManager
    private struct Held { let threads: Int; let cpu: Double? }
    /// Reading frozen by a tap (the orbit stops too); nil = live.
    @State private var held: Held?
    var body: some View {
        let n = held?.threads ?? sys.threadCount
        let cpuReading = held != nil ? held?.cpu : sys.appCPUUsage
        let cpu = cpuReading ?? 0
        SOVariant(sensor: "CPU", accent: SO.cpuAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Thread Dance · orbital")
                Spacer().frame(height: 18)
                threads(count: min(n, 48), speed: 0.3 + min(cpu, 200) / 100).frame(width: 300, height: 300)
                    .contentShape(Circle())
                    .soTappable {
                        held = held == nil ? Held(threads: sys.threadCount, cpu: sys.appCPUUsage) : nil
                    }
                    .accessibilityLabel(L("Thread orbit"))
                    .accessibilityHint(L("Holds or releases the reading"))
                SOSysHint(held == nil ? "Tap the orbit to hold the reading" : "Held · tap the orbit to release")
                    .padding(.top, 4)
                Spacer().frame(height: 10)
                Text(n > 0 ? (held == nil ? L("\(n) APP THREADS") : L("HELD · \(n) APP THREADS")) : "—")
                    .font(.system(size: 14, weight: .heavy)).tracking(ScreenText.spacing(3))
                    .foregroundStyle(held == nil ? SO.cpuAccent : .white)
                SOLiveCaption(L("One dot per thread in this app (task_threads, max 48 drawn); orbit speed follows the app's CPU use (\(SOLiveFormat.opt(cpuReading, "%.0f%%")))."))
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
            }
        }
    }
    private func threads(count: Int, speed: Double) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: held != nil)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                for ring in 0..<4 {
                    let r = 50.0 + Double(ring) * 30
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                               with: .color(SO.cpuAccent.opacity(0.15)), lineWidth: 1)
                }
                guard count > 0 else { return }
                for i in 0..<count {
                    let r = 50.0 + Double(i % 4) * 30
                    let phase = Double(i) * (2 * .pi / Double(count)) + t * speed * (1 + Double(i % 4) * 0.15)
                    for k in 0..<5 {
                        let p2 = phase - Double(k) * 0.06
                        let pt = CGPoint(x: c.x + r * cos(p2), y: c.y + r * sin(p2))
                        let d: CGFloat = k == 0 ? 9 : 5
                        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - d / 2, y: pt.y - d / 2, width: d, height: d)),
                                 with: .color(SO.cpuAccent.opacity(k == 0 ? 1 : Double(5 - k) / 5 * 0.4)))
                    }
                }
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.white))
            }
        }
        .accessibilityHidden(true)
    }
}
