import SwiftUI
import CoreBluetooth

struct BluetoothDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var conn: ConnectivitySensorManager

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .bluetoothState)
                VStack(spacing: 16) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 50))
                        .foregroundStyle(conn.bluetoothState == .poweredOn ? .blue : .gray)
                    Text(locManager.t(conn.bluetoothStateText))
                        .font(.title)
                        .fontWeight(.bold)
                    StatusBadge(text: locManager.t(conn.bluetoothStateText), color: conn.bluetoothState == .poweredOn ? .green : .red)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.info"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.state"), value: locManager.t(conn.bluetoothStateText), icon: "antenna.radiowaves.left.and.right")
                    DataRow(label: locManager.t("label.scanning"), value: conn.isScanning ? locManager.t("value.yes") : locManager.t("value.no"), icon: "magnifyingglass")
                    DataRow(label: locManager.t("bluetooth.discoveredDevices"), value: "\(conn.discoveredPeripherals.count)", icon: "list.bullet")
                }
                .glassCard()

                BluetoothLiveSummaryCard()

                NavigationLink {
                    BluetoothToolboxView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.title2)
                            .foregroundStyle(TB.bluetooth)
                            .frame(width: 44, height: 44)
                            .background(TB.bluetooth.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(locManager.t("detail.bluetooth.bluetoothToolbox"))
                                .font(.headline)
                            Text(locManager.t("detail.bluetooth.scannerRadarGattExplorerBeaconPeripheral"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassCard()

                if conn.bluetoothState == .poweredOn {
                    Button(action: {
                        if conn.isScanning { conn.stopScanning() } else { conn.startScanning() }
                    }) {
                        Label(conn.isScanning ? locManager.t("bluetooth.stopScan") : locManager.t("bluetooth.startScan"), systemImage: conn.isScanning ? "stop.circle" : "magnifyingglass")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(conn.isScanning ? Color.red : Color.blue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding()
                }

                if !conn.discoveredPeripherals.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(locManager.t("bluetooth.discoveredDevices"))
                            .font(.headline)
                        ForEach(conn.discoveredPeripherals, id: \.identifier) { peripheral in
                            HStack {
                                Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.blue)
                                VStack(alignment: .leading) {
                                    Text(peripheral.name ?? locManager.t("compass.unknown")).fontWeight(.medium)
                                    Text(peripheral.identifier.uuidString).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .glassCard()
                }
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "16", accent: SO.btAccent)
        .navigationTitle(locManager.t("sensor.bluetooth"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }
}

/// Richer live summary for the Bluetooth detail screen. Reads only the shared
/// `ConnectivitySensorManager` plus static Core Bluetooth capability queries, so it
/// never creates a second central manager (the toolbox owns its own engine).
private struct BluetoothLiveSummaryCard: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var conn: ConnectivitySensorManager

    private var authorizationText: String { LS(CBManager.authorization.btText) }

    private var channelSoundingText: String {
        if #available(iOS 27.0, *) {
            return CBCentralManager.supports(.channelSounding) ? L("Supported") : L("Not supported")
        }
        return L("Requires iOS 27")
    }

    var body: some View {
        let peripherals = conn.discoveredPeripherals
        let named = peripherals.filter { ($0.name?.isEmpty == false) }.count
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(locManager.t("detail.bluetooth.liveSummary")).font(.headline)
                Spacer()
                if conn.isScanning {
                    StatusBadge(text: L("Scanning"), color: .blue)
                }
            }
            DataRow(label: locManager.t("detail.bluetooth.radio"), value: LS(conn.bluetoothState.btText), icon: "dot.radiowaves.left.and.right")
            DataRow(label: locManager.t("detail.bluetooth.appAuthorization"), value: authorizationText, icon: "hand.raised")
            DataRow(label: locManager.t("detail.bluetooth.devicesFoundNamedTotal"), value: "\(named) / \(peripherals.count)", icon: "list.number")
            DataRow(label: locManager.t("detail.bluetooth.extendedScanConnect"),
                    value: CBCentralManager.supports(.extendedScanAndConnect) ? L("Supported") : L("Not supported"),
                    icon: "antenna.radiowaves.left.and.right.circle")
            DataRow(label: locManager.t("detail.bluetooth.channelSounding"), value: channelSoundingText, icon: "ruler")
            DataRow(label: locManager.t("detail.bluetooth.peripheralIbeaconMode"), value: conn.bluetoothState == .unsupported ? locManager.t("detail.value.unavailable") : locManager.t("detail.bluetooth.availableInToolbox"),
                    icon: "sensor.tag.radiowaves.forward")
            if conn.bluetoothState == .unsupported && BluetoothToolbox.isSimulator {
                Label(locManager.t("detail.bluetooth.unsupportedOnSimulatorNoBluetoothRadio"), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text(locManager.t("detail.bluetooth.openTheToolboxForLiveRssi"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .glassCard()
    }
}
