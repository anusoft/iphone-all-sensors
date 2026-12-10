import SwiftUI
import Charts
import CoreBluetooth
import CoreLocation

// MARK: - Root

private enum BTSection: String, CaseIterable, Identifiable {
    case scan = "Scanner"
    case radar = "Radar"
    case gatt = "GATT"
    case advertise = "Advertise"
    case beacons = "iBeacon"
    case info = "Capabilities"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .scan: return "dot.radiowaves.left.and.right"
        case .radar: return "scope"
        case .gatt: return "list.bullet.indent"
        case .advertise: return "antenna.radiowaves.left.and.right"
        case .beacons: return "sensor.tag.radiowaves.forward"
        case .info: return "info.circle"
        }
    }
}

private struct BTSheetID: Identifiable { let id: UUID }

struct BluetoothToolboxView: View {
    @StateObject private var bt = BluetoothToolbox()
    @StateObject private var adv = BTAdvertiser()
    @StateObject private var ranger = BTBeaconRanger()
    @State private var section: BTSection = .scan
    @State private var detail: BTSheetID?

    var body: some View {
        TBPage(title: "Bluetooth Toolbox", api: "CoreBluetooth · CBCentralManager") {
            BTStatusHeader(bt: bt)
            BTSectionBar(selection: $section)
            sectionContent
        }
        .onAppear {
            bt.activate()
            ranger.refreshAuthorization()
        }
        .onDisappear {
            bt.suspend()
            if adv.activeMode != nil || adv.isAdvertising { adv.stop() }
            ranger.stop()
        }
        .sheet(item: $detail) { item in
            BTDeviceDetailSheet(bt: bt, id: item.id) {
                detail = nil
                bt.connect(item.id)
                section = .gatt
            }
        }
    }

    @ViewBuilder private var sectionContent: some View {
        switch section {
        case .scan:
            BTScannerSection(bt: bt,
                             openDetail: { detail = BTSheetID(id: $0) },
                             openGatt: { id in
                                 bt.connect(id)
                                 section = .gatt
                             })
        case .radar: BTRadarSection(bt: bt) { detail = BTSheetID(id: $0) }
        case .gatt: BTGattSection(bt: bt)
        case .advertise: BTAdvertiseSection(adv: adv)
        case .beacons: BTBeaconSection(ranger: ranger, adv: adv)
        case .info: BTCapabilitiesSection(bt: bt, adv: adv, ranger: ranger)
        }
    }
}

// MARK: - Shared bits

private func btSignalColor(_ rssi: Int) -> Color {
    switch rssi {
    case (-60)...: return .green
    case (-75)..<(-60): return .yellow
    case (-90)..<(-75): return .orange
    default: return .red
    }
}

private func btAge(_ date: Date, now: Date = Date()) -> String {
    let s = max(0, now.timeIntervalSince(date))
    if s < 1 { return "now" }
    if s < 60 { return String(format: "%.0f s ago", s) }
    return String(format: "%.0f min ago", s / 60)
}

/// Four-bar signal meter.
private struct BTSignalBars: View {
    let rssi: Int
    var body: some View {
        let level: Int = rssi >= -60 ? 4 : rssi >= -70 ? 3 : rssi >= -80 ? 2 : rssi >= -90 ? 1 : 0
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i < level ? btSignalColor(rssi) : Color.white.opacity(0.15))
                    .frame(width: 4, height: CGFloat(6 + i * 4))
            }
        }
        .frame(height: 18, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("Signal \(level) of 4 bars, \(rssi) dBm")
    }
}

private struct BTStatusHeader: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        TBPanel(title: "Bluetooth LE", icon: "antenna.radiowaves.left.and.right", accent: TB.bluetooth,
                trailing: bt.isScanning ? "SCANNING" : nil) {
            HStack(spacing: 8) {
                TBPill(text: bt.state.btText, color: bt.state == .poweredOn ? .green : (bt.state == .unknown ? TB.dim : .red))
                TBPill(text: "Auth: \(bt.authorization.btText)", color: bt.authorization == .allowedAlways ? .green : .orange)
                if bt.gattState == .connected { TBPill(text: "Linked", color: TB.bluetooth) }
                Spacer(minLength: 0)
            }
            if bt.state == .unsupported {
                TBLimitNote(text: BluetoothToolbox.isSimulator
                            ? "Unsupported on Simulator — the iOS Simulator has no Bluetooth radio. Run on an iPhone or iPad to scan, connect and advertise."
                            : "This device does not support Bluetooth Low Energy.",
                            icon: "exclamationmark.triangle")
            } else if bt.state == .unauthorized || bt.authorization == .denied {
                TBLimitNote(text: "Bluetooth access is denied for All Sensors. Enable it in Settings › Privacy & Security › Bluetooth.",
                            icon: "hand.raised")
            } else if bt.state == .poweredOff {
                TBLimitNote(text: "Bluetooth is turned off. Turn it on in Control Center or Settings.", icon: "power")
            }
        }
    }
}

