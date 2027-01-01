import SwiftUI
import Combine
import CoreBluetooth
import AVFoundation
import CoreMedia
import ImageIO

// ════════════════════════════════════════════════════════════
// Connectivity / hardware Show-Off variants — real data or an explicit,
// user-started measurement. Nothing here shows a value iOS didn't provide.
// ════════════════════════════════════════════════════════════

/// One-line touch hint in the small caption style.
private struct ConnHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        SOLabel(text: text, size: 8.5, opacity: 0.42)
            .lineLimit(1).minimumScaleFactor(0.6)
    }
}

/// `SOLiveChart` with a drag-to-scrub read-out of the real samples. The chart
/// owns its drags (`.soInteractive()`), so scrubbing never changes screen.
private struct ConnScrubChart: View {
    let values: [Double]
    let accent: Color
    var range: ClosedRange<Double>? = nil
    var minSpan: Double = 0
    var placeholder = "Collecting samples…"
    /// Seconds between samples, for the "n s ago" read-out.
    let step: Double
    let format: (Double) -> String
    @State private var frac: Double?
    @State private var lastIndex = -1

    var body: some View {
        SOLiveChart(values: values, accent: accent, range: range, minSpan: minSpan, placeholder: placeholder)
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        if let frac, values.count >= 2 { cursor(frac: frac, size: geo.size) }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { g in scrub(to: g.location.x, width: geo.size.width) }
                            .onEnded { _ in frac = nil; lastIndex = -1 }
                    )
                }
            }
            .soInteractive()
    }

    private func scrub(to x: CGFloat, width: CGFloat) {
        guard values.count >= 2, width > 0 else { return }
        let f = Double(max(0, min(1, x / width)))
        let i = Int((f * Double(values.count - 1)).rounded())
        if i != lastIndex { lastIndex = i; SOHaptics.tick() }
        frac = f
    }

    private func cursor(frac: Double, size: CGSize) -> some View {
        let n = values.count
        let i = max(0, min(n - 1, Int((frac * Double(n - 1)).rounded())))
        let x = size.width * CGFloat(i) / CGFloat(n - 1)
        let age = Double(n - 1 - i) * step
        let ageText = age < 0.05 ? L("now") : String(format: step < 1 ? "−%.1f s" : "−%.0f s", age)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(.white.opacity(0.75)).frame(width: 1, height: size.height)
                .offset(x: x)
            Text("\(format(values[i])) · \(ageText)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(.black.opacity(0.7)))
                .fixedSize()
                .frame(width: size.width, alignment: frac > 0.5 ? .leading : .trailing)
        }
        .allowsHitTesting(false)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 16 — BLUETOOTH
// ════════════════════════════════════════════════════════════

struct SOBluetooth: View {
    let variant: Int
    @EnvironmentObject var conn: ConnectivitySensorManager
    var body: some View {
        switch variant {
        case 0: BtRadar(conn: conn)
        case 1: BtList(conn: conn)
        default: BtBeacon()
        }
    }
}

private extension ConnectivitySensorManager {
    var soBTStateText: String {
        switch bluetoothState {
        case .poweredOn:  return "ON"
        case .poweredOff: return "OFF"
        case .unauthorized: return "DENIED"
        case .unsupported: return "N/A"
        case .resetting: return "RESET"
        default: return "—"
        }
    }
    var soBTBlockReason: String? {
        switch bluetoothState {
        case .poweredOn: return nil
        case .poweredOff: return "Bluetooth is off — turn it on in Control Center to scan."
        case .unauthorized: return "Bluetooth access is denied for All Sensors (Settings › Privacy › Bluetooth)."
        case .unsupported: return "This device (or the Simulator) doesn't support Bluetooth LE."
        default: return "Waiting for Bluetooth…"
        }
    }
}

/// Scan control + real RSSI (taken from the manager's discovery stream).
private struct BtScanModifier: ViewModifier {
    @ObservedObject var conn: ConnectivitySensorManager
    @Binding var rssi: [String: Int]
    @Binding var startedHere: Bool
    func body(content: Content) -> some View {
        content
            .onReceive(conn.samplePublisher) { s in
                guard case let .bluetoothDevice(_, uuid, r) = s.payload else { return }
                // 127 = RSSI unavailable per CoreBluetooth
                if r != 127 { rssi[uuid] = r }
            }
            .onDisappear {
                if startedHere { conn.stopScanning(); startedHere = false }
            }
    }
}

private struct BtScanButton: View {
    @ObservedObject var conn: ConnectivitySensorManager
    @Binding var rssi: [String: Int]
    @Binding var startedHere: Bool
    var body: some View {
        VStack(spacing: 6) {
            if let reason = conn.soBTBlockReason {
                SOLiveCaption(reason).padding(.horizontal, 24)
            } else {
                SOLiveButton(title: conn.isScanning ? "Stop scan" : "Tap to scan",
                             icon: conn.isScanning ? "stop.fill" : "dot.radiowaves.left.and.right",
                             accent: SO.btAccent, active: conn.isScanning) {
                    if conn.isScanning {
                        conn.stopScanning(); startedHere = false
                    } else {
                        rssi = [:]
                        conn.startScanning(); startedHere = true
                    }
                }
            }
        }
    }
}

/// Stable pseudo-angle from the identifier — BLE gives no bearing.
private func soStableUnit(_ s: String) -> Double {
    var h: UInt64 = 1469598103934665603
    for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    return Double(h % 10_000) / 10_000
}

private struct BtRadar: View {
    @ObservedObject var conn: ConnectivitySensorManager
    @State private var rssi: [String: Int] = [:]
    @State private var startedHere = false
    /// Identifier of the device the user stepped to (tap the radar).
    @State private var selected: String?
    var body: some View {
        SOVariant(sensor: "BT", accent: SO.btAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Bluetooth Radar")
                Spacer().frame(height: 16)
                Group {
                    if conn.isScanning { SOTick { t in radar(t: t) } } else { radar(t: 0) }
                }
                .frame(width: 300, height: 300)
                .overlay(alignment: .bottom) { selectionReadout }
                .contentShape(Rectangle())
                .soTappable(haptic: false) { stepSelection() }
                .accessibilityLabel(L("Bluetooth radar"))
                .accessibilityHint(L("Steps through discovered devices"))
                Spacer().frame(height: 12)
                SOFormattedTextLabel(format: "%d devices", value: conn.discoveredPeripherals.count)
                    .font(.system(size: 18, weight: .heavy)).tracking(ScreenText.spacing(3))
                    .foregroundStyle(SO.btAccent)
                SOLiveCaption("Distance from centre ≈ RSSI at discovery (−30 → −100 dBm). Angle is arbitrary: BLE has no direction.")
                    .padding(.horizontal, 24).padding(.top, 4)
                Spacer(minLength: 10)
                BtScanButton(conn: conn, rssi: $rssi, startedHere: $startedHere)
                Spacer().frame(height: 10)
                SOTickerBar(accent: SO.btAccent, items: [
                    .init(label: "STATE", value: conn.soBTStateText, accent: true),
                    .init(label: "FOUND", value: "\(conn.discoveredPeripherals.count)"),
                    .init(label: "SCAN",  value: conn.isScanning ? "LIVE" : "IDLE"),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .modifier(BtScanModifier(conn: conn, rssi: $rssi, startedHere: $startedHere))
    }
    /// Radar devices, strongest RSSI first (unknown RSSI last).
    private var ranked: [CBPeripheral] {
        conn.discoveredPeripherals.prefix(40).sorted {
            (rssi[$0.identifier.uuidString] ?? -999) > (rssi[$1.identifier.uuidString] ?? -999)
        }
    }
    /// Tap = next device, strongest first; after the last one the selection clears.
    private func stepSelection() {
        let ids = ranked.map { $0.identifier.uuidString }
        guard !ids.isEmpty else { selected = nil; SOHaptics.thud(); return }
        if let cur = selected, let i = ids.firstIndex(of: cur) {
            selected = i + 1 < ids.count ? ids[i + 1] : nil
        } else {
            selected = ids[0]
        }
        SOHaptics.tick()
    }
    @ViewBuilder private var selectionReadout: some View {
        if let p = conn.discoveredPeripherals.first(where: { $0.identifier.uuidString == selected }) {
            HStack(spacing: 6) {
                if let name = p.name { Text(name).lineLimit(1) } else { SOTextLabel("Unnamed device") }
                Text(rssi[p.identifier.uuidString].map { "· \($0) dBm" } ?? "· —")
                    .foregroundStyle(SO.btAccent)
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(Capsule().fill(.black.opacity(0.6)))
        } else if !conn.discoveredPeripherals.isEmpty {
            ConnHint("Tap the radar to identify devices")
        }
    }
    private func radar(t: Double) -> some View {
        let devices = conn.discoveredPeripherals.prefix(40).map { p -> (String, Int?) in
            (p.identifier.uuidString, rssi[p.identifier.uuidString])
        }
        return ZStack {
            ForEach([260, 200, 140, 80], id: \.self) { d in
                Circle().strokeBorder(SO.btAccent.opacity(0.3), lineWidth: 1)
                    .frame(width: CGFloat(d), height: CGFloat(d))
            }
            if conn.isScanning {
                Path { p in
                    p.move(to: .init(x: 130, y: 130))
                    p.addArc(center: .init(x: 130, y: 130), radius: 130,
                             startAngle: .degrees(-90), endAngle: .degrees(-30),
                             clockwise: false)
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [SO.btAccent.opacity(0.55), SO.btAccent.opacity(0)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 260, height: 260)
                .rotationEffect(.degrees(t * 90))
            }
            ForEach(devices, id: \.0) { id, r in
                let norm = r.map { max(0, min(1, Double(-$0 - 30) / 70)) } ?? 1
                let a = soStableUnit(id) * 2 * .pi
                let radius = 20 + norm * 108
                let picked = id == selected
                Circle()
                    .fill(picked ? Color.white : SO.btAccent.opacity(r == nil ? 0.4 : 1))
                    .frame(width: picked ? 12 : 8, height: picked ? 12 : 8)
                    .overlay {
                        if picked {
                            Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5)
                                .frame(width: 26, height: 26)
                        }
                    }
                    .shadow(color: SO.btAccent, radius: 8)
                    .offset(x: CGFloat(radius * cos(a)), y: CGFloat(radius * sin(a)))
            }
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 24, weight: .black))
                .foregroundStyle(SO.btAccent)
        }
        .accessibilityHidden(true)
    }
}

private struct BtList: View {
    @ObservedObject var conn: ConnectivitySensorManager
    @State private var rssi: [String: Int] = [:]
    @State private var startedHere = false
    /// Row whose full identifier is shown (tap a row).
    @State private var expanded: String?
    var body: some View {
        let rows = conn.discoveredPeripherals
            .map { (name: $0.name, id: $0.identifier.uuidString, rssi: rssi[$0.identifier.uuidString]) }
            .sorted { ($0.rssi ?? -999) > ($1.rssi ?? -999) }
        SOVariant(sensor: "BT", accent: SO.btAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Discovered · RSSI sorted")
                Spacer().frame(height: 12)
                if rows.isEmpty {
                    Spacer()
                    SOLiveCaption(conn.isScanning ? "Scanning for nearby BLE advertisers…" : "No devices yet — start a scan.")
                        .padding(.horizontal, 24)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(rows, id: \.id) { r in
                                row(name: r.name, id: r.id, rssi: r.rssi)
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                    .soInteractive()
                    ConnHint("Tap a device for its full ID").padding(.top, 6)
                }
                SOLiveCaption("iOS hides MAC addresses; the ID is a per-app identifier. RSSI is the value at discovery.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer().frame(height: 10)
                BtScanButton(conn: conn, rssi: $rssi, startedHere: $startedHere)
                Spacer().frame(height: 12)
            }
        }
        .modifier(BtScanModifier(conn: conn, rssi: $rssi, startedHere: $startedHere))
    }
    private func row(name: String?, id: String, rssi: Int?) -> some View {
        let strength = rssi.map { max(0, min(1, Double($0 + 100) / 60)) } ?? 0
        let open = expanded == id
        return Button {
            SOHaptics.tick()
            withAnimation(.easeOut(duration: 0.18)) { expanded = open ? nil : id }
        } label: {
          HStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SO.btAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(name ?? SOText.shown("Unnamed device"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(name == nil ? .white.opacity(0.5) : .white)
                    .lineLimit(1)
                Text(open ? id : String(id.prefix(13)) + "…")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(open ? 0.8 : 0.4))
                    .lineLimit(open ? 2 : 1)
                    .multilineTextAlignment(.leading)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(rssi.map { "\($0) dBm" } ?? "—")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(SO.btAccent)
                HStack(spacing: 1) {
                    ForEach(0..<5, id: \.self) { i in
                        let active = Double(i) / 5 < strength
                        Rectangle()
                            .fill(active ? SO.btAccent : .white.opacity(0.1))
                            .frame(width: 3, height: CGFloat(4 + i * 2))
                    }
                }
            }
        }
          .padding(10)
          .frame(minHeight: 44)
          .background(.white.opacity(open ? 0.09 : 0.04))
          .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SO.btAccent.opacity(open ? 0.6 : 0), lineWidth: 1))
          .cornerRadius(10)
          .contentShape(Rectangle())
          .accessibilityElement(children: .combine)
        }
        .buttonStyle(SOPressStyle(scale: 0.98))
    }
}

private struct BtBeacon: View {
    @StateObject private var adv = BTAdvertiser()
    var body: some View {
        let on = adv.isAdvertising
        SOVariant(sensor: "BT", accent: SO.btAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Beacon · emit only")
                Spacer().frame(height: 16)
                Group {
                    if on { SOTick { t in beacon(t: t, on: true) } } else { beacon(t: 0, on: false) }
                }
                .frame(width: 300, height: 300)
                .overlay(alignment: .bottom) { ConnHint(on ? "Tap the beacon to stop" : "Tap the beacon to start") }
                .contentShape(Rectangle())
                .soTappable { toggle(on: on) }
                .accessibilityLabel(on ? L("Stop beacon") : L("Start beacon"))
                Spacer().frame(height: 12)
                Text(SOText.shown(on ? "BROADCASTING" : "NOT BROADCASTING"))
                    .font(.system(size: 16, weight: .heavy)).tracking(ScreenText.spacing(3))
                    .foregroundStyle(on ? SO.btAccent : .white.opacity(0.5))
                SOLiveCaption(adv.lastError.map { L("Error: \($0)") } ?? (adv.state == .unsupported
                    ? "This device (or the Simulator) can't advertise over Bluetooth LE."
                    : "Advertises a real iBeacon from this phone while the app is in the foreground."))
                    .padding(.horizontal, 24).padding(.top, 4)
                Spacer(minLength: 10)
                SOLiveButton(title: on ? "Stop beacon" : "Start beacon",
                             icon: on ? "stop.fill" : "dot.radiowaves.left.and.right",
                             accent: SO.btAccent, active: on) { toggle(on: on) }
                Spacer().frame(height: 10)
                SOTickerBar(accent: SO.btAccent, items: [
                    .init(label: "UUID",  value: String(adv.beaconUUID.prefix(8)) + "…"),
                    .init(label: "MAJ",   value: adv.major),
                    .init(label: L("MIN", meaning: "iBeacon minor"), value: adv.minor, accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onDisappear { if adv.isAdvertising { adv.stop() } }
    }
    private func toggle(on: Bool) {
        if on { adv.stop() } else { adv.mode = .beacon; adv.start() }
    }
    private func beacon(t: Double, on: Bool) -> some View {
        ZStack {
            if on {
                ForEach(0..<5, id: \.self) { i in
                    let phase = (t * 0.6 + Double(i) * 0.4).truncatingRemainder(dividingBy: 2.5)
                    Circle()
                        .strokeBorder(SO.btAccent.opacity(max(0, 1 - phase / 2.5)), lineWidth: 2)
                        .frame(width: CGFloat(60 + phase * 100), height: CGFloat(60 + phase * 100))
                }
            }
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 64, weight: .black))
                .foregroundStyle(on ? SO.btAccent : .white.opacity(0.25))
                .shadow(color: on ? SO.btAccent : .clear, radius: 18)
        }
        .accessibilityHidden(true)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 17 — NETWORK
// ════════════════════════════════════════════════════════════

struct SONetwork: View {
    let variant: Int
    @EnvironmentObject var conn: ConnectivitySensorManager
    var body: some View {
        switch variant {
        case 0: NetSignalCity(conn: conn, net: conn.netStatus)
        case 1: NetThroughput(conn: conn, net: conn.netStatus)
        default: NetTree(conn: conn, net: conn.netStatus)
        }
    }
}

private func soDisplayNetworkValue(_ value: String?) -> String {
    guard let value, value != "N/A", value != "Unknown", value != "--", !value.isEmpty else { return "—" }
    return value
}

private struct NetSignalCity: View {
    @ObservedObject var conn: ConnectivitySensorManager
    @ObservedObject var net: NetworkStatusEngine
    @EnvironmentObject private var locManager: LocalizationManager

    private var localizedNetworkType: String {
        locManager.t("network." + conn.networkType.lowercased().replacingOccurrences(of: "-", with: ""))
    }

    /// 0 = SSID, 1 = interfaces on the path, 2 = protocols, 3 = cost flags (tap the skyline).
    @State private var infoMode = 0

    private var infoLine: (label: String, value: String) {
        let p = net.path
        switch infoMode {
        case 1:
            return ("Interfaces", p.interfaces.isEmpty ? "—" : p.interfaces.joined(separator: ", "))
        case 2:
            let parts = [p.supportsIPv4 ? "IPv4" : nil, p.supportsIPv6 ? "IPv6" : nil, p.supportsDNS ? "DNS" : nil]
                .compactMap { $0 }
            return ("Supports", parts.isEmpty ? "—" : parts.joined(separator: " · "))
        case 3:
            guard p.satisfied else { return ("Path", "—") }
            let parts = [p.isExpensive ? L("expensive") : nil, p.isConstrained ? L("low data mode") : nil]
                .compactMap { $0 }
            return ("Path", parts.isEmpty ? L("not expensive") : parts.joined(separator: " · "))
        default:
            return ("SSID", soDisplayNetworkValue(conn.wifiSSID))
        }
    }

    var body: some View {
        let lit = Int((net.path.qualityScore / 3 * 10).rounded())
        SOVariant(sensor: "NET", accent: SO.netAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.0, green: 0.10, blue: 0.18),
                                    Color(red: 0.0, green: 0.04, blue: 0.10)],
                           startPoint: .top, endPoint: .bottom))) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Signal City")
                Text(localizedNetworkType.uppercased())
                    .font(.system(size: 32, weight: .heavy)).tracking(ScreenText.spacing(2))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(SO.netAccent)
                    .shadow(color: SO.netAccent, radius: 12)
                    .padding(.top, 4)
                Spacer().frame(height: 18)
                skyline(lit: lit).frame(width: 300, height: 260)
                    .contentShape(Rectangle())
                    .soTappable(haptic: false) {
                        SOHaptics.tick()
                        infoMode = (infoMode + 1) % 4
                    }
                    .accessibilityLabel(L("Network path details"))
                    .accessibilityValue("\(infoLine.label) \(infoLine.value)")
                ConnHint("Tap the skyline for path details").frame(height: 12)
                HStack(spacing: 8) {
                    SOLabel(text: infoLine.label, size: 9)
                    Text(infoLine.value)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.horizontal, 18)
                SOLiveCaption(L("Lit towers = NWPath link quality (\(LS(net.path.linkQuality ?? (net.path.satisfied ? "connected" : "offline")))). iOS doesn't expose signal bars to apps."))
                    .padding(.horizontal, 24).padding(.top, 4)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.netAccent, items: [
                    .init(label: "TYPE",   value: localizedNetworkType),
                    .init(label: "ONLINE", value: conn.isConnectedToNetwork ? "YES" : "NO", accent: true),
                    .init(label: "RADIO",  value: soDisplayNetworkValue(net.cellular.services.first(where: \.isDataService)?.generation)),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
    }
    private func skyline(lit: Int) -> some View {
        ZStack(alignment: .bottom) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<10, id: \.self) { i in
                    let on = i < lit
                    Rectangle()
                        .fill(SO.netAccent.opacity(on ? 0.45 : 0.1))
                        .frame(width: 24, height: CGFloat(70 + i * 12))
                        .overlay(
                            VStack(spacing: 4) {
                                ForEach(0..<5, id: \.self) { _ in
                                    HStack(spacing: 2) {
                                        ForEach(0..<2, id: \.self) { _ in
                                            Rectangle().fill(.white.opacity(on ? 0.35 : 0.06))
                                                .frame(width: 5, height: 4)
                                        }
                                    }
                                }
                            }
                            .padding(.top, 8), alignment: .top
                        )
                }
            }
            VStack {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 28, weight: .black))
                    .foregroundStyle(lit > 0 ? SO.netAccent : .white.opacity(0.3))
                    .shadow(color: lit > 0 ? SO.netAccent : .clear, radius: 12)
                Rectangle().fill(lit > 0 ? SO.netAccent : .white.opacity(0.3)).frame(width: 2, height: 30)
            }
            .offset(y: -130) // stands on the two middle towers, clear of the connection name
        }
        .accessibilityHidden(true)
    }
}

