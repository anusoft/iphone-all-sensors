import Foundation
import CoreBluetooth
import Network
import Combine

@MainActor
class ConnectivitySensorManager: NSObject, ObservableObject {
    @Published var bluetoothState: CBManagerState = .unknown
    @Published var bluetoothStateText: String = "bluetooth.unknown"
    @Published var discoveredPeripherals: [CBPeripheral] = []
    @Published var connectedPeripherals: [CBPeripheral] = []
    @Published var isScanning = false

    @Published var wifiSSID: String = "N/A"
    @Published var wifiBSSID: String = "N/A"
    @Published var wifiSignalStrength: String = "N/A"
    @Published var networkType: String = "Unknown"
    @Published var isConnectedToNetwork = false

    @Published var cellularCarrier: String = "N/A"
    @Published var cellularRadioTechnology: String = "N/A"

    /// Rich live network state (NWPath detail, interfaces, VPN heuristic, proxy, DNS,
    /// Wi-Fi via NEHotspotNetwork, CoreTelephony). The legacy properties above mirror it.
    let netStatus = NetworkStatusEngine()

    /// Stream of sensor samples for the logging pipeline.
    let samplePublisher = PassthroughSubject<SensorSample, Never>()

    private var centralManager: CBCentralManager?
    private var isStarted = false

    override init() {
        super.init()
        appLog("[Connectivity] ── Connectivity Manager initialized ──")
    }

    func startUpdates() {
        guard !isStarted else {
            appLog("[Connectivity] ⚠ Already started")
            return
        }
        isStarted = true
        appLog("[Connectivity] ── Starting Connectivity Sensors ──")
        let authStatus = CBManager.authorization
        if authStatus == .denied {
            bluetoothState = .unauthorized
            bluetoothStateText = "bluetooth.unauthorized"
            appLog("[Connectivity] ⏭ Bluetooth denied — skipping CBCentralManager")
        } else {
            // Keep the central manager alive so CoreBluetooth can deliver the real
            // state and trigger the system permission prompt when status is not determined.
            centralManager = CBCentralManager(delegate: self, queue: nil)
            appLog("[Connectivity] ✓ CBCentralManager initialized (authorization: \(authStatus.rawValue))")
        }
        startNetworkMonitoring()
        appLog("[Connectivity] ✅ Connectivity sensors started")
    }

    func stopUpdates() {
        guard isStarted else { return }
        isStarted = false
        appLog("[Connectivity] ■ Stopping connectivity sensors")
        stopScanning()
        centralManager?.delegate = nil
        centralManager = nil
        netStatus.stop()
    }

    func startScanning() {
        guard centralManager?.state == .poweredOn else {
            appLog("[Connectivity] ❌ Cannot scan - Bluetooth not powered on (state: \(bluetoothStateText))")
            return
        }
        isScanning = true
        discoveredPeripherals = []
        centralManager?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        appLog("[Connectivity] 🔍 Started scanning for BLE peripherals...")
    }

    func stopScanning() {
        if centralManager?.state == .poweredOn, centralManager?.isScanning == true {
            centralManager?.stopScan()
        }
        isScanning = false
        appLog("[Connectivity] ■ Stopped scanning (found \(discoveredPeripherals.count) devices)")
    }

    private func startNetworkMonitoring() {
        netStatus.onPathUpdate = { [weak self] snap in
            guard let self else { return }
            let connected = snap.satisfied
            self.isConnectedToNetwork = connected
            // Keep the exact legacy strings — they feed localization keys and Show-Off views.
            self.networkType = snap.primaryType
            let typeString: String
            switch snap.primaryType {
            case "Wi-Fi": typeString = "wifi"
            case "Cellular": typeString = "cellular"
            case "Ethernet": typeString = "wired"
            case "Other": typeString = "other"
            default: typeString = "unavailable"
            }
            self.samplePublisher.send(SensorSample(
                sensorID: .network,
                payload: .network(type: typeString, connected: connected)))
            appLog("[Connectivity] 🌐 Network: \(self.networkType) (connected: \(connected))")
        }
        netStatus.onWiFiUpdate = { [weak self] wifi in
            guard let self else { return }
            self.wifiSSID = wifi.ssid ?? "N/A"
            self.wifiBSSID = wifi.bssid ?? "N/A"
            if let s = wifi.signalStrength, s > 0 {
                self.wifiSignalStrength = String(format: "%.0f%%", s * 100)
            } else {
                self.wifiSignalStrength = "N/A"
            }
        }
        netStatus.onCellularUpdate = { [weak self] cell in
            guard let self else { return }
            let data = cell.services.first(where: { $0.isDataService }) ?? cell.services.first
            self.cellularRadioTechnology = data?.radio ?? "N/A"
            // CTCarrier is deprecated and returns "--" placeholders since iOS 16.4; the
            // deployment target is iOS 17, so the carrier name is never available.
            self.cellularCarrier = cell.services.isEmpty ? "N/A" : "--"
            // Log the raw CTRadioAccessTechnology constant (stable for exports); display the friendly name.
            self.samplePublisher.send(SensorSample(
                sensorID: .cellular,
                payload: .cellular(carrier: self.cellularCarrier, radio: data?.radioRaw ?? "N/A")))
        }
        netStatus.start()
        appLog("[Connectivity] ✓ Network status engine started")
    }
}

extension ConnectivitySensorManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            bluetoothState = state
            let stateLower: String
            switch state {
            case .unknown:
                bluetoothStateText = "bluetooth.unknown"
                stateLower = "unknown"
            case .resetting:
                bluetoothStateText = "bluetooth.resetting"
                stateLower = "resetting"
            case .unsupported:
                bluetoothStateText = "bluetooth.unsupported"
                stateLower = "unsupported"
            case .unauthorized:
                bluetoothStateText = "bluetooth.unauthorized"
                stateLower = "unauthorized"
            case .poweredOff:
                bluetoothStateText = "bluetooth.poweredoff"
                stateLower = "poweredOff"
            case .poweredOn:
                bluetoothStateText = "bluetooth.poweredon"
                stateLower = "poweredOn"
            @unknown default:
                bluetoothStateText = "bluetooth.unknown"
                stateLower = "unknown"
            }
            samplePublisher.send(SensorSample(
                sensorID: .bluetoothState,
                payload: .bluetoothState(state: stateLower)))
            appLog("[Connectivity] 📡 Bluetooth state: \(bluetoothStateText)")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name
        let uuid = peripheral.identifier.uuidString
        let rssi = RSSI.intValue
        Task { @MainActor in
            if !discoveredPeripherals.contains(where: { $0.identifier == peripheral.identifier }) {
                discoveredPeripherals.append(peripheral)
                appLog("[Connectivity] 📱 Found: \(name ?? "Unknown") [\(peripheral.identifier)] RSSI:\(RSSI)")
            }
            samplePublisher.send(SensorSample(
                sensorID: .bluetoothScan,
                payload: .bluetoothDevice(name: name, uuid: uuid, rssi: rssi)))
        }
    }
}