private struct BTSectionBar: View {
    @Binding var selection: BTSection

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BTSection.allCases) { s in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { selection = s }
                    } label: {
                        Label(s.rawValue, systemImage: s.icon)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .foregroundStyle(selection == s ? Color.black : Color.white)
                            .background(selection == s ? TB.bluetooth : Color.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == s ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - Scanner

private enum BTSort: String, CaseIterable, Identifiable {
    case rssi = "RSSI", name = "Name", lastSeen = "Last seen"
    var id: String { rawValue }
}

private struct BTScanFilter {
    var text = ""
    var minRSSI: Double = -100
    var connectableOnly = false
    var hideUnnamed = false
    var sort: BTSort = .rssi

    func apply(_ devices: [UUID: BTDevice]) -> [BTDevice] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        let list = devices.values.filter { d in
            if Double(d.rssi) < minRSSI { return false }
            if connectableOnly && d.connectable != true { return false }
            if hideUnnamed && !d.isNamed { return false }
            if !q.isEmpty {
                let hay = "\(d.displayName) \(d.kindSummary) \(d.id.uuidString)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
        switch sort {
        case .rssi: return list.sorted { $0.smoothed > $1.smoothed }
        case .name: return list.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case .lastSeen: return list.sorted { $0.lastSeen > $1.lastSeen }
        }
    }
}

private struct BTScannerSection: View {
    @ObservedObject var bt: BluetoothToolbox
    let openDetail: (UUID) -> Void
    let openGatt: (UUID) -> Void
    @State private var filter = BTScanFilter()

    var body: some View {
        let visible = filter.apply(bt.devices)
        BTScanControls(bt: bt, shown: visible.count)
        BTFilterPanel(filter: $filter)
        BTDeviceListPanel(bt: bt, devices: visible, openDetail: openDetail)
        BTSystemDevicesPanel(bt: bt, connect: openGatt)
        TBLimitNote(text: "Identifiers are random per-app UUIDs generated by iOS — Bluetooth MAC addresses are never exposed to apps. Apple's own iBeacon frames are withheld from Core Bluetooth scans (use the iBeacon tab to range them).")
    }
}

private struct BTScanControls: View {
    @ObservedObject var bt: BluetoothToolbox
    let shown: Int

    var body: some View {
        TBPanel(title: "Scanner", icon: "dot.radiowaves.left.and.right", accent: TB.bluetooth) {
            HStack(spacing: 10) {
                TBButton(title: bt.isScanning ? "Stop scan" : "Start scan",
                         icon: bt.isScanning ? "stop.fill" : "play.fill",
                         accent: bt.isScanning ? .orange : TB.bluetooth) {
                    bt.isScanning ? bt.stopScan() : bt.startScan()
                }
                .disabled(bt.state != .poweredOn)
                .opacity(bt.state == .poweredOn ? 1 : 0.4)
                TBButton(title: "Clear", icon: "trash", accent: Color.white.opacity(0.75)) { bt.clearDevices() }
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(spacing: 6) {
                    TBRow(label: "Devices (shown / total)", value: "\(shown) / \(bt.devices.count)")
                    TBRow(label: "Advertisements received", value: "\(bt.advertsReceived)")
                    if let start = bt.scanStartedAt {
                        let secs = max(1, ctx.date.timeIntervalSince(start))
                        TBRow(label: "Scan time", value: String(format: "%.0f s", secs))
                        TBRow(label: "Average rate", value: String(format: "%.1f adv/s", Double(bt.advertsReceived) / secs))
                    }
                    TBRow(label: "Mode", value: "Allow duplicates (live RSSI)")
                }
            }
        }
    }
}

private struct BTFilterPanel: View {
    @Binding var filter: BTScanFilter

    var body: some View {
        TBPanel(title: "Filter & sort", icon: "line.3.horizontal.decrease.circle", accent: TB.bluetooth) {
            TBField(placeholder: "Name, vendor or identifier", text: $filter.text, keyboard: .default)
            VStack(alignment: .leading, spacing: 2) {
                Text("Minimum RSSI: \(Int(filter.minRSSI)) dBm")
                    .font(.footnote).foregroundStyle(TB.dim)
                Slider(value: $filter.minRSSI, in: -100 ... -30, step: 1)
                    .tint(TB.bluetooth)
                    .accessibilityLabel("Minimum RSSI")
                    .accessibilityValue("\(Int(filter.minRSSI)) dBm")
            }
            Toggle("Connectable only", isOn: $filter.connectableOnly).font(.subheadline).tint(TB.bluetooth)
            Toggle("Hide unnamed", isOn: $filter.hideUnnamed).font(.subheadline).tint(TB.bluetooth)
            Picker("Sort", selection: $filter.sort) {
                ForEach(BTSort.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }
}

private struct BTDeviceListPanel: View {
    @ObservedObject var bt: BluetoothToolbox
    let devices: [BTDevice]
    let openDetail: (UUID) -> Void

    var body: some View {
        TBPanel(title: "Devices", icon: "list.bullet", accent: TB.bluetooth, trailing: "\(devices.count)") {
            if devices.isEmpty {
                Text(bt.isScanning ? "Listening for advertisements…" : (bt.state == .poweredOn ? "Start a scan to discover nearby BLE devices." : "Scanning is unavailable in the current Bluetooth state."))
                    .font(.footnote)
                    .foregroundStyle(TB.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    LazyVStack(spacing: 0) {
                        ForEach(devices.prefix(200)) { d in
                            BTDeviceRow(device: d, now: ctx.date, pinned: bt.pinned.contains(d.id),
                                        togglePin: { bt.togglePin(d.id) },
                                        open: { openDetail(d.id) })
                            Divider().overlay(TB.stroke)
                        }
                    }
                }
            }
        }
    }
}

private struct BTDeviceRow: View {
    let device: BTDevice
    let now: Date
    let pinned: Bool
    let togglePin: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    BTSignalBars(rssi: device.rssi)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(device.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(device.isNamed ? .white : TB.dim)
                                .lineLimit(1)
                            if device.connectable == true {
                                Image(systemName: "link").font(.caption2).foregroundStyle(TB.bluetooth)
                                    .accessibilityLabel("Connectable")
                            }
                        }
                        Text(device.kindSummary)
                            .font(.caption)
                            .foregroundStyle(TB.dim)
                            .lineLimit(1)
                        Text("\(BTDecode.distanceText(device.distance)) est · \(btAge(device.lastSeen, now: now))")
                            .font(TB.mono(10))
                            .foregroundStyle(TB.dim)
                    }
                    Spacer(minLength: 4)
                    Text("\(device.rssi)")
                        .font(TB.mono(15, .bold))
                        .foregroundStyle(btSignalColor(device.rssi))
                        + Text(" dBm").font(TB.mono(10)).foregroundStyle(TB.dim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows advertisement details")
            Button(action: togglePin) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? TB.bluetooth : TB.dim)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pinned ? "Unpin from RSSI chart" : "Pin to RSSI chart")
        }
        .frame(minHeight: 52)
        .opacity(now.timeIntervalSince(device.lastSeen) > 30 ? 0.45 : 1)
    }
}

private struct BTSystemDevicesPanel: View {
    @ObservedObject var bt: BluetoothToolbox
    let connect: (UUID) -> Void

    var body: some View {
        TBPanel(title: "Connected to this device", icon: "airpodspro", accent: TB.bluetooth,
                trailing: bt.systemDevicesCheckedAt.map { btAge($0) }) {
            if bt.systemDevices.isEmpty {
                Text(bt.state == .poweredOn
                     ? "No system-connected peripherals expose Battery, HID, Device Information, Heart Rate, Generic Access, Current Time or Fast Pair services."
                     : "Available when Bluetooth is powered on.")
                    .font(.footnote).foregroundStyle(TB.dim)
            } else {
                ForEach(bt.systemDevices) { d in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.name).font(.subheadline.weight(.semibold))
                            Text(d.matchedServices.joined(separator: " · ")).font(.caption).foregroundStyle(TB.dim)
                        }
                        Spacer()
                        Button("Connect") { connect(d.id) }
                            .font(.footnote.weight(.bold))
                            .frame(minHeight: 44)
                            .tint(TB.bluetooth)
                    }
                }
            }
            TBButton(title: "Refresh", icon: "arrow.clockwise", accent: Color.white.opacity(0.75)) { bt.refreshSystemDevices() }
                .disabled(bt.state != .poweredOn)
            TBLimitNote(text: "retrieveConnectedPeripherals(withServices:) only returns accessories already connected by iOS or another app that expose one of the probed GATT services. Classic-only devices (most car kits, older headsets) never appear.")
        }
    }
}

// MARK: - Device detail sheet

