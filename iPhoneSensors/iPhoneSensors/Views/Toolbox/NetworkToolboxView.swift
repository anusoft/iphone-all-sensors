import SwiftUI
import Charts
import UIKit

// MARK: - Network Toolbox
//
// Overview (path / VPN / public IP) · Surveyor (live latency, jitter, loss, throughput,
// path quality) · Wi-Fi · Cellular · Interfaces · DNS & proxy · Tools (Ping, Traceroute,
// DNS, Port, HTTP, LAN). Nothing contacts the network until the user taps Run / Start.

struct NetworkToolboxView: View {
    @EnvironmentObject var conn: ConnectivitySensorManager

    var body: some View {
        NetworkToolboxContent(status: conn.netStatus)
    }
}

// MARK: - Console runner

@MainActor
final class NetToolRunner: ObservableObject {
    @Published private(set) var lines: [String] = []
    @Published private(set) var isRunning = false
    @Published var pingStats = PingStats()
    @Published var hops: [TraceHop] = []
    private var flag = NetCancelFlag()
    private var task: Task<Void, Never>?
    private let maxLines = 500

    /// Thread-safe logger: may be called from any queue; preserves order (main queue is FIFO).
    /// Bound to the current run: lines from a stopped/previous run are dropped.
    var log: (String) -> Void {
        let runFlag = flag
        return { [weak self] line in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.flag === runFlag, !runFlag.isCancelled else { return }
                    self.append(line)
                }
            }
        }
    }

    func append(_ line: String) {
        lines.append(line)
        if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
    }

    /// Call `prepare()` first, then capture `log`, then `start`.
    func prepare() {
        stop()
        lines = []
        pingStats = PingStats()
        hops = []
        flag = NetCancelFlag()
    }

    func start(_ work: @escaping (NetCancelFlag) async -> Void) {
        let f = flag
        isRunning = true
        task = Task { [weak self] in
            await work(f)
            // Let queued log lines land before flipping the state.
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.flag === f { self?.isRunning = false } } }
        }
    }

    func stop() {
        flag.cancel()
        task?.cancel()
        task = nil
        if isRunning { append("■ stopped") }
        isRunning = false
    }
}

enum NetTool: String, CaseIterable, Identifiable {
    case ping = "Ping", trace = "Trace", dns = "DNS", port = "Port", http = "HTTP", lan = "LAN"
    var id: String { rawValue }
}

enum DNSResolverChoice: String, CaseIterable, Identifiable {
    case system = "System (nslookup)"
    case systemServer = "System server (raw)"
    case cloudflare = "Cloudflare 1.1.1.1"
    case google = "Google 8.8.8.8"
    case quad9 = "Quad9 9.9.9.9"
    case custom = "Custom server"
    case doh = "DoH · cloudflare-dns.com"
    var id: String { rawValue }
}

// MARK: - Content

private struct NetworkToolboxContent: View {
    @ObservedObject var status: NetworkStatusEngine
    @ObservedObject private var geo = IPGeoService.shared
    @StateObject private var surveyor = NetworkSurveyor()
    @StateObject private var runner = NetToolRunner()
    @StateObject private var bonjour = BonjourBrowserModel()

    @State private var tool: NetTool = .ping
    @State private var advTool: NetAdvancedTool?
    @State private var showAllInterfaces = false
    @State private var showRaw = false

    // Tool inputs
    @State private var pingHost = "1.1.1.1"
    @State private var pingCount = 10
    @State private var pingInterval = 1.0
    @State private var pingIPv6 = false
    @State private var traceHost = "1.1.1.1"
    @State private var traceMaxHops = 30
    @State private var traceNames = false
    @State private var traceIPv6 = false
    @State private var dnsName = "cloudflare.com"
    @State private var dnsType: DNSType = .a
    @State private var dnsResolver: DNSResolverChoice = .cloudflare
    @State private var dnsCustom = "9.9.9.9"
    @State private var portHost = "1.1.1.1"
    @State private var portList = "53,80,443,853"
    @State private var httpURL = "https://www.apple.com"
    @State private var httpMethod = "HEAD"

    var body: some View {
        ScrollViewReader { proxy in
            page
#if DEBUG
                .task {
                    // `--net-ping` shows the ping tool with a real measurement, and no addresses, for store captures.
                    guard CommandLine.arguments.contains("--net-ping") else { return }
                    pingInterval = 0.2
                    runner.prepare()
                    startPing()
                    try? await Task.sleep(for: .seconds(4))
                    // An iPad shows the overview and the ping side by side.
                    if UIDevice.current.userInterfaceIdiom == .phone { proxy.scrollTo("tools", anchor: .top) }
                }
#endif
        }
    }

    /// Store captures run in the simulator, where these panels list the addresses of the Mac itself.
    private static var hidesAddresses: Bool {
#if DEBUG
        CommandLine.arguments.contains("--net-ping")
#else
        false
#endif
    }