/// Live interface byte counters (getifaddrs) → current down/up rate. This is
/// the traffic actually flowing, not link capacity.
@MainActor
private final class SOTrafficMeter: ObservableObject {
    @Published private(set) var down = SOLiveSeries(capacity: 60)
    @Published private(set) var up = SOLiveSeries(capacity: 60)
    private var timer: Timer?
    /// Per-interface counters from the previous tick (keyed by BSD name).
    private var last: [String: (rx: UInt64, tx: UInt64)] = [:]
    private var lastT: Double?

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        last = [:]
        lastT = nil
    }

    private func tick() {
        Task {
            let ifs = await netRunBlocking { NetInterfaces.snapshot() }
            var now: [String: (rx: UInt64, tx: UInt64)] = [:]
            for i in ifs where i.isUp && (i.kind == .wifi || i.kind == .cellular || i.kind == .ethernet) {
                now[i.name] = (i.rxBytes ?? 0, i.txBytes ?? 0)
            }
            let t = netNow()
            if let pt = lastT, t > pt {
                // Only interfaces present in both snapshots, so a link appearing or
                // vanishing can't fake a spike. 32-bit kernel counters may wrap.
                var drx: UInt64 = 0, dtx: UInt64 = 0
                for (name, c) in now {
                    guard let p = last[name] else { continue }
                    drx &+= c.rx >= p.rx ? c.rx - p.rx : (c.rx &+ (1 << 32)) &- p.rx
                    dtx &+= c.tx >= p.tx ? c.tx - p.tx : (c.tx &+ (1 << 32)) &- p.tx
                }
                down.add(Double(drx) * 8 / 1_000_000 / (t - pt))
                up.add(Double(dtx) * 8 / 1_000_000 / (t - pt))
            }
            last = now
            lastT = t
        }
    }
}