private struct BTDeviceDetailSheet: View {
    @ObservedObject var bt: BluetoothToolbox
    let id: UUID
    let connect: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let d = bt.devices[id] {
                        BTDetailContent(device: d, pinned: bt.pinned.contains(id),
                                        togglePin: { bt.togglePin(id) }, connect: connect)
                    } else {
                        TBPanel { Text("Device no longer in the scan list.").foregroundStyle(TB.dim) }
                    }
                }
                .padding(16)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            .background(TB.bg.ignoresSafeArea())
            .navigationTitle(bt.devices[id]?.displayName ?? "Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct BTDetailContent: View {
    let device: BTDevice
    let pinned: Bool
    let togglePin: () -> Void
    let connect: () -> Void

    var body: some View {
        let d = device
        TBPanel(title: "Signal", icon: "waveform.path.ecg", accent: TB.bluetooth, trailing: "\(d.advCount) adv") {
            HStack(alignment: .firstTextBaseline) {
                Text("\(d.rssi)").font(TB.mono(40, .bold)).foregroundStyle(btSignalColor(d.rssi))
                Text("dBm").font(TB.mono(14)).foregroundStyle(TB.dim)
                Spacer()
                BTSignalBars(rssi: d.rssi).scaleEffect(1.4)
            }
            TBRow(label: "Min / Max", value: "\(d.rssiMin) / \(d.rssiMax) dBm")
            TBRow(label: "Average", value: String(format: "%.1f dBm", d.averageRSSI))
            TBRow(label: "Smoothed (EMA)", value: String(format: "%.1f dBm", d.smoothed))
            BTRssiChart(series: [(d.displayName, d.history)], height: 140)
            HStack(spacing: 10) {
                TBButton(title: pinned ? "Unpin" : "Pin to chart", icon: pinned ? "pin.slash" : "pin",
                         accent: Color.white.opacity(0.75), action: togglePin)
                if d.connectable != false {
                    TBButton(title: "Open in GATT", icon: "link", accent: TB.bluetooth, action: connect)
                }
            }
        }
        TBPanel(title: "Distance (estimate)", icon: "ruler", accent: TB.bluetooth) {
            TBRow(label: "Estimated distance", value: BTDecode.distanceText(d.distance), accent: TB.bluetooth)
            TBRow(label: "Reference @1 m", value: "\(d.reference.power) dBm")
            Text(d.reference.source).font(.caption).foregroundStyle(TB.dim)
            TBLimitNote(text: "Log-distance path-loss model, d = 10^((P1m − RSSI) / (10 · 2.5)). Bodies, walls and antenna orientation easily swing RSSI by 10 dB, so treat this as a rough estimate only.", icon: "info.circle")
        }
        TBPanel(title: "Advertisement", icon: "megaphone", accent: TB.bluetooth) {
            TBRow(label: "Peripheral name", value: d.name ?? "--")
            TBRow(label: "Local name", value: d.localName ?? "--")
            TBRow(label: "Identifier", value: d.id.uuidString)
            TBRow(label: "Connectable", value: d.connectable.map { $0 ? "Yes" : "No" } ?? "--")
            TBRow(label: "TX power level", value: d.txPower.map { "\($0) dBm" } ?? "not advertised")
            TBRow(label: "First seen", value: d.firstSeen.formatted(date: .omitted, time: .standard))
            TBRow(label: "Last seen", value: d.lastSeen.formatted(date: .omitted, time: .standard))
        }
        if let m = d.manufacturerInfo {
            TBPanel(title: "Manufacturer data", icon: "building.2", accent: TB.bluetooth) {
                TBRow(label: "Company", value: m.companyName ?? "Unknown")
                TBRow(label: "Company ID", value: String(format: "0x%04X", m.companyID))
                TBRow(label: "Payload", value: m.payloadHex.isEmpty ? "--" : m.payloadHex)
                ForEach(Array(m.details.enumerated()), id: \.offset) { _, line in
                    Text(line).font(TB.mono(11)).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                }
                if m.companyID == 0x004C || m.companyID == 0x0006 {
                    TBLimitNote(text: "Apple Continuity and Microsoft beacon type bytes are community-documented (reverse-engineered), not official vendor specs.", icon: "info.circle")
                }
            }
        }
        if !d.services.isEmpty || !d.serviceData.isEmpty || !d.overflow.isEmpty || !d.solicited.isEmpty {
            TBPanel(title: "Services", icon: "square.stack.3d.up", accent: TB.bluetooth) {
                BTUUIDList(title: "Advertised service UUIDs", uuids: d.services)
                BTUUIDList(title: "Overflow (background) UUIDs", uuids: d.overflow)
                BTUUIDList(title: "Solicited UUIDs", uuids: d.solicited)
                ForEach(d.serviceData.keys.sorted(), id: \.self) { k in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Service data · \(BTDecode.serviceName(k) ?? k)").font(.footnote).foregroundStyle(TB.dim)
                        Text(BTDecode.hex(d.serviceData[k])).font(TB.mono(11)).textSelection(.enabled)
                    }
                }
                ForEach(Array(d.serviceDataLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(TB.mono(11)).foregroundStyle(TB.bluetooth)
                }
            }
        }
    }
}

private struct BTUUIDList: View {
    let title: String
    let uuids: [String]
    var body: some View {
        if !uuids.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.footnote).foregroundStyle(TB.dim)
                ForEach(uuids, id: \.self) { u in
                    HStack {
                        Text(BTDecode.serviceName(u) ?? "Unknown").font(.caption.weight(.semibold))
                        Spacer()
                        Text(u).font(TB.mono(10)).foregroundStyle(TB.dim).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
            }
        }
    }
}

/// Multi-series RSSI-over-time chart.
private struct BTRssiChart: View {
    let series: [(String, [BTRssiSample])]
    var height: CGFloat = 180

    var body: some View {
        let hasData = series.contains { !$0.1.isEmpty }
        if hasData {
            Chart {
                ForEach(Array(series.enumerated()), id: \.offset) { _, s in
                    ForEach(s.1) { p in
                        LineMark(x: .value("Time", p.t), y: .value("RSSI", p.rssi))
                            .foregroundStyle(by: .value("Device", s.0))
                            .interpolationMethod(.monotone)
                    }
                }
            }
            .chartYScale(domain: -105 ... -20)
            .chartYAxis { AxisMarks(position: .leading, values: [-100, -80, -60, -40]) }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.minute().second()) } }
            .frame(height: height)
            .accessibilityLabel("RSSI over time")
        } else {
            Text("Collecting RSSI samples…").font(.footnote).foregroundStyle(TB.dim)
                .frame(maxWidth: .infinity, minHeight: 60)
        }
    }
}

// MARK: - Radar / surveyor

private struct BTRadarSection: View {
    @ObservedObject var bt: BluetoothToolbox
    let openDetail: (UUID) -> Void

    var body: some View {
        let recent = bt.devices.values.filter { Date().timeIntervalSince($0.lastSeen) < 60 }
        let strongest = recent.sorted { $0.smoothed > $1.smoothed }
        TBPanel(title: "Radar", icon: "scope", accent: TB.bluetooth, trailing: "\(recent.count) in last 60 s") {
            BTRadarView(devices: recent, pinned: bt.pinned)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                BTLegendDot(color: .green, text: "≥ −60")
                BTLegendDot(color: .yellow, text: "−60…−75")
                BTLegendDot(color: .orange, text: "−75…−90")
                BTLegendDot(color: .red, text: "< −90 dBm")
            }
            .frame(maxWidth: .infinity)
            if !bt.isScanning {
                TBButton(title: "Start scan", icon: "play.fill", accent: TB.bluetooth) { bt.startScan() }
                    .disabled(bt.state != .poweredOn)
                    .opacity(bt.state == .poweredOn ? 1 : 0.4)
            }
            TBLimitNote(text: "Range = log-distance estimate from smoothed RSSI. Bearing is NOT measured — each device is placed at a stable angle hashed from its identifier. iOS exposes no angle-of-arrival for BLE.", icon: "info.circle")
        }
        BTRssiTimePanel(bt: bt, strongest: strongest)
        BTCrowdingPanel(devices: recent, advertsReceived: bt.advertsReceived, since: bt.scanStartedAt)
        BTStrongestPanel(strongest: Array(strongest.prefix(8)), openDetail: openDetail)
    }
}

private struct BTStrongestPanel: View {
    let strongest: [BTDevice]
    let openDetail: (UUID) -> Void