    private var page: some View {
        TBPage(title: L("Network Toolbox"), api: "Network.framework · NWPathMonitor · NWConnection · URLSession", sectioned: true) {
            // Everything that works on this device first …
            TBPanelGrid {
                overviewPanel
                if !Self.hidesAddresses { vpnPanel }
                surveyorPanel
                toolsPanel.id("tools")
                if !Self.hidesAddresses {
                    interfacesPanel
                    dnsProxyPanel
                }
                if wifiUsable && !Self.hidesAddresses { wifiPanel }
                if cellularUsable { cellularPanel }
            }
            // … then what is limited here, then what iOS never allows.
            if !wifiUsable || !cellularUsable {
                sectionHeader(L("Limited on this device"), L("Missing permission, hardware or SIM. These panels explain why."))
                TBPanelGrid {
                    if !wifiUsable && !Self.hidesAddresses { wifiPanel }
                    if !cellularUsable { cellularPanel }
                }
            }
            sectionHeader(L("Not possible on iOS"), L("Apple does not expose these to apps — no workaround exists."))
            TBPanelGrid {
                unsupportedPanel
                rawPanel
            }
        }
        .onAppear {
            status.start()
            status.refresh()
        }
        .onDisappear {
            surveyor.stop()
            runner.stop()
            bonjour.stop()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { status.refresh(); status.refreshCellular() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(L("Refresh network status"))
            }
        }
    }

    private var wifiUsable: Bool { status.wifi.state == .ok }
    private var cellularUsable: Bool { !status.cellular.services.isEmpty }

