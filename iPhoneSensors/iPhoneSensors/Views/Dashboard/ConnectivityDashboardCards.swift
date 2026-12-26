import SwiftUI

struct ConnectivityDashboardCards: View {
    @EnvironmentObject var conn: ConnectivitySensorManager
    @EnvironmentObject var locManager: LocalizationManager

    static let keys = ["sensor.bluetooth", "sensor.network"]
    var matches: Set<String>? = nil

    var body: some View {
        AdaptiveCardGrid(minWidth: 260, spacing: 10) {
            if matches?.contains("sensor.bluetooth") ?? true {
                NavigationLink {
                    BluetoothDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.bluetooth"),
                        icon: "antenna.radiowaves.left.and.right",
                        value: locManager.t(conn.bluetoothStateText),
                        unit: "",
                        color: .blue,
                        isAvailable: conn.bluetoothState == .poweredOn
                    )
                }
            }
            if matches?.contains("sensor.network") ?? true {
                NavigationLink {
                    NetworkDetailView()
                } label: {
                    NetworkDashboardCard(status: conn.netStatus)
                }
            }
        }
    }
}

/// Network card: connection type + connected state, with a VPN marker when the
/// (heuristic) tunnel detection fires.
private struct NetworkDashboardCard: View {
    @EnvironmentObject var conn: ConnectivitySensorManager
    @EnvironmentObject var locManager: LocalizationManager
    @ObservedObject var status: NetworkStatusEngine

    var body: some View {
        let connected = conn.isConnectedToNetwork
        let state = connected ? locManager.t("status.connected") : locManager.t("status.disconnected")
        SensorCard(
            title: locManager.t("sensor.network"),
            icon: status.vpn.verdict == .likely ? "lock.shield" : "network",
            value: locManager.t("network." + conn.networkType.lowercased().replacingOccurrences(of: "-", with: "")),
            unit: status.vpn.verdict == .likely && connected ? state + " · VPN" : state,
            color: connected ? .green : .red,
            isAvailable: true
        )
    }
}