    var body: some View {
        TBPanel(title: "Strongest signals", icon: "cellularbars", accent: TB.bluetooth) {
            if strongest.isEmpty {
                Text("No devices yet.").font(.footnote).foregroundStyle(TB.dim)
            }
            ForEach(strongest) { d in
                Button { openDetail(d.id) } label: {
                    HStack(spacing: 10) {
                        BTSignalBars(rssi: d.rssi)
                        Text(d.displayName).font(.subheadline).lineLimit(1)
                        Spacer()
                        Text(BTDecode.distanceText(d.distance)).font(TB.mono(11)).foregroundStyle(TB.dim)
                        Text("\(d.rssi)").font(TB.mono(13, .bold)).foregroundStyle(btSignalColor(d.rssi))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct BTLegendDot: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(TB.mono(10)).foregroundStyle(TB.dim).lineLimit(1)
        }
    }
}

/// Animated sweep radar; radius is log-scaled estimated distance.
private struct BTRadarView: View {
    let devices: [BTDevice]
    let pinned: Set<UUID>

    static let rings: [Double] = [1, 3, 10, 30]
    static let minD = 0.3
    static let maxD = 60.0

    static func radius(_ d: Double) -> Double {
        let c = min(max(d, minD), maxD)
        return log10(c / minD) / log10(maxD / minD)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            Canvas { gc, size in
                draw(&gc, size: size, now: ctx.date)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Radar plot of \(devices.count) Bluetooth devices by estimated distance")
    }

    private func draw(_ gc: inout GraphicsContext, size: CGSize, now: Date) {
        let r = min(size.width, size.height) / 2 - 6
        guard r > 10 else { return }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let accent = TB.bluetooth
        let disc = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)

        gc.fill(Path(ellipseIn: disc),
                with: .radialGradient(Gradient(colors: [accent.opacity(0.16), Color.black.opacity(0.6)]),
                                      center: c, startRadius: 0, endRadius: r))
        for d in Self.rings {
            let rr = r * Self.radius(d)
            gc.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr)),
                      with: .color(accent.opacity(0.28)), lineWidth: 0.8)
            gc.draw(Text("\(Int(d)) m").font(TB.mono(9)).foregroundColor(accent.opacity(0.7)),
                    at: CGPoint(x: c.x + 4, y: c.y - rr + 7), anchor: .leading)
        }
        gc.stroke(Path(ellipseIn: disc), with: .color(accent.opacity(0.5)), lineWidth: 1.2)
        var cross = Path()
        cross.move(to: CGPoint(x: c.x - r, y: c.y)); cross.addLine(to: CGPoint(x: c.x + r, y: c.y))
        cross.move(to: CGPoint(x: c.x, y: c.y - r)); cross.addLine(to: CGPoint(x: c.x, y: c.y + r))
        gc.stroke(cross, with: .color(accent.opacity(0.18)), lineWidth: 0.6)

        // Sweep: one revolution every 4 s with a fading trail.
        let period = 4.0
        let sweep = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 2 * .pi
        let trail = 0.9
        let steps = 24
        for i in 0..<steps {
            let a0 = sweep - trail * Double(i + 1) / Double(steps)
            let a1 = sweep - trail * Double(i) / Double(steps)
            var wedge = Path()
            wedge.move(to: c)
            wedge.addArc(center: c, radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
            wedge.closeSubpath()
            gc.fill(wedge, with: .color(accent.opacity(0.22 * (1 - Double(i) / Double(steps)))))
        }
        var beam = Path()
        beam.move(to: c)
        beam.addLine(to: CGPoint(x: c.x + r * cos(sweep), y: c.y + r * sin(sweep)))
        gc.stroke(beam, with: .color(accent.opacity(0.9)), lineWidth: 1.5)

        for d in devices { drawDevice(d, &gc, center: c, radius: r, sweep: sweep, now: now) }
        gc.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(.white))
    }

    private func drawDevice(_ d: BTDevice, _ gc: inout GraphicsContext, center c: CGPoint, radius r: Double, sweep: Double, now: Date) {
        let angle = BTDecode.stableUnit(d.id.uuidString) * 2 * .pi
        let rr = r * Self.radius(d.distance)
        let p = CGPoint(x: c.x + rr * cos(angle), y: c.y + rr * sin(angle))
        let fade = max(0.15, 1 - now.timeIntervalSince(d.lastSeen) / 60)
        var delta = (sweep - angle).truncatingRemainder(dividingBy: 2 * .pi)
        if delta < 0 { delta += 2 * .pi }
        let ping = max(0, 1 - delta / 1.2)
        let color = btSignalColor(d.rssi)
        let isPinned = pinned.contains(d.id)
        let halo = (isPinned ? 9.0 : 6.0) + ping * 6
        if ping > 0.05 {
            gc.fill(Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
                    with: .color(color.opacity(0.25 * ping * fade)))
        }
        let dot = isPinned ? 5.0 : 3.5
        gc.fill(Path(ellipseIn: CGRect(x: p.x - dot, y: p.y - dot, width: dot * 2, height: dot * 2)),
                with: .color(color.opacity(fade)))
        if isPinned {
            gc.stroke(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)),
                      with: .color(.white.opacity(0.7 * fade)), lineWidth: 1)
        }
        if isPinned || (d.isNamed && d.rssi > -70) {
            gc.draw(Text(d.displayName).font(.system(size: 9, weight: .semibold)).foregroundColor(.white.opacity(0.85 * fade)),
                    at: CGPoint(x: p.x + 9, y: p.y), anchor: .leading)
        }
    }
}

private struct BTRssiTimePanel: View {
    @ObservedObject var bt: BluetoothToolbox
    let strongest: [BTDevice]

    var body: some View {
        let chosen: [BTDevice] = bt.pinned.isEmpty
            ? Array(strongest.prefix(4))
            : bt.pinned.compactMap { bt.devices[$0] }.sorted { $0.displayName < $1.displayName }
        TBPanel(title: "RSSI over time", icon: "chart.xyaxis.line", accent: TB.bluetooth,
                trailing: bt.pinned.isEmpty ? "top 4" : "\(bt.pinned.count) pinned") {
            BTRssiChart(series: chosen.map { ("\($0.displayName) · \($0.id.uuidString.prefix(4))", $0.history) }, height: 200)
            Text(bt.pinned.isEmpty ? "Pin devices in the Scanner list to choose which ones are plotted (up to 6)." : "Showing pinned devices.")
                .font(.caption).foregroundStyle(TB.dim)
        }
    }
}

private struct BTBucket: Identifiable {
    let id: String
    let count: Int
    let color: Color
}

/// Surveyor-style "crowding" summary: by signal band and by vendor.
private struct BTCrowdingPanel: View {
    let devices: [BTDevice]
    let advertsReceived: Int
    let since: Date?

    private var bands: [BTBucket] {
        [BTBucket(id: "Strong ≥ −60", count: devices.filter { $0.rssi >= -60 }.count, color: .green),
         BTBucket(id: "Good −60…−75", count: devices.filter { $0.rssi < -60 && $0.rssi >= -75 }.count, color: .yellow),
         BTBucket(id: "Weak −75…−90", count: devices.filter { $0.rssi < -75 && $0.rssi >= -90 }.count, color: .orange),
         BTBucket(id: "Faint < −90", count: devices.filter { $0.rssi < -90 }.count, color: .red)]
    }