    private func sectionHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(TB.dim)
            Text(LS(subtitle)).font(.caption2).foregroundStyle(TB.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Not possible on iOS

    private var unsupportedPanel: some View {
        TBPanel(title: L("Wi-Fi survey & radio details"), icon: "nosign", accent: .gray) {
            ForEach(NetUnsupported.all) { u in
                VStack(alignment: .leading, spacing: 2) {
                    Label(u.title, systemImage: u.icon).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    Text(u.reason).font(.caption2).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
                    if let alt = u.alternative {
                        Text(L("Instead: \(alt)")).font(.caption2).foregroundStyle(TB.network.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Overview

    private var pathColor: Color { status.path.satisfied ? .green : .red }

    private var overviewPanel: some View {
        TBPanel(title: L("Overview"), icon: "network", trailing: status.lastRefresh.map { $0.formatted(date: .omitted, time: .standard) }) {
            HStack(spacing: 12) {
                Image(systemName: icon(for: status.path.primaryType))
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(pathColor)
                    .frame(width: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(LS(status.path.primaryType)).font(.title3.weight(.bold)).foregroundStyle(.white)
                    BadgeRows {
                        TBPill(text: status.path.status, color: pathColor)
                        TBPill(text: L("VPN \(status.vpn.verdict == .likely ? L("likely") : L("no"))"), color: status.vpn.verdict == .likely ? .orange : TB.dim)
                        if status.path.isConstrained { TBPill(text: L("Low Data"), color: .yellow) }
                        if status.path.isExpensive { TBPill(text: L("Expensive"), color: .yellow) }
                    }
                }
                Spacer(minLength: 0)
            }
            if let r = status.path.unsatisfiedReason { TBRow(label: L("Unsatisfied reason"), value: r, accent: .red) }
            TBRow(label: L("Expensive (cellular / hotspot)"), value: yesNo(status.path.isExpensive))
            TBRow(label: L("Constrained (Low Data Mode)"), value: yesNo(status.path.isConstrained))
            TBRow(label: L("Ultra-constrained"), value: status.path.isUltraConstrained.map(yesNo) ?? L("n/a (iOS 26+)"))
            TBRow(label: L("Link quality"), value: status.path.linkQuality ?? L("n/a (iOS 26+)"))
            TBRow(label: L("IPv4 / IPv6 / DNS"), value: "\(yesNo(status.path.supportsIPv4)) / \(yesNo(status.path.supportsIPv6)) / \(yesNo(status.path.supportsDNS))")
            TBRow(label: L("Gateways"), value: status.path.gateways.isEmpty ? L("none reported") : status.path.gateways.joined(separator: "\n"))
            TBRow(label: L("Path interfaces"), value: status.path.interfaces.isEmpty ? L("none") : status.path.interfaces.joined(separator: "\n"))
            Divider().overlay(TB.stroke)
            publicIPSection
        }
    }

    private var publicIPSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TBButton(title: geo.isLoading ? L("Looking up…") : L("Look up public IP & location"), icon: "globe", busy: geo.isLoading) {
                Task { await geo.lookup() }
            }
            .disabled(geo.isLoading)
            Text(L("Sends one request each to Cloudflare (1.1.1.1/cdn-cgi/trace) and ipwho.is, only when you tap."))
                .font(.caption2)
                .foregroundStyle(TB.dim)
            if let r = geo.result {
                if let t = r.trace {
                    TBRow(label: L("Public IP"), value: t.ip ?? "—", accent: TB.network)
                    TBRow(label: L("Cloudflare edge (colo)"), value: t.colo ?? "—")
                    TBRow(label: L("Country (CF loc)"), value: t.country ?? "—")
                    TBRow(label: L("WARP"), value: t.warp ?? "—", accent: (t.warp ?? "off") == "off" ? nil : .orange)
                    TBRow(label: L("Gateway (Zero Trust)"), value: t.fields["gateway"] ?? "—")
                    TBRow(label: L("HTTP / TLS"), value: "\(t.http ?? "—") / \(t.tls ?? "—")")
                    TBRow(label: L("SNI"), value: t.fields["sni"] ?? "—")
                }
                if let g = r.geo {
                    TBRow(label: L("Location (IP-based)"), value: [g.city, g.region, g.country].compactMap { $0 }.joined(separator: ", "), translates: false)
                    if let lat = g.latitude, let lon = g.longitude {
                        TBRow(label: L("Approx. coordinate"), value: String(format: "%.3f, %.3f", lat, lon))
                    }
                    TBRow(label: L("ASN / ISP"), value: [g.asn, g.isp].compactMap { $0 }.joined(separator: " · "), translates: false)
                    if let org = g.org, org != g.isp { TBRow(label: L("Org"), value: org, translates: false) }
                    TBRow(label: L("Time zone"), value: g.timezone ?? "—")
                }
                ForEach(r.errors, id: \.self) { e in
                    TBLimitNote(text: e, icon: "exclamationmark.triangle")
                }
                TBLimitNote(text: L("IP geolocation locates your network's exit point (ISP, VPN or Private Relay egress), not this device. It can be off by hundreds of kilometres."), icon: "info.circle")
            }
        }
    }

    // MARK: VPN

    private var vpnPanel: some View {
        TBPanel(title: L("VPN status"), icon: "lock.shield", accent: .orange, trailing: L("heuristic")) {
            HStack {
                Text(LS(status.vpn.verdict.rawValue))
                    .font(.headline)
                    .foregroundStyle(status.vpn.verdict == .likely ? .orange : .white)
                Spacer()
                TBPill(text: status.vpn.verdict == .likely ? L("tunnel") : L("direct"), color: status.vpn.verdict == .likely ? .orange : .green)
            }
            ForEach(status.vpn.evidence, id: \.self) { e in
                Label(e, systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
            }
            if !status.vpn.tunnelInterfaces.isEmpty {
                TBRow(label: L("Tunnel interfaces up"), value: status.vpn.tunnelInterfaces.joined(separator: ", "))
            }
            TBLimitNote(text: VPNAssessment.disclaimer)
        }
    }

    // MARK: Surveyor

    private var surveyorPanel: some View {
        TBPanel(title: L("Surveyor"), icon: "waveform.path.ecg", trailing: surveyor.isRunning ? L("LIVE · 1 Hz") : nil) {
            Text(L("Live link quality from what iOS actually exposes: round-trip latency, jitter and loss to your gateway and the internet (1.1.1.1), per-link throughput from interface byte counters, and path quality over time."))
                .font(.caption)
                .foregroundStyle(TB.dim)
            TBButton(title: surveyor.isRunning ? L("Stop surveyor") : L("Start surveyor"),
                     icon: surveyor.isRunning ? "stop.fill" : "play.fill",
                     accent: surveyor.isRunning ? .red : TB.network) {
                if surveyor.isRunning { surveyor.stop() }
                else { surveyor.start(gateway: status.path.primaryGateway, status: status) }
            }
            if let e = surveyor.lastError { TBLimitNote(text: e, icon: "exclamationmark.triangle") }
            if !surveyor.targets.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(surveyor.targets.indices, id: \.self) { i in
                        let t = surveyor.targets[i]
                        targetTile(label: t.label, host: t.host, stats: surveyor.stats(for: t.label),
                                   last: surveyor.samples.last(where: { $0.target == t.label }))
                    }
                }
            }
            if !surveyor.samples.isEmpty {
                chartTitle(L("Latency (ms) — red ✕ = lost probe"))
                let lostY = max(10, (surveyor.samples.compactMap(\.rtt).max() ?? 10) * 1.05)
                Chart {
                    ForEach(surveyor.samples) { s in
                        if let r = s.rtt {
                            LineMark(x: .value(L("Time"), s.t), y: .value("ms", r), series: .value(L("Target"), LS(s.target)))
                                .foregroundStyle(by: .value(L("Target"), LS(s.target)))
                                .interpolationMethod(.monotone)
                        } else {
                            PointMark(x: .value(L("Time"), s.t), y: .value("ms", lostY))
                                .symbol(.cross)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .chartForegroundStyleScale([LS("Gateway"): Color.green, LS("Internet"): TB.network])
                .chartXAxis(.hidden)
                .frame(height: 160)
                .accessibilityLabel(L("Latency chart"))
            }
            if !surveyor.throughput.isEmpty {
                chartTitle(L("Throughput per link (kbit/s, all apps)"))
                Chart(surveyor.throughput) { s in
                    LineMark(x: .value(L("Time"), s.t), y: .value("kbps", s.kbps), series: .value(L("Link"), LS(s.link)))
                        .foregroundStyle(by: .value(L("Link"), LS(s.link)))
                }
                .chartForegroundStyleScale([LS("Wi-Fi"): TB.network, LS("Cellular"): Color.green, LS("VPN"): Color.orange])
                .chartXAxis(.hidden)
                .frame(height: 120)
                .accessibilityLabel(L("Throughput chart"))
            }
            if !surveyor.quality.isEmpty {
                chartTitle(L("Path quality (0 offline … 3 good\(status.path.linkQuality == nil ? L("; link quality needs iOS 26") : ""))"))
                Chart(surveyor.quality) { q in
                    LineMark(x: .value(L("Time"), q.t), y: .value(L("Quality"), q.score))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(q.score >= 3 ? Color.green : (q.score >= 2 ? .yellow : .red))
                }
                .chartYScale(domain: 0...3)
                .chartXAxis(.hidden)
                .frame(height: 70)
                .accessibilityLabel(L("Path quality chart"))
            }
            TBLimitNote(text: L("A Wi-Fi site survey (all nearby access points, channels, RSSI) is not possible on iOS — see “Not possible on iOS” below. This surveyor charts what is measurable instead."))
            TBLimitNote(text: L("Pinging the gateway may trigger the Local Network permission prompt. Cellular gateways often don't answer ICMP."), icon: "info.circle")
        }
    }

    private func targetTile(label: String, host: String, stats: PingStats, last: SurveySample?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(LS(label)).font(.caption.weight(.heavy)).foregroundStyle(label == "Gateway" ? .green : TB.network)
                Spacer()
                Text(host).font(TB.mono(10)).foregroundStyle(TB.dim).lineLimit(1)
            }
            Text(last?.rtt.map { "\(fmtMs($0)) ms" } ?? (last == nil ? "—" : L("lost", meaning: "ping")))
                .font(TB.mono(22, .bold))
                .foregroundStyle(.white)
            Text(L("avg \(stats.avg.map(fmtMs) ?? "—") · jitter \(stats.jitter.map(fmtMs) ?? "—") · loss \(String(format: "%.0f", stats.lossPercent))%"))
                .font(TB.mono(10))
                .foregroundStyle(TB.dim)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func chartTitle(_ s: String) -> some View {
        Text(LS(s)).font(.caption2.weight(.semibold)).foregroundStyle(TB.dim).padding(.top, 4)
    }

    // MARK: Wi-Fi

    private var wifiPanel: some View {
        TBPanel(title: L("Wi-Fi"), icon: "wifi", trailing: status.wifi.fetchedAt.map { $0.formatted(date: .omitted, time: .standard) }) {
            switch status.wifi.state {
            case .ok:
                TBRow(label: L("SSID"), value: status.wifi.ssid ?? "—", accent: TB.network, translates: false)
                TBRow(label: L("BSSID"), value: status.wifi.bssid ?? "—")
                TBRow(label: L("Security"), value: status.wifi.security ?? "—")
                TBRow(label: L("Signal strength"), value: status.wifi.signalStrength.map { $0 > 0 ? String(format: "%.0f%%", $0 * 100) : L("0 (not provided)") } ?? "—")
            case .notOnWiFi:
                Text(L("Not connected to Wi-Fi.")).font(.subheadline).foregroundStyle(TB.dim)
            case .needsLocation:
                TBLimitNote(text: L("iOS only reveals the SSID/BSSID to apps with Location permission. Allow Location (While Using) for All Sensors, then refresh."))
                Button(L("Open Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
            case .unavailable:
                TBLimitNote(text: L("iOS returned no current network. This happens in the Simulator, without the Wi-Fi Info entitlement, or when Location is set to 'Approximate'."))
            case .notFetched:
                Text(L("Waiting for network path…")).font(.subheadline).foregroundStyle(TB.dim)
            }
            if let en0 = status.interfaces.first(where: { $0.kind == .wifi }), en0.isUp {
                TBRow(label: L("en0 addresses"), value: en0.addresses.map(\.address).joined(separator: "\n").ifEmpty("none"))
                if let mask = en0.addresses.first(where: { $0.family == "IPv4" })?.netmask { TBRow(label: L("Subnet mask"), value: mask) }
            }
            if status.path.primaryType == "Wi-Fi", let gw = status.path.primaryGateway { TBRow(label: L("Router (gateway)"), value: gw) }
            TBButton(title: L("Refresh Wi-Fi"), icon: "arrow.clockwise") { status.refresh() }
            TBLimitNote(text: L("NEHotspotNetwork.signalStrength is only populated for NEHotspotHelper apps; elsewhere it is 0. Channel, band, PHY rate and noise are not exposed on iOS."))
        }
    }

    // MARK: Cellular

    private var cellularPanel: some View {
        TBPanel(title: L("Cellular"), icon: "antenna.radiowaves.left.and.right", accent: .green) {
            if status.cellular.services.isEmpty {
                Text(L("No cellular service reported (Wi-Fi-only device, no SIM, or Simulator)."))
                    .font(.subheadline).foregroundStyle(TB.dim)
            }
            ForEach(status.cellular.services) { s in
                VStack(alignment: .leading, spacing: 4) {
                    BadgeRows {
                        TBPill(text: s.generation, color: .green)
                        Text(LS(s.radio)).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        if s.isDataService { TBPill(text: L("data"), color: TB.network) }
                    }
                    TBRow(label: L("Service id"), value: s.id)
                    TBRow(label: L("Radio access technology"), value: s.radioRaw)
                }
                .padding(8)
                .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
            }
            TBRow(label: L("Data service"), value: status.cellular.dataServiceIdentifier ?? "—")
            TBRow(label: L("Cellular data for this app"), value: status.cellular.restrictedState)
            TBRow(label: L("Supports eSIM"), value: status.cellular.supportsEmbeddedSIM.map(yesNo) ?? "—")
            TBRow(label: L("Subscribers (SIM slots)"), value: "\(status.cellular.subscriberCount)")
            TBRow(label: L("Carrier name / MCC / MNC"), value: "--")
            if let pdp = status.interfaces.first(where: { $0.kind == .cellular && $0.hasRoutableAddress }) {
                TBRow(label: L("\(pdp.name) address"), value: pdp.addresses.filter { !$0.isLinkLocal }.map(\.address).joined(separator: "\n"))
            }
            TBLimitNote(text: L("CTCarrier (name, MCC, MNC, ISO country) is deprecated and returns \"--\" since iOS 16.4. Signal bars/dBm, band, EARFCN and cell ID are not available to App Store apps."))
        }
    }

    // MARK: Interfaces

    private var visibleInterfaces: [NetIfaceInfo] {
        showAllInterfaces ? status.interfaces : status.interfaces.filter { $0.isUp && !$0.addresses.isEmpty }
    }

    private var interfacesPanel: some View {
        TBPanel(title: L("Interfaces"), icon: "point.3.connected.trianglepath.dotted", trailing: "\(visibleInterfaces.count)/\(status.interfaces.count)") {
            Toggle(L("Show all (incl. down / no address)"), isOn: $showAllInterfaces)
                .font(.footnote)
                .tint(TB.network)
            ForEach(visibleInterfaces) { i in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: i.kind.icon).foregroundStyle(TB.network).frame(width: 20).accessibilityHidden(true)
                        Text(i.name).font(TB.mono(14, .bold)).foregroundStyle(.white)
                        Text(LS(i.kind.rawValue)).font(.caption).foregroundStyle(TB.dim)
                        Spacer()
                        TBPill(text: i.isUp ? (i.isRunning ? "up" : "up/idle") : "down", color: i.isUp ? .green : .red)
                    }
                    Text(i.flagSummary + (i.mtu.map { "  mtu \($0)" } ?? ""))
                        .font(TB.mono(10)).foregroundStyle(TB.dim)
                    ForEach(i.addresses, id: \.self) { a in
                        Text("\(a.family) \(a.address)\(a.netmask.map { " / \($0)" } ?? "")\(a.destination.map { " → \($0)" } ?? "")")
                            .font(TB.mono(11)).foregroundStyle(.white.opacity(a.isLinkLocal ? 0.55 : 0.9))
                            .textSelection(.enabled)
                    }
                    if let rx = i.rxBytes, let tx = i.txBytes, rx + tx > 0 {
                        Text(L("rx \(bytes(rx)) · tx \(bytes(tx))  (32-bit counters, wrap at 4 GB)"))
                            .font(TB.mono(10)).foregroundStyle(TB.dim)
                    }
                }
                .padding(8)
                .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)
            }
            TBLimitNote(text: L("en0 = Wi-Fi · pdp_ip* = cellular contexts · utun/ipsec/ppp = tunnels (VPN, iCloud Private Relay, system) · awdl0 = AirDrop/AWDL · llw0 = low-latency WLAN · ap1/bridge = Personal Hotspot · anpi = Apple private link."), icon: "info.circle")
        }
    }

    // MARK: DNS / proxy

    private var dnsProxyPanel: some View {
        TBPanel(title: L("DNS & proxy"), icon: "server.rack") {
            if let servers = status.dnsServers {
                TBRow(label: L("System DNS resolvers"), value: servers.isEmpty ? L("none reported") : servers.joined(separator: "\n"), accent: TB.network)
            } else {
                TBLimitNote(text: L("Resolver list unavailable: libresolv could not be loaded on this OS build."))
            }
            TBRow(label: L("Proxy"), value: status.proxy.summary)
            if status.proxy.httpEnabled { TBRow(label: L("HTTP proxy"), value: "\(status.proxy.httpHost ?? "?"):\(status.proxy.httpPort.map(String.init) ?? "?")") }
            if status.proxy.pacEnabled { TBRow(label: L("PAC URL"), value: status.proxy.pacURL ?? "—") }
            if !status.proxy.exceptions.isEmpty { TBRow(label: L("Proxy exceptions"), value: status.proxy.exceptions.joined(separator: ", ")) }
            TBRow(label: L("Scoped proxy interfaces"), value: status.proxy.scopedInterfaces.isEmpty ? "—" : status.proxy.scopedInterfaces.joined(separator: ", "))
            TBLimitNote(text: L("Resolvers come from res_9_getservers (libresolv). With a VPN, DNS profile or iCloud Private Relay, actual queries may use a different, encrypted resolver."), icon: "info.circle")
        }
    }

    // MARK: Tools

    private var toolsPanel: some View {
        TBPanel(title: L("Tools"), icon: "wrench.and.screwdriver") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(NetTool.allCases) { t in
                        toolChip(LS(t.rawValue), icon: nil, selected: advTool == nil && tool == t) { advTool = nil; tool = t }
                            .accessibilityIdentifier("section.\(t.rawValue)")
                    }
                    Divider().frame(height: 24)
                    ForEach(NetAdvancedTool.allCases) { a in
                        toolChip(LS(a.rawValue), icon: a.icon, selected: advTool == a) { advTool = a }
                            .accessibilityIdentifier("section.\(a.rawValue)")
                    }
                }
            }
            .onChange(of: tool) { _, _ in runner.prepare() }
            .onChange(of: advTool) { _, _ in runner.prepare() }

            if let a = advTool {
                NetAdvancedToolView(tool: a, runner: runner, status: status)
            } else {
                switch tool {
                case .ping: pingTool
                case .trace: traceTool
                case .dns: dnsTool
                case .port: portTool
                case .http: httpTool
                case .lan: lanTool
                }
            }
        }
    }

    private func toolChip(_ title: String, icon: String?, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption2) }
                Text(LS(title)).font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .foregroundStyle(selected ? .black : TB.network)
            .background(selected ? TB.network : TB.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(TB.stroke))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func runStop(_ title: String, _ action: @escaping () -> Void) -> some View {
        TBButton(title: runner.isRunning ? L("Stop") : title,
                 icon: runner.isRunning ? "stop.fill" : "play.fill",
                 accent: runner.isRunning ? .red : TB.network) {
            if runner.isRunning { runner.stop() } else { hideKeyboard(); runner.prepare(); action() }
        }
    }

    private var console: some View {
        TBConsole(lines: runner.lines.isEmpty ? [L("Ready.")] : runner.lines)
    }

    // Ping
    private func startPing() {
        let host = pingHost.trimmingCharacters(in: .whitespaces), count = pingCount, interval = pingInterval, v6 = pingIPv6
        let log = runner.log
        let rr = runner
        runner.start { flag in
            _ = await netRunBlocking {
                NetPing.run(host: host, count: count, interval: interval, timeout: max(1, interval * 2), preferIPv6: v6,
                            payload: 56, cancel: flag, log: log,
                            stats: { st in DispatchQueue.main.async { MainActor.assumeIsolated { if !flag.isCancelled { rr.pingStats = st } } } })
            }
        }
    }

    private var pingTool: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: L("host or IP"), text: $pingHost)
            Stepper(L("Count: \(pingCount)"), value: $pingCount, in: 1...200).font(.footnote)
            Picker(L("Interval"), selection: $pingInterval) {
                Text("0.2 s").tag(0.2); Text("0.5 s").tag(0.5); Text("1 s").tag(1.0); Text("2 s").tag(2.0)
            }
            .toolboxSegments(minWidth: 256)
            Toggle(L("Prefer IPv6 (ICMPv6)"), isOn: $pingIPv6).font(.footnote).tint(TB.network)
            runStop(L("Ping"), startPing)
            if runner.pingStats.sent > 0 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                    statTile(L("sent"), "\(runner.pingStats.sent)")
                    statTile(L("recv"), "\(runner.pingStats.received)")
                    statTile(L("loss"), String(format: "%.0f%%", runner.pingStats.lossPercent))
                    statTile(L("min"), runner.pingStats.min.map(fmtMs) ?? "—")
                    statTile(L("avg"), runner.pingStats.avg.map(fmtMs) ?? "—")
                    statTile(L("max"), runner.pingStats.max.map(fmtMs) ?? "—")
                    statTile(L("stddev"), runner.pingStats.stddev.map(fmtMs) ?? "—")
                    statTile(L("jitter"), runner.pingStats.jitter.map(fmtMs) ?? "—")
                }
                if runner.pingStats.rtts.count > 1 {
                    Chart(Array(runner.pingStats.rtts.enumerated()), id: \.offset) { i, r in
                        BarMark(x: .value("seq", i), y: .value("ms", r)).foregroundStyle(TB.network.gradient)
                    }
                    .frame(height: 90)
                    .accessibilityLabel(L("Round-trip time chart"))
                }
            }
            console
            TBLimitNote(text: L("Uses an unprivileged ICMP datagram socket (as Apple's SimplePing). Some networks and hosts drop ICMP even when TCP works — try the Port tool."), icon: "info.circle")
        }
    }

    // Traceroute
    private var traceTool: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: L("host or IP"), text: $traceHost)
            Stepper(L("Max hops: \(traceMaxHops)"), value: $traceMaxHops, in: 1...64).font(.footnote)
            Toggle(L("Resolve hop names (slower)"), isOn: $traceNames).font(.footnote).tint(TB.network)
            Toggle(L("Prefer IPv6"), isOn: $traceIPv6).font(.footnote).tint(TB.network)
            runStop(L("Trace")) {
                let host = traceHost.trimmingCharacters(in: .whitespaces), hops = traceMaxHops, names = traceNames, v6 = traceIPv6
                let log = runner.log
                let rr = runner
                runner.start { flag in
                    await netRunBlocking {
                        NetTraceroute.run(host: host, maxHops: hops, probesPerHop: 3, timeout: 1.5, resolveNames: names,
                                          preferIPv6: v6, cancel: flag, log: log,
                                          hop: { h in DispatchQueue.main.async { MainActor.assumeIsolated { if !flag.isCancelled { rr.hops.append(h) } } } })
                    }
                }
            }
            if !runner.hops.isEmpty {
                let maxRTT = max(1, runner.hops.flatMap { $0.rtts.compactMap { $0 } }.max() ?? 1)
                VStack(spacing: 4) {
                    ForEach(runner.hops) { h in
                        let best = h.rtts.compactMap { $0 }.min()
                        HStack(spacing: 8) {
                            Text("\(h.ttl)").font(TB.mono(11, .bold)).frame(width: 22, alignment: .trailing).foregroundStyle(TB.dim)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.name ?? h.address ?? "* * *").font(TB.mono(11)).foregroundStyle(h.reachedDestination ? .green : .white)
                                    .fixedSize(horizontal: false, vertical: true)
                                GeometryReader { geo in
                                    Capsule().fill(TB.network.opacity(0.7))
                                        .frame(width: max(2, geo.size.width * CGFloat((best ?? 0) / maxRTT)), height: 4)
                                }
                                .frame(height: 4)
                            }
                            Text(best.map { "\(fmtMs($0)) ms" } ?? "—").font(TB.mono(11)).foregroundStyle(TB.dim)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !runner.hops.isEmpty, !runner.isRunning {
                TBButton(title: L("Probe hop devices"), icon: "scope", accent: Color.white.opacity(0.75)) {
                    let hops = runner.hops
                    runner.prepare()
                    runner.hops = hops
                    let log = runner.log
                    runner.start { flag in await DeviceProbe.probeHops(hops, cancel: flag, log: log) }
                }
            }
            console
            TBLimitNote(text: L("Traceroute sends ICMP echo with rising TTL and reads ICMP time-exceeded on the same unprivileged socket. Routers that filter ICMP show as *. If iOS doesn't deliver time-exceeded messages, the tool says so instead of guessing."), icon: "info.circle")
        }
    }

    // DNS
    private var dnsTool: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: L("name (or IP for PTR)"), text: $dnsName)
            AdaptiveCardGrid(minWidth: 144, spacing: 8) {
                Picker(L("Type"), selection: $dnsType) {
                    ForEach(DNSType.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(TB.network)
                Picker(L("Resolver"), selection: $dnsResolver) {
                    ForEach(DNSResolverChoice.allCases) { Text(LS($0.rawValue)).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(TB.network)
            }
            if dnsResolver == .custom { TBField(placeholder: L("resolver IP or host"), text: $dnsCustom, keyboard: .numbersAndPunctuation) }
            if dnsResolver == .doh {
                Text(L("DoH sends the query to Cloudflare over HTTPS (third-party, only on Run).")).font(.caption2).foregroundStyle(TB.dim)
            }
            if dnsResolver == .system {
                Text(L("System mode uses getaddrinfo like nslookup (A/AAAA only, honours VPN/profile DNS). Pick a server for other record types.")).font(.caption2).foregroundStyle(TB.dim)
            }
            runStop(dnsResolver == .system ? "nslookup" : "dig") { runDNS() }
            console
        }
    }

    private func runDNS() {
        var name = dnsName.trimmingCharacters(in: .whitespaces)
        var type = dnsType
        if let rev = DNSWire.reverseName(for: name) {
            name = rev
            type = .ptr
        }
        let resolver = dnsResolver
        let servers = status.dnsServers ?? []
        let custom = dnsCustom.trimmingCharacters(in: .whitespaces)
        let log = runner.log
        let originalName = dnsName.trimmingCharacters(in: .whitespaces)
        runner.start { flag in
            switch resolver {
            case .system:
                await netRunBlocking {
                    log("Server:\t\(servers.first ?? "system resolver")")
                    log("")
                    do {
                        let r = try NetResolver.resolve(originalName)
                        log("Non-authoritative answer:")
                        if let c = r.canonicalName, c != originalName { log("\(originalName)\tcanonical name = \(c)") }
                        for a in r.addresses { log("Name:\t\(r.canonicalName ?? originalName)\nAddress: \(a.text)") }
                        log("")
                        log(";; resolved in \(fmtMs(r.elapsedMs)) ms (cached answers return instantly)")
                    } catch {
                        log("** server can't find \(originalName): \(error.localizedDescription)")
                    }
                }
            case .doh:
                do {
                    for l in try await DoHClient.query(name: name, type: type.label) { log(l) }
                } catch {
                    log("DoH error: \(error.localizedDescription)")
                }
            default:
                let server: String
                switch resolver {
                case .systemServer: server = servers.first ?? ""
                case .cloudflare: server = "1.1.1.1"
                case .google: server = "8.8.8.8"
                case .quad9: server = "9.9.9.9"
                default: server = custom
                }
                guard !server.isEmpty else { log("No server available."); return }
                await netRunBlocking {
                    log("; <<>> dig @\(server) \(name) \(type.label)")
                    do {
                        let r = try DNSClient.query(server: server, name: name, type: type.rawValue, timeout: 4, cancel: flag)
                        DNSClient.digText(r, name: name, type: type.label).forEach(log)
                    } catch {
                        log(";; \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    // Port
    private var portTool: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: L("host or IP"), text: $portHost)
            TBField(placeholder: L("ports, e.g. 22,80,443 or 8000-8010"), text: $portList, keyboard: .numbersAndPunctuation)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    presetChip(L("Web"), "80,443,8080,8443")
                    presetChip("DNS", "53,853")
                    presetChip(L("Remote"), "22,23,3389,5900")
                    presetChip(L("Mail"), "25,587,993,995")
                    presetChip("LAN", "445,548,631,5000,7000,62078")
                }
            }
            runStop(L("Check ports")) {
                let host = portHost.trimmingCharacters(in: .whitespaces)
                let ports = NetPortCheck.parsePorts(portList)
                let log = runner.log
                runner.start { flag in
                    guard !ports.isEmpty else { log("No valid ports."); return }
                    log("TCP connect scan of \(host) — \(ports.count) port(s), 3 s timeout each")
                    var open = 0
                    for p in ports {
                        if flag.isCancelled { break }
                        let r = await NetPortCheck.check(host: host, port: p, timeout: 3)
                        if case .open = r { open += 1 }
                        let svc = NetPortCheck.wellKnown[p].map { " (\($0))" } ?? ""
                        log(String(format: "%5d", Int(p)) + "\(svc): \(r.label)")
                    }
                    log("— \(open) open of \(ports.count) —")
                }
            }
            console
            TBLimitNote(text: L("Full TCP handshake via Network.framework (no SYN scan on iOS). Only scan hosts you own or are allowed to test."), icon: "info.circle")
        }
    }

    private func presetChip(_ title: String, _ ports: String) -> some View {
        Button { portList = ports } label: {
            Text(LS(title)).font(.caption.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(TB.panel, in: Capsule())
                .overlay(Capsule().strokeBorder(TB.stroke))
        }
        .buttonStyle(.plain)
        .foregroundStyle(TB.network)
    }

    // HTTP
    private var httpTool: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: "https://example.com", text: $httpURL)
            Picker(L("Method"), selection: $httpMethod) {
                Text("HEAD").tag("HEAD"); Text("GET").tag("GET")
            }
            .pickerStyle(.segmented)
            runStop(L("Probe")) {
                let url = httpURL, method = httpMethod
                let log = runner.log
                runner.start { _ in
                    for l in await NetHTTPProbe.run(urlString: url, method: method) { log(l) }
                }
            }
            console
            TBLimitNote(text: L("Timings come from URLSessionTaskMetrics. With iCloud Private Relay or a proxy, the remote address is the relay, not the origin. Plain http:// is blocked by App Transport Security."), icon: "info.circle")
        }
    }

    // LAN (Bonjour)
    private var lanTool: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBButton(title: bonjour.isBrowsing ? L("Stop browsing") : L("Browse local network (Bonjour)"),
                     icon: bonjour.isBrowsing ? "stop.fill" : "dot.radiowaves.left.and.right",
                     accent: bonjour.isBrowsing ? .red : TB.network) {
                if bonjour.isBrowsing { bonjour.stop() } else { bonjour.start() }
            }
            Text(LS(bonjour.status)).font(.caption).foregroundStyle(TB.dim)
            let grouped = Dictionary(grouping: bonjour.services, by: \.type)
            ForEach(grouped.keys.sorted(), id: \.self) { type in
                VStack(alignment: .leading, spacing: 6) {
                    Text(type).font(TB.mono(11, .bold)).foregroundStyle(TB.network)
                    ForEach(grouped[type] ?? []) { s in
                        Button { bonjour.resolve(s) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(s.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.leading)
                                    Spacer()
                                    Text(s.interfaces.joined(separator: ",")).font(TB.mono(10)).foregroundStyle(TB.dim)
                                }
                                Text(bonjour.resolved[s.id] ?? L("Tap to resolve address"))
                                    .font(TB.mono(10)).foregroundStyle(bonjour.resolved[s.id] == nil ? TB.dim : .green)
                                if !s.txt.isEmpty {
                                    Text(s.txt.sorted { $0.key < $1.key }.prefix(6).map { "\($0.key)=\($0.value)" }.joined(separator: " "))
                                        .font(TB.mono(9)).foregroundStyle(TB.dim).lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
            }
            if !bonjour.errors.isEmpty {
                TBConsole(lines: bonjour.errors, accent: .orange, minHeight: 60)
            }
            TBLimitNote(text: L("Browsing triggers iOS's Local Network permission. Only the service types declared by the app (\(BonjourBrowserModel.declaredTypes.count)) can be browsed — iOS forbids wildcard discovery. ARP tables and MAC addresses of other devices are not accessible."), icon: "info.circle")
        }
    }

    // MARK: Raw

    private var rawPanel: some View {
        TBPanel(title: L("Raw snapshot (JSON)"), icon: "curlybraces") {
            DisclosureGroup(L("Show"), isExpanded: $showRaw) {
                if showRaw {
                    TBConsole(lines: TBJSON.string(status.snapshotJSON).components(separatedBy: "\n"), minHeight: 200)
                }
            }
            .tint(TB.network)
            .font(.footnote)
        }
    }

    // MARK: Helpers

    private func statTile(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(TB.mono(15, .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            Text(label.uppercased()).font(.system(size: 9, weight: .heavy)).foregroundStyle(TB.dim)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func yesNo(_ b: Bool) -> String { b ? L("yes") : L("no") }

    private func bytes(_ v: UInt64) -> String {
        v < 1000 ? "\(v) B" : Int64(clamping: v).formatted(.byteCount(style: .binary))
    }

    private func icon(for type: String) -> String {
        switch type {
        case "Wi-Fi": return "wifi"
        case "Cellular": return "antenna.radiowaves.left.and.right"
        case "Ethernet": return "cable.connector"
        case "Other": return "network"
        default: return "network.slash"
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}


// MARK: - What iOS never allows (shown at the bottom of the Network Toolbox)

struct NetUnsupported: Identifiable {
    let id: String, title: String, icon: String, reason: String
    var alternative: String?

    static var all: [NetUnsupported] { [
        .init(id: "ap-scan", title: L("Scan nearby Wi-Fi networks / site survey"), icon: "wifi.exclamationmark",
              reason: L("Listing every access point (SSID, BSSID, RSSI, channel) needs Apple's NEHotspotHelper entitlement, granted only to hotspot and carrier apps."),
              alternative: L("the Surveyor charts latency, jitter, loss and throughput on the network you're on.")),
        .init(id: "wifi-radio", title: L("Wi-Fi signal strength, noise, channel, band, PHY rate"), icon: "dot.radiowaves.left.and.right",
              reason: L("No public API. NEHotspotNetwork.signalStrength is only filled for NEHotspotHelper apps."),
              alternative: L("Wi-Fi panel shows SSID/BSSID/security when Location is allowed.")),
        .init(id: "cell-radio", title: L("Cellular RSRP / RSRQ / SINR, band, cell ID, carrier MCC/MNC"), icon: "antenna.radiowaves.left.and.right.slash",
              reason: L("CoreTelephony exposes only the radio generation; carrier identity APIs were deprecated and return empty values since iOS 16.4."),
              alternative: L("Cellular panel shows the radio technology and data-service state.")),
        .init(id: "sniff", title: L("Packet capture, monitor mode, tcpdump"), icon: "waveform.path.badge.minus",
              reason: L("Apps get no raw sockets or promiscuous mode. A packet tunnel needs the Network Extension entitlement and shows only its own VPN traffic."), alternative: nil),
        .init(id: "arp", title: L("ARP table, MAC addresses and vendors of other devices, DHCP lease"), icon: "list.bullet.rectangle",
              reason: L("The ARP/neighbour cache and DHCP state are private to the OS since iOS 11."),
              alternative: L("Bonjour (LAN tool) lists devices that announce themselves.")),
        .init(id: "raw", title: L("Raw IP, SYN scan, custom ICMP types"), icon: "hammer",
              reason: L("Only unprivileged ICMP echo datagrams and ordinary TCP/UDP sockets are available."),
              alternative: L("Ping, Trace and the TCP connect Port check use what is allowed.")),
        .init(id: "multicast", title: L("Multicast / broadcast discovery (SSDP, wildcard Bonjour, mDNS sniffing)"), icon: "dot.radiowaves.up.forward",
              reason: L("Multicast needs the restricted com.apple.developer.networking.multicast entitlement; Bonjour browsing is limited to declared service types."),
              alternative: L("Router probe sends a unicast SSDP query straight to your gateway.")),
    ] }
}
