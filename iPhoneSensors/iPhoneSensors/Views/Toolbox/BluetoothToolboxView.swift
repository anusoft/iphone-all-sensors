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
        TBPage(title: L("Bluetooth Toolbox"), api: "CoreBluetooth · CBCentralManager", sectioned: true) {
            BTStatusHeader(bt: bt)
            BTSectionBar(selection: $section)
            TBPanelGrid { sectionContent }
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
    if s < 60 { return LF("%.0f s ago", s) }
    return LF("%.0f min ago", s / 60)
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
        .accessibilityLabel(L("Signal \(level) of 4 bars, \(rssi) dBm"))
    }
}

private struct BTStatusHeader: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        TBPanel(title: L("Bluetooth LE"), icon: "antenna.radiowaves.left.and.right", accent: TB.bluetooth,
                trailing: bt.isScanning ? L("SCANNING") : nil) {
            BadgeRows {
                TBPill(text: bt.state.btText, color: bt.state == .poweredOn ? .green : (bt.state == .unknown ? TB.dim : .red))
                TBPill(text: L("Auth: \(LS(bt.authorization.btText))"), color: bt.authorization == .allowedAlways ? .green : .orange)
                if bt.gattState == .connected { TBPill(text: L("Linked"), color: TB.bluetooth) }
            }
            if bt.state == .unsupported {
                TBLimitNote(text: BluetoothToolbox.isSimulator
                            ? L("Unsupported on Simulator — the iOS Simulator has no Bluetooth radio. Run on an iPhone or iPad to scan, connect and advertise.")
                            : L("This device does not support Bluetooth Low Energy."),
                            icon: "exclamationmark.triangle")
            } else if bt.state == .unauthorized || bt.authorization == .denied {
                TBLimitNote(text: L("Bluetooth access is denied for All Sensors. Enable it in Settings › Privacy & Security › Bluetooth."),
                            icon: "hand.raised")
            } else if bt.state == .poweredOff {
                TBLimitNote(text: L("Bluetooth is turned off. Turn it on in Control Center or Settings."), icon: "power")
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
                        Label(LS(s.rawValue), systemImage: s.icon)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .foregroundStyle(selection == s ? Color.black : Color.white)
                            .background(selection == s ? TB.bluetooth : Color.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == s ? .isSelected : [])
                    .accessibilityIdentifier("section.\(s.rawValue)")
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
        TBLimitNote(text: L("Identifiers are random per-app UUIDs generated by iOS — Bluetooth MAC addresses are never exposed to apps. Apple's own iBeacon frames are withheld from Core Bluetooth scans (use the iBeacon tab to range them)."))
    }
}

private struct BTScanControls: View {
    @ObservedObject var bt: BluetoothToolbox
    let shown: Int

    var body: some View {
        TBPanel(title: L("Scanner"), icon: "dot.radiowaves.left.and.right", accent: TB.bluetooth) {
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: bt.isScanning ? L("Stop scan") : L("Start scan"),
                         icon: bt.isScanning ? "stop.fill" : "play.fill",
                         accent: bt.isScanning ? .orange : TB.bluetooth) {
                    bt.isScanning ? bt.stopScan() : bt.startScan()
                }
                .disabled(bt.state != .poweredOn)
                TBButton(title: L("Clear"), icon: "trash", accent: Color.white.opacity(0.75)) { bt.clearDevices() }
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(spacing: 6) {
                    TBRow(label: L("Devices (shown / total)"), value: "\(shown) / \(bt.devices.count)")
                    TBRow(label: L("Advertisements received"), value: "\(bt.advertsReceived)")
                    if let start = bt.scanStartedAt {
                        let secs = max(1, ctx.date.timeIntervalSince(start))
                        TBRow(label: L("Scan time"), value: String(format: "%.0f s", secs))
                        TBRow(label: L("Average rate"), value: String(format: "%.1f adv/s", Double(bt.advertsReceived) / secs))
                    }
                    TBRow(label: L("Mode"), value: L("Allow duplicates (live RSSI)"))
                }
            }
        }
    }
}

private struct BTFilterPanel: View {
    @Binding var filter: BTScanFilter

    var body: some View {
        TBPanel(title: L("Filter & sort"), icon: "line.3.horizontal.decrease.circle", accent: TB.bluetooth) {
            TBField(placeholder: L("Name, vendor or identifier"), text: $filter.text, keyboard: .default)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Minimum RSSI: \(Int(filter.minRSSI)) dBm"))
                    .font(.footnote).foregroundStyle(TB.dim)
                Slider(value: $filter.minRSSI, in: -100 ... -30, step: 1)
                    .tint(TB.bluetooth)
                    .accessibilityLabel(L("Minimum RSSI"))
                    .accessibilityValue("\(Int(filter.minRSSI)) dBm")
            }
            Toggle(L("Connectable only"), isOn: $filter.connectableOnly).font(.subheadline).tint(TB.bluetooth)
            Toggle(L("Hide unnamed"), isOn: $filter.hideUnnamed).font(.subheadline).tint(TB.bluetooth)
            Picker(L("Sort"), selection: $filter.sort) {
                ForEach(BTSort.allCases) { Text(LS($0.rawValue)).tag($0) }
            }
            .toolboxSegments(minWidth: 232)
        }
    }
}

