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
    b.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
}
private func soMem(_ b: UInt64?) -> String {
    b.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .memory) } ?? "—"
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
    var body: some View {
        let level = sys.soBatteryLevel
        SOVariant(sensor: "BATTERY", accent: SO.battAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Charge · Liquid")
                Spacer().frame(height: 14)
                liquid(level: level ?? 0).frame(width: 170, height: 340)
                Spacer().frame(height: 16)
                if let level {
                    (Text("\(Int((level * 100).rounded()))")
                        .font(.system(size: 80, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    + Text("%")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5)))
                        .monospacedDigit()
                    SOLabel(text: sys.soBatteryStateText + (sys.isLowPowerModeEnabled ? " · LOW POWER" : ""), size: 9)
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
    var body: some View {
        let level = sys.soBatteryLevel
        let rate = log.ratePercentPerHour
        let hours: Double? = {
            guard let level, let rate, rate < -0.1, sys.batteryState == .unplugged else { return nil }
            return level * 100 / -rate
        }()
        SOVariant(sensor: "BATTERY", accent: SO.battAccent) {
            VStack(spacing: 0) {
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
                Text(hours != nil ? "REMAINING · ESTIMATE" : runtimeStatus(level: level))
                    .font(.system(size: 12, weight: .heavy)).tracking(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 4).padding(.horizontal, 24)
                Spacer().frame(height: 22)
                SOLabel(text: "LEVEL · since Battery Show-Off opened", size: 9).padding(.horizontal, 18)
                SOLiveChart(values: log.samples.map { $0.level * 100 }, accent: SO.battAccent, minSpan: 4,
                            placeholder: "Waiting for the level to change…")
                    .frame(height: 100).padding(.horizontal, 18).padding(.top, 8)
                SOLiveCaption("Estimate = level ÷ drain rate measured between battery-level changes this session. iOS has no battery-runtime API.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.battAccent, items: [
                    .init(label: "LEVEL", value: sys.soBatteryPercent),
                    .init(label: "RATE",  value: SOLiveFormat.opt(rate, "%+.1f%%/h"), accent: true),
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
            VStack(spacing: 0) {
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
                Spacer().frame(height: 14)
                Text(charging ? "⚡ CHARGING" : sys.soBatteryStateText)
                    .font(.system(size: 22, weight: .heavy)).tracking(2)
                    .foregroundStyle(charging || sys.batteryState == .full ? SO.battAccent : .white.opacity(0.6))
                    .shadow(color: charging ? SO.battAccent : .clear, radius: 12)
                SOLiveCaption("iOS doesn't expose charger wattage or charge current. Time to full is estimated from the % gained this session.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.battAccent, items: [
                    .init(label: "LEVEL",   value: sys.soBatteryPercent),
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
            Image(systemName: live ? "bolt.fill" : "bolt.slash")
                .font(.system(size: 76, weight: .black))
                .foregroundStyle(live ? SO.battAccent : .white.opacity(0.3))
                .shadow(color: live ? SO.battAccent : .clear, radius: 18)
        }
        .accessibilityHidden(true)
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
    var body: some View {
        let level = thermalLevel(sys.thermalState)
        SOVariant(sensor: "THERMAL", accent: SO.thermAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Thermal · State")
                Spacer().frame(height: 18)
                thermometer(level: level).frame(width: 100, height: 340)
                Spacer().frame(height: 14)
                Text(soThermalText(sys.thermalState))
                    .font(.system(size: 36, weight: .heavy)).tracking(3)
                    .foregroundStyle(SO.thermAccent)
                    .shadow(color: SO.thermAccent, radius: 12)
                SOTextLabel("ILLUSTRATIVE · iOS does not expose absolute °C")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 4)
                Spacer(minLength: 12)
            }
        }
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
    var body: some View {
        let st = sys.thermalState
        let base: Double = st == .nominal ? 0.15 : st == .fair ? 0.4 : st == .serious ? 0.65 : 0.85
        SOVariant(sensor: "THERMAL", accent: SO.thermAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Heat Radiator · 8×8 grid")
                Spacer().frame(height: 18)
                radiator(base: base).frame(width: 300, height: 300)
                Spacer().frame(height: 14)
                Text(st == .nominal ? "STABLE" : st == .fair ? "WARM" : st == .serious ? "HOT" : "OVER")
                    .font(.system(size: 14, weight: .heavy)).tracking(2)
                    .foregroundStyle(SO.thermAccent)
                SOLiveCaption("Ambient animation — glow intensity follows ProcessInfo.thermalState (\(soThermalText(st))), not a heat map.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
            }
        }
    }
    private func radiator(base: Double) -> some View {
        SOTick { t in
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
    var body: some View {
        let history = sys.thermalHistory
        SOVariant(sensor: "THERMAL", accent: SO.thermAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Thermal State · transitions this session")
                Spacer().frame(height: 14)
                Text(soThermalText(sys.thermalState))
                    .font(.system(size: 60, weight: .heavy)).tracking(3)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(SO.thermAccent)
                Spacer().frame(height: 14)
                TimelineView(.periodic(from: .now, by: 5)) { ctx in
                    stepTrace(history, now: ctx.date)
                }
                .frame(height: 180).padding(.horizontal, 18)
                HStack {
                    SOLabel(text: history.first.map { "since \(SOLiveFormat.timeHM.string(from: $0.date))" } ?? "", size: 8)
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
    private func trend(_ h: [SystemSensorManager.ThermalTransition]) -> String {
        guard h.count >= 2 else { return "STEADY" }
        let a = soThermalRank(h[h.count - 2].state), b = soThermalRank(h[h.count - 1].state)
        return b > a ? "↗ WARMING" : b < a ? "↘ COOLING" : "STEADY"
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
    var body: some View {
        let d = SODiskFigures(sys)
        SOVariant(sensor: "DISK", accent: SO.diskAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Storage · used / purgeable / free")
                Spacer().frame(height: 14)
                pieWheel(d).frame(width: 270, height: 270)
                Spacer().frame(height: 14)
                Text(soBytes(d.used) + " / " + soBytes(d.total))
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Spacer(minLength: 12)
                HStack(spacing: 10) {
                    legendDot("Used",      color: SO.diskAccent)
                    legendDot("Purgeable", color: SO.diskAccent.opacity(0.5))
                    legendDot("Free",      color: .white.opacity(0.2))
                }
                SOLiveCaption("iOS doesn't break storage down by category. Purgeable = space iOS can free on demand.")
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer().frame(height: 12)
            }
        }
    }
    private func pieWheel(_ d: SODiskFigures) -> some View {
        let s1 = d.ratio(d.used)
        let s2 = s1 + d.ratio(d.purgeable)
        return ZStack {
            Circle().strokeBorder(.white.opacity(0.04), lineWidth: 56)
            Circle().trim(from: 0, to: s1)
                .stroke(SO.diskAccent, lineWidth: 56)
                .rotationEffect(.degrees(-90))
                .padding(28)
            Circle().trim(from: s1, to: s2)
                .stroke(SO.diskAccent.opacity(0.5), lineWidth: 56)
                .rotationEffect(.degrees(-90))
                .padding(28)
            VStack(spacing: 4) {
                Text(d.total > 0 ? "\(Int((s1 * 100).rounded()))%" : "—")
                    .font(.system(size: 52, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                SOLabel(text: "USED", size: 9)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Storage \(Int((s1 * 100).rounded())) percent used")
    }
    private func legendDot(_ s: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(s).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white.opacity(0.7))
        }
    }
}

private struct DiskTicker: View {
    @ObservedObject var sys: SystemSensorManager
    var body: some View {
        let d = SODiskFigures(sys)
        SOVariant(sensor: "DISK", accent: SO.diskAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Free Bytes · live")
                Spacer().frame(height: 14)
                Text("\(d.free)")
                    .font(.system(size: 56, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .padding(.horizontal, 14)
                Text(soBytes(d.free))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(SO.diskAccent)
                    .padding(.top, 4)
                Spacer().frame(height: 24)
                SOLabel(text: "REFRESHED EVERY 2 s", size: 9)
                if d.purgeable > 0 {
                    SOLiveCaption("+ \(soBytes(d.purgeable)) purgeable that iOS can free when needed")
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
    var body: some View {
        let d = SODiskFigures(sys)
        SOVariant(sensor: "DISK", accent: SO.diskAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.06, green: 0.10, blue: 0.18),
                                    Color(red: 0.02, green: 0.04, blue: 0.10)],
                           startPoint: .top, endPoint: .bottom))) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Storage · Blueprint")
                Spacer().frame(height: 18)
                blueprint(d).frame(width: 300, height: 340)
                Spacer().frame(height: 14)
                Text(soBytes(d.total))
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SO.diskAccent)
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
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(SO.diskAccent, style: .init(lineWidth: 1.5, dash: dashed ? [4, 3] : []))
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 11, weight: .heavy)).foregroundStyle(SO.diskAccent)
                    Text(size).font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
        }
        .frame(height: height)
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
    var body: some View {
        let total = Double(max(1, sys.physicalMemory))
        let vm = sys.vmStatistics
        let level = vm.map { min(1, Double($0.used) / total) }
        SOVariant(sensor: "MEM", accent: SO.memAccent) {
            VStack(spacing: 0) {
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
                .accessibilityHidden(true)
                Spacer().frame(height: 18)
                Text(soMem(vm?.used))
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                SOFormattedText("USED OF %@", ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .memory))
                    .font(.system(size: 11, weight: .heavy)).tracking(2)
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
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Allocation Map · 32×32")
                Spacer().frame(height: 18)
                if cats.isEmpty {
                    SOLiveCaption("Mach VM statistics unavailable.").frame(width: 300, height: 300)
                } else {
                    memMap(cats, total: total).frame(width: 300, height: 300)
                }
                Spacer().frame(height: 14)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(cats.filter { $0.name != "Other" }, id: \.name) { c in
                        legend("\(c.name) \(soMem(c.bytes))", c.color)
                    }
                }
                .padding(.horizontal, 18)
                SOLiveCaption("Cells are proportional to real page counts; each ≈ \(soMem(total / 1024)). Other = not reported by Mach.")
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer(minLength: 12)
            }
        }
    }
    private func memMap(_ cats: [Cat], total: UInt64) -> some View {
        // Cumulative boundaries in cells (0…1024)
        var bounds: [(Int, Color)] = []
        var acc = 0.0
        for c in cats {
            acc += Double(c.bytes) / Double(total) * 1024
            bounds.append((min(1024, Int(acc.rounded())), c.color))
        }
        return Canvas { ctx, size in
            let cell = (size.width - 31) / 32
            var catIdx = 0
            for i in 0..<1024 {
                while catIdx < bounds.count - 1 && i >= bounds[catIdx].0 { catIdx += 1 }
                let color = bounds.isEmpty ? Color.clear : bounds[catIdx].1
                let rect = CGRect(x: CGFloat(i % 32) * (cell + 1), y: CGFloat(i / 32) * (cell + 1), width: cell, height: cell)
                ctx.fill(Path(rect), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
    private func legend(_ s: String, _ c: Color) -> some View {
        HStack(spacing: 4) {
            Rectangle().fill(c).frame(width: 8, height: 8)
            Text(s).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white.opacity(0.6))
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
    }
}

private struct MemPressure: View {
    @ObservedObject var sys: SystemSensorManager
    @ObservedObject private var pressure = SOMemoryPressureLog.shared
    @State private var usedPct = SOLiveSeries(capacity: 90)
    var body: some View {
        SOVariant(sensor: "MEM", accent: SO.memAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Memory Pressure · ECG")
                Spacer().frame(height: 14)
                Text(pressure.level.rawValue)
                    .font(.system(size: 36, weight: .heavy)).tracking(3)
                    .foregroundStyle(pressure.level == .normal ? SO.memAccent : (pressure.level == .warning ? .orange : .red))
                SOLiveCaption("Level = latest iOS memory-pressure event (DispatchSource). Trace = system memory used, sampled every 2 s.")
                    .padding(.horizontal, 24).padding(.top, 4)
                Spacer().frame(height: 14)
                SOLiveChart(values: usedPct.values, accent: SO.memAccent, range: 0...100, fill: false)
                    .frame(height: 170).padding(.horizontal, 18)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.memAccent, items: [
                    .init(label: "WARN", value: "\(pressure.warnings + pressure.appWarnings)"),
                    .init(label: "CRIT", value: "\(pressure.criticals)"),
                    .init(label: "PEAK", value: SOLiveFormat.opt(usedPct.max, "%.0f%%"), accent: true),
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
    var body: some View {
        let loads = sys.perCoreLoad
        let n = loads.isEmpty ? sys.activeProcessorCount : loads.count
        SOVariant(sensor: "CPU", accent: SO.cpuAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOFormattedLabel(format: "%d cores · per-core load", value: n)
                Spacer().frame(height: 18)
                grid(loads: loads, count: n).frame(maxWidth: 320)
                    .padding(.horizontal, 18)
                Spacer().frame(height: 14)
                if let lv = SOCPUTopology.levels {
                    SOFormattedText("%d PERFORMANCE · %d EFFICIENCY", lv.perf, lv.eff)
                        .font(.system(size: 11, weight: .heavy)).tracking(2)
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
                .background(.white.opacity(0.04))
                .cornerRadius(8)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct CpuSpike: View {
    @ObservedObject var sys: SystemSensorManager
    @State private var load = SOLiveSeries(capacity: 60)
    var body: some View {
        let now = sys.soCPUAverage
        SOVariant(sensor: "CPU", accent: SO.cpuAccent) {
            VStack(spacing: 0) {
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
                trace.frame(height: 180).padding(.horizontal, 18)
                SOLiveCaption("Average of all cores, sampled every 2 s while this screen is open. Dashed line = 80 %.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.cpuAccent, items: [
                    .init(label: "AVG",  value: SOLiveFormat.opt(load.mean, "%.0f%%")),
                    .init(label: "PEAK", value: SOLiveFormat.opt(load.max, "%.0f%%"), accent: true),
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
    var body: some View {
        let n = sys.threadCount
        let cpu = sys.appCPUUsage ?? 0
        SOVariant(sensor: "CPU", accent: SO.cpuAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Thread Dance · orbital")
                Spacer().frame(height: 18)
                threads(count: min(n, 48), speed: 0.3 + min(cpu, 200) / 100).frame(width: 300, height: 300)
                Spacer().frame(height: 18)
                Text(n > 0 ? "\(n) APP THREADS" : "—")
                    .font(.system(size: 14, weight: .heavy)).tracking(3)
                    .foregroundStyle(SO.cpuAccent)
                SOLiveCaption("One dot per thread in this app (task_threads, max 48 drawn); orbit speed follows the app's CPU use (\(SOLiveFormat.opt(sys.appCPUUsage, "%.0f%%"))).")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
            }
        }
    }
    private func threads(count: Int, speed: Double) -> some View {
        SOTick { t in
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
