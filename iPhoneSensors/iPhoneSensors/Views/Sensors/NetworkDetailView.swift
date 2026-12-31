import SwiftUI

struct SignalMapPoint: Identifiable {
        let id = UUID()
        let timestamp: Date
        let latitude: Double
        let longitude: Double
        let networkType: String
        /// Measured path state (NWPath status + iOS 26 link quality) — not a signal-strength
        /// reading: iOS exposes no Wi-Fi RSSI or cellular dBm to apps.
        let pathState: String
        let isGood: Bool
    }

struct NetworkDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var conn: ConnectivitySensorManager

    @EnvironmentObject var loc: LocationSensorManager
    @State private var isRecordingSignal = false
    @State private var signalPoints: [SignalMapPoint] = []
    @State private var signalRecordTimer: Timer?
    @State private var showSignalShareSheet = false
    @State private var signalExportURL: URL?

    private func networkTypeKey(_ networkType: String) -> String {
        "network." + networkType.lowercased().replacingOccurrences(of: "-", with: "")
    }

    private func displayNetworkValue(_ value: String) -> String {
        if value == "N/A" || value == "Unknown" || value.isEmpty {
            return locManager.t("compass.unknown")
        }
        return value
    }

    private var ssidRow: some View {
        Group {
            if loc.isAuthorized {
                DataRow(label: locManager.t("network.ssid"), value: displayNetworkValue(conn.wifiSSID), icon: "wifi")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.yellow)
                        Text(locManager.t("network.ssidUnavailable"))
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Spacer()
                    }
                    Text(locManager.t("network.ssidRequiresLocation"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(action: {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }) {
                        Text(locManager.t("network.openSettings"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func appendCurrentSignalPoint() {
        guard loc.isAuthorized, loc.showsFix, loc.fixAge <= 30 else { return }
        let path = conn.netStatus.path
        let state: String
        if !path.satisfied {
            state = "offline"
        } else if let q = path.linkQuality {
            state = "connected-\(q)"
        } else {
            state = path.isConstrained ? "connected-constrained" : "connected"
        }
        signalPoints.append(SignalMapPoint(
            timestamp: Date(),
            latitude: loc.latitude,
            longitude: loc.longitude,
            networkType: conn.networkType,
            pathState: state,
            isGood: path.satisfied && path.qualityScore >= 3
        ))
    }

    private func toggleSignalRecording() {
        if isRecordingSignal {
            isRecordingSignal = false
            signalRecordTimer?.invalidate()
            signalRecordTimer = nil
        } else {
            isRecordingSignal = true
            signalPoints = []
            signalRecordTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { _ in
                Task { @MainActor in
                    appendCurrentSignalPoint()
                }
            }
            appendCurrentSignalPoint()
        }
    }

    private func exportSignalCSV() {
        var csv = "Timestamp,Latitude,Longitude,NetworkType,PathState\n"
        let formatter = ISO8601DateFormatter()
        for point in signalPoints {
            csv += "\(formatter.string(from: point.timestamp)),\(point.latitude),\(point.longitude),\(point.networkType),\(point.pathState)\n"
        }
        if let url = saveToFile(content: csv, filename: "signal_map_\(Int(Date().timeIntervalSince1970)).csv") {
            signalExportURL = url
            showSignalShareSheet = true
        }
    }

    private func exportSignalKML() {
        var kml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        kml += "<kml xmlns=\"http://www.opengis.net/kml/2.2\">\n"
        kml += "<Document>\n<name>Signal Map</name>\n"
        for point in signalPoints {
            let color = point.pathState == "offline" ? "ff0000ff" : (point.isGood ? "ff00ff00" : "ff00ffff")
            kml += "<Placemark>\n"
            kml += "<Point><coordinates>\(point.longitude),\(point.latitude),0</coordinates></Point>\n"
            kml += "<Style><IconStyle><color>\(color)</color><scale>1.0</scale></IconStyle></Style>\n"
            kml += "</Placemark>\n"
        }
        kml += "</Document>\n</kml>"
        if let url = saveToFile(content: kml, filename: "signal_map_\(Int(Date().timeIntervalSince1970)).kml") {
            signalExportURL = url
            showSignalShareSheet = true
        }
    }

    private func saveToFile(content: String, filename: String) -> URL? {
        guard let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent(filename) else { return nil }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            appLog("[Export] Failed to save: \(error)")
            return nil
        }
    }

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .network)
                VStack(spacing: 16) {
                    Image(systemName: conn.isConnectedToNetwork ? "network" : "network.slash")
                        .font(.system(size: 50))
                        .foregroundStyle(conn.isConnectedToNetwork ? .green : .red)
                    Text(locManager.t(networkTypeKey(conn.networkType)))
                        .font(.title)
                        .fontWeight(.bold)
                    StatusBadge(text: conn.isConnectedToNetwork ? locManager.t("status.connected") : locManager.t("status.disconnected"), color: conn.isConnectedToNetwork ? .green : .red)
                }
                .glassCard()

                NavigationLink {
                    NetworkToolboxView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.title2)
                            .foregroundStyle(.cyan)
                            .frame(width: 44, height: 44)
                            .background(Color.cyan.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(locManager.t("detail.network.networkToolbox"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(locManager.t("detail.network.pingTracerouteDnsPortsHttpLan"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .glassCard()

                NetworkLiveStatusCard(status: conn.netStatus)

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.info"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.connectionType"), value: locManager.t(networkTypeKey(conn.networkType)), icon: "network")
                    DataRow(label: locManager.t("label.status"), value: conn.isConnectedToNetwork ? locManager.t("status.connected") : locManager.t("status.disconnected"), icon: "wifi")
                    ssidRow
                    DataRow(label: locManager.t("label.carrier"), value: displayNetworkValue(conn.cellularCarrier), icon: "antenna.radiowaves.left.and.right")
                    DataRow(label: locManager.t("label.radioTechnology"), value: displayNetworkValue(conn.cellularRadioTechnology), icon: "cellularbars")
                }
                .glassCard()

                // Signal Map Section
                NavigationTargetCard()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(locManager.t("signalMap.title"))
                            .font(.headline)
                        Spacer()
                        Button(action: toggleSignalRecording) {
                            Text(isRecordingSignal ? locManager.t("signalMap.stopRecording") : locManager.t("signalMap.startRecording"))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(isRecordingSignal ? Color.red.opacity(0.15) : Color.blue.opacity(0.15))
                                .foregroundStyle(isRecordingSignal ? .red : .blue)
                                .clipShape(Capsule())
                        }
                    }

                    if isRecordingSignal {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(.red)
                                .frame(width: 8, height: 8)
                            Text(locManager.t("record.recording"))
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    if !signalPoints.isEmpty {
                        Text("\(signalPoints.count) \(locManager.t("signalMap.pointsRecorded"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(signalPoints.suffix(5).reversed()) { point in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(String(format: "%.4f", point.latitude)), \(String(format: "%.4f", point.longitude))")
                                        .font(.caption)
                                        .monospacedDigit()
                                    Text("\(locManager.t(networkTypeKey(point.networkType))) · \(point.pathState)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(point.timestamp, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Button {
                                    NavigationTargets.shared.set(.init(latitude: point.latitude, longitude: point.longitude),
                                                                 name: locManager.t("signalMap.title"))
                                } label: {
                                    Image(systemName: "scope").frame(width: 44, height: 44)
                                }
                                .accessibilityLabel(locManager.t("detail.network.targetReading"))
                            }
                            .padding(.vertical, 2)
                        }
                        HStack(spacing: 12) {
                            Button(action: exportSignalCSV) {
                                Label(locManager.t("signalMap.exportCSV"), systemImage: "doc.text")
                                    .font(.caption)
                            }
                            if signalPoints.count >= 3 {
                                Button(action: exportSignalKML) {
                                    Label(locManager.t("signalMap.exportKML"), systemImage: "map")
                                        .font(.caption)
                                }
                            }
                        }
                        .padding(.top, 4)
                    } else {
                        Text(locManager.t("signalMap.noData"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .glassCard()
            }
            .responsivePage()
        }
        .appBackground()
        .onAppear { conn.netStatus.refresh() }
        .showOffEntry(sensorID: "17", accent: SO.netAccent)
        .navigationTitle(locManager.t("sensor.network"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SettingsToolbarButton()
            }
        }
        .sheet(isPresented: $showSignalShareSheet) {
            if let url = signalExportURL {
                ShareSheet(items: [url])
            }
        }
    }
}


// MARK: - Live network status (NWPath / VPN / Wi-Fi / cellular / interfaces)

private struct NetworkLiveStatusCard: View {
    @EnvironmentObject var locManager: LocalizationManager
    @ObservedObject var status: NetworkStatusEngine

    private func yesNo(_ b: Bool) -> String { b ? L("Yes") : L("No") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(locManager.t("detail.network.livePath"))
                    .font(.headline)
                Spacer()
                StatusBadge(text: status.vpn.verdict == .likely ? L("VPN likely") : L("No VPN detected"),
                            color: status.vpn.verdict == .likely ? .orange : .green)
            }
            DataRow(label: locManager.t("detail.network.pathStatus"), value: LS(status.path.status) + (status.path.unsatisfiedReason.map { " (\(LS($0)))" } ?? ""), icon: "point.3.connected.trianglepath.dotted")
            DataRow(label: locManager.t("detail.network.linkQuality"), value: status.path.linkQuality.map(LS) ?? L("n/a (iOS 26+)"), icon: "gauge.with.dots.needle.50percent")
            DataRow(label: locManager.t("detail.network.lowDataMode"), value: yesNo(status.path.isConstrained), icon: "tortoise")
            DataRow(label: locManager.t("detail.network.expensive"), value: yesNo(status.path.isExpensive), icon: "dollarsign.circle")
            DataRow(label: locManager.t("detail.network.ipv4Ipv6Dns"), value: "\(yesNo(status.path.supportsIPv4)) / \(yesNo(status.path.supportsIPv6)) / \(yesNo(status.path.supportsDNS))", icon: "number")
            if let gw = status.path.primaryGateway {
                DataRow(label: locManager.t("detail.network.gateway"), value: gw, icon: "arrow.triangle.branch")
            }
            if status.wifi.state == .ok {
                DataRow(label: locManager.t("detail.network.bssid"), value: status.wifi.bssid ?? "—", icon: "wifi.router")
                DataRow(label: locManager.t("detail.network.wiFiSecurity"), value: status.wifi.security.map(LS) ?? "—", icon: "lock")
            }
            ForEach(status.cellular.services) { s in
                DataRow(label: s.isDataService ? L("Cellular (data)") : L("Cellular"), value: "\(s.generation) · \(s.radio)", icon: "cellularbars")
            }
            if let dns = status.dnsServers, !dns.isEmpty {
                DataRow(label: locManager.t("detail.network.dns"), value: dns.prefix(3).joined(separator: ", "), icon: "server.rack")
            }
            let active = status.interfaces.filter { $0.isUp && $0.hasRoutableAddress && !$0.isLoopback }
            if !active.isEmpty {
                DataRow(label: locManager.t("detail.network.activeInterfaces"), value: active.map { "\($0.name) (\(LS($0.kind.rawValue)))" }.joined(separator: ", "), icon: "network")
            }
            Text(locManager.t("detail.network.vpnDetectionIsAHeuristicTunnel"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .glassCard()
    }
}