private struct BTDeviceListPanel: View {
    @ObservedObject var bt: BluetoothToolbox
    let devices: [BTDevice]
    let openDetail: (UUID) -> Void

    var body: some View {
        TBPanel(title: L("Devices"), icon: "list.bullet", accent: TB.bluetooth, trailing: "\(devices.count)") {
            if devices.isEmpty {
                Text(bt.isScanning ? L("Listening for advertisements…") : (bt.state == .poweredOn ? L("Start a scan to discover nearby BLE devices.") : L("Scanning is unavailable in the current Bluetooth state.")))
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
                                    .accessibilityLabel(L("Connectable"))
                            }
                        }
                        Text(device.kindSummary)
                            .font(.caption)
                            .foregroundStyle(TB.dim)
                            .lineLimit(1)
                        Text(L("\(BTDecode.distanceText(device.distance)) est · \(btAge(device.lastSeen, now: now))"))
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
            .accessibilityHint(L("Shows advertisement details"))
            Button(action: togglePin) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? TB.bluetooth : TB.dim)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pinned ? L("Unpin from RSSI chart") : L("Pin to RSSI chart"))
        }
        .frame(minHeight: 52)
        .opacity(now.timeIntervalSince(device.lastSeen) > 30 ? 0.45 : 1)
    }
}

private struct BTSystemDevicesPanel: View {
    @ObservedObject var bt: BluetoothToolbox
    let connect: (UUID) -> Void