private struct NetThroughput: View {
    @ObservedObject var conn: ConnectivitySensorManager
    @ObservedObject var net: NetworkStatusEngine
    @StateObject private var traffic = SOTrafficMeter()
    @StateObject private var survey = NetworkSurveyor()
    private var unit: String { SOU.symbol(.bitrate) }
    /// The meter stores Mbps.
    private func speedText(_ mbps: Double) -> String {
        let v = SOU.converted(mbps, .bitrate)
        return v >= 10 ? String(format: "%.0f", v) : String(format: "%.2f", v)
    }

    var body: some View {
        let ping = survey.stats(for: "Internet")
        SOVariant(sensor: "NET", accent: SO.netAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Throughput · Mbps · live traffic", unit: .bitrate, unitPart: 1)
                Spacer().frame(height: 14)
                HStack(alignment: .top, spacing: 24) {
                    speedBlock(title: "DOWN", value: traffic.down.last, icon: "arrow.down")
                    speedBlock(title: "UP",   value: traffic.up.last,  icon: "arrow.up")
                }
                .soUnitsAction()
                .padding(.horizontal, 18)
                ConnHint("Tap speed for units · drag chart to read").frame(height: 10)
                SOTextLabel("LIVE TRAFFIC · NOT A SPEED TEST")
                    .font(.system(size: 11, weight: .heavy)).tracking(ScreenText.spacing(2))
                    .foregroundStyle(SO.netAccent)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Capsule().fill(SO.netAccent.opacity(0.15)))
                Spacer().frame(height: 14)
                SOLabel(text: "DOWN · last 60 s", size: 9).padding(.horizontal, 18)
                ConnScrubChart(values: traffic.down.values, accent: SO.netAccent, minSpan: 0.5, step: 1,
                               format: { "\(speedText($0)) \(unit)" })
                    .frame(height: 70).padding(.horizontal, 18).padding(.top, 6)
                SOLiveCaption("Bytes moving through Wi-Fi / cellular right now (interface counters). Ping is measured only when you start it.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 10)
                SOLiveButton(title: survey.isRunning ? "Stop ping" : "Tap to ping 1.1.1.1",
                             icon: survey.isRunning ? "stop.fill" : "waveform.path.ecg",
                             accent: SO.netAccent, active: survey.isRunning) {
                    if survey.isRunning { survey.stop() }
                    else { survey.start(gateway: net.path.primaryGateway, status: net) }
                }
                if let err = survey.lastError { SOLiveCaption(err).padding(.top, 4) }
                Spacer().frame(height: 10)
                SOTickerBar(accent: SO.netAccent, items: [
                    .init(label: "PING",   value: SOLiveFormat.opt(ping.avg, "%.0f ms")),
                    .init(label: "JITTER", value: SOLiveFormat.opt(ping.jitter, "%.1f ms")),
                    .init(label: "LOSS",   value: ping.sent > 0 ? String(format: "%.0f%%", ping.lossPercent) : "—", accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onAppear { traffic.start() }
        .onDisappear { traffic.stop(); survey.stop() }
    }
    private func speedBlock(title: String, value: Double?, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(SO.netAccent)
                SOLabel(text: title, size: 9)
            }
            (Text(value.map { speedText($0) } ?? "—")
                .font(.system(size: 64, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            + Text(" " + unit)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.5)))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .soReadout()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .soUnitReading(.bitrate, value: value, digits: 2)
    }
}

private struct NetTree: View {
    @ObservedObject var conn: ConnectivitySensorManager
    @ObservedObject var net: NetworkStatusEngine

    private var deviceAddress: String? {
        let kind: NetIfaceKind = net.path.primaryType == "Cellular" ? .cellular : .wifi
        return net.interfaces
            .filter { $0.kind == kind && $0.isUp }
            .flatMap(\.addresses)
            .first { $0.family == "IPv4" && !$0.isLinkLocal }?.address
    }

    private var linkText: String {
        switch net.path.primaryType {
        case "Wi-Fi": return soDisplayNetworkValue(conn.wifiSSID) == "—" ? L("Wi-Fi (SSID needs Location)") : "Wi-Fi · \(conn.wifiSSID)"
        case "Cellular":
            let d = net.cellular.services.first(where: \.isDataService)
            return L("Cellular · \(d?.radio ?? "—")")
        case "Disconnected": return L("No link")
        default: return LS(net.path.primaryType)
        }
    }

    /// Node whose full detail is shown (tap a node): 0 device, 1 gateway, 2 DNS, 3 internet.
    @State private var expanded: Int?

    /// Every routable address on the up Wi-Fi / cellular / wired interfaces.
    private var allAddresses: String? {
        let list = net.interfaces
            .filter { $0.isUp && ($0.kind == .wifi || $0.kind == .cellular || $0.kind == .ethernet) }
            .flatMap { i in i.addresses.filter { !$0.isLinkLocal }.map { "\(i.name) \($0.address)" } }
        return list.isEmpty ? nil : list.joined(separator: "\n")
    }

    private var pathFlags: String {
        let p = net.path
        var parts = p.interfaces
        if p.supportsIPv4 { parts.append("IPv4") }
        if p.supportsIPv6 { parts.append("IPv6") }
        if p.isExpensive { parts.append(L("expensive")) }
        if p.isConstrained { parts.append(L("low data mode")) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func detail(_ index: Int, short: String, full: String?) -> String {
        expanded == index ? (full ?? short) : short
    }

    private var gatewayShort: String {
        let p = net.path
        return p.primaryGateway ?? (p.primaryType == "Cellular" ? "gateway not reported on cellular" : "—")
    }

    private var dnsShort: String {
        net.dnsServers.map { $0.isEmpty ? "none reported" : $0.prefix(2).joined(separator: ", ") } ?? "—"
    }

    private var dnsFull: String? {
        guard let servers = net.dnsServers, !servers.isEmpty else { return nil }
        return servers.joined(separator: "\n")
    }

    var body: some View {
        let path = net.path
        SOVariant(sensor: "NET", accent: SO.netAccent) {
            SOStack(spacing: 14) {
                Spacer().frame(height: 4)
                VStack(spacing: 3) {
                    SOLabel(text: "Network Path · iPhone → World")
                    ConnHint("Tap a node for details")
                }
                node(0, icon: "iphone", text: UIDevice.current.localizedModel,
                     subtext: detail(0, short: deviceAddress ?? "no IPv4 address", full: allAddresses))
                connector
                node(1, icon: path.primaryType == "Cellular" ? "antenna.radiowaves.left.and.right" : "wifi.router",
                     text: path.primaryType == "Cellular" ? "Carrier network" : "Router / gateway",
                     subtext: detail(1, short: gatewayShort,
                                     full: path.gateways.isEmpty ? nil : path.gateways.joined(separator: "\n")))
                connector
                node(2, icon: "server.rack", text: "DNS",
                     subtext: detail(2, short: dnsShort, full: dnsFull))
                connector
                node(3, icon: "network", text: path.satisfied ? "INTERNET PATH" : "OFFLINE",
                     subtext: detail(3, short: path.satisfied ? L("\(linkText) · path satisfied") : (path.unsatisfiedReason ?? "no route"),
                                     full: path.satisfied ? pathFlags : nil),
                     accent: path.satisfied)
                SOLiveCaption("From NWPathMonitor + getifaddrs + the system resolver. \"Path satisfied\" means iOS has a route — no server was contacted.")
                    .padding(.horizontal, 24)
                Spacer(minLength: 12)
            }
        }
        .onAppear { net.refresh() }
    }
    private var connector: some View {
        Rectangle()
            .fill(LinearGradient(colors: [SO.netAccent.opacity(0.2), SO.netAccent.opacity(0.6)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 2, height: 26)
    }
    private func node(_ index: Int, icon: String, text: String, subtext: String, accent: Bool = false) -> some View {
        let open = expanded == index
        return HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(accent || open ? SO.netAccent : .white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(accent || open ? SO.netAccent.opacity(0.2) : Color.white.opacity(0.06)))
                .shadow(color: accent ? SO.netAccent : .clear, radius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(SOText.shown(text)).font(.system(size: 16, weight: .heavy)).foregroundStyle(.white)
                Text(SOText.shown(subtext))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(open ? 4 : 2).minimumScaleFactor(0.7)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white.opacity(open ? 0.85 : 0.5))
            }
            Spacer()
        }
        .padding(.horizontal, 30)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .soTappable(haptic: false) {
            SOHaptics.tick()
            withAnimation(.easeOut(duration: 0.18)) { expanded = open ? nil : index }
            net.refresh()   // re-read interfaces / DNS so the detail is current
        }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 18 — CAMERA
// ════════════════════════════════════════════════════════════

/// Real lens inventory from AVCaptureDevice discovery.
private struct SOLens: Hashable {
    let label: String
    let name: String
    /// Horizontal field of view of the lens's active format, degrees.
    var fov: Double? = nil
    /// Largest photo size any of its formats supports, megapixels.
    var megapixels: Double? = nil
    /// Closest focus distance, centimetres (nil when iOS doesn't report it).
    var minFocusCM: Double? = nil

    /// "Wide · 73° FOV · 48 MP · focus ≥ 12 cm" — only the parts iOS reported.
    var specText: String {
        var parts = [name]
        if let fov { parts.append(LF("%.0f° FOV", fov)) }
        if let megapixels { parts.append(String(format: "%.0f MP", megapixels)) }
        if let minFocusCM { parts.append(LF("focus ≥ %.0f cm", minFocusCM)) }
        return parts.joined(separator: " · ")
    }

    init(label: String, name: String, device: AVCaptureDevice? = nil) {
        self.label = label
        self.name = name
        guard let device else { return }
        let f = Double(device.activeFormat.videoFieldOfView)
        if f > 0 { fov = f }
        let pixels = device.formats
            .flatMap { $0.supportedMaxPhotoDimensions }
            .map { Double($0.width) * Double($0.height) }
            .max()
        if let pixels, pixels > 0 { megapixels = pixels / 1_000_000 }
        let mm = device.minimumFocusDistance
        if mm > 0 { minFocusCM = Double(mm) / 10 }
    }
}

private enum SOLensInventory {
    static func back() -> [SOLens] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
        let devs = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back).devices
        let dev: (AVCaptureDevice.DeviceType) -> AVCaptureDevice? = { t in devs.first { $0.deviceType == t } }
        var out: [SOLens] = []
        if let d = dev(.builtInUltraWideCamera) { out.append(SOLens(label: "0.5×", name: "Ultra Wide", device: d)) }
        if let d = dev(.builtInWideAngleCamera) { out.append(SOLens(label: "1×", name: "Wide", device: d)) }
        if let d = dev(.builtInTelephotoCamera) {
            out.append(SOLens(label: teleFactor().map { String(format: "%g×", $0) } ?? "TELE", name: "Telephoto", device: d))
        }
        return out
    }

    /// Telephoto magnification relative to the wide camera, from the virtual
    /// device's switch-over zoom factors.
    private static func teleFactor() -> Double? {
        if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            let f = triple.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue)
            if f.count >= 2, f[0] > 0 { return (f[1] / f[0] * 10).rounded() / 10 }
        }
        if let dual = AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back) {
            let f = dual.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue)
            if let first = f.first { return (first * 10).rounded() / 10 }
        }
        return nil
    }

    static var hasTrueDepth: Bool {
        AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) != nil
    }
}