    private var vendors: [BTBucket] {
        var counts: [String: Int] = [:]
        for d in devices {
            let key = d.manufacturerInfo.map { $0.companyName ?? String(format: "0x%04X", $0.companyID) } ?? "No mfg data"
            counts[key, default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value }.prefix(6).map { BTBucket(id: $0.key, count: $0.value, color: TB.bluetooth) }
    }

    private var level: String {
        devices.count >= 40 ? "Very crowded" : devices.count >= 15 ? "Busy" : devices.count >= 5 ? "Moderate" : "Quiet"
    }

    var body: some View {
        TBPanel(title: "Air crowding", icon: "chart.bar.xaxis", accent: TB.bluetooth, trailing: level) {
            TBRow(label: "Active advertisers (60 s)", value: "\(devices.count)")
            if let since {
                TBRow(label: "Advertising load", value: String(format: "%.1f adv/s", Double(advertsReceived) / max(1, Date().timeIntervalSince(since))))
            }
            Text("By signal band").font(.footnote).foregroundStyle(TB.dim)
            BTBucketChart(buckets: bands, useOwnColors: true)
            let v = vendors
            if !v.isEmpty {
                Text("By vendor (manufacturer data)").font(.footnote).foregroundStyle(TB.dim)
                BTBucketChart(buckets: v, useOwnColors: false)
            }
            TBLimitNote(text: "BLE advertises on channels 37/38/39, but iOS does not report the channel (or any frequency data) of a packet, so crowding is summarised by signal band and vendor instead.")
        }
    }
}

private struct BTBucketChart: View {
    let buckets: [BTBucket]
    let useOwnColors: Bool

    var body: some View {
        Chart(buckets) { b in
            BarMark(x: .value("Devices", b.count), y: .value("Group", b.id))
                .foregroundStyle(useOwnColors ? b.color : TB.bluetooth)
                .annotation(position: .trailing) {
                    Text("\(b.count)").font(TB.mono(10)).foregroundStyle(TB.dim)
                }
        }
        .chartXAxis(.hidden)
        .frame(height: CGFloat(max(60, buckets.count * 30)))
    }
}

// MARK: - GATT explorer

private struct BTGattSection: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        if bt.gattTarget == nil {
            BTGattPicker(bt: bt)
        } else {
            BTConnectionPanel(bt: bt)
            if bt.gattState == .connected || !bt.gattServices.isEmpty {
                BTServicesPanel(bt: bt)
                BTL2CAPPanel(bt: bt)
                BTChannelSoundingPanel(bt: bt)
            }
            TBPanel(title: "GATT log", icon: "text.alignleft", accent: TB.bluetooth, trailing: "\(bt.gattLog.count)") {
                TBConsole(lines: bt.gattLog.isEmpty ? ["(no events yet)"] : bt.gattLog, accent: TB.bluetooth)
                TBButton(title: "Clear log", icon: "trash", accent: Color.white.opacity(0.75)) { bt.clearLog() }
            }
            BTGattPicker(bt: bt, compact: true)
        }
    }
}

private struct BTGattPicker: View {
    @ObservedObject var bt: BluetoothToolbox
    var compact = false

    var body: some View {
        let candidates = bt.devices.values
            .filter { $0.connectable == true && Date().timeIntervalSince($0.lastSeen) < 60 && $0.id != bt.gattTarget }
            .sorted { $0.smoothed > $1.smoothed }
            .prefix(compact ? 5 : 15)
        TBPanel(title: compact ? "Switch device" : "Choose a device", icon: "link", accent: TB.bluetooth) {
            if candidates.isEmpty && bt.systemDevices.isEmpty {
                Text(bt.isScanning ? "Waiting for connectable advertisements…" : "Start the scanner to find connectable devices.")
                    .font(.footnote).foregroundStyle(TB.dim)
                if !bt.isScanning {
                    TBButton(title: "Start scan", icon: "play.fill", accent: TB.bluetooth) { bt.startScan() }
                        .disabled(bt.state != .poweredOn)
                        .opacity(bt.state == .poweredOn ? 1 : 0.4)
                }
            }
            ForEach(Array(candidates)) { d in
                BTConnectRow(title: d.displayName, subtitle: d.kindSummary, rssi: d.rssi) { bt.connect(d.id) }
            }
            ForEach(bt.systemDevices.filter { $0.id != bt.gattTarget }) { d in
                BTConnectRow(title: d.name, subtitle: "System-connected · " + d.matchedServices.joined(separator: ", "), rssi: nil) {
                    bt.connect(d.id)
                }
            }
            if !compact {
                TBLimitNote(text: "Connecting is done by iOS on the app's behalf. Some accessories (AirPods, Apple Watch, HID keyboards) refuse third-party GATT access or hide protected services; pairing prompts appear automatically when a characteristic requires encryption.")
            }
        }
    }
}

private struct BTConnectRow: View {
    let title: String
    let subtitle: String
    let rssi: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let rssi { BTSignalBars(rssi: rssi) } else { Image(systemName: "checkmark.circle").foregroundStyle(TB.bluetooth) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(TB.dim).lineLimit(1)
                }
                Spacer()
                Text("Connect").font(.footnote.weight(.bold)).foregroundStyle(TB.bluetooth)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Connect to \(title)")
    }
}

private struct BTConnectionPanel: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        TBPanel(title: bt.gattTargetName, icon: "link", accent: TB.bluetooth, trailing: bt.gattState.btText) {
            TBRow(label: "Identifier", value: bt.gattTarget?.uuidString ?? "--")
            HStack(spacing: 10) {
                if bt.gattState == .disconnected {
                    TBButton(title: "Reconnect", icon: "arrow.triangle.2.circlepath", accent: TB.bluetooth) {
                        if let id = bt.gattTarget { bt.connect(id) }
                    }
                } else {
                    TBButton(title: "Disconnect", icon: "xmark", accent: .orange, busy: bt.gattState == .connecting) { bt.disconnect() }
                }
                TBButton(title: "Read RSSI", icon: "cellularbars", accent: Color.white.opacity(0.75)) { bt.readRSSI() }
                    .disabled(bt.gattState != .connected)
                    .opacity(bt.gattState == .connected ? 1 : 0.4)
            }
            TBRow(label: "Connection RSSI", value: bt.connectionRSSI.map { "\($0) dBm" } ?? "--",
                  accent: bt.connectionRSSI.map(btSignalColor))
            Toggle("Poll RSSI every second", isOn: $bt.autoRSSI).font(.subheadline).tint(TB.bluetooth)
            if bt.connectionRSSIHistory.count > 1 {
                BTRssiChart(series: [("Connection", bt.connectionRSSIHistory)], height: 120)
            }
            TBRow(label: "Max write (with response)", value: bt.writeLimitWithResponse.map { "\($0) B" } ?? "--")
            TBRow(label: "Max write (without response)", value: bt.writeLimitWithoutResponse.map { "\($0) B" } ?? "--")
            TBRow(label: "Implied ATT MTU", value: bt.writeLimitWithoutResponse.map { "≈ \($0 + 3) B" } ?? "--")
            TBLimitNote(text: "iOS negotiates the ATT MTU itself and does not expose it directly. maximumWriteValueLength is the usable payload; ATT MTU ≈ write-without-response length + 3 bytes of header. Writes with response can be longer (prepared/long writes).", icon: "info.circle")
        }
    }
}