    var body: some View {
        TBPanel(title: L("Connected to this device"), icon: "airpodspro", accent: TB.bluetooth,
                trailing: bt.systemDevicesCheckedAt.map { btAge($0) }) {
            if bt.systemDevices.isEmpty {
                Text(bt.state == .poweredOn
                     ? L("No system-connected peripherals expose Battery, HID, Device Information, Heart Rate, Generic Access, Current Time or Fast Pair services.")
                     : L("Available when Bluetooth is powered on."))
                    .font(.footnote).foregroundStyle(TB.dim)
            } else {
                ForEach(bt.systemDevices) { d in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.name).font(.subheadline.weight(.semibold))
                            Text(d.matchedServices.joined(separator: " · ")).font(.caption).foregroundStyle(TB.dim)
                        }
                        Spacer()
                        Button(L("Connect")) { connect(d.id) }
                            .font(.footnote.weight(.bold))
                            .frame(minHeight: 44)
                            .tint(TB.bluetooth)
                    }
                }
            }
            TBButton(title: L("Refresh"), icon: "arrow.clockwise", accent: Color.white.opacity(0.75)) { bt.refreshSystemDevices() }
                .disabled(bt.state != .poweredOn)
            TBLimitNote(text: L("retrieveConnectedPeripherals(withServices:) only returns accessories already connected by iOS or another app that expose one of the probed GATT services. Classic-only devices (most car kits, older headsets) never appear."))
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
                TBPanelGrid {
                    if let d = bt.devices[id] {
                        BTDetailContent(device: d, pinned: bt.pinned.contains(id),
                                        togglePin: { bt.togglePin(id) }, connect: connect)
                    } else {
                        TBPanel { Text(L("Device no longer in the scan list.")).foregroundStyle(TB.dim) }
                    }
                }
                .padding(16)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            .background(TB.bg.ignoresSafeArea())
            .navigationTitle(bt.devices[id]?.displayName ?? L("Device"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } }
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
        TBPanel(title: L("Signal"), icon: "waveform.path.ecg", accent: TB.bluetooth, trailing: L("\(d.advCount) adv")) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(d.rssi)").font(TB.mono(40, .bold)).foregroundStyle(btSignalColor(d.rssi))
                Text("dBm").font(TB.mono(14)).foregroundStyle(TB.dim)
                Spacer()
                BTSignalBars(rssi: d.rssi).scaleEffect(1.4)
            }
            TBRow(label: L("Min / Max"), value: L("\(d.rssiMin) / \(d.rssiMax) dBm"))
            TBRow(label: L("Average"), value: String(format: "%.1f dBm", d.averageRSSI))
            TBRow(label: L("Smoothed (EMA)"), value: String(format: "%.1f dBm", d.smoothed))
            BTRssiChart(series: [(d.displayName, d.history)], height: 140)
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: pinned ? L("Unpin") : L("Pin to chart"), icon: pinned ? "pin.slash" : "pin",
                         accent: Color.white.opacity(0.75), action: togglePin)
                if d.connectable != false {
                    TBButton(title: L("Open in GATT"), icon: "link", accent: TB.bluetooth, action: connect)
                }
            }
        }
        TBPanel(title: L("Distance (estimate)"), icon: "ruler", accent: TB.bluetooth) {
            TBRow(label: L("Estimated distance"), value: BTDecode.distanceText(d.distance), accent: TB.bluetooth)
            TBRow(label: L("Reference @1 m"), value: "\(d.reference.power) dBm")
            Text(d.reference.source).font(.caption).foregroundStyle(TB.dim)
            TBLimitNote(text: L("Log-distance path-loss model, d = 10^((P1m − RSSI) / (10 · 2.5)). Bodies, walls and antenna orientation easily swing RSSI by 10 dB, so treat this as a rough estimate only."), icon: "info.circle")
        }
        TBPanel(title: L("Advertisement"), icon: "megaphone", accent: TB.bluetooth) {
            TBRow(label: L("Peripheral name"), value: d.name ?? "--", translates: false)
            TBRow(label: L("Local name"), value: d.localName ?? "--", translates: false)
            TBRow(label: L("Identifier"), value: d.id.uuidString)
            TBRow(label: L("Connectable"), value: d.connectable.map { $0 ? L("Yes") : L("No") } ?? "--")
            TBRow(label: L("TX power level"), value: d.txPower.map { "\($0) dBm" } ?? L("not advertised"))
            TBRow(label: L("First seen"), value: d.firstSeen.formatted(date: .omitted, time: .standard))
            TBRow(label: L("Last seen"), value: d.lastSeen.formatted(date: .omitted, time: .standard))
        }
        if let m = d.manufacturerInfo {
            TBPanel(title: L("Manufacturer data"), icon: "building.2", accent: TB.bluetooth) {
                TBRow(label: L("Company"), value: m.companyName ?? L("Unknown"))
                TBRow(label: L("Company ID"), value: String(format: "0x%04X", m.companyID))
                TBRow(label: L("Payload"), value: m.payloadHex.isEmpty ? "--" : m.payloadHex)
                ForEach(Array(m.details.enumerated()), id: \.offset) { _, line in
                    Text(line).font(TB.mono(11)).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                }
                if m.companyID == 0x004C || m.companyID == 0x0006 {
                    TBLimitNote(text: L("Apple Continuity and Microsoft beacon type bytes are community-documented (reverse-engineered), not official vendor specs."), icon: "info.circle")
                }
            }
        }
        if !d.services.isEmpty || !d.serviceData.isEmpty || !d.overflow.isEmpty || !d.solicited.isEmpty {
            TBPanel(title: L("Services"), icon: "square.stack.3d.up", accent: TB.bluetooth) {
                BTUUIDList(title: L("Advertised service UUIDs"), uuids: d.services)
                BTUUIDList(title: L("Overflow (background) UUIDs"), uuids: d.overflow)
                BTUUIDList(title: L("Solicited UUIDs"), uuids: d.solicited)
                ForEach(d.serviceData.keys.sorted(), id: \.self) { k in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Service data · \(BTDecode.serviceName(k) ?? k)")).font(.footnote).foregroundStyle(TB.dim)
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
                Text(LS(title)).font(.footnote).foregroundStyle(TB.dim)
                ForEach(uuids, id: \.self) { u in
                    ReadingPair {
                        Text(BTDecode.serviceName(u) ?? L("Unknown")).font(.caption.weight(.semibold))
                    } reading: {
                        Text(u).font(TB.mono(10)).foregroundStyle(TB.dim)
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
                        LineMark(x: .value(L("Time"), p.t), y: .value(L("RSSI"), p.rssi))
                            .foregroundStyle(by: .value(L("Device"), s.0))
                            .interpolationMethod(.monotone)
                    }
                }
            }
            .chartYScale(domain: -105 ... -20)
            .chartYAxis { AxisMarks(position: .leading, values: [-100, -80, -60, -40]) }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.minute().second()) } }
            .frame(height: height)
            .accessibilityLabel(L("RSSI over time"))
        } else {
            Text(L("Collecting RSSI samples…")).font(.footnote).foregroundStyle(TB.dim)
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
        TBPanel(title: L("Radar"), icon: "scope", accent: TB.bluetooth, trailing: L("\(recent.count) in last 60 s")) {
            BTRadarView(devices: recent, pinned: bt.pinned)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            BadgeRows(spacing: 10) {
                BTLegendDot(color: .green, text: "≥ −60")
                BTLegendDot(color: .yellow, text: "−60…−75")
                BTLegendDot(color: .orange, text: "−75…−90")
                BTLegendDot(color: .red, text: L("< −90 dBm"))
            }
            .frame(maxWidth: .infinity)
            if !bt.isScanning {
                TBButton(title: L("Start scan"), icon: "play.fill", accent: TB.bluetooth) { bt.startScan() }
                    .disabled(bt.state != .poweredOn)
            }
            TBLimitNote(text: L("Range = log-distance estimate from smoothed RSSI. Bearing is NOT measured — each device is placed at a stable angle hashed from its identifier. iOS exposes no angle-of-arrival for BLE."), icon: "info.circle")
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
        TBPanel(title: L("Strongest signals"), icon: "cellularbars", accent: TB.bluetooth) {
            if strongest.isEmpty {
                Text(L("No devices yet.")).font(.footnote).foregroundStyle(TB.dim)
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
            Text(LS(text)).font(TB.mono(10)).foregroundStyle(TB.dim).lineLimit(1)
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
        .accessibilityLabel(L("Radar plot of \(devices.count) Bluetooth devices by estimated distance"))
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
        TBPanel(title: L("RSSI over time"), icon: "chart.xyaxis.line", accent: TB.bluetooth,
                trailing: bt.pinned.isEmpty ? L("top 4") : L("\(bt.pinned.count) pinned")) {
            BTRssiChart(series: chosen.map { ("\($0.displayName) · \($0.id.uuidString.prefix(4))", $0.history) }, height: 200)
            Text(bt.pinned.isEmpty ? L("Pin devices in the Scanner list to choose which ones are plotted (up to 6).") : L("Showing pinned devices."))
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
            let key = d.manufacturerInfo.map { $0.companyName ?? String(format: "0x%04X", $0.companyID) } ?? L("No mfg data")
            counts[key, default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value }.prefix(6).map { BTBucket(id: $0.key, count: $0.value, color: TB.bluetooth) }
    }

    private var level: String {
        devices.count >= 40 ? L("Very crowded") : devices.count >= 15 ? L("Busy") : devices.count >= 5 ? L("Moderate", meaning: "crowding") : L("Quiet")
    }

    var body: some View {
        TBPanel(title: L("Air crowding"), icon: "chart.bar.xaxis", accent: TB.bluetooth, trailing: level) {
            TBRow(label: L("Active advertisers (60 s)"), value: "\(devices.count)")
            if let since {
                TBRow(label: L("Advertising load"), value: String(format: "%.1f adv/s", Double(advertsReceived) / max(1, Date().timeIntervalSince(since))))
            }
            Text(L("By signal band")).font(.footnote).foregroundStyle(TB.dim)
            BTBucketChart(buckets: bands, useOwnColors: true)
            let v = vendors
            if !v.isEmpty {
                Text(L("By vendor (manufacturer data)")).font(.footnote).foregroundStyle(TB.dim)
                BTBucketChart(buckets: v, useOwnColors: false)
            }
            TBLimitNote(text: L("BLE advertises on channels 37/38/39, but iOS does not report the channel (or any frequency data) of a packet, so crowding is summarised by signal band and vendor instead."))
        }
    }
}

private struct BTBucketChart: View {
    let buckets: [BTBucket]
    let useOwnColors: Bool

    var body: some View {
        Chart(buckets) { b in
            BarMark(x: .value(L("Devices"), b.count), y: .value(L("Group"), LS(b.id)))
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
            TBPanel(title: L("GATT log"), icon: "text.alignleft", accent: TB.bluetooth, trailing: "\(bt.gattLog.count)") {
                TBConsole(lines: bt.gattLog.isEmpty ? [L("(no events yet)")] : bt.gattLog, accent: TB.bluetooth)
                TBButton(title: L("Clear log"), icon: "trash", accent: Color.white.opacity(0.75)) { bt.clearLog() }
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
        TBPanel(title: compact ? L("Switch device") : L("Choose a device"), icon: "link", accent: TB.bluetooth) {
            if candidates.isEmpty && bt.systemDevices.isEmpty {
                Text(bt.isScanning ? L("Waiting for connectable advertisements…") : L("Start the scanner to find connectable devices."))
                    .font(.footnote).foregroundStyle(TB.dim)
                if !bt.isScanning {
                    TBButton(title: L("Start scan"), icon: "play.fill", accent: TB.bluetooth) { bt.startScan() }
                        .disabled(bt.state != .poweredOn)
                }
            }
            ForEach(Array(candidates)) { d in
                BTConnectRow(title: d.displayName, subtitle: d.kindSummary, rssi: d.rssi) { bt.connect(d.id) }
            }
            ForEach(bt.systemDevices.filter { $0.id != bt.gattTarget }) { d in
                BTConnectRow(title: d.name, subtitle: L("System-connected · \(d.matchedServices.joined(separator: ", "))"), rssi: nil) {
                    bt.connect(d.id)
                }
            }
            if !compact {
                TBLimitNote(text: L("Connecting is done by iOS on the app's behalf. Some accessories (AirPods, Apple Watch, HID keyboards) refuse third-party GATT access or hide protected services; pairing prompts appear automatically when a characteristic requires encryption."))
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
                    Text(LS(subtitle)).font(.caption).foregroundStyle(TB.dim).lineLimit(1)
                }
                Spacer()
                Text(L("Connect")).font(.footnote.weight(.bold)).foregroundStyle(TB.bluetooth)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Connect to \(title)"))
    }
}

private struct BTConnectionPanel: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        TBPanel(title: bt.gattTargetName, icon: "link", accent: TB.bluetooth, trailing: bt.gattState.btText) {
            TBRow(label: L("Identifier"), value: bt.gattTarget?.uuidString ?? "--")
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                if bt.gattState == .disconnected {
                    TBButton(title: L("Reconnect"), icon: "arrow.triangle.2.circlepath", accent: TB.bluetooth) {
                        if let id = bt.gattTarget { bt.connect(id) }
                    }
                } else {
                    TBButton(title: L("Disconnect"), icon: "xmark", accent: .orange, busy: bt.gattState == .connecting) { bt.disconnect() }
                }
                TBButton(title: L("Read RSSI"), icon: "cellularbars", accent: Color.white.opacity(0.75)) { bt.readRSSI() }
                    .disabled(bt.gattState != .connected)
            }
            TBRow(label: L("Connection RSSI"), value: bt.connectionRSSI.map { "\($0) dBm" } ?? "--",
                  accent: bt.connectionRSSI.map(btSignalColor))
            Toggle(L("Poll RSSI every second"), isOn: $bt.autoRSSI).font(.subheadline).tint(TB.bluetooth)
            if bt.connectionRSSIHistory.count > 1 {
                BTRssiChart(series: [(L("Connection"), bt.connectionRSSIHistory)], height: 120)
            }
            TBRow(label: L("Max write (with response)"), value: bt.writeLimitWithResponse.map { "\($0) B" } ?? "--")
            TBRow(label: L("Max write (without response)"), value: bt.writeLimitWithoutResponse.map { "\($0) B" } ?? "--")
            TBRow(label: L("Implied ATT MTU"), value: bt.writeLimitWithoutResponse.map { "≈ \($0 + 3) B" } ?? "--")
            TBLimitNote(text: L("iOS negotiates the ATT MTU itself and does not expose it directly. maximumWriteValueLength is the usable payload; ATT MTU ≈ write-without-response length + 3 bytes of header. Writes with response can be longer (prepared/long writes)."), icon: "info.circle")
        }
    }
}

private struct BTServicesPanel: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        let charCount = bt.gattServices.reduce(0) { $0 + $1.characteristics.count }
        TBPanel(title: L("Services"), icon: "square.stack.3d.up", accent: TB.bluetooth,
                trailing: L("\(bt.gattServices.count) svc · \(charCount) char")) {
            if bt.gattServices.isEmpty {
                Text(bt.gattState == .connected ? L("Discovering services…") : L("Not connected."))
                    .font(.footnote).foregroundStyle(TB.dim)
            } else {
                TBButton(title: L("Read all readable"), icon: "arrow.down.doc", accent: TB.bluetooth) { bt.readAll() }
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
                        Text(service.name ?? L("Custom service")).font(.subheadline.weight(.bold))
                        Text(service.uuid).font(TB.mono(10)).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !service.isPrimary { TBPill(text: L("secondary"), color: TB.dim) }
                    TBPill(text: "\(service.characteristics.count)", color: TB.bluetooth)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(service.name ?? L("Custom service")), \(expanded ? L("collapse") : L("expand"))")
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
                    Text(char.name ?? L("Characteristic")).font(.footnote.weight(.semibold))
                    Text(char.uuid).font(TB.mono(10)).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if isNotifying { TBPill(text: L("live"), color: .green) }
            }
            BTFlowPills(items: char.propertyNames)
            if let value { BTValueView(uuid: char.uuid, value: value) }
            ForEach(char.descriptors) { d in
                Text("◦ \(d.name)\(d.value.map { ": \($0)" } ?? "")")
                    .font(TB.mono(10)).foregroundStyle(TB.dim).lineLimit(2)
            }
            BadgeRows(spacing: 8) {
                if char.canRead {
                    BTSmallButton(title: L("Read"), icon: "arrow.down") { bt.read(char.id) }
                }
                if char.canNotify {
                    BTSmallButton(title: isNotifying ? L("Stop") : L("Notify"), icon: isNotifying ? "bell.slash" : "bell",
                                  highlighted: isNotifying) { bt.setNotify(char.id, !isNotifying) }
                }
                if char.canWrite {
                    BTSmallButton(title: L("Write"), icon: "square.and.pencil", highlighted: showWrite) { showWrite.toggle() }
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
        BadgeRows(spacing: 4) {
            ForEach(items, id: \.self) { TBPill(text: $0, color: TB.dim) }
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
            Text(L("hex  ") + (bytes.isEmpty ? L("(empty)") : BTDecode.hex(bytes)))
                .font(TB.mono(10)).textSelection(.enabled)
            if let text = BTDecode.printableUTF8(bytes) {
                Text(L("utf8 \"\(text)\"")).font(TB.mono(10)).foregroundStyle(.white.opacity(0.8)).lineLimit(3).textSelection(.enabled)
            }
            if !bytes.isEmpty && bytes.count <= 8 {
                Text(L("uint LE \(Self.unsignedLE(bytes))  ·  \(bytes.count) B")).font(TB.mono(10)).foregroundStyle(TB.dim)
            } else {
                Text("\(bytes.count) B").font(TB.mono(10)).foregroundStyle(TB.dim)
            }
            Text(L("updated \(value.at.formatted(date: .omitted, time: .standard))")).font(TB.mono(9)).foregroundStyle(TB.dim)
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
            Picker(L("Format"), selection: $asHex) {
                Text(L("Hex")).tag(true)
                Text(L("UTF-8 text")).tag(false)
            }
            .pickerStyle(.segmented)
            TBField(placeholder: asHex ? L("e.g. 01 A0 FF") : L("Text to send"), text: $text, keyboard: asHex ? .asciiCapable : .default)
            let canWithResp = char.properties.contains(.write)
            let canNoResp = char.properties.contains(.writeWithoutResponse)
            if canWithResp && canNoResp {
                Toggle(L("With response"), isOn: $withResponse).font(.footnote).tint(TB.bluetooth)
            }
            if let error { Text(LS(error)).font(.caption).foregroundStyle(.orange) }
            TBButton(title: L("Send"), icon: "paperplane.fill", accent: TB.bluetooth) {
                let bytes: [UInt8]?
                if asHex { bytes = BTDecode.parseHex(text) } else { bytes = text.isEmpty ? nil : Array(text.utf8) }
                guard let bytes else { error = asHex ? L("Enter an even number of hex digits") : L("Enter some text"); return }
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
        TBPanel(title: L("L2CAP channel"), icon: "point.3.connected.trianglepath.dotted", accent: TB.bluetooth) {
            if let hint = bt.l2capPSMHint {
                TBRow(label: L("PSM advertised in GATT"), value: "\(hint)", accent: TB.bluetooth)
            }
            TBField(placeholder: bt.l2capPSMHint.map { L("PSM (default \($0))") } ?? L("PSM, e.g. 129"), text: $psmText, keyboard: .numberPad)
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: L("Open", meaning: "button"), icon: "bolt.horizontal", accent: TB.bluetooth) {
                    if let psm = UInt16(psmText) ?? bt.l2capPSMHint { bt.openL2CAP(psm: psm) }
                }
                .disabled(bt.gattState != .connected)
                TBButton(title: L("Close"), icon: "xmark", accent: Color.white.opacity(0.75)) { bt.closeL2CAP() }
            }
            TBRow(label: L("Status"), value: bt.l2capStatus ?? L("Idle"))
            TBLimitNote(text: L("Connection-oriented L2CAP channels need the peer to publish a dynamic PSM (often exposed via the L2CAP PSM characteristic ABDD3056…). Another iPhone running this toolbox in GATT-server mode publishes one."), icon: "info.circle")
        }
    }
}

private struct BTChannelSoundingPanel: View {
    @ObservedObject var bt: BluetoothToolbox

    var body: some View {
        TBPanel(title: L("Channel Sounding"), icon: "ruler", accent: TB.bluetooth, trailing: L("iOS 27")) {
            if let supported = bt.supportsChannelSounding {
                TBRow(label: L("Hardware & region support"), value: supported ? L("Yes") : L("No"),
                      accent: supported ? .green : .orange)
                if supported {
                    AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                        TBButton(title: bt.csActive ? L("Measuring…") : L("Start ranging"), icon: "dot.radiowaves.right",
                                 accent: TB.bluetooth, busy: bt.csActive) { bt.startChannelSounding() }
                            .disabled(bt.gattState != .connected || bt.csActive)
                        TBButton(title: L("Cancel"), icon: "stop.fill", accent: Color.white.opacity(0.75)) { bt.cancelChannelSounding() }
                            .disabled(!bt.csActive)
                    }
                    TBRow(label: L("Status"), value: bt.csStatus ?? L("Idle"))
                    if let last = bt.csSamples.last {
                        TBRow(label: L("Measured distance"), value: String(format: "%.2f m", last.meters), accent: TB.bluetooth)
                    }
                    if bt.csSamples.count > 1 {
                        Chart(bt.csSamples) { s in
                            LineMark(x: .value(L("Time"), s.t), y: .value(L("Distance (m)"), s.meters))
                                .foregroundStyle(TB.bluetooth)
                        }
                        .frame(height: 120)
                    }
                }
                TBLimitNote(text: L("Channel Sounding reports a measured distance in meters (CBChannelSoundingProcedureResults) instead of estimating from RSSI. It needs hardware and region support on this device and a connected peer that supports it. The SDK headers don't say whether extra entitlements are required."), icon: "info.circle")
            } else {
                TBLimitNote(text: L("Channel Sounding (CBPeripheral.startChannelSoundingSession) requires iOS 27 or later."))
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
        TBPanel(title: L("Advertise as"), icon: "antenna.radiowaves.left.and.right", accent: TB.bluetooth,
                trailing: adv.isAdvertising ? L("ON AIR") : nil) {
            Picker(L("Mode"), selection: $adv.mode) {
                ForEach(BTAdvertiser.Mode.allCases) { Text(LS($0.rawValue)).tag($0) }
            }
            .toolboxSegments(minWidth: 280)
            .disabled(adv.isAdvertising || adv.activeMode != nil)
            BadgeRows {
                TBPill(text: L("Peripheral: \(LS(adv.state.btText))"), color: adv.state == .poweredOn ? .green : TB.dim)
                if adv.isAdvertising { TBPill(text: L("Advertising"), color: .green) }
                if let m = adv.activeMode { TBPill(text: LS(m.rawValue), color: TB.bluetooth) }
            }
            if adv.mode == .beacon {
                BTBeaconFields(adv: adv)
            } else {
                BTGattServerInfo(adv: adv)
            }
            if let err = adv.lastError {
                Text(LS(err)).font(.caption).foregroundStyle(.orange)
            }
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: adv.activeMode == nil ? L("Start advertising") : L("Restart"), icon: "play.fill", accent: TB.bluetooth) { adv.start() }
                    .disabled(advertisingBlocked)
                TBButton(title: L("Stop"), icon: "stop.fill", accent: Color.white.opacity(0.75)) { adv.stop() }
                    .disabled(adv.activeMode == nil && !adv.isAdvertising)
            }
            if BluetoothToolbox.isSimulator || adv.state == .unsupported {
                TBLimitNote(text: BluetoothToolbox.isSimulator
                            ? L("Unsupported on Simulator — advertising needs a real Bluetooth radio.")
                            : L("This device cannot act as a Bluetooth LE peripheral."),
                            icon: "exclamationmark.triangle")
            }
        }
        if adv.activeMode == .gatt || adv.mode == .gatt {
            BTGattServerStats(adv: adv)
        }
        TBPanel(title: L("Peripheral log"), icon: "text.alignleft", accent: TB.bluetooth) {
            TBConsole(lines: adv.log.isEmpty ? [L("(idle)")] : adv.log, accent: TB.bluetooth, minHeight: 100)
        }
        TBLimitNote(text: L("iOS only advertises while the app is in the foreground for iBeacons; in the background custom GATT advertising drops the local name and moves service UUIDs to an Apple-only overflow area. The advertising interval and TX power are chosen by iOS and cannot be set."))
        TBLimitNote(text: L("Test with a second phone: iBeacon mode → open this toolbox's iBeacon tab on the other device (iOS hides iBeacon frames from Core Bluetooth scans). GATT mode → scan for \"AllSensors\", connect in the GATT tab, subscribe to the counter and write to Echo."), icon: "iphone.radiowaves.left.and.right")
    }
}

private struct BTBeaconFields: View {
    @ObservedObject var adv: BTAdvertiser

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Proximity UUID")).font(.footnote).foregroundStyle(TB.dim)
            TBField(placeholder: L("UUID"), text: $adv.beaconUUID, keyboard: .asciiCapable)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Major")).font(.footnote).foregroundStyle(TB.dim)
                    TBField(placeholder: "0–65535", text: $adv.major, keyboard: .numberPad)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Minor")).font(.footnote).foregroundStyle(TB.dim)
                    TBField(placeholder: "0–65535", text: $adv.minor, keyboard: .numberPad)
                }
            }
            Text(L("Measured power @1 m (dBm, blank = device default)")).font(.footnote).foregroundStyle(TB.dim)
            TBField(placeholder: LF("e.g. %@", "-59"), text: $adv.measuredPower, keyboard: .numbersAndPunctuation)
            Button(L("New random UUID")) { adv.beaconUUID = UUID().uuidString }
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
            TBRow(label: L("Local name"), value: "AllSensors")
            TBRow(label: L("Service"), value: BTAdvertiser.serviceUUID.uuidString)
            Text(L("Characteristics: Counter (read / notify, uint32 +1 per second), Echo (read / write / write without response), L2CAP PSM (read)."))
                .font(.caption).foregroundStyle(TB.dim)
        }
    }
}

