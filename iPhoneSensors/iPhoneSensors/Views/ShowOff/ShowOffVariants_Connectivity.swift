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
    var body: some View {
        SOVariant(sensor: "BT", accent: SO.btAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Bluetooth Radar")
                Spacer().frame(height: 16)
                Group {
                    if conn.isScanning { SOTick { t in radar(t: t) } } else { radar(t: 0) }
                }
                .frame(width: 300, height: 300)
                Spacer().frame(height: 12)
                SOFormattedTextLabel(format: "%d devices", value: conn.discoveredPeripherals.count)
                    .font(.system(size: 18, weight: .heavy)).tracking(3)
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
                Circle()
                    .fill(SO.btAccent.opacity(r == nil ? 0.4 : 1))
                    .frame(width: 8, height: 8)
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
    var body: some View {
        let rows = conn.discoveredPeripherals
            .map { (name: $0.name, id: $0.identifier.uuidString, rssi: rssi[$0.identifier.uuidString]) }
            .sorted { ($0.rssi ?? -999) > ($1.rssi ?? -999) }
        SOVariant(sensor: "BT", accent: SO.btAccent) {
            VStack(spacing: 0) {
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
        return HStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SO.btAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(name ?? "Unnamed device")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(name == nil ? .white.opacity(0.5) : .white)
                    .lineLimit(1)
                Text(String(id.prefix(13)) + "…")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.4))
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
        .background(.white.opacity(0.04))
        .cornerRadius(10)
        .accessibilityElement(children: .combine)
    }
}

private struct BtBeacon: View {
    @StateObject private var adv = BTAdvertiser()
    var body: some View {
        let on = adv.isAdvertising
        SOVariant(sensor: "BT", accent: SO.btAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Beacon · emit only")
                Spacer().frame(height: 16)
                Group {
                    if on { SOTick { t in beacon(t: t, on: true) } } else { beacon(t: 0, on: false) }
                }
                .frame(width: 300, height: 300)
                Spacer().frame(height: 12)
                Text(on ? "BROADCASTING" : "NOT BROADCASTING")
                    .font(.system(size: 16, weight: .heavy)).tracking(3)
                    .foregroundStyle(on ? SO.btAccent : .white.opacity(0.5))
                SOLiveCaption(adv.lastError.map { "Error: \($0)" } ?? (adv.state == .unsupported
                    ? "This device (or the Simulator) can't advertise over Bluetooth LE."
                    : "Advertises a real iBeacon from this phone while the app is in the foreground."))
                    .padding(.horizontal, 24).padding(.top, 4)
                Spacer(minLength: 10)
                SOLiveButton(title: on ? "Stop beacon" : "Start beacon",
                             icon: on ? "stop.fill" : "dot.radiowaves.left.and.right",
                             accent: SO.btAccent, active: on) {
                    if on { adv.stop() } else { adv.mode = .beacon; adv.start() }
                }
                Spacer().frame(height: 10)
                SOTickerBar(accent: SO.btAccent, items: [
                    .init(label: "UUID",  value: String(adv.beaconUUID.prefix(8)) + "…"),
                    .init(label: "MAJ",   value: adv.major),
                    .init(label: "MIN",   value: adv.minor, accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onDisappear { if adv.isAdvertising { adv.stop() } }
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

    var body: some View {
        let lit = Int((net.path.qualityScore / 3 * 10).rounded())
        SOVariant(sensor: "NET", accent: SO.netAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.0, green: 0.10, blue: 0.18),
                                    Color(red: 0.0, green: 0.04, blue: 0.10)],
                           startPoint: .top, endPoint: .bottom))) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Signal City")
                Text(localizedNetworkType.uppercased())
                    .font(.system(size: 32, weight: .heavy)).tracking(2)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(SO.netAccent)
                    .shadow(color: SO.netAccent, radius: 12)
                    .padding(.top, 4)
                Spacer().frame(height: 18)
                skyline(lit: lit).frame(width: 300, height: 260)
                Spacer().frame(height: 12)
                Text(soDisplayNetworkValue(conn.wifiSSID))
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                SOLiveCaption("Lit towers = NWPath link quality (\(net.path.linkQuality ?? (net.path.satisfied ? "connected" : "offline"))). iOS doesn't expose signal bars to apps.")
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
            .offset(y: -190)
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

    var body: some View {
        let ping = survey.stats(for: "Internet")
        SOVariant(sensor: "NET", accent: SO.netAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Throughput · Mbps · live traffic")
                Spacer().frame(height: 14)
                HStack(alignment: .top, spacing: 24) {
                    speedBlock(title: "DOWN", value: traffic.down.last, icon: "arrow.down")
                    speedBlock(title: "UP",   value: traffic.up.last,  icon: "arrow.up")
                }
                .padding(.horizontal, 18)
                Spacer().frame(height: 10)
                SOTextLabel("LIVE TRAFFIC · NOT A SPEED TEST")
                    .font(.system(size: 11, weight: .heavy)).tracking(2)
                    .foregroundStyle(SO.netAccent)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Capsule().fill(SO.netAccent.opacity(0.15)))
                Spacer().frame(height: 14)
                SOLabel(text: "DOWN · last 60 s", size: 9).padding(.horizontal, 18)
                SOLiveChart(values: traffic.down.values, accent: SO.netAccent, minSpan: 0.5)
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
            (Text(value.map { $0 >= 10 ? String(format: "%.0f", $0) : String(format: "%.2f", $0) } ?? "—")
                .font(.system(size: 64, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            + Text(" Mbps")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.5)))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        case "Wi-Fi": return soDisplayNetworkValue(conn.wifiSSID) == "—" ? "Wi-Fi (SSID needs Location)" : "Wi-Fi · \(conn.wifiSSID)"
        case "Cellular":
            let d = net.cellular.services.first(where: \.isDataService)
            return "Cellular · \(d?.radio ?? "—")"
        case "Disconnected": return "No link"
        default: return net.path.primaryType
        }
    }

    var body: some View {
        let path = net.path
        SOVariant(sensor: "NET", accent: SO.netAccent) {
            VStack(spacing: 14) {
                Spacer().frame(height: 4)
                SOLabel(text: "Network Path · iPhone → World")
                node(icon: "iphone", text: UIDevice.current.localizedModel, subtext: deviceAddress ?? "no IPv4 address")
                connector
                node(icon: path.primaryType == "Cellular" ? "antenna.radiowaves.left.and.right" : "wifi.router",
                     text: path.primaryType == "Cellular" ? "Carrier network" : "Router / gateway",
                     subtext: path.primaryGateway ?? (path.primaryType == "Cellular" ? "gateway not reported on cellular" : "—"))
                connector
                node(icon: "server.rack", text: "DNS",
                     subtext: net.dnsServers.map { $0.isEmpty ? "none reported" : $0.prefix(2).joined(separator: ", ") } ?? "—")
                connector
                node(icon: "network", text: path.satisfied ? "INTERNET PATH" : "OFFLINE",
                     subtext: path.satisfied ? "\(linkText) · path satisfied" : (path.unsatisfiedReason ?? "no route"),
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
    private func node(icon: String, text: String, subtext: String, accent: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(accent ? SO.netAccent : .white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(accent ? SO.netAccent.opacity(0.2) : Color.white.opacity(0.06)))
                .shadow(color: accent ? SO.netAccent : .clear, radius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.system(size: 16, weight: .heavy)).foregroundStyle(.white)
                Text(subtext)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
        }
        .padding(.horizontal, 30)
        .accessibilityElement(children: .combine)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 18 — CAMERA
// ════════════════════════════════════════════════════════════

/// Real lens inventory from AVCaptureDevice discovery.
private struct SOLens: Hashable {
    let label: String
    let name: String
}

private enum SOLensInventory {
    static func back() -> [SOLens] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
        let devs = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back).devices
        let has: (AVCaptureDevice.DeviceType) -> Bool = { t in devs.contains { $0.deviceType == t } }
        var out: [SOLens] = []
        if has(.builtInUltraWideCamera) { out.append(SOLens(label: "0.5×", name: "Ultra Wide")) }
        if has(.builtInWideAngleCamera) { out.append(SOLens(label: "1×", name: "Wide")) }
        if has(.builtInTelephotoCamera) {
            out.append(SOLens(label: teleFactor().map { String(format: "%g×", $0) } ?? "TELE", name: "Telephoto"))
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
    var body: some View {
        SOVariant(sensor: "CAM", accent: SO.camAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Lens Board · capabilities")
                Spacer().frame(height: 24)
                lensRow.frame(height: 100)
                SOLiveCaption(lenses.isEmpty ? "No rear cameras found (Simulator?)." : "Rear lenses detected via AVCaptureDevice discovery.")
                    .padding(.top, 8)
                Spacer().frame(height: 20)
                VStack(spacing: 8) {
                    capRow("Front Camera", on: cam.isFrontCameraAvailable)
                    capRow("TrueDepth",    on: SOLensInventory.hasTrueDepth)
                    capRow("Rear Camera",  on: cam.isRearCameraAvailable)
                    capRow("Flash",        on: cam.isFlashAvailable)
                    capRow("Torch",        on: cam.isTorchAvailable)
                    capRow("Auth Granted", on: cam.cameraAccessGranted)
                }
                .padding(.horizontal, 30)
                Spacer(minLength: 12)
            }
        }
        .onAppear { lenses = SOLensInventory.back() }
    }
    private var lensRow: some View {
        HStack(spacing: 18) {
            ForEach(lenses, id: \.self) { l in
                ZStack {
                    Circle().fill(.black)
                    Circle().strokeBorder(SO.camAccent.opacity(0.6), lineWidth: 2)
                    Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1).padding(8)
                    Circle().fill(.white.opacity(0.05)).frame(width: 56, height: 56)
                    Text(l.label).font(.system(size: 14, weight: .heavy)).foregroundStyle(.white)
                }
                .frame(width: 86, height: 86)
                .accessibilityLabel("\(l.name) lens \(l.label)")
            }
        }
    }
    private func capRow(_ name: String, on: Bool) -> some View {
        HStack {
            Circle().fill(on ? .green : .red).frame(width: 8, height: 8)
                .shadow(color: on ? .green : .red, radius: 6)
            Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            Text(on ? "AVAIL" : "—")
                .font(.system(size: 9, weight: .heavy)).tracking(2)
                .foregroundStyle(on ? .green : .red.opacity(0.6))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CamViewfinder: View {
    @ObservedObject var cam: CameraSensorManager
    @State private var lenses: [SOLens] = []
    var body: some View {
        SOVariant(sensor: "CAM", accent: SO.camAccent, bg: .custom(
            LinearGradient(colors: [Color.black, Color(white: 0.05)],
                           startPoint: .top, endPoint: .bottom))) {
            VStack(spacing: 0) {
                Spacer().frame(height: 8)
                viewfinder.frame(maxWidth: .infinity)
                Spacer().frame(height: 14)
                zoomLadder
                SOLiveCaption(String(format: "Lenses on this device · max zoom %.0f×. Live preview lives in the Camera Toolbox.", cam.maxZoomFactor))
                    .padding(.horizontal, 24).padding(.top, 8)
                Spacer(minLength: 12)
            }
        }
        .onAppear { lenses = SOLensInventory.back() }
    }
    private var viewfinder: some View {
        ZStack {
            Rectangle().fill(.black)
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
                VStack(spacing: 2) {
                    Text(l.label)
                        .font(.system(size: 11, weight: .heavy))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(l.label == "1×" ? SO.camAccent : Color.white.opacity(0.06)))
                        .foregroundStyle(l.label == "1×" ? .black : .white.opacity(0.7))
                    Text(l.name.uppercased()).font(.system(size: 7, weight: .heavy)).foregroundStyle(.white.opacity(0.4))
                }
            }
        }
    }
}

/// Real microphone level meter (AVAudioEngine input tap), started on demand.
@MainActor
private final class SOMicMeter: ObservableObject {
    @Published private(set) var levels: [Float] = []   // dBFS per channel
    @Published private(set) var peaks: [Float] = []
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
            status = "Audio session error: \(error.localizedDescription)"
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
            status = "Couldn't start the microphone: \(error.localizedDescription)"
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
    }

    private func apply(_ out: [Float]) {
        guard running else { return }
        levels = out
        if peaks.count != out.count { peaks = out }
        peaks = zip(peaks, out).map { max($1, $0 - 0.5) }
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
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: mic.levels.count >= 2 ? "Audio · Stereo VU" : "Audio · Mic VU")
                Spacer().frame(height: 16)
                vu.frame(width: 240, height: 280)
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
                    .init(label: "LEVEL", value: mic.levels.first.map { String(format: "%.0f dB", $0) } ?? "—", accent: true),
                ])
                .padding(.horizontal, 18)
                Spacer().frame(height: 12)
            }
        }
        .onDisappear { mic.stop() }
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
        .accessibilityLabel(mic.levels.first.map { String(format: "Microphone level %.0f decibels", $0) } ?? "Microphone meter off")
    }
    private func norm(_ db: Float?) -> Double { db.map { Double(max(0, min(1, ($0 + 60) / 60))) } ?? 0 }
    private func vuMeter(db: Float?, peak: Float?, channel: String) -> some View {
        VStack(spacing: 8) {
            Text(channel).font(.system(size: 14, weight: .heavy)).foregroundStyle(SO.camAccent)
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
    var body: some View {
        let val = env.screenBrightness
        SOVariant(sensor: "LIGHT", accent: SO.lightAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Lux Meter · brightness proxy")
                Spacer().frame(height: 16)
                SORadialGauge(value: max(0, min(1, val)),
                              label: "screen brightness",
                              valueText: String(format: "%.0f%%", val * 100),
                              accent: SO.lightAccent, ticks: 14, size: 250)
                Spacer().frame(height: 8)
                SOTextLabel("NO LUX API · PROXY")
                    .font(.system(size: 11, weight: .heavy)).tracking(2)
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
    var body: some View {
        let val = env.screenBrightness
        SOVariant(sensor: "LIGHT", accent: SO.lightAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.18, green: 0.14, blue: 0.05),
                                    Color(red: 0.05, green: 0.04, blue: 0.0)],
                           startPoint: .top, endPoint: .bottom))) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Lamp Metaphor")
                Spacer().frame(height: 24)
                lamp(level: val).frame(width: 280, height: 280)
                Spacer().frame(height: 18)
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
            return "Camera error: \(error.localizedDescription)"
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

    /// APEX Bv → approximate illuminance: EV100 = Bv + 5, lux ≈ 2.5 · 2^EV100
    /// (= 80 · 2^Bv). Rough estimate.
    var luxEstimate: Double? { brightnessValue.map { 2.5 * pow(2, $0 + 5) } }
}

private struct LightCamLux: View {
    @StateObject private var meter = SOLumaMeter()
    var body: some View {
        let s = meter.luma
        SOVariant(sensor: "LIGHT", accent: SO.lightAccent) {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                SOLabel(text: "Camera Luminance")
                Spacer().frame(height: 10)
                SOHero(text: s.last.map { String(format: "%.0f", $0) } ?? "—", size: 120,
                       color: SO.lightAccent, glow: SO.lightAccent)
                    .lineLimit(1).minimumScaleFactor(0.5)
                SOTextLabel("FRONT-CAM AVG LUMA")
                    .font(.system(size: 12, weight: .heavy)).tracking(3)
                    .foregroundStyle(.white.opacity(0.5))
                Text(meter.luxEstimate.map { String(format: "≈ %.0f lux (estimate)", $0) } ?? "lux estimate —")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 6)
                Spacer().frame(height: 20)
                SOLabel(text: "LUMA 0–255 · last 30 s · 5 Hz", size: 9).padding(.horizontal, 18)
                SOLiveChart(values: s.values, accent: SO.lightAccent, range: 0...255,
                            placeholder: meter.running ? "Starting camera…" : "Tap to measure")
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
    var body: some View {
        let near = env.proximityState
        SOVariant(sensor: "PROX", accent: SO.proxAccent) {
            SOLiveGate(available: env.isProximityMonitoringEnabled, icon: "sensor",
                       title: "No proximity sensor", detail: soNoProxDetail, accent: SO.proxAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Proximity · ripple")
                    Spacer().frame(height: 14)
                    Text(near ? "NEAR" : "FAR")
                        .font(.system(size: 80, weight: .heavy)).tracking(6)
                        .foregroundStyle(near ? SO.proxAccent : .white.opacity(0.5))
                        .shadow(color: near ? SO.proxAccent : .clear, radius: 24)
                    Spacer().frame(height: 18)
                    Group {
                        if near { SOTick { t in ripple(t: t, on: true) } } else { ripple(t: 0, on: false) }
                    }
                    .frame(width: 300, height: 260)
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
    var body: some View {
        SOVariant(sensor: "PROX", accent: SO.proxAccent) {
            SOLiveGate(available: env.isProximityMonitoringEnabled, icon: "sensor",
                       title: "No proximity sensor", detail: soNoProxDetail, accent: SO.proxAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "NEAR / FAR · scoreboard")
                    Spacer().frame(height: 18)
                    HStack(spacing: 0) {
                        panel("NEAR", count: log.nearEntries, active: env.proximityState)
                        panel("FAR",  count: log.farEntries, active: !env.proximityState)
                    }
                    .padding(.horizontal, 18)
                    SOLiveCaption("Transitions counted since Proximity Show-Off opened.")
                        .padding(.top, 8)
                    Spacer().frame(height: 18)
                    SOLabel(text: "STATE · last 5 min", size: 9).padding(.horizontal, 18)
                    TimelineView(.periodic(from: .now, by: 5)) { ctx in
                        transitionBar(now: ctx.date)
                    }
                    .frame(height: 36).padding(.horizontal, 18).padding(.top, 8)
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
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let total = log.totalNear(at: ctx.date)
                    let avg = log.completedNear > 0 ? log.closedNearTime / Double(log.completedNear) : nil
                    VStack(spacing: 0) {
                        Spacer().frame(height: 12)
                        SOLabel(text: "Time near earpiece")
                        Spacer().frame(height: 14)
                        Text(SOLiveFormat.clock(total))
                            .font(.system(size: 96, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.4)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                        Text(total >= 3600 ? "H:MM:SS" : "M:SS").font(.system(size: 11, weight: .heavy)).tracking(3)
                            .foregroundStyle(.white.opacity(0.4))
                        Spacer().frame(height: 22)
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
    var body: some View {
        SOVariant(sensor: "TORCH", accent: SO.torchAccent) {
            SOLiveGate(available: cam.isTorchAvailable, icon: "flashlight.off.fill",
                       title: "No torch", detail: soNoTorchDetail, accent: SO.torchAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Torch Level")
                    Spacer().frame(height: 10)
                    Text(String(format: "%.0f%%", cam.torchLevel * 100))
                        .font(.system(size: 100, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(.white)
                    Spacer().frame(height: 14)
                    slider(level: Double(cam.torchLevel)).frame(width: 80, height: 260)
                    Spacer(minLength: 12)
                    SOLiveButton(title: cam.torchLevel > 0 ? "Turn off" : "Turn on",
                                 icon: cam.torchLevel > 0 ? "flashlight.off.fill" : "flashlight.on.fill",
                                 accent: SO.torchAccent, active: cam.torchLevel > 0) {
                        cam.setTorch(level: cam.torchLevel > 0 ? 0 : 1)
                    }
                    Spacer().frame(height: 12)
                }
            }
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
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Lighthouse · pattern")
                    Spacer().frame(height: 16)
                    lighthouse.frame(width: 280, height: 300)
                    Spacer().frame(height: 12)
                    SOTextLabel("SOS · MORSE")
                        .font(.system(size: 16, weight: .heavy)).tracking(3)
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
            VStack(spacing: 0) {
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
                Spacer().frame(height: 16)
                tempSlider
                SOLiveCaption("A screen tint you pick (approximate). The LED torch's colour temperature can't be set or measured by apps.")
                    .padding(.horizontal, 24).padding(.top, 6)
                Spacer(minLength: 12)
            }
        }
    }
    private var tempSlider: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(stride(from: 2000, through: 8000, by: 500).map { Double($0) }, id: \.self) { k in
                    Button { temp = k } label: {
                        Rectangle().fill(colorForTemp(k))
                            .frame(width: 20, height: 20)
                            .overlay(Rectangle().strokeBorder(k == temp ? .white : .clear, lineWidth: 2))
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(Int(k)) kelvin")
                }
            }
            SOTextLabel("warmer · cooler")
                .font(.system(size: 9, weight: .heavy)).tracking(2)
                .foregroundStyle(.white.opacity(0.4))
        }
    }
    private func colorForTemp(_ k: Double) -> Color {
        let n = (k - 2000) / 6000
        return Color(red: 1.0 - n * 0.2, green: 0.7 + n * 0.3, blue: 0.4 + n * 0.6)
    }
}