private struct BTServicesPanel: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        let charCount = bt.gattServices.reduce(0) { $0 + $1.characteristics.count }
        TBPanel(title: "Services", icon: "square.stack.3d.up", accent: TB.bluetooth,
                trailing: "\(bt.gattServices.count) svc · \(charCount) char") {
            if bt.gattServices.isEmpty {
                Text(bt.gattState == .connected ? "Discovering services…" : "Not connected.")
                    .font(.footnote).foregroundStyle(TB.dim)
            } else {
                TBButton(title: "Read all readable", icon: "arrow.down.doc", accent: TB.bluetooth) { bt.readAll() }
                    .disabled(bt.gattState != .connected)
            }
            ForEach(bt.gattServices) { s in
                BTServiceBlock(bt: bt, service: s)
            }
        }
    }
}

private struct BTServiceBlock: View {
    @ObservedObject var bt: BluetoothToolbox
    let service: BTGattService
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption.weight(.bold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(service.name ?? "Custom service").font(.subheadline.weight(.bold))
                        Text(service.uuid).font(TB.mono(10)).foregroundStyle(TB.dim).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer()
                    if !service.isPrimary { TBPill(text: "secondary", color: TB.dim) }
                    TBPill(text: "\(service.characteristics.count)", color: TB.bluetooth)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(service.name ?? "Custom service"), \(expanded ? "collapse" : "expand")")
            if expanded {
                ForEach(service.characteristics) { c in
                    BTCharacteristicRow(bt: bt, char: c)
                }
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct BTCharacteristicRow: View {
    @ObservedObject var bt: BluetoothToolbox
    let char: BTGattCharacteristic
    @State private var showWrite = false

    var body: some View {
        let value = bt.values[char.id]
        let isNotifying = bt.notifying.contains(char.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(char.name ?? "Characteristic").font(.footnote.weight(.semibold))
                    Text(char.uuid).font(TB.mono(9)).foregroundStyle(TB.dim).lineLimit(1).minimumScaleFactor(0.6)
                }
                Spacer()
                if isNotifying { TBPill(text: "live", color: .green) }
            }
            BTFlowPills(items: char.propertyNames)
            if let value { BTValueView(uuid: char.uuid, value: value) }
            ForEach(char.descriptors) { d in
                Text("◦ \(d.name)\(d.value.map { ": \($0)" } ?? "")")
                    .font(TB.mono(10)).foregroundStyle(TB.dim).lineLimit(2)
            }
            HStack(spacing: 8) {
                if char.canRead {
                    BTSmallButton(title: "Read", icon: "arrow.down") { bt.read(char.id) }
                }
                if char.canNotify {
                    BTSmallButton(title: isNotifying ? "Stop" : "Notify", icon: isNotifying ? "bell.slash" : "bell",
                                  highlighted: isNotifying) { bt.setNotify(char.id, !isNotifying) }
                }
                if char.canWrite {
                    BTSmallButton(title: "Write", icon: "square.and.pencil", highlighted: showWrite) { showWrite.toggle() }
                }
            }
            .disabled(bt.gattState != .connected)
            if showWrite { BTWriteEditor(bt: bt, char: char) }
        }
        .padding(8)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct BTSmallButton: View {
    let title: String
    let icon: String
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .foregroundStyle(highlighted ? Color.black : TB.bluetooth)
                .background(highlighted ? TB.bluetooth : TB.bluetooth.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct BTFlowPills: View {
    let items: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { ForEach(items, id: \.self) { TBPill(text: $0, color: TB.dim) } }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) { ForEach(items.prefix(3), id: \.self) { TBPill(text: $0, color: TB.dim) } }
                HStack(spacing: 4) { ForEach(items.dropFirst(3), id: \.self) { TBPill(text: $0, color: TB.dim) } }
            }
        }
    }
}

private struct BTValueView: View {
    let uuid: String
    let value: BTCharValue

    var body: some View {
        let bytes = value.bytes
        VStack(alignment: .leading, spacing: 3) {
            if let decoded = BTDecode.decodeCharacteristic(uuid: uuid, bytes: bytes) {
                Text(decoded).font(TB.mono(13, .bold)).foregroundStyle(TB.bluetooth).textSelection(.enabled)
            }
            Text("hex  " + (bytes.isEmpty ? "(empty)" : BTDecode.hex(bytes)))
                .font(TB.mono(10)).textSelection(.enabled)
            if let text = BTDecode.printableUTF8(bytes) {
                Text("utf8 \"\(text)\"").font(TB.mono(10)).foregroundStyle(.white.opacity(0.8)).lineLimit(3).textSelection(.enabled)
            }
            if !bytes.isEmpty && bytes.count <= 8 {
                Text("uint LE \(Self.unsignedLE(bytes))  ·  \(bytes.count) B").font(TB.mono(10)).foregroundStyle(TB.dim)
            } else {
                Text("\(bytes.count) B").font(TB.mono(10)).foregroundStyle(TB.dim)
            }
            Text("updated \(value.at.formatted(date: .omitted, time: .standard))").font(TB.mono(9)).foregroundStyle(TB.dim)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    static func unsignedLE(_ b: [UInt8]) -> UInt64 {
        b.enumerated().reduce(UInt64(0)) { $0 | (UInt64($1.element) << (8 * UInt64($1.offset))) }
    }
}

private struct BTWriteEditor: View {
    @ObservedObject var bt: BluetoothToolbox
    let char: BTGattCharacteristic
    @State private var text = ""
    @State private var asHex = true
    @State private var withResponse = true
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Format", selection: $asHex) {
                Text("Hex").tag(true)
                Text("UTF-8 text").tag(false)
            }
            .pickerStyle(.segmented)
            TBField(placeholder: asHex ? "e.g. 01 A0 FF" : "Text to send", text: $text, keyboard: asHex ? .asciiCapable : .default)
            let canWithResp = char.properties.contains(.write)
            let canNoResp = char.properties.contains(.writeWithoutResponse)
            if canWithResp && canNoResp {
                Toggle("With response", isOn: $withResponse).font(.footnote).tint(TB.bluetooth)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            TBButton(title: "Send", icon: "paperplane.fill", accent: TB.bluetooth) {
                let bytes: [UInt8]?
                if asHex { bytes = BTDecode.parseHex(text) } else { bytes = text.isEmpty ? nil : Array(text.utf8) }
                guard let bytes else { error = asHex ? "Enter an even number of hex digits" : "Enter some text"; return }
                error = nil
                let resp = canWithResp && canNoResp ? withResponse : canWithResp
                bt.write(char.id, bytes: bytes, withResponse: resp)
            }
        }
        .padding(8)
        .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct BTL2CAPPanel: View {
    @ObservedObject var bt: BluetoothToolbox
    @State private var psmText = ""

    var body: some View {
        TBPanel(title: "L2CAP channel", icon: "point.3.connected.trianglepath.dotted", accent: TB.bluetooth) {
            if let hint = bt.l2capPSMHint {
                TBRow(label: "PSM advertised in GATT", value: "\(hint)", accent: TB.bluetooth)
            }
            TBField(placeholder: bt.l2capPSMHint.map { "PSM (default \($0))" } ?? "PSM, e.g. 129", text: $psmText, keyboard: .numberPad)
            HStack(spacing: 10) {
                TBButton(title: "Open", icon: "bolt.horizontal", accent: TB.bluetooth) {
                    if let psm = UInt16(psmText) ?? bt.l2capPSMHint { bt.openL2CAP(psm: psm) }
                }
                .disabled(bt.gattState != .connected)
                TBButton(title: "Close", icon: "xmark", accent: Color.white.opacity(0.75)) { bt.closeL2CAP() }
            }
            TBRow(label: "Status", value: bt.l2capStatus ?? "Idle")
            TBLimitNote(text: "Connection-oriented L2CAP channels need the peer to publish a dynamic PSM (often exposed via the L2CAP PSM characteristic ABDD3056…). Another iPhone running this toolbox in GATT-server mode publishes one.", icon: "info.circle")
        }
    }
}

private struct BTChannelSoundingPanel: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        TBPanel(title: "Channel Sounding", icon: "ruler", accent: TB.bluetooth, trailing: "iOS 27") {
            if let supported = bt.supportsChannelSounding {
                TBRow(label: "Hardware & region support", value: supported ? "Yes" : "No",
                      accent: supported ? .green : .orange)
                if supported {
                    HStack(spacing: 10) {
                        TBButton(title: bt.csActive ? "Measuring…" : "Start ranging", icon: "dot.radiowaves.right",
                                 accent: TB.bluetooth, busy: bt.csActive) { bt.startChannelSounding() }
                            .disabled(bt.gattState != .connected || bt.csActive)
                        TBButton(title: "Cancel", icon: "stop.fill", accent: Color.white.opacity(0.75)) { bt.cancelChannelSounding() }
                            .disabled(!bt.csActive)
                    }
                    TBRow(label: "Status", value: bt.csStatus ?? "Idle")
                    if let last = bt.csSamples.last {
                        TBRow(label: "Measured distance", value: String(format: "%.2f m", last.meters), accent: TB.bluetooth)
                    }
                    if bt.csSamples.count > 1 {
                        Chart(bt.csSamples) { s in
                            LineMark(x: .value("Time", s.t), y: .value("Distance (m)", s.meters))
                                .foregroundStyle(TB.bluetooth)
                        }
                        .frame(height: 120)
                    }
                }
                TBLimitNote(text: "Channel Sounding reports a measured distance in meters (CBChannelSoundingProcedureResults) instead of estimating from RSSI. It needs hardware and region support on this device and a connected peer that supports it. The SDK headers don't say whether extra entitlements are required.", icon: "info.circle")
            } else {
                TBLimitNote(text: "Channel Sounding (CBPeripheral.startChannelSoundingSession) requires iOS 27 or later.")
            }
        }
    }
}

// MARK: - Peripheral / beacon mode

private struct BTAdvertiseSection: View {
    @ObservedObject var adv: BTAdvertiser