struct SOCamera: View {
    let variant: Int
    @EnvironmentObject var cam: CameraSensorManager
    var body: some View {
        switch variant {
        case 0: CamLensBoard(cam: cam)
        case 1: CamViewfinder(cam: cam)
        default: CamAudio(cam: cam)
        }
    }
}

private struct CamLensBoard: View {
    @ObservedObject var cam: CameraSensorManager
    @State private var lenses: [SOLens] = []
    /// Lens whose specs are shown (tap a lens).
    @State private var selected: SOLens?
    @State private var hasTrueDepth = false
    var body: some View {
        SOVariant(sensor: "CAM", accent: SO.camAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Lens Board · capabilities")
                Spacer().frame(height: 8)
                Group {
                    if !lenses.isEmpty { ConnHint("Tap a lens for its specs") }
                }
                .frame(height: 16)
                lensRow.frame(height: 100)
                Group {
                    if let selected {
                        Text(selected.specText)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(SO.camAccent)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.horizontal, 18)
                    } else {
                        SOLiveCaption(lenses.isEmpty ? "No rear cameras found (Simulator?)." : "Rear lenses detected via AVCaptureDevice discovery.")
                    }
                }
                .padding(.top, 8)
                Spacer().frame(height: 20)
                VStack(spacing: 8) {
                    capRow("Front Camera", on: cam.isFrontCameraAvailable)
                    capRow("TrueDepth",    on: hasTrueDepth)
                    capRow("Rear Camera",  on: cam.isRearCameraAvailable)
                    capRow("Flash",        on: cam.isFlashAvailable)
                    capRow("Torch",        on: cam.isTorchAvailable)
                    capRow("Auth Granted", on: cam.cameraAccessGranted)
                }
                .padding(.horizontal, 30)
                Spacer(minLength: 12)
            }
        }
        .onAppear {
            // Device discovery is not free — do it once per appearance, not per render.
            lenses = SOLensInventory.back()
            hasTrueDepth = SOLensInventory.hasTrueDepth
        }
    }
    private var lensRow: some View {
        HStack(spacing: 18) {
            ForEach(lenses, id: \.self) { l in
                let on = selected == l
                Button {
                    SOHaptics.tick()
                    selected = on ? nil : l
                } label: {
                    ZStack {
                        Circle().fill(.black)
                        Circle().strokeBorder(SO.camAccent.opacity(on ? 1 : 0.6), lineWidth: on ? 4 : 2)
                        Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1).padding(8)
                        Circle().fill(SO.camAccent.opacity(on ? 0.25 : 0)).frame(width: 56, height: 56)
                        Circle().fill(.white.opacity(0.05)).frame(width: 56, height: 56)
                        Text(SOText.shown(l.label)).font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                    }
                    .frame(width: 86, height: 86)
                    .shadow(color: on ? SO.camAccent : .clear, radius: 10)
                    .contentShape(Circle())
                }
                .buttonStyle(SOPressStyle())
                .accessibilityLabel(L("\(SOText.shown(l.name)) lens \(SOText.shown(l.label))"))
                .accessibilityValue(on ? l.specText : "")
            }
        }
    }
    private func capRow(_ name: String, on: Bool) -> some View {
        HStack {
            Circle().fill(on ? .green : .red).frame(width: 8, height: 8)
                .shadow(color: on ? .green : .red, radius: 6)
            Text(SOText.shown(name)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            Text(SOText.shown(on ? "AVAIL" : "—"))
                .font(.system(size: 9, weight: .heavy)).tracking(ScreenText.spacing(2))
                .foregroundStyle(on ? .green : .red.opacity(0.6))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CamViewfinder: View {
    @ObservedObject var cam: CameraSensorManager
    @State private var lenses: [SOLens] = []
    /// Lens whose real field of view the frame shows (tap a chip or the viewfinder).
    @State private var selected: SOLens?

    private func select(_ lens: SOLens) {
        SOHaptics.tick()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selected = lens }
    }
    private func cycleLens() {
        guard !lenses.isEmpty else { SOHaptics.thud(); return }
        let i = selected.flatMap { lenses.firstIndex(of: $0) } ?? -1
        select(lenses[(i + 1) % lenses.count])
    }
    /// Linear size of the selected lens's view relative to the widest lens (tan of half-FOV).
    private var fovScale: Double? {
        guard let f = selected?.fov, let widest = lenses.compactMap(\.fov).max(), widest > 0, widest < 179 else { return nil }
        let r = tan(f / 2 * .pi / 180) / tan(widest / 2 * .pi / 180)
        return max(0.08, min(1, r))
    }

    var body: some View {
        SOVariant(sensor: "CAM", accent: SO.camAccent, bg: .custom(
            LinearGradient(colors: [Color.black, Color(white: 0.05)],
                           startPoint: .top, endPoint: .bottom))) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 8)
                viewfinder.frame(maxWidth: .infinity)
                    .overlay(alignment: .top) { fovLabel.padding(.top, 26) }
                    .overlay(alignment: .bottom) {
                        if lenses.count > 1 { ConnHint("Tap to switch lens").padding(.bottom, 26) }
                    }
                    .contentShape(Rectangle())
                    .soTappable(haptic: false) { cycleLens() }
                    .accessibilityHidden(true)   // the lens chips below are the accessible control
                Spacer().frame(height: 7)
                zoomLadder
                SOLiveCaption(LF("Lenses on this device · max zoom %.0f×. Live preview lives in the Camera Toolbox.", cam.maxZoomFactor))
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer(minLength: 12)
            }
        }
        .onAppear {
            lenses = SOLensInventory.back()
            if selected == nil { selected = lenses.first { $0.label == "1×" } ?? lenses.first }
        }
    }
    @ViewBuilder private var fovLabel: some View {
        if let l = selected, let fov = l.fov {
            SOFormattedLabel(format: "%@ · %@ field of view", values: [SOText.shown(l.name), String(format: "%.0f°", fov)],
                             size: 9, opacity: 0.8)
        }
    }
    private var viewfinder: some View {
        ZStack {
            Rectangle().fill(.black)
            if let scale = fovScale {
                // What this lens sees, relative to the widest lens on the device.
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(SO.camAccent.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: 250 * scale, height: 290 * scale)
            }
            VStack {
                HStack {
                    cornerBracket(corners: [.topLeft])
                    Spacer()
                    cornerBracket(corners: [.topRight])
                }
                Spacer()
                HStack {
                    cornerBracket(corners: [.bottomLeft])
                    Spacer()
                    cornerBracket(corners: [.bottomRight])
                }
            }
            .padding(20)
            ZStack {
                Rectangle().fill(.white.opacity(0.4)).frame(width: 60, height: 1)
                Rectangle().fill(.white.opacity(0.4)).frame(width: 1, height: 60)
                Circle().strokeBorder(SO.camAccent, lineWidth: 1).frame(width: 80, height: 80)
            }
            VStack(spacing: 0) {
                Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5)
                Spacer()
                Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5)
            }
            HStack(spacing: 0) {
                Rectangle().fill(.white.opacity(0.15)).frame(width: 0.5)
                Spacer()
                Rectangle().fill(.white.opacity(0.15)).frame(width: 0.5)
            }
            SOLabel(text: "NO PREVIEW", size: 9, opacity: 0.35).offset(y: 60)
        }
        .frame(height: 340)
        .accessibilityHidden(true)
    }
    private func cornerBracket(corners: [UIRectCorner]) -> some View {
        Path { p in
            p.move(to: .init(x: 0, y: 14))
            p.addLine(to: .init(x: 0, y: 0))
            p.addLine(to: .init(x: 14, y: 0))
        }
        .stroke(SO.camAccent, lineWidth: 2)
        .frame(width: 14, height: 14)
        .scaleEffect(x: corners.contains(.topRight) || corners.contains(.bottomRight) ? -1 : 1,
                     y: corners.contains(.bottomLeft) || corners.contains(.bottomRight) ? -1 : 1)
    }
    private var zoomLadder: some View {
        HStack(spacing: 8) {
            if lenses.isEmpty {
                SOLabel(text: "no rear lenses found", size: 9)
            }
            ForEach(lenses, id: \.self) { l in
                let on = selected == l
                Button { select(l) } label: {
                    VStack(spacing: 2) {
                        Text(SOText.shown(l.label))
                            .font(.system(size: 11, weight: .heavy))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(on ? SO.camAccent : Color.white.opacity(0.06)))
                            .foregroundStyle(on ? .black : .white.opacity(0.7))
                        Text(SOText.shown(l.name).uppercased()).font(.system(size: 7, weight: .heavy)).foregroundStyle(.white.opacity(0.4))
                    }
                    .frame(minWidth: 52, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SOPressStyle())
                .accessibilityLabel(L("\(SOText.shown(l.name)) lens \(SOText.shown(l.label))"))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Real microphone level meter (AVAudioEngine input tap), started on demand.
@MainActor
private final class SOMicMeter: ObservableObject {
    @Published private(set) var levels: [Float] = []   // dBFS per channel
    @Published private(set) var peaks: [Float] = []
    /// Loudest level (any channel) since the meter started or the user reset it.
    @Published private(set) var sessionPeak: Float?
    @Published private(set) var running = false
    @Published private(set) var status: String?
    private let engine = AVAudioEngine()
    private var starting = false

    func toggle() { running ? stop() : start() }

    func start() {
        guard !running, !starting else { return }
        starting = true
        AVAudioApplication.requestRecordPermission { granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.starting = false
                if granted { self.begin() }
                else { self.status = "Microphone access is off for All Sensors (Settings › Privacy › Microphone)." }
            }
        }
    }

    private func begin() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
            try session.setActive(true)
        } catch {
            status = L("Audio session error: \(error.localizedDescription)")
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            status = "No audio input available."
            return
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format,
                         block: Self.makeTap { [weak self] out in
                             Task { @MainActor in self?.apply(out) }
                         })
        do {
            try engine.start()
            running = true
            status = nil
        } catch {
            input.removeTap(onBus: 0)
            status = L("Couldn't start the microphone: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        running = false
        levels = []
        peaks = []
        sessionPeak = nil
    }

    /// Drops the peak-hold markers and the session peak back to the current level.
    func resetPeak() {
        peaks = levels
        sessionPeak = levels.max()
    }

    private func apply(_ out: [Float]) {
        guard running else { return }
        levels = out
        if peaks.count != out.count { peaks = out }
        peaks = zip(peaks, out).map { max($1, $0 - 0.5) }
        if let m = out.max(), m > (sessionPeak ?? -.infinity) { sessionPeak = m }
    }

    /// Built outside the main actor: runs on the realtime audio thread.
    nonisolated private static func makeTap(_ sink: @escaping @Sendable ([Float]) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var out: [Float] = []
            for c in 0..<Int(buffer.format.channelCount) {
                let p = data[c]
                var sum: Float = 0
                for i in 0..<n { sum += p[i] * p[i] }
                let rms = (sum / Float(n)).squareRoot()
                out.append(20 * log10(max(rms, 1e-6)))
            }
            sink(out)
        }
    }
}

private struct CamAudio: View {
    @ObservedObject var cam: CameraSensorManager
    @StateObject private var mic = SOMicMeter()
    var body: some View {
        SOVariant(sensor: "CAM", accent: SO.camAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: mic.levels.count >= 2 ? "Audio · Stereo VU" : "Audio · Mic VU")
                peakLine.frame(height: 16)
                vu.frame(width: 240, height: 280)
                    .contentShape(Rectangle())
                    .soTappable(haptic: false) {
                        if mic.running { SOHaptics.thud(); mic.resetPeak() } else { SOHaptics.tap(); mic.toggle() }
                    }
                SOLiveCaption(mic.status ?? (mic.running
                    ? "Live microphone RMS level in dBFS (−60 … 0). Audio is not recorded or stored."
                    : "Tap to meter the microphone. Audio is analysed on-device and never stored."))
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer(minLength: 10)
                SOLiveButton(title: mic.running ? "Stop meter" : "Tap to meter mic",
                             icon: mic.running ? "stop.fill" : "mic.fill",
                             accent: SO.camAccent, active: mic.running) { mic.toggle() }
                Spacer().frame(height: 10)
                SOTickerBar(accent: SO.camAccent, items: [
                    .init(label: "SR",  value: cam.audioSampleRate > 0 ? "\(Int(cam.audioSampleRate)) Hz" : "—"),
                    .init(label: "CH",  value: mic.running ? "\(mic.levels.count)" : "\(cam.audioInputChannels)"),
                    .init(label: L("LEVEL", meaning: "sound"), value: mic.levels.first.map { String(format: "%.0f dB", $0) } ?? "—", accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onDisappear { mic.stop() }
    }
    @ViewBuilder private var peakLine: some View {
        if mic.running {
            HStack(spacing: 8) {
                SOFormattedLabel(format: "Peak level %@",
                                 value: mic.sessionPeak.map { String(format: "%.0f dB", $0) } ?? "—",
                                 size: 8.5, opacity: 0.85)
                ConnHint("Tap meters to reset peak")
            }
        } else {
            ConnHint("Tap the meters to start")
        }
    }
    private var vu: some View {
        let chans = mic.levels.isEmpty ? [Float?](repeating: nil, count: 2) : mic.levels.prefix(2).map { Optional($0) }
        return HStack(alignment: .bottom, spacing: 30) {
            ForEach(Array(chans.enumerated()), id: \.offset) { i, db in
                vuMeter(db: db, peak: i < mic.peaks.count ? mic.peaks[i] : nil,
                        channel: chans.count == 1 ? "MIC" : (i == 0 ? "L" : "R"))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mic.levels.first.map { LF("Microphone level %.0f decibels", $0) } ?? L("Microphone meter off"))
    }
    private func norm(_ db: Float?) -> Double { db.map { Double(max(0, min(1, ($0 + 60) / 60))) } ?? 0 }
    private func vuMeter(db: Float?, peak: Float?, channel: String) -> some View {
        VStack(spacing: 8) {
            Text(SOText.shown(channel)).font(.system(size: 14, weight: .heavy)).foregroundStyle(SO.camAccent)
            ZStack(alignment: .bottom) {
                Rectangle().fill(.white.opacity(0.06)).frame(width: 60, height: 240)
                Rectangle()
                    .fill(LinearGradient(colors: [.red, .yellow, .green], startPoint: .top, endPoint: .bottom))
                    .frame(width: 60, height: max(db == nil ? 0 : 4, 240 * norm(db)))
                    .shadow(color: SO.camAccent, radius: 12)
                if let peak {
                    Rectangle().fill(.white).frame(width: 60, height: 2)
                        .offset(y: -240 * norm(peak))
                }
            }
            .frame(height: 240, alignment: .bottom)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 19 — LIGHT
// ════════════════════════════════════════════════════════════
//
// iOS gives apps no ambient-light (lux) API. Variants show the screen
// brightness (which follows auto-brightness) or, on request, measure the
// front camera's real luma + exposure-derived brightness.

struct SOLight: View {
    let variant: Int
    @EnvironmentObject var env: EnvironmentSensorManager
    var body: some View {
        switch variant {
        case 0: LightLuxMeter(env: env)
        case 1: LightLamp(env: env)
        default: LightCamLux()
        }
    }
}

private struct LightLuxMeter: View {
    @ObservedObject var env: EnvironmentSensorManager
    /// Brightness the user pinned as a reference (tap the gauge).
    @State private var pinned: Double?
    var body: some View {
        let val = env.screenBrightness
        SOVariant(sensor: "LIGHT", accent: SO.lightAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Lux Meter · brightness proxy")
                Spacer().frame(height: 12)
                SORadialGauge(value: max(0, min(1, val)),
                              label: "screen brightness",
                              valueText: String(format: "%.0f%%", val * 100),
                              accent: SO.lightAccent, ticks: 14, size: 250)
                    .contentShape(Circle())
                    .soTappable(haptic: false) {
                        SOHaptics.thud()
                        pinned = pinned == nil ? val : nil
                    }
                    .accessibilityHint(L("Pins the current brightness as a reference"))
                Group {
                    if let pinned {
                        SOFormattedLabel(format: "Pinned %@ · change %@",
                                         values: [String(format: "%.0f%%", pinned * 100),
                                                  String(format: "%+.0f%%", (val - pinned) * 100)],
                                         size: 9, opacity: 0.85)
                    } else {
                        ConnHint("Tap the gauge to pin a reference")
                    }
                }
                .frame(height: 12)
                SOTextLabel("NO LUX API · PROXY")
                    .font(.system(size: 11, weight: .heavy)).tracking(ScreenText.spacing(2))
                    .foregroundStyle(SO.lightAccent)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Capsule().fill(SO.lightAccent.opacity(0.15)))
                SOLiveCaption("iOS doesn't expose the ambient light sensor. With Auto-Brightness on, screen brightness follows room light — use the CAM LUX tab for a camera-based estimate.")
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer(minLength: 12)
                SOTickerBar(accent: SO.lightAccent, items: [
                    .init(label: "BRIGHT", value: String(format: "%.0f%%", val * 100), accent: true),
                    .init(label: "LUX",    value: "—"),
                    .init(label: "MODE",   value: "PROXY"),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
    }
}

private struct LightLamp: View {
    @ObservedObject var env: EnvironmentSensorManager
    /// Lowest / highest brightness seen while this screen is open (tap the lamp to restart).
    @State private var low: Double?
    @State private var high: Double?
    var body: some View {
        let val = env.screenBrightness
        SOVariant(sensor: "LIGHT", accent: SO.lightAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.18, green: 0.14, blue: 0.05),
                                    Color(red: 0.05, green: 0.04, blue: 0.0)],
                           startPoint: .top, endPoint: .bottom))) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Lamp Metaphor")
                Spacer().frame(height: 8)
                ConnHint("Tap the lamp to restart the range").frame(height: 16)
                lamp(level: val).frame(width: 280, height: 280)
                    .contentShape(Rectangle())
                    .soTappable(haptic: false) {
                        SOHaptics.thud()
                        low = val; high = val
                    }
                    .accessibilityLabel(L("Restart brightness range"))
                SOFormattedLabel(format: "Low %@ · High %@",
                                 values: [low.map { String(format: "%.0f%%", $0 * 100) } ?? "—",
                                          high.map { String(format: "%.0f%%", $0 * 100) } ?? "—"],
                                 size: 10, opacity: 0.8)
                    .frame(height: 18)
                Text(String(format: "%.0f%%", val * 100))
                    .font(.system(size: 80, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(SO.lightAccent)
                    .shadow(color: SO.lightAccent, radius: 24)
                SOLiveCaption("Screen brightness (UIScreen) — follows Auto-Brightness and the Control Center slider.")
                    .padding(.horizontal, 24).padding(.top, 4)
                Spacer(minLength: 12)
            }
        }
        .onAppear { low = val; high = val }
        .onChange(of: env.screenBrightness) { _, v in
            low = min(low ?? v, v)
            high = max(high ?? v, v)
        }
    }
    private func lamp(level: Double) -> some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [SO.lightAccent.opacity(0.8 * level), SO.lightAccent.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: 200))
                .frame(width: 340, height: 340)
            Circle()
                .fill(SO.lightAccent.opacity(level))
                .frame(width: 140, height: 140)
                .shadow(color: SO.lightAccent, radius: 32)
            Circle()
                .strokeBorder(.white.opacity(0.3), lineWidth: 1)
                .frame(width: 140, height: 140)
        }
        .accessibilityHidden(true)
    }
}

/// Front-camera luma + EXIF brightness sampler (runs on its own queue).
private final class SOLumaCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "com.1moby.allsensors.showoff.luma", qos: .userInitiated)
    var onSample: (@Sendable (Double, Double?) -> Void)?
    private var lastSample = 0.0

    /// Call on `queue`.
    func configure() -> String? {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(for: .video) else { return "No camera available." }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.low) { session.sessionPreset = .low }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { return "Camera input unavailable." }
            session.addInput(input)
        } catch {
            return L("Camera error: \(error.localizedDescription)")
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return "Camera output unavailable." }
        session.addOutput(output)
        return nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastSample >= 0.2, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastSample = now
        guard let luma = Self.averageLuma(pb) else { return }
        var bv: Double?
        if let exif = CMGetAttachment(sampleBuffer, key: kCGImagePropertyExifDictionary, attachmentModeOut: nil) as? [String: Any] {
            bv = (exif[kCGImagePropertyExifBrightnessValue as String] as? NSNumber)?.doubleValue
        }
        onSample?(luma, bv)
    }

    /// Mean of plane 0 (Y) on a coarse grid, 0…255.
    static func averageLuma(_ pb: CVPixelBuffer) -> Double? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard CVPixelBufferGetPlaneCount(pb) >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let step = max(4, max(w, h) / 48)
        var sum = 0, n = 0
        var y = step / 2
        while y < h {
            var x = step / 2
            while x < w { sum += Int(ptr[y * row + x]); n += 1; x += step }
            y += step
        }
        return n > 0 ? Double(sum) / Double(n) : nil
    }
}