private struct BTGattServerStats: View {
    @ObservedObject var adv: BTAdvertiser

    var body: some View {
        TBPanel(title: L("GATT server"), icon: "server.rack", accent: TB.bluetooth) {
            TBRow(label: L("Counter value"), value: "\(adv.counter)")
            TBRow(label: L("Subscribed centrals"), value: "\(adv.subscribers)")
            TBRow(label: L("Read requests served"), value: "\(adv.readRequests)")
            TBRow(label: L("Last echo write"), value: adv.lastEcho.map { BTDecode.printableUTF8([UInt8]($0)).map { "\"\($0)\"" } ?? BTDecode.hex($0) } ?? "--")
            TBRow(label: L("Published L2CAP PSM"), value: adv.publishedPSM.map { "\($0)" } ?? "--")
        }
    }
}

// MARK: - iBeacon ranging

private struct BTBeaconSection: View {
    @ObservedObject var ranger: BTBeaconRanger
    @ObservedObject var adv: BTAdvertiser

    var body: some View {
        TBPanel(title: L("iBeacon ranging"), icon: "sensor.tag.radiowaves.forward", accent: TB.bluetooth,
                trailing: ranger.isRanging ? L("RANGING") : nil) {
            BadgeRows {
                TBPill(text: L("Location: \(LS(ranger.authorization.btText))"),
                       color: ranger.authorization == .authorizedWhenInUse || ranger.authorization == .authorizedAlways ? .green : .orange)
                TBPill(text: ranger.rangingAvailable ? L("Ranging available") : L("Ranging unavailable"),
                       color: ranger.rangingAvailable ? .green : .red)
            }
            Text(L("Proximity UUID")).font(.footnote).foregroundStyle(TB.dim)
            TBField(placeholder: L("UUID"), text: $ranger.uuidText, keyboard: .asciiCapable)
            AdaptiveCardGrid(minWidth: 124, spacing: 8) {
                TBField(placeholder: L("Major (any)"), text: $ranger.majorText, keyboard: .numberPad)
                TBField(placeholder: L("Minor (any)"), text: $ranger.minorText, keyboard: .numberPad)
            }
            Button(L("Use the UUID from Advertise tab")) { ranger.uuidText = adv.beaconUUID }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .tint(TB.bluetooth)
            if let err = ranger.lastError { Text(LS(err)).font(.caption).foregroundStyle(.orange) }
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: ranger.isRanging ? L("Restart") : L("Start ranging"), icon: "play.fill", accent: TB.bluetooth) { ranger.start() }
                    .disabled(!ranger.rangingAvailable)
                TBButton(title: L("Stop"), icon: "stop.fill", accent: Color.white.opacity(0.75)) { ranger.stop() }
                    .disabled(!ranger.isRanging)
            }
            if !ranger.rangingAvailable {
                TBLimitNote(text: BluetoothToolbox.isSimulator
                            ? L("Unsupported on Simulator — iBeacon ranging needs a real Bluetooth radio.")
                            : L("This device does not support iBeacon ranging."),
                            icon: "exclamationmark.triangle")
            }
        }
        TBPanel(title: L("Beacons in range"), icon: "dot.radiowaves.up.forward", accent: TB.bluetooth,
                trailing: ranger.isRanging ? L("\(ranger.updates) updates") : nil) {
            if ranger.beacons.isEmpty {
                Text(ranger.isRanging ? L("No beacons with this UUID in range yet.") : L("Start ranging to look for beacons with this UUID."))
                    .font(.footnote).foregroundStyle(TB.dim)
            }
            ForEach(ranger.beacons) { b in
                BTBeaconRow(beacon: b)
            }
        }
        TBLimitNote(text: L("iOS only ranges iBeacons whose proximity UUID you specify — there is no wildcard scan. Accuracy is Core Location's own RSSI-based estimate (−1 = unknown). Ranging uses your existing location permission and runs only while the app is in use."))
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
                Text(L("Major \(beacon.major) · Minor \(beacon.minor)")).font(.subheadline.weight(.semibold))
                Text(beacon.accuracy >= 0 ? LF("±%.2f m · %d dBm", beacon.accuracy, beacon.rssi) : L("accuracy unknown"))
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
        TBPanel(title: L("Core Bluetooth"), icon: "cpu", accent: TB.bluetooth) {
            TBRow(label: L("Central state"), value: bt.state.btText)
            TBRow(label: L("Authorization (CBManager)"), value: bt.authorization.btText)
            TBRow(label: L("Peripheral state"), value: adv.state == .unknown ? L("Not started") : adv.state.btText)
            TBRow(label: L("Extended scan & connect"), value: bt.supportsExtendedScan ? L("Supported") : L("Not supported"),
                  accent: bt.supportsExtendedScan ? .green : .orange)
            TBRow(label: L("Channel Sounding (iOS 27)"),
                  value: bt.supportsChannelSounding.map { $0 ? L("Supported") : L("Not supported") } ?? L("Requires iOS 27"),
                  accent: bt.supportsChannelSounding == true ? .green : TB.dim)
            TBRow(label: L("iBeacon ranging (Core Location)"), value: ranger.rangingAvailable ? L("Available") : L("Unavailable"))
            TBRow(label: L("Running on"), value: BluetoothToolbox.isSimulator ? L("Simulator (no radio)") : L("Device"))
            TBLimitNote(text: L("Extended scan & connect: per the SDK, the hardware supports extended scans and enhanced connection creation. iOS picks radio parameters itself and does not report them per packet."), icon: "info.circle")
        }
        BTAccessorySetupPanel()
        TBPanel(title: L("Not available to apps"), icon: "lock.shield", accent: TB.bluetooth) {
            TBLimitNote(text: L("Bluetooth Classic (BR/EDR) scanning, pairing and profiles (A2DP, HFP, SPP…) are not available to third-party apps. Classic accessories are only reachable through the MFi program with ExternalAccessory."))
            TBLimitNote(text: L("Bluetooth MAC addresses, the phone's own Bluetooth address, advertising channel / PHY per packet, the radio's TX power and the system pairing list are never exposed."))
            TBLimitNote(text: L("Apple iBeacon frames are filtered out of Core Bluetooth scan results; they can only be ranged by UUID through Core Location."))
            TBLimitNote(text: L("Background scanning needs the bluetooth-central background mode and only works with explicit service UUIDs (duplicates coalesced); this app scans in the foreground only."))
        }
    }
}

private struct BTAccessorySetupPanel: View {
    var body: some View {
        TBPanel(title: L("AccessorySetupKit"), icon: "app.connected.to.app.below.fill", accent: TB.bluetooth, trailing: L("iOS 18+")) {
            TBRow(label: L("Framework available"), value: BTAccessorySetup.frameworkAvailable ? L("Yes") : L("No"),
                  accent: BTAccessorySetup.frameworkAvailable ? .green : .orange)
            TBRow(label: L("Accessories declared by this app"), value: BTAccessorySetup.declaresAccessories ? L("Yes") : L("None"))
            TBLimitNote(text: L("AccessorySetupKit shows Apple's one-tap pairing sheet for a specific accessory, but only for accessories the app declares in Info.plist (NSAccessorySetupKitSupports plus Bluetooth service UUIDs / company IDs / name prefixes). All Sensors is a general-purpose tool with no accessory of its own, so the picker is not enabled here."))
        }
    }
}