    private var advertisingBlocked: Bool {
        BluetoothToolbox.isSimulator || adv.state == .unsupported || adv.state == .unauthorized
    }

    var body: some View {
        TBPanel(title: "Advertise as", icon: "antenna.radiowaves.left.and.right", accent: TB.bluetooth,
                trailing: adv.isAdvertising ? "ON AIR" : nil) {
            Picker("Mode", selection: $adv.mode) {
                ForEach(BTAdvertiser.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(adv.isAdvertising || adv.activeMode != nil)
            HStack(spacing: 8) {
                TBPill(text: "Peripheral: \(adv.state.btText)", color: adv.state == .poweredOn ? .green : TB.dim)
                if adv.isAdvertising { TBPill(text: "Advertising", color: .green) }
                if let m = adv.activeMode { TBPill(text: m.rawValue, color: TB.bluetooth) }
                Spacer(minLength: 0)
            }
            if adv.mode == .beacon {
                BTBeaconFields(adv: adv)
            } else {
                BTGattServerInfo(adv: adv)
            }
            if let err = adv.lastError {
                Text(err).font(.caption).foregroundStyle(.orange)
            }
            HStack(spacing: 10) {
                TBButton(title: adv.activeMode == nil ? "Start advertising" : "Restart", icon: "play.fill", accent: TB.bluetooth) { adv.start() }
                    .disabled(advertisingBlocked)
                    .opacity(advertisingBlocked ? 0.4 : 1)
                TBButton(title: "Stop", icon: "stop.fill", accent: Color.white.opacity(0.75)) { adv.stop() }
                    .disabled(adv.activeMode == nil && !adv.isAdvertising)
            }
            if BluetoothToolbox.isSimulator || adv.state == .unsupported {
                TBLimitNote(text: BluetoothToolbox.isSimulator
                            ? "Unsupported on Simulator — advertising needs a real Bluetooth radio."
                            : "This device cannot act as a Bluetooth LE peripheral.",
                            icon: "exclamationmark.triangle")
            }
        }
        if adv.activeMode == .gatt || adv.mode == .gatt {
            BTGattServerStats(adv: adv)
        }
        TBPanel(title: "Peripheral log", icon: "text.alignleft", accent: TB.bluetooth) {
            TBConsole(lines: adv.log.isEmpty ? ["(idle)"] : adv.log, accent: TB.bluetooth, minHeight: 100)
        }
        TBLimitNote(text: "iOS only advertises while the app is in the foreground for iBeacons; in the background custom GATT advertising drops the local name and moves service UUIDs to an Apple-only overflow area. The advertising interval and TX power are chosen by iOS and cannot be set.")
        TBLimitNote(text: "Test with a second phone: iBeacon mode → open this toolbox's iBeacon tab on the other device (iOS hides iBeacon frames from Core Bluetooth scans). GATT mode → scan for \"AllSensors\", connect in the GATT tab, subscribe to the counter and write to Echo.", icon: "iphone.radiowaves.left.and.right")
    }
}

private struct BTBeaconFields: View {
    @ObservedObject var adv: BTAdvertiser

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Proximity UUID").font(.footnote).foregroundStyle(TB.dim)
            TBField(placeholder: "UUID", text: $adv.beaconUUID, keyboard: .asciiCapable)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Major").font(.footnote).foregroundStyle(TB.dim)
                    TBField(placeholder: "0–65535", text: $adv.major, keyboard: .numberPad)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Minor").font(.footnote).foregroundStyle(TB.dim)
                    TBField(placeholder: "0–65535", text: $adv.minor, keyboard: .numberPad)
                }
            }
            Text("Measured power @1 m (dBm, blank = device default)").font(.footnote).foregroundStyle(TB.dim)
            TBField(placeholder: "e.g. -59", text: $adv.measuredPower, keyboard: .numbersAndPunctuation)
            Button("New random UUID") { adv.beaconUUID = UUID().uuidString }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .tint(TB.bluetooth)
                .disabled(adv.activeMode != nil)
        }
        .disabled(adv.activeMode != nil)
    }
}

private struct BTGattServerInfo: View {
    @ObservedObject var adv: BTAdvertiser

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TBRow(label: "Local name", value: "AllSensors")
            TBRow(label: "Service", value: BTAdvertiser.serviceUUID.uuidString)
            Text("Characteristics: Counter (read / notify, uint32 +1 per second), Echo (read / write / write without response), L2CAP PSM (read).")
                .font(.caption).foregroundStyle(TB.dim)
        }
    }
}

private struct BTGattServerStats: View {
    @ObservedObject var adv: BTAdvertiser

    var body: some View {
        TBPanel(title: "GATT server", icon: "server.rack", accent: TB.bluetooth) {
            TBRow(label: "Counter value", value: "\(adv.counter)")
            TBRow(label: "Subscribed centrals", value: "\(adv.subscribers)")
            TBRow(label: "Read requests served", value: "\(adv.readRequests)")
            TBRow(label: "Last echo write", value: adv.lastEcho.map { BTDecode.printableUTF8([UInt8]($0)).map { "\"\($0)\"" } ?? BTDecode.hex($0) } ?? "--")
            TBRow(label: "Published L2CAP PSM", value: adv.publishedPSM.map { "\($0)" } ?? "--")
        }
    }
}