@MainActor
private final class SOLumaMeter: ObservableObject {
    @Published private(set) var luma = SOLiveSeries(capacity: 150)
    @Published private(set) var brightnessValue: Double?
    @Published private(set) var running = false
    @Published private(set) var status: String?
    private var capture: SOLumaCapture?
    private var starting = false

    func toggle() { running ? stop() : start() }

    func start() {
        guard !running, !starting, capture == nil else { return }
        starting = true
        AVCaptureDevice.requestAccess(for: .video) { granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.starting = false
                if granted { self.begin() }
                else { self.status = "Camera access is off for All Sensors (Settings › Privacy › Camera)." }
            }
        }
    }

    private func begin() {
        let cap = SOLumaCapture()
        cap.onSample = { [weak self] l, bv in
            Task { @MainActor in
                guard let self, self.running else { return }
                self.luma.add(l)
                self.brightnessValue = bv
            }
        }
        capture = cap
        running = true
        status = nil
        luma.reset()
        cap.queue.async { [weak self] in
            if let err = cap.configure() {
                Task { @MainActor in self?.status = err; self?.running = false }
                return
            }
            cap.session.startRunning()
        }
    }

    func stop() {
        guard let cap = capture else { return }
        running = false
        capture = nil
        cap.queue.async { cap.session.stopRunning() }
    }

    /// Restarts min / avg / max and the chart from the next sample.
    func resetStats() { luma.reset() }

    /// APEX Bv → approximate illuminance: EV100 = Bv + 5, lux ≈ 2.5 · 2^EV100
    /// (= 80 · 2^Bv). Rough estimate.
    var luxEstimate: Double? { brightnessValue.map { 2.5 * pow(2, $0 + 5) } }
}

private struct LightCamLux: View {
    @StateObject private var meter = SOLumaMeter()
    var body: some View {
        let s = meter.luma
        SOVariant(sensor: "LIGHT", accent: SO.lightAccent) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Camera Luminance")
                Spacer().frame(height: 10)
                SOHero(text: s.last.map { String(format: "%.0f", $0) } ?? "—", size: 120,
                       color: SO.lightAccent, glow: SO.lightAccent)
                    .lineLimit(1).minimumScaleFactor(0.5)
                SOTextLabel("FRONT-CAM AVG LUMA")
                    .font(.system(size: 12, weight: .heavy)).tracking(ScreenText.spacing(3))
                    .foregroundStyle(.white.opacity(0.5))
                Text(meter.luxEstimate.map { L("≈ \(SOU.text($0, .illuminance, digits: 0)) (estimate)") } ?? L("lux estimate —"))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 6)
                    .soReadout()
                Spacer().frame(height: 6)
                ConnHint("Drag chart to read · tap stats to reset").frame(height: 14)
                SOLabel(text: "LUMA 0–255 · last 30 s · 5 Hz", size: 9).padding(.horizontal, 18)
                ConnScrubChart(values: s.values, accent: SO.lightAccent, range: 0...255,
                               placeholder: meter.running ? "Starting camera…" : "Tap to measure",
                               step: 0.2, format: { String(format: "%.0f", $0) })
                    .frame(height: 90).padding(.horizontal, 18).padding(.top, 6)
                SOLiveCaption(meter.status ?? "Average brightness of the front camera image (auto-exposed, so it's relative). Lux is derived from the camera's EXIF brightness value — a rough estimate.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 10)
                SOLiveButton(title: meter.running ? "Stop camera" : "Tap to measure",
                             icon: meter.running ? "stop.fill" : "camera.fill",
                             accent: SO.lightAccent, active: meter.running) { meter.toggle() }
                Spacer().frame(height: 10)
                SOTickerBar(accent: SO.lightAccent, items: [
                    .init(label: "MIN",  value: SOLiveFormat.opt(s.min, "%.0f")),
                    .init(label: "AVG",  value: SOLiveFormat.opt(s.mean, "%.0f"), accent: true),
                    .init(label: "MAX",  value: SOLiveFormat.opt(s.max, "%.0f")),
                ])
                .contentShape(Rectangle())
                .soTappable(haptic: false) {
                    SOHaptics.thud()
                    meter.resetStats()
                }
                .accessibilityHint(L("Resets minimum, average and maximum"))
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onDisappear { meter.stop() }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 20 — PROXIMITY
// ════════════════════════════════════════════════════════════

/// Proximity transitions observed since Proximity Show-Off was first opened.
@MainActor
private final class SOProximityLog: ObservableObject {
    static let shared = SOProximityLog()
    struct Change { let t: Date; let near: Bool }
    @Published private(set) var changes: [Change] = []
    @Published private(set) var nearEntries = 0
    @Published private(set) var farEntries = 0
    @Published private(set) var completedNear = 0
    private(set) var closedNearTime: TimeInterval = 0
    private(set) var nearSince: Date?
    private(set) var startedAt: Date?
    private var cancellable: AnyCancellable?

    func start(_ env: EnvironmentSensorManager) {
        guard startedAt == nil else { return }
        startedAt = Date()
        cancellable = env.$proximityState
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] near in self?.record(near) }
    }

    private func record(_ near: Bool) {
        let now = Date()
        let isInitial = changes.isEmpty
        changes.append(Change(t: now, near: near))
        if changes.count > 500 { changes.removeFirst(changes.count - 500) }
        if near {
            if !isInitial { nearEntries += 1 }
            nearSince = now
        } else {
            if !isInitial { farEntries += 1 }
            if let s = nearSince {
                closedNearTime += now.timeIntervalSince(s)
                completedNear += 1
                nearSince = nil
            }
        }
    }

    /// User reset: counts, near-time and the timeline restart from the current state.
    func reset(near: Bool) {
        let now = Date()
        changes = [Change(t: now, near: near)]
        nearEntries = 0
        farEntries = 0
        completedNear = 0
        closedNearTime = 0
        nearSince = near ? now : nil
    }

    func totalNear(at now: Date) -> TimeInterval {
        closedNearTime + (nearSince.map { now.timeIntervalSince($0) } ?? 0)
    }

    func isNear(at t: Date) -> Bool? {
        guard let first = changes.first, t >= first.t else { return nil }
        return changes.last { $0.t <= t }?.near
    }
}