// MARK: - iBeacon ranging

private struct BTBeaconSection: View {
    @ObservedObject var ranger: BTBeaconRanger
    @ObservedObject var adv: BTAdvertiser

    var body: some View {
        TBPanel(title: "iBeacon ranging", icon: "sensor.tag.radiowaves.forward", accent: TB.bluetooth,
                trailing: ranger.isRanging ? "RANGING" : nil) {
            HStack(spacing: 8) {
                TBPill(text: "Location: \(ranger.authorization.btText)",
                       color: ranger.authorization == .authorizedWhenInUse || ranger.authorization == .authorizedAlways ? .green : .orange)
                TBPill(text: ranger.rangingAvailable ? "Ranging available" : "Ranging unavailable",
                       color: ranger.rangingAvailable ? .green : .red)
                Spacer(minLength: 0)
            }
            Text("Proximity UUID").font(.footnote).foregroundStyle(TB.dim)
            TBField(placeholder: "UUID", text: $ranger.uuidText, keyboard: .asciiCapable)
            HStack(spacing: 8) {
                TBField(placeholder: "Major (any)", text: $ranger.majorText, keyboard: .numberPad)
                TBField(placeholder: "Minor (any)", text: $ranger.minorText, keyboard: .numberPad)
            }
            Button("Use the UUID from Advertise tab") { ranger.uuidText = adv.beaconUUID }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .tint(TB.bluetooth)
            if let err = ranger.lastError { Text(err).font(.caption).foregroundStyle(.orange) }
            HStack(spacing: 10) {
                TBButton(title: ranger.isRanging ? "Restart" : "Start ranging", icon: "play.fill", accent: TB.bluetooth) { ranger.start() }
                    .disabled(!ranger.rangingAvailable)
                    .opacity(ranger.rangingAvailable ? 1 : 0.4)
                TBButton(title: "Stop", icon: "stop.fill", accent: Color.white.opacity(0.75)) { ranger.stop() }
                    .disabled(!ranger.isRanging)
            }
            if !ranger.rangingAvailable {
                TBLimitNote(text: BluetoothToolbox.isSimulator
                            ? "Unsupported on Simulator — iBeacon ranging needs a real Bluetooth radio."
                            : "This device does not support iBeacon ranging.",
                            icon: "exclamationmark.triangle")
            }
        }
        TBPanel(title: "Beacons in range", icon: "dot.radiowaves.up.forward", accent: TB.bluetooth,
                trailing: ranger.isRanging ? "\(ranger.updates) updates" : nil) {
            if ranger.beacons.isEmpty {
                Text(ranger.isRanging ? "No beacons with this UUID in range yet." : "Start ranging to look for beacons with this UUID.")
                    .font(.footnote).foregroundStyle(TB.dim)
            }
            ForEach(ranger.beacons) { b in
                BTBeaconRow(beacon: b)
            }
        }
        TBLimitNote(text: "iOS only ranges iBeacons whose proximity UUID you specify — there is no wildcard scan. Accuracy is Core Location's own RSSI-based estimate (−1 = unknown). Ranging uses your existing location permission and runs only while the app is in use.")
    }
}

private struct BTBeaconRow: View {
    let beacon: BTBeaconHit

    var color: Color {
        switch beacon.proximity {
        case .immediate: return .green
        case .near: return .yellow
        case .far: return .orange
        default: return TB.dim
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if beacon.rssi < 0 { BTSignalBars(rssi: beacon.rssi) }
            VStack(alignment: .leading, spacing: 2) {
                Text("Major \(beacon.major) · Minor \(beacon.minor)").font(.subheadline.weight(.semibold))
                Text(beacon.accuracy >= 0 ? String(format: "±%.2f m · %d dBm", beacon.accuracy, beacon.rssi) : "accuracy unknown")
                    .font(TB.mono(11)).foregroundStyle(TB.dim)
            }
            Spacer()
            TBPill(text: beacon.proximityText, color: color)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Capabilities

private struct BTCapabilitiesSection: View {
    @ObservedObject var bt: BluetoothToolbox
    @ObservedObject var adv: BTAdvertiser
    @ObservedObject var ranger: BTBeaconRanger

    var body: some View {
        TBPanel(title: "Core Bluetooth", icon: "cpu", accent: TB.bluetooth) {
            TBRow(label: "Central state", value: bt.state.btText)
            TBRow(label: "Authorization (CBManager)", value: bt.authorization.btText)
            TBRow(label: "Peripheral state", value: adv.state == .unknown ? "Not started" : adv.state.btText)
            TBRow(label: "Extended scan & connect", value: bt.supportsExtendedScan ? "Supported" : "Not supported",
                  accent: bt.supportsExtendedScan ? .green : .orange)
            TBRow(label: "Channel Sounding (iOS 27)",
                  value: bt.supportsChannelSounding.map { $0 ? "Supported" : "Not supported" } ?? "Requires iOS 27",
                  accent: bt.supportsChannelSounding == true ? .green : TB.dim)
            TBRow(label: "iBeacon ranging (Core Location)", value: ranger.rangingAvailable ? "Available" : "Unavailable")
            TBRow(label: "Running on", value: BluetoothToolbox.isSimulator ? "Simulator (no radio)" : "Device")
            TBLimitNote(text: "Extended scan & connect: per the SDK, the hardware supports extended scans and enhanced connection creation. iOS picks radio parameters itself and does not report them per packet.", icon: "info.circle")
        }
        BTAccessorySetupPanel()
        TBPanel(title: "Not available to apps", icon: "lock.shield", accent: TB.bluetooth) {
            TBLimitNote(text: "Bluetooth Classic (BR/EDR) scanning, pairing and profiles (A2DP, HFP, SPP…) are not available to third-party apps. Classic accessories are only reachable through the MFi program with ExternalAccessory.")
            TBLimitNote(text: "Bluetooth MAC addresses, the phone's own Bluetooth address, advertising channel / PHY per packet, the radio's TX power and the system pairing list are never exposed.")
            TBLimitNote(text: "Apple iBeacon frames are filtered out of Core Bluetooth scan results; they can only be ranged by UUID through Core Location.")
            TBLimitNote(text: "Background scanning needs the bluetooth-central background mode and only works with explicit service UUIDs (duplicates coalesced); this app scans in the foreground only.")
        }
    }
}

private struct BTAccessorySetupPanel: View {
    var body: some View {
        TBPanel(title: "AccessorySetupKit", icon: "app.connected.to.app.below.fill", accent: TB.bluetooth, trailing: "iOS 18+") {
            TBRow(label: "Framework available", value: BTAccessorySetup.frameworkAvailable ? "Yes" : "No",
                  accent: BTAccessorySetup.frameworkAvailable ? .green : .orange)
            TBRow(label: "Accessories declared by this app", value: BTAccessorySetup.declaresAccessories ? "Yes" : "None")
            TBLimitNote(text: "AccessorySetupKit shows Apple's one-tap pairing sheet for a specific accessory, but only for accessories the app declares in Info.plist (NSAccessorySetupKitSupports plus Bluetooth service UUIDs / company IDs / name prefixes). All Sensors is a general-purpose tool with no accessory of its own, so the picker is not enabled here.")
        }
    }
}