struct SOProx: View {
    let variant: Int
    @EnvironmentObject var env: EnvironmentSensorManager
    var body: some View {
        Group {
            switch variant {
            case 0: ProxRipple(env: env)
            case 1: ProxToggle(env: env)
            default: ProxEarpiece(env: env)
            }
        }
        .onAppear { SOProximityLog.shared.start(env) }
    }
}

private let soNoProxDetail = "This device has no proximity sensor (iPads and the Simulator don't), so iOS can't report near / far."

private struct ProxRipple: View {
    @ObservedObject var env: EnvironmentSensorManager
    @ObservedObject private var log = SOProximityLog.shared
    /// Show how long the sensor has held its current state (tap the ear).
    @State private var showSince = false

    @ViewBuilder private var stateLine: some View {
        if showSince, let last = log.changes.last {
            // The first entry is when logging began, not a real transition → "at least".
            let format = log.changes.count > 1 ? "In this state for %@" : "In this state for at least %@"
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                SOFormattedLabel(format: format,
                                 value: SOLiveFormat.clock(ctx.date.timeIntervalSince(last.t)),
                                 size: 10, opacity: 0.85)
            }
        } else {
            ConnHint("Tap the ear for time in this state")
        }
    }

    var body: some View {
        let near = env.proximityState
        SOVariant(sensor: "PROX", accent: SO.proxAccent) {
            SOLiveGate(available: env.isProximityMonitoringEnabled, icon: "sensor",
                       title: "No proximity sensor", detail: soNoProxDetail, accent: SO.proxAccent) {
                SOStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Proximity · ripple")
                    Spacer().frame(height: 14)
                    Text(SOText.shown(near ? "NEAR" : "FAR"))
                        .font(.system(size: 80, weight: .heavy)).tracking(ScreenText.spacing(6))
                        .foregroundStyle(near ? SO.proxAccent : .white.opacity(0.5))
                        .shadow(color: near ? SO.proxAccent : .clear, radius: 24)
                    stateLine.frame(height: 18)
                    Group {
                        if near { SOTick { t in ripple(t: t, on: true) } } else { ripple(t: 0, on: false) }
                    }
                    .frame(width: 300, height: 260)
                    .contentShape(Rectangle())
                    .soTappable(haptic: false) {
                        SOHaptics.tick()
                        showSince.toggle()
                    }
                    .accessibilityLabel(L("Time in current state"))
                    SOLiveCaption("Cover the earpiece to trigger it — iOS dims the screen while NEAR.")
                        .padding(.horizontal, 24).padding(.top, 6)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.proxAccent, items: [
                        .init(label: "STATE",   value: near ? "NEAR" : "FAR", accent: near),
                        .init(label: "ENABLED", value: env.isProximityMonitoringEnabled ? "YES" : "NO"),
                        .init(label: "SENSOR",  value: env.isProximityMonitoringEnabled ? "PRESENT" : "NONE"),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
    private func ripple(t: Double, on: Bool) -> some View {
        ZStack {
            if on {
                ForEach(0..<5, id: \.self) { i in
                    let phase = (t * 0.5 + Double(i) * 0.4).truncatingRemainder(dividingBy: 2.5)
                    Circle()
                        .strokeBorder(SO.proxAccent.opacity(max(0, 1 - phase / 2.5)), lineWidth: 2)
                        .frame(width: CGFloat(80 + phase * 90), height: CGFloat(80 + phase * 90))
                }
            }
            Circle().fill(SO.proxAccent.opacity(on ? 0.3 : 0.08)).frame(width: 80, height: 80)
            Image(systemName: "ear.fill").font(.system(size: 48))
                .foregroundStyle(on ? SO.proxAccent : .white.opacity(0.3))
        }
        .accessibilityHidden(true)
    }
}

private struct ProxToggle: View {
    @ObservedObject var env: EnvironmentSensorManager
    @ObservedObject private var log = SOProximityLog.shared
    /// Bin (0…59, oldest → newest) under the finger while scrubbing the timeline.
    @State private var scrubBin: Int?

    private func scrub(to x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        let bin = max(0, min(59, Int(x / width * 60)))
        if bin != scrubBin { scrubBin = bin; SOHaptics.tick() }
    }

    @ViewBuilder private func timelineLabel(now: Date) -> some View {
        if let bin = scrubBin {
            let age = Double(59 - bin) * 5
            let near = log.isNear(at: now.addingTimeInterval(-age))
            SOFormattedLabel(format: "%@ ago · %@",
                             values: [SOLiveFormat.clock(age), near == nil ? "—" : (near == true ? "NEAR" : "FAR")],
                             size: 9, opacity: 0.95)
        } else {
            SOLabel(text: "STATE · last 5 min", size: 9)
        }
    }

    var body: some View {
        SOVariant(sensor: "PROX", accent: SO.proxAccent) {
            SOLiveGate(available: env.isProximityMonitoringEnabled, icon: "sensor",
                       title: "No proximity sensor", detail: soNoProxDetail, accent: SO.proxAccent) {
                SOStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "NEAR / FAR · scoreboard")
                    Spacer().frame(height: 18)
                    HStack(spacing: 0) {
                        panel("NEAR", count: log.nearEntries, active: env.proximityState)
                        panel("FAR",  count: log.farEntries, active: !env.proximityState)
                    }
                    .contentShape(Rectangle())
                    .soTappable(haptic: false) {
                        SOHaptics.thud()
                        log.reset(near: env.proximityState)
                    }
                    .accessibilityHint(L("Resets the counters"))
                    .padding(.horizontal, 18)
                    SOLiveCaption("Transitions counted since Proximity Show-Off opened.")
                        .padding(.top, 8)
                    ConnHint("Tap the counters to reset · drag the bar to read").frame(height: 18)
                    TimelineView(.periodic(from: .now, by: 5)) { ctx in
                        VStack(spacing: 4) {
                            timelineLabel(now: ctx.date)
                            transitionBar(now: ctx.date)
                                .frame(height: 36)
                                .padding(.vertical, 4)
                                .overlay {
                                    GeometryReader { geo in
                                        Color.clear
                                            .contentShape(Rectangle())
                                            .gesture(
                                                DragGesture(minimumDistance: 0)
                                                    .onChanged { g in scrub(to: g.location.x, width: geo.size.width) }
                                                    .onEnded { _ in scrubBin = nil }
                                            )
                                    }
                                }
                                .soInteractive()
                        }
                    }
                    .padding(.horizontal, 18)
                    Spacer(minLength: 12)
                }
            }
        }
    }
    private func panel(_ l: String, count: Int, active: Bool) -> some View {
        VStack(spacing: 8) {
            SOLabel(text: l, size: 12, opacity: active ? 1 : 0.4)
            Text("\(count)")
                .font(.system(size: 96, weight: .heavy))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.4)
                .foregroundStyle(active ? SO.proxAccent : .white.opacity(0.3))
                .shadow(color: active ? SO.proxAccent : .clear, radius: 18)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .background(.white.opacity(active ? 0.06 : 0.02))
        .cornerRadius(14)
        .accessibilityElement(children: .combine)
    }
    /// 60 bins × 5 s: lit = NEAR during that bin, dim = FAR, empty = before logging started.
    private func transitionBar(now: Date) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<60, id: \.self) { i in
                let t = now.addingTimeInterval(-Double(59 - i) * 5)
                let near = log.isNear(at: t)
                Rectangle()
                    .fill(near == true ? SO.proxAccent : Color.white.opacity(near == nil ? 0.03 : 0.12))
                    .overlay { if i == scrubBin { Rectangle().fill(.white.opacity(0.85)) } }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ProxEarpiece: View {
    @ObservedObject var env: EnvironmentSensorManager
    @ObservedObject private var log = SOProximityLog.shared
    var body: some View {
        SOVariant(sensor: "PROX", accent: SO.proxAccent) {
            SOLiveGate(available: env.isProximityMonitoringEnabled, icon: "sensor",
                       title: "No proximity sensor", detail: soNoProxDetail, accent: SO.proxAccent) {
                // The clock only advances while NEAR, so the 1 Hz tick is paused when FAR
                // (the total is then a closed sum that doesn't depend on the date).
                TimelineView(.animation(minimumInterval: 1, paused: !env.proximityState)) { ctx in
                    let total = log.totalNear(at: ctx.date)
                    let avg = log.completedNear > 0 ? log.closedNearTime / Double(log.completedNear) : nil
                    SOStack(spacing: 0) {
                        Spacer().frame(height: 12)
                        SOLabel(text: "Time near earpiece")
                        Spacer().frame(height: 14)
                        Text(SOLiveFormat.clock(total))
                            .font(.system(size: 96, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.4)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .contentShape(Rectangle())
                            .soTappable(haptic: false) {
                                SOHaptics.thud()
                                log.reset(near: env.proximityState)
                            }
                            .accessibilityHint(L("Resets the timer"))
                        Text(total >= 3600 ? "H:MM:SS" : "M:SS").font(.system(size: 11, weight: .heavy)).tracking(ScreenText.spacing(3))
                            .foregroundStyle(.white.opacity(0.4))
                        Spacer().frame(height: 6)
                        ConnHint("Tap the timer to reset").frame(height: 16)
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.system(size: 120, weight: .light))
                            .foregroundStyle(env.proximityState ? SO.proxAccent : .white.opacity(0.3))
                            .shadow(color: env.proximityState ? SO.proxAccent : .clear, radius: 18)
                            .accessibilityHidden(true)
                        SOLiveCaption("Total time the sensor reported NEAR since Proximity Show-Off opened.")
                            .padding(.horizontal, 24).padding(.top, 8)
                        Spacer(minLength: 12)
                        SOTickerBar(accent: SO.proxAccent, items: [
                            .init(label: "EVENTS", value: "\(log.nearEntries)"),
                            .init(label: "AVG",    value: avg.map { SOLiveFormat.clock($0) } ?? "—"),
                            .init(label: "TOTAL",  value: SOLiveFormat.clock(total), accent: true),
                        ])
                        .padding(.horizontal, 18)
                        Spacer().frame(height: 12)
                    }
                }
            }
        }
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 21 — TORCH
// ════════════════════════════════════════════════════════════

private let soNoTorchDetail = "This device (or the Simulator) has no camera torch."

struct SOTorch: View {
    let variant: Int
    @EnvironmentObject var cam: CameraSensorManager
    var body: some View {
        switch variant {
        case 0: TorchSwitch(cam: cam)
        case 1: TorchLighthouse(cam: cam)
        default: TorchColorTemp(cam: cam)
        }
    }
}

private struct TorchSwitch: View {
    @ObservedObject var cam: CameraSensorManager
    /// The torch was lit from this screen, so this screen turns it off on leaving.
    @State private var litHere = false

    /// 10 % steps: `setTorch` locks the capture device, so only call it when the step changes.
    private func setStep(_ step: Int) {
        let s = max(0, min(10, step))
        guard s != Int((cam.torchLevel * 10).rounded()) else { return }
        cam.setTorch(level: Float(s) / 10)
        litHere = s > 0
        SOHaptics.tick()
    }

    var body: some View {
        SOVariant(sensor: "TORCH", accent: SO.torchAccent) {
            SOLiveGate(available: cam.isTorchAvailable, icon: "flashlight.off.fill",
                       title: "No torch", detail: soNoTorchDetail, accent: SO.torchAccent) {
                SOStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Torch Level")
                    Spacer().frame(height: 10)
                    Text(String(format: "%.0f%%", cam.torchLevel * 100))
                        .font(.system(size: 100, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(.white)
                    ConnHint("Drag the bar to set the level").frame(height: 14)
                    slider(level: Double(cam.torchLevel)).frame(width: 80, height: 260)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { g in setStep(Int(((1 - g.location.y / 260) * 10).rounded())) }
                        )
                        .soInteractive()   // the bar owns its drags
                        .accessibilityElement()
                        .accessibilityLabel(L("Torch level"))
                        .accessibilityValue(L("\(Int((cam.torchLevel * 100).rounded())) percent"))
                        .accessibilityAdjustableAction { direction in
                            let step = Int((cam.torchLevel * 10).rounded())
                            setStep(direction == .increment ? step + 1 : step - 1)
                        }
                    Spacer(minLength: 12)
                    SOLiveButton(title: cam.torchLevel > 0 ? "Turn off" : "Turn on",
                                 icon: cam.torchLevel > 0 ? "flashlight.off.fill" : "flashlight.on.fill",
                                 accent: SO.torchAccent, active: cam.torchLevel > 0) {
                        let on = cam.torchLevel > 0
                        cam.setTorch(level: on ? 0 : 1)
                        litHere = !on
                    }
                    Spacer().frame(height: 12)
                }
            }
        }
        .onDisappear {
            // Don't leave the LED burning with no control on screen.
            if litHere, cam.torchLevel > 0 { cam.setTorch(level: 0) }
            litHere = false
        }
    }
    private func slider(level: Double) -> some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.white.opacity(0.2), lineWidth: 2)
                .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.04)))
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [SO.torchAccent, SO.torchAccent.opacity(0.6)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(height: max(level > 0 ? 20 : 0, 244 * level))
                .padding(8)
                .shadow(color: SO.torchAccent, radius: 18)
        }
        .accessibilityHidden(true)
    }
}

private struct TorchLighthouse: View {
    @ObservedObject var cam: CameraSensorManager
    @State private var sosTask: Task<Void, Never>?
    @State private var lit = false
    @State private var letter: Int?

    var body: some View {
        SOVariant(sensor: "TORCH", accent: SO.torchAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.05, green: 0.04, blue: 0.0),
                                    Color(red: 0.0, green: 0.0, blue: 0.0)],
                           startPoint: .top, endPoint: .bottom))) {
            SOLiveGate(available: cam.isTorchAvailable, icon: "flashlight.off.fill",
                       title: "No torch", detail: soNoTorchDetail, accent: SO.torchAccent) {
                SOStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Lighthouse · pattern")
                    ConnHint(sosTask == nil ? "Tap the torch to flash SOS" : "Tap the torch to stop").frame(height: 16)
                    lighthouse.frame(width: 280, height: 300)
                        .contentShape(Rectangle())
                        .soTappable { if sosTask == nil { playSOS() } else { stopSOS() } }
                        .accessibilityLabel(sosTask == nil ? L("Flash SOS") : L("Stop"))
                    Spacer().frame(height: 12)
                    SOTextLabel("SOS · MORSE")
                        .font(.system(size: 16, weight: .heavy)).tracking(ScreenText.spacing(3))
                        .foregroundStyle(SO.torchAccent)
                    HStack(spacing: 6) {
                        ForEach(Array(["S", "O", "S"].enumerated()), id: \.offset) { i, c in
                            Text(c)
                                .font(.system(size: 12, weight: .heavy))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(SO.torchAccent.opacity(letter == i ? 0.8 : 0.2)))
                                .foregroundStyle(letter == i ? .black : SO.torchAccent)
                        }
                    }
                    .padding(.top, 8)
                    SOLiveCaption("Flashes the real torch: · · ·  — — —  · · ·")
                        .padding(.top, 6)
                    Spacer(minLength: 10)
                    SOLiveButton(title: sosTask == nil ? "Flash SOS" : "Stop",
                                 icon: sosTask == nil ? "light.beacon.max.fill" : "stop.fill",
                                 accent: SO.torchAccent, active: sosTask != nil) {
                        if sosTask == nil { playSOS() } else { stopSOS() }
                    }
                    Spacer().frame(height: 12)
                }
            }
        }
        .onDisappear { stopSOS() }
    }

    private func playSOS() {
        // Morse timing in units: dot 1 on, dash 3 on, 1 off within a letter, 3 between letters.
        let dot = [(true, 1), (false, 1), (true, 1), (false, 1), (true, 1)]
        let dash = [(true, 3), (false, 1), (true, 3), (false, 1), (true, 3)]
        let letters: [[(Bool, Int)]] = [dot, dash, dot]
        sosTask = Task { @MainActor in
            let unit: UInt64 = 220_000_000
            for (i, l) in letters.enumerated() {
                letter = i
                for (on, units) in l {
                    if Task.isCancelled { break }
                    cam.setTorch(level: on ? 1 : 0)
                    lit = on
                    try? await Task.sleep(nanoseconds: unit * UInt64(units))
                }
                cam.setTorch(level: 0); lit = false
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: unit * 3)
            }
            cam.setTorch(level: 0)
            lit = false
            letter = nil
            sosTask = nil
        }
    }

    private func stopSOS() {
        guard let task = sosTask else { return }
        task.cancel()
        sosTask = nil
        cam.setTorch(level: 0)
        lit = false
        letter = nil
    }

    private var lighthouse: some View {
        ZStack {
            Path { p in
                p.move(to: .init(x: 140, y: 150))
                p.addArc(center: .init(x: 140, y: 150), radius: 190,
                         startAngle: .degrees(-105), endAngle: .degrees(-75),
                         clockwise: false)
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: [SO.torchAccent.opacity(lit ? 0.7 : 0.06), SO.torchAccent.opacity(0)],
                                 startPoint: .top, endPoint: .bottom))
            Image(systemName: lit ? "flashlight.on.fill" : "flashlight.off.fill")
                .font(.system(size: 80, weight: .black))
                .foregroundStyle(lit ? SO.torchAccent : .white.opacity(0.35))
                .shadow(color: lit ? SO.torchAccent : .clear, radius: 18)
        }
        .accessibilityHidden(true)
    }
}

private struct TorchColorTemp: View {
    @ObservedObject var cam: CameraSensorManager
    @State private var temp: Double = 5500
    var body: some View {
        SOVariant(sensor: "TORCH", accent: SO.torchAccent, bg: .custom(
            LinearGradient(colors: [colorForTemp(temp).opacity(0.4), .black],
                           startPoint: .top, endPoint: .bottom))) {
            SOStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Color Temperature · screen fill")
                Spacer().frame(height: 10)
                Text("\(Int(temp))K")
                    .font(.system(size: 90, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(.white)
                Spacer().frame(height: 14)
                Rectangle()
                    .fill(colorForTemp(temp))
                    .frame(width: 260, height: 260)
                    .cornerRadius(20)
                    .shadow(color: colorForTemp(temp), radius: 32)
                    .accessibilityHidden(true)
                ConnHint("Drag the strip to tune").frame(height: 16)
                tempSlider
                SOLiveCaption("A screen tint you pick (approximate). The LED torch's colour temperature can't be set or measured by apps.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
            }
        }
    }
    private static let stops: [Double] = stride(from: 2000, through: 8000, by: 500).map { Double($0) }
    /// 13 swatches × 20 pt + 12 gaps × 4 pt.
    private static let stripWidth: CGFloat = 308

    /// Tap or drag anywhere on the strip: 100 K resolution, a tick per swatch crossed.
    private func setTemp(x: CGFloat) {
        let f = Double(max(0, min(1, (x - 10) / (Self.stripWidth - 20))))
        setTemp(((2000 + f * 6000) / 100).rounded() * 100)
    }
    private func setTemp(_ k: Double) {
        let v = max(2000, min(8000, k))
        guard v != temp else { return }
        if Int((v / 500).rounded()) != Int((temp / 500).rounded()) { SOHaptics.tick() }
        temp = v
    }

    private var tempSlider: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(Self.stops, id: \.self) { k in
                    let on = abs(k - temp) < 250
                    Rectangle().fill(colorForTemp(k))
                        .frame(width: 20, height: on ? 30 : 20)
                        .overlay(Rectangle().strokeBorder(on ? .white : .clear, lineWidth: 2))
                }
            }
            .frame(width: Self.stripWidth, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in setTemp(x: g.location.x) })
            .soInteractive()   // the strip owns its drags
            .accessibilityElement()
            .accessibilityLabel(L("Colour temperature"))
            .accessibilityValue(L("\(Int(temp)) kelvin"))
            .accessibilityAdjustableAction { direction in
                setTemp(temp + (direction == .increment ? 500 : -500))
            }
            SOTextLabel("warmer · cooler")
                .font(.system(size: 9, weight: .heavy)).tracking(ScreenText.spacing(2))
                .foregroundStyle(.white.opacity(0.4))
        }
    }
    private func colorForTemp(_ k: Double) -> Color {
        let n = (k - 2000) / 6000
        return Color(red: 1.0 - n * 0.2, green: 0.7 + n * 0.3, blue: 0.4 + n * 0.6)
    }
}
