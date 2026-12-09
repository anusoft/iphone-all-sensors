// Raw SDK snapshot builders that power the per-sensor JSON inspector (owned by the Sensors/JSON work package).
import Foundation
import UIKit
import CoreMotion
import CoreLocation
import CoreBluetooth
import AVFoundation
import os

// MARK: - Snapshot model

/// One inspector payload: which SDK API produced the data, where it is
/// documented, which capability flags gate it, and every property the SDK
/// object exposes (keyed by the real SDK property names).
struct SDKSnapshot {
    let api: String
    let framework: String
    let docs: String
    var availability: [String: Any] = [:]
    var data: [String: Any] = [:]
    /// Platform limits / honesty notes shown above the JSON.
    var notes: [String] = []

    var json: [String: Any] {
        var d: [String: Any] = [
            "api": api,
            "framework": framework,
            "docs": docs,
            "availability": availability,
            "data": data,
        ]
        if !notes.isEmpty { d["notes"] = notes }
        return d
    }
}

// MARK: - Builder

/// Builds the raw-SDK JSON for every Show-Off sensor ID ("01"…"21", see `SOSensors.all`).
///
/// Other work packages can extend a page without editing this file:
/// `SDKSnapshotBuilder.register(sensorID: "17") { sensors in [...] }` — the
/// returned dictionary is merged into `data` (keys win over the defaults).
@MainActor
enum SDKSnapshotBuilder {
    typealias Provider = @MainActor (SensorManager?) -> [String: Any]

    private static var providers: [String: Provider] = [:]

    static func register(sensorID: String, provider: @escaping Provider) {
        providers[sensorID] = provider
    }

    static func build(sensorID: String, sensors: SensorManager?) -> SDKSnapshot {
        var snap = baseSnapshot(sensorID: sensorID, sensors: sensors)
        if sensors == nil {
            snap.notes.append("Live sensor managers are not running; only pull-style values are shown.")
        }
        if let extra = providers[sensorID]?(sensors) {
            snap.data.merge(extra) { _, new in new }
        }
        return snap
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private static func baseSnapshot(sensorID: String, sensors: SensorManager?) -> SDKSnapshot {
        let motion = sensors?.motionManager
        switch sensorID {
        case "01": return location(sensors?.locationManager)
        case "02": return heading(sensors?.locationManager, motion: motion)
        case "03": return accelerometer(motion)
        case "04": return gyroscope(motion)
        case "05": return magnetometer(motion)
        case "06": return deviceMotion(motion)
        case "07": return altimeter(motion, focus: "altitude")
        case "08": return altimeter(motion, focus: "pressure")
        case "09": return pedometer(motion)
        case "10": return activity(motion)
        case "11": return battery(sensors?.systemManager)
        case "12": return thermal(sensors?.systemManager)
        case "13": return disk(sensors?.systemManager)
        case "14": return memory(sensors?.systemManager)
        case "15": return processor(sensors?.systemManager)
        case "16": return bluetooth(sensors?.connectivityManager)
        case "17": return network(sensors?.connectivityManager)
        case "18": return camera(sensors?.cameraManager)
        case "19": return screenLight()
        case "20": return proximity(sensors?.environmentManager)
        case "21": return torch()
        default:
            return SDKSnapshot(api: "unknown sensor \(sensorID)", framework: "--",
                               docs: "https://developer.apple.com/documentation",
                               notes: ["No SDK mapping registered for sensor id \(sensorID)."])
        }
    }

    // MARK: Location / heading (owned by the GPS package; read-only here)

    private static func location(_ loc: LocationSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CLLocationManager.location → CLLocation",
                            framework: "CoreLocation",
                            docs: "https://developer.apple.com/documentation/corelocation/cllocation")
        s.availability = [
            "locationServicesEnabled": loc?.servicesEnabled ?? NSNull(),
            "authorizationStatus": loc.map { authorizationName($0.authorizationStatus) } ?? NSNull(),
            "accuracyAuthorization": loc.map { $0.locationAccuracy == .fullAccuracy ? "fullAccuracy" : "reducedAccuracy" } ?? NSNull(),
            "headingAvailable": CLLocationManager.headingAvailable(),
            "significantLocationChangeMonitoringAvailable": CLLocationManager.significantLocationChangeMonitoringAvailable(),
        ]
        guard let loc else { return s }
        guard loc.fixCount > 0 else {
            s.data = ["location": NSNull(), "fixCount": 0,
                      "lastError": loc.lastErrorDescription ?? NSNull()]
            s.notes.append("No CLLocation fix received yet.")
            return s
        }
        s.data = [
            "coordinate": ["latitude": loc.latitude, "longitude": loc.longitude],
            "altitude": loc.altitude,
            "ellipsoidalAltitude": loc.ellipsoidalAltitude,
            "horizontalAccuracy": loc.horizontalAccuracy,
            "verticalAccuracy": loc.verticalAccuracy,
            "speed": loc.speed,
            "speedAccuracy": loc.speedAccuracy,
            "course": loc.course,
            "courseAccuracy": loc.courseAccuracy,
            "floor": loc.floor.map { ["level": $0] } ?? NSNull(),
            "timestamp": loc.timestamp,
            "sourceInformation": [
                "isSimulatedBySoftware": loc.isSimulatedBySoftware as Any,
                "isProducedByAccessory": loc.isProducedByAccessory as Any,
            ] as [String: Any],
            "fixCount": loc.fixCount,
            "lastError": loc.lastErrorDescription ?? NSNull(),
        ]
        s.data["geoIntel (GeoIntelService)"] = geoIntelJSON()
        s.notes.append("GNSS satellite count / raw GNSS measurements are not exposed by iOS.")
        return s
    }

    /// Capability checks, CLLocationUpdate diagnostics, reverse-geocoded place and
    /// session stats gathered by `GeoIntelService` (reflected field-by-field).
    private static func geoIntelJSON() -> [String: Any] {
        let g = GeoIntelService.shared
        return [
            "capabilities": reflect(g.capabilities),
            "liveUpdatesDiagnostics": reflect(g.live),
            "place": g.place.map(reflect) ?? NSNull(),
            "geocodeError": g.geocodeError ?? NSNull(),
            "sessionStats": reflect(g.stats),
        ]
    }

    /// Mirror a plain value type into a JSON-safe dictionary.
    private static func reflect(_ value: Any) -> Any {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .struct || mirror.displayStyle == .class, !mirror.children.isEmpty else {
            return TBJSON.sanitize(value)
        }
        var d: [String: Any] = [:]
        for child in mirror.children {
            guard let label = child.label else { continue }
            d[label] = TBJSON.sanitize(child.value)
        }
        return d
    }

    private static func heading(_ loc: LocationSensorManager?, motion: MotionSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CLLocationManager.heading → CLHeading",
                            framework: "CoreLocation",
                            docs: "https://developer.apple.com/documentation/corelocation/clheading")
        s.availability = [
            "headingAvailable": CLLocationManager.headingAvailable(),
            "authorizationStatus": loc.map { authorizationName($0.authorizationStatus) } ?? NSNull(),
        ]
        var data: [String: Any] = [:]
        if let loc {
            data["CLHeading"] = [
                "magneticHeading": loc.magneticHeading,
                "trueHeading": loc.trueHeading,
                "headingAccuracy": loc.headingAccuracy,
                "timestamp": loc.headingTimestamp,
            ]
        }
        if let dm = motion?.lastDeviceMotion {
            data["CMDeviceMotion"] = [
                "heading": dm.heading,
                "headingAccuracy": headingAccuracy(dm),
                "attitudeReferenceFrame": motion.map { MotionSensorManager.referenceFrameName($0.referenceFrame) } ?? NSNull(),
            ]
        }
        s.data = data
        if !CLLocationManager.headingAvailable() {
            s.notes.append("This device has no magnetometer-based heading (CLLocationManager.headingAvailable() == false).")
        }
        return s
    }

    // MARK: CoreMotion

    private static func motionAvailability(_ m: MotionSensorManager?) -> [String: Any] {
        var a = m?.motionManagerState() ?? [:]
        a["CMSensorRecorder.isAccelerometerRecordingAvailable"] = CMSensorRecorder.isAccelerometerRecordingAvailable()
        return a
    }

    private static func accelerometer(_ m: MotionSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CMMotionManager.accelerometerData → CMAccelerometerData",
                            framework: "CoreMotion",
                            docs: "https://developer.apple.com/documentation/coremotion/cmaccelerometerdata")
        s.availability = motionAvailability(m)
        if let d = m?.lastAccelerometerData {
            s.data = logItem(d).merging(["acceleration": vector(d.acceleration.x, d.acceleration.y, d.acceleration.z),
                                         "unit": "g (9.81 m/s²), includes gravity"]) { $1 }
        } else {
            s.notes.append("No CMAccelerometerData yet (simulator / sensor unavailable).")
        }
        s.notes.append("CMBatchedSensorManager (high-rate batched accelerometer / device motion) is marked unavailable on iOS in the SDK; watchOS only.")
        return s
    }

    private static func gyroscope(_ m: MotionSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CMMotionManager.gyroData → CMGyroData",
                            framework: "CoreMotion",
                            docs: "https://developer.apple.com/documentation/coremotion/cmgyrodata")
        s.availability = motionAvailability(m)
        if let d = m?.lastGyroData {
            s.data = logItem(d).merging(["rotationRate": vector(d.rotationRate.x, d.rotationRate.y, d.rotationRate.z),
                                         "unit": "rad/s, raw (includes bias)"]) { $1 }
        } else {
            s.notes.append("No CMGyroData yet (simulator / sensor unavailable).")
        }
        if let dm = m?.lastDeviceMotion {
            s.data["CMDeviceMotion.rotationRate (bias-corrected)"] = vector(dm.rotationRate.x, dm.rotationRate.y, dm.rotationRate.z)
        }
        return s
    }

    private static func magnetometer(_ m: MotionSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CMMotionManager.magnetometerData → CMMagnetometerData",
                            framework: "CoreMotion",
                            docs: "https://developer.apple.com/documentation/coremotion/cmmagnetometerdata")
        s.availability = motionAvailability(m)
        if let d = m?.lastMagnetometerData {
            s.data = logItem(d).merging(["magneticField": vector(d.magneticField.x, d.magneticField.y, d.magneticField.z),
                                         "unit": "µT, raw (includes device bias)"]) { $1 }
        } else {
            s.notes.append("No CMMagnetometerData yet (simulator / sensor unavailable).")
        }
        if let dm = m?.lastDeviceMotion {
            s.data["CMDeviceMotion.magneticField"] = calibratedField(dm.magneticField)
        }
        return s
    }

    private static func deviceMotion(_ m: MotionSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CMMotionManager.deviceMotion → CMDeviceMotion",
                            framework: "CoreMotion",
                            docs: "https://developer.apple.com/documentation/coremotion/cmdevicemotion")
        s.availability = motionAvailability(m)
        if let dm = m?.lastDeviceMotion {
            s.data = deviceMotionJSON(dm)
        } else {
            s.notes.append("No CMDeviceMotion yet (simulator / sensor unavailable).")
        }
        if let hp = m?.headphones {
            var h: [String: Any] = [
                "authorizationStatus": MotionSensorManager.authorizationName(hp.authorizationStatus),
                "isDeviceMotionAvailable": hp.isDeviceMotionAvailable,
                "isDeviceMotionActive": hp.isDeviceMotionActive,
                "isConnectionStatusActive": hp.isConnectionStatusActive,
                "connected": hp.isConnected,
                "CMHeadphoneActivityManager": hp.headphoneActivityInfo(),
            ]
            h["deviceMotion"] = hp.lastMotion.map(deviceMotionJSON) ?? NSNull()
            s.data["CMHeadphoneMotionManager"] = h
        }
        if #unavailable(iOS 27.0) {
            s.notes.append("CMDeviceMotion.headingAccuracy requires iOS 27.")
        }
        s.notes.append("CMMotionManager.deviceMotionBody (iOS 27, CMBodyIdentifiable) is not set by this app.")
        s.notes.append("CMFallDetectionManager is marked unavailable on iOS in the SDK; watchOS only.")
        return s
    }

    private static func altimeter(_ m: MotionSensorManager?, focus: String) -> SDKSnapshot {
        var s = SDKSnapshot(api: focus == "pressure"
                                ? "CMAltimeter.startRelativeAltitudeUpdates → CMAltitudeData.pressure"
                                : "CMAltimeter → CMAltitudeData + CMAbsoluteAltitudeData",
                            framework: "CoreMotion",
                            docs: focus == "pressure"
                                ? "https://developer.apple.com/documentation/coremotion/cmaltitudedata/pressure"
                                : "https://developer.apple.com/documentation/coremotion/cmaltimeter")
        s.availability = [
            "isRelativeAltitudeAvailable": CMAltimeter.isRelativeAltitudeAvailable(),
            "isAbsoluteAltitudeAvailable": CMAltimeter.isAbsoluteAltitudeAvailable(),
            "authorizationStatus": MotionSensorManager.authorizationName(CMAltimeter.authorizationStatus()),
            "CMWaterSubmersionManager.waterSubmersionAvailable": CMWaterSubmersionManager.waterSubmersionAvailable,
        ]
        var data: [String: Any] = [:]
        if let d = m?.lastAltitudeData {
            data["CMAltitudeData"] = logItem(d).merging([
                "relativeAltitude": d.relativeAltitude.doubleValue,
                "pressure": d.pressure.doubleValue,
                "units": ["relativeAltitude": "m", "pressure": "kPa"],
            ]) { $1 }
        } else {
            data["CMAltitudeData"] = NSNull()
        }
        if let a = m?.lastAbsoluteAltitudeData {
            data["CMAbsoluteAltitudeData"] = logItem(a).merging([
                "altitude": a.altitude,
                "accuracy": a.accuracy,
                "precision": a.precision,
                "units": "m",
            ]) { $1 }
        } else {
            data["CMAbsoluteAltitudeData"] = NSNull()
        }
        if let errors = m?.lastErrors.filter({ $0.key.hasPrefix("CMAltimeter") }), !errors.isEmpty {
            data["errors"] = errors
        }
        s.data = data
        if !CMAltimeter.isRelativeAltitudeAvailable() {
            s.notes.append("No barometer on this device / simulator.")
        }
        s.notes.append("CMWaterSubmersionManager.waterSubmersionAvailable is reported above as-is; this app does not start water-submersion updates.")
        return s
    }

    private static func pedometer(_ m: MotionSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CMPedometer.startUpdates(from:) → CMPedometerData",
                            framework: "CoreMotion",
                            docs: "https://developer.apple.com/documentation/coremotion/cmpedometerdata")
        s.availability = [
            "isStepCountingAvailable": CMPedometer.isStepCountingAvailable(),
            "isDistanceAvailable": CMPedometer.isDistanceAvailable(),
            "isFloorCountingAvailable": CMPedometer.isFloorCountingAvailable(),
            "isPaceAvailable": CMPedometer.isPaceAvailable(),
            "isCadenceAvailable": CMPedometer.isCadenceAvailable(),
            "isPedometerEventTrackingAvailable": CMPedometer.isPedometerEventTrackingAvailable(),
            "authorizationStatus": MotionSensorManager.authorizationName(CMPedometer.authorizationStatus()),
        ]
        s.data = [
            "liveSession": m?.lastPedometerData.map(pedometerJSON) ?? NSNull(),
            "today (queryPedometerData)": m?.todayPedometerData.map(pedometerJSON) ?? NSNull(),
            "lastEvent (CMPedometerEvent)": m?.lastPedometerEvent.map { e in
                ["date": e.date, "type": MotionSensorManager.pedometerEventName(e.type)] as [String: Any]
            } ?? NSNull(),
        ]
        if let errors = m?.lastErrors.filter({ $0.key.hasPrefix("CMPedometer") }), !errors.isEmpty {
            s.data["errors"] = errors
        }
        return s
    }

    private static func activity(_ m: MotionSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CMMotionActivityManager.startActivityUpdates → CMMotionActivity",
                            framework: "CoreMotion",
                            docs: "https://developer.apple.com/documentation/coremotion/cmmotionactivity")
        s.availability = [
            "isActivityAvailable": CMMotionActivityManager.isActivityAvailable(),
            "authorizationStatus": MotionSensorManager.authorizationName(CMMotionActivityManager.authorizationStatus()),
        ]
        var data: [String: Any] = ["current": m?.lastActivity.map(activityJSON) ?? NSNull()]
        if let m {
            data["history (queryActivityStarting, 24h, collapsed)"] = m.activityHistory.prefix(20).map { seg in
                ["startDate": seg.startDate, "types": seg.types,
                 "confidence": MotionSensorManager.confidenceName(seg.confidence)] as [String: Any]
            }
            if let err = m.activityHistoryError { data["historyError"] = err }
        }
        s.data = data
        return s
    }

    // MARK: UIKit / Foundation system

    private static func battery(_ sys: SystemSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "UIDevice.batteryLevel / batteryState",
                            framework: "UIKit",
                            docs: "https://developer.apple.com/documentation/uikit/uidevice/batterylevel")
        let dev = UIDevice.current
        s.availability = ["isBatteryMonitoringEnabled": dev.isBatteryMonitoringEnabled]
        s.data = [
            "batteryLevel": dev.batteryLevel,
            "batteryState": SystemSensorManager.batteryStateName(dev.batteryState),
            "ProcessInfo.isLowPowerModeEnabled": ProcessInfo.processInfo.isLowPowerModeEnabled,
        ]
        if dev.batteryLevel < 0 {
            s.notes.append("batteryLevel is -1.0 when the state is unknown (simulator or monitoring disabled).")
        }
        s.notes.append("Battery health, cycle count, temperature, voltage and charge rate are not exposed to apps.")
        _ = sys
        return s
    }

    private static func thermal(_ sys: SystemSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "ProcessInfo.thermalState",
                            framework: "Foundation",
                            docs: "https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property")
        let p = ProcessInfo.processInfo
        s.data = [
            "thermalState": SystemSensorManager.thermalName(p.thermalState),
            "thermalStateRawValue": p.thermalState.rawValue,
            "isLowPowerModeEnabled": p.isLowPowerModeEnabled,
            "history (thermalStateDidChangeNotification)": (sys?.thermalHistory ?? []).map {
                ["date": $0.date, "state": $0.state] as [String: Any]
            },
        ]
        s.notes.append("iOS exposes only the coarse thermal state; actual temperatures (°C) are not available to apps.")
        return s
    }

    private static func disk(_ sys: SystemSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "URLResourceValues volume capacity keys + FileManager.attributesOfFileSystem",
                            framework: "Foundation",
                            docs: "https://developer.apple.com/documentation/foundation/urlresourcevalues/volumeavailablecapacityforimportantusage")
        var data: [String: Any] = [:]
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityForOpportunisticUsageKey,
            .volumeSupportsFileCloningKey, .volumeIsEncryptedKey, .volumeLocalizedFormatDescriptionKey,
        ]
        if let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys) {
            data["URLResourceValues"] = [
                "volumeName": v.volumeName ?? NSNull(),
                "volumeTotalCapacity": v.volumeTotalCapacity ?? NSNull(),
                "volumeAvailableCapacity": v.volumeAvailableCapacity ?? NSNull(),
                "volumeAvailableCapacityForImportantUsage": v.volumeAvailableCapacityForImportantUsage ?? NSNull(),
                "volumeAvailableCapacityForOpportunisticUsage": v.volumeAvailableCapacityForOpportunisticUsage ?? NSNull(),
                "volumeSupportsFileCloning": v.volumeSupportsFileCloning ?? NSNull(),
                "volumeIsEncrypted": v.volumeIsEncrypted ?? NSNull(),
                "volumeLocalizedFormatDescription": v.volumeLocalizedFormatDescription ?? NSNull(),
            ] as [String: Any]
        }
        if let a = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()) {
            data["FileManager.attributesOfFileSystem"] = [
                "systemSize": a[.systemSize] ?? NSNull(),
                "systemFreeSize": a[.systemFreeSize] ?? NSNull(),
                "systemNodes": a[.systemNodes] ?? NSNull(),
                "systemFreeNodes": a[.systemFreeNodes] ?? NSNull(),
            ]
        }
        data["unit"] = "bytes"
        s.data = data
        _ = sys
        return s
    }

    private static func memory(_ sys: SystemSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "ProcessInfo.physicalMemory + os_proc_available_memory() + Mach VM stats",
                            framework: "Foundation / libsystem",
                            docs: "https://developer.apple.com/documentation/os/os_proc_available_memory")
        var data: [String: Any] = [
            "ProcessInfo.physicalMemory": ProcessInfo.processInfo.physicalMemory,
            "os_proc_available_memory": UInt64(os_proc_available_memory()),
            "task_vm_info.phys_footprint": SystemSensorManager.readMemoryFootprint() ?? NSNull(),
            "unit": "bytes",
        ]
        if let vm = SystemSensorManager.readVMStatistics() {
            data["host_statistics64(HOST_VM_INFO64)"] = [
                "pageSize": vm.pageSize, "free": vm.free, "active": vm.active, "inactive": vm.inactive,
                "wired": vm.wired, "compressed": vm.compressed, "purgeable": vm.purgeable, "speculative": vm.speculative,
            ]
        }
        s.data = data
        _ = sys
        return s
    }

    private static func processor(_ sys: SystemSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "ProcessInfo (processorCount, activeProcessorCount, systemUptime…)",
                            framework: "Foundation",
                            docs: "https://developer.apple.com/documentation/foundation/processinfo")
        let p = ProcessInfo.processInfo
        let v = p.operatingSystemVersion
        var data: [String: Any] = [
            "processorCount": p.processorCount,
            "activeProcessorCount": p.activeProcessorCount,
            "systemUptime": p.systemUptime,
            "operatingSystemVersion": ["majorVersion": v.majorVersion, "minorVersion": v.minorVersion, "patchVersion": v.patchVersion],
            "operatingSystemVersionString": p.operatingSystemVersionString,
            "isMacCatalystApp": p.isMacCatalystApp,
            "isiOSAppOnMac": p.isiOSAppOnMac,
            "thermalState": SystemSensorManager.thermalName(p.thermalState),
            "isLowPowerModeEnabled": p.isLowPowerModeEnabled,
            "processIdentifier": p.processIdentifier,
            "hardwareModel (uname.machine)": SystemSensorManager.hardwareModelIdentifier(),
            "UIDevice.userInterfaceIdiom": SystemSensorManager.idiomName(UIDevice.current.userInterfaceIdiom),
        ]
        if #available(iOS 26.1, *) {
            data["isiOSAppOnVision"] = p.isiOSAppOnVision
        }
        if let sys {
            data["appCPUUsagePercent (thread_basic_info)"] = sys.appCPUUsage ?? NSNull()
            data["threadCount"] = sys.threadCount
            data["perCoreLoad (host_processor_info)"] = sys.perCoreLoad
        }
        s.data = data
        s.notes.append("CPU frequency, chip name and per-core type (P/E) are not exposed by public iOS APIs.")
        return s
    }

    // MARK: Connectivity / camera (owned by other packages; read-only here)

    private static func bluetooth(_ c: ConnectivitySensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "CBCentralManager.state + scanForPeripherals → CBPeripheral",
                            framework: "CoreBluetooth",
                            docs: "https://developer.apple.com/documentation/corebluetooth/cbcentralmanager")
        s.availability = ["CBManager.authorization": bluetoothAuthName(CBManager.authorization)]
        guard let c else { return s }
        s.data = [
            "state": c.bluetoothStateText,
            "stateRawValue": c.bluetoothState.rawValue,
            "isScanning": c.isScanning,
            "discoveredPeripherals": c.discoveredPeripherals.prefix(50).map { p in
                ["identifier": p.identifier.uuidString, "name": p.name ?? NSNull(), "state": p.state.rawValue] as [String: Any]
            },
            "connectedPeripheralCount": c.connectedPeripherals.count,
        ]
        s.notes.append("Classic Bluetooth devices and MAC addresses are not visible to apps; peripherals get per-app UUIDs.")
        return s
    }

    private static func network(_ c: ConnectivitySensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "NWPathMonitor → NWPath",
                            framework: "Network",
                            docs: "https://developer.apple.com/documentation/network/nwpath")
        guard let c else { return s }
        s.data = [
            "isConnected": c.isConnectedToNetwork,
            "networkType": c.networkType,
            "wifiSSID": c.wifiSSID,
            "wifiBSSID": c.wifiBSSID,
            "wifiSignalStrength": c.wifiSignalStrength,
            "cellularCarrier": c.cellularCarrier,
            "cellularRadioTechnology": c.cellularRadioTechnology,
        ]
        // Full live status from the Network Toolbox engine (NWPath, interfaces,
        // VPN heuristic, proxy, DNS servers, NEHotspotNetwork, CoreTelephony).
        s.data["live (NWPath · getifaddrs · NEHotspotNetwork · CTTelephonyNetworkInfo)"] = c.netStatus.snapshotJSON
        s.notes.append("Nearby Wi-Fi scan and cellular signal strength are not exposed to apps.")
        return s
    }

    private static func camera(_ cam: CameraSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "AVCaptureDevice.DiscoverySession → AVCaptureDevice",
                            framework: "AVFoundation",
                            docs: "https://developer.apple.com/documentation/avfoundation/avcapturedevice")
        s.availability = [
            "authorizationStatus(video)": avAuthName(AVCaptureDevice.authorizationStatus(for: .video)),
            "authorizationStatus(audio)": avAuthName(AVCaptureDevice.authorizationStatus(for: .audio)),
        ]
        let devices = cachedCaptureDevices()
        s.data["devices"] = devices.map(captureDeviceJSON)
        if let cam {
            s.data["audioSession"] = [
                "category": cam.audioSessionCategory,
                "sampleRate": cam.audioSampleRate,
                "inputNumberOfChannels": cam.audioInputChannels,
                "isInputAvailable": cam.isAudioInputAvailable,
            ] as [String: Any]
        }
        if devices.isEmpty { s.notes.append("No capture devices (simulator).") }
        return s
    }

    /// The built-in camera list never changes at runtime; discover it once instead
    /// of running a DiscoverySession on every 2 Hz inspector poll.
    private static var captureDevices: [AVCaptureDevice]?

    private static func cachedCaptureDevices() -> [AVCaptureDevice] {
        if let captureDevices { return captureDevices }
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
                          .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera,
                          .builtInTrueDepthCamera, .builtInLiDARDepthCamera],
            mediaType: .video, position: .unspecified)
        captureDevices = session.devices
        return session.devices
    }

    // MARK: Screen / proximity / torch

    private static func screenLight() -> SDKSnapshot {
        var s = SDKSnapshot(api: "UIScreen.brightness / currentEDRHeadroom",
                            framework: "UIKit",
                            docs: "https://developer.apple.com/documentation/uikit/uiscreen/brightness")
        let screen = UIScreen.main
        s.data = [
            "brightness": screen.brightness,
            "wantsSoftwareDimming": screen.wantsSoftwareDimming,
            "currentEDRHeadroom": screen.currentEDRHeadroom,
            "potentialEDRHeadroom": screen.potentialEDRHeadroom,
            "referenceDisplayModeStatus": referenceModeName(screen.referenceDisplayModeStatus),
            "maximumFramesPerSecond": screen.maximumFramesPerSecond,
            "calibratedLatency": screen.calibratedLatency,
            "scale": screen.scale,
            "nativeScale": screen.nativeScale,
            "bounds": rect(screen.bounds),
            "nativeBounds": rect(screen.nativeBounds),
        ]
        s.notes.append("iOS has no public ambient-light (lux) API; brightness reflects auto-brightness and the user's slider.")
        return s
    }

    private static func proximity(_ env: EnvironmentSensorManager?) -> SDKSnapshot {
        var s = SDKSnapshot(api: "UIDevice.proximityState",
                            framework: "UIKit",
                            docs: "https://developer.apple.com/documentation/uikit/uidevice/proximitystate")
        let dev = UIDevice.current
        s.availability = [
            "isProximityMonitoringEnabled": dev.isProximityMonitoringEnabled,
            "userInterfaceIdiom": SystemSensorManager.idiomName(dev.userInterfaceIdiom),
        ]
        s.data = ["proximityState": dev.proximityState]
        if !dev.isProximityMonitoringEnabled {
            s.notes.append("Proximity monitoring could not be enabled: this device has no proximity sensor (e.g. iPad, simulator).")
        }
        _ = env
        return s
    }

    private static func torch() -> SDKSnapshot {
        var s = SDKSnapshot(api: "AVCaptureDevice torch (torchLevel, torchMode, isTorchActive)",
                            framework: "AVFoundation",
                            docs: "https://developer.apple.com/documentation/avfoundation/avcapturedevice/torchlevel")
        guard let d = AVCaptureDevice.default(for: .video) else {
            s.notes.append("No video capture device (simulator).")
            return s
        }
        s.availability = [
            "hasTorch": d.hasTorch,
            "isTorchAvailable": d.isTorchAvailable,
            "isTorchModeSupported(.on)": d.isTorchModeSupported(.on),
            "isTorchModeSupported(.auto)": d.isTorchModeSupported(.auto),
        ]
        s.data = [
            "torchLevel": d.torchLevel,
            "torchMode": torchModeName(d.torchMode),
            "isTorchActive": d.isTorchActive,
            "maxAvailableTorchLevel": AVCaptureDevice.maxAvailableTorchLevel,
            "hasFlash": d.hasFlash,
            "isFlashAvailable": d.isFlashAvailable,
        ]
        return s
    }

    // MARK: - Encoders (real SDK property names)

    /// CMLogItem.timestamp is seconds since device boot; also expose the wall-clock date.
    private static func logItem(_ item: CMLogItem) -> [String: Any] {
        [
            "timestamp": item.timestamp,
            "timestampNote": "seconds since boot (CMLogItem)",
            "date": Date(timeIntervalSinceNow: item.timestamp - ProcessInfo.processInfo.systemUptime),
        ]
    }

    private static func vector(_ x: Double, _ y: Double, _ z: Double) -> [String: Any] {
        ["x": x, "y": y, "z": z]
    }

    private static func calibratedField(_ f: CMCalibratedMagneticField) -> [String: Any] {
        ["field": vector(f.field.x, f.field.y, f.field.z),
         "accuracy": MotionSensorManager.calibrationName(f.accuracy)]
    }

    private static func headingAccuracy(_ dm: CMDeviceMotion) -> Any {
        if #available(iOS 27.0, *) { return dm.headingAccuracy }
        return NSNull()
    }

    static func deviceMotionJSON(_ dm: CMDeviceMotion) -> [String: Any] {
        let a = dm.attitude
        let q = a.quaternion
        let m = a.rotationMatrix
        return logItem(dm).merging([
            "attitude": [
                "roll": a.roll, "pitch": a.pitch, "yaw": a.yaw,
                "quaternion": ["x": q.x, "y": q.y, "z": q.z, "w": q.w],
                "rotationMatrix": [
                    "m11": m.m11, "m12": m.m12, "m13": m.m13,
                    "m21": m.m21, "m22": m.m22, "m23": m.m23,
                    "m31": m.m31, "m32": m.m32, "m33": m.m33,
                ],
            ] as [String: Any],
            "rotationRate": vector(dm.rotationRate.x, dm.rotationRate.y, dm.rotationRate.z),
            "gravity": vector(dm.gravity.x, dm.gravity.y, dm.gravity.z),
            "userAcceleration": vector(dm.userAcceleration.x, dm.userAcceleration.y, dm.userAcceleration.z),
            "magneticField": calibratedField(dm.magneticField),
            "heading": dm.heading,
            "headingAccuracy": headingAccuracy(dm),
            "sensorLocation": MotionSensorManager.sensorLocationName(dm.sensorLocation),
        ]) { $1 }
    }

    private static func pedometerJSON(_ d: CMPedometerData) -> [String: Any] {
        [
            "startDate": d.startDate,
            "endDate": d.endDate,
            "numberOfSteps": d.numberOfSteps.intValue,
            "distance": d.distance?.doubleValue ?? NSNull(),
            "floorsAscended": d.floorsAscended?.intValue ?? NSNull(),
            "floorsDescended": d.floorsDescended?.intValue ?? NSNull(),
            "currentPace": d.currentPace?.doubleValue ?? NSNull(),
            "currentCadence": d.currentCadence?.doubleValue ?? NSNull(),
            "averageActivePace": d.averageActivePace?.doubleValue ?? NSNull(),
            "units": ["distance": "m", "pace": "s/m", "cadence": "steps/s"],
        ]
    }

    private static func activityJSON(_ a: CMMotionActivity) -> [String: Any] {
        logItem(a).merging([
            "startDate": a.startDate,
            "confidence": MotionSensorManager.confidenceName(a.confidence.rawValue),
            "stationary": a.stationary, "walking": a.walking, "running": a.running,
            "automotive": a.automotive, "cycling": a.cycling, "unknown": a.unknown,
        ]) { $1 }
    }

    private static func captureDeviceJSON(_ d: AVCaptureDevice) -> [String: Any] {
        let dims = CMVideoFormatDescriptionGetDimensions(d.activeFormat.formatDescription)
        return [
            "localizedName": d.localizedName,
            "uniqueID": d.uniqueID,
            "deviceType": d.deviceType.rawValue,
            "position": d.position == .front ? "front" : d.position == .back ? "back" : "unspecified",
            "hasFlash": d.hasFlash,
            "hasTorch": d.hasTorch,
            "minAvailableVideoZoomFactor": d.minAvailableVideoZoomFactor,
            "maxAvailableVideoZoomFactor": d.maxAvailableVideoZoomFactor,
            "lensAperture": d.lensAperture,
            "activeFormat": [
                "dimensions": ["width": dims.width, "height": dims.height],
                "videoFieldOfView": d.activeFormat.videoFieldOfView,
                "minISO": d.activeFormat.minISO,
                "maxISO": d.activeFormat.maxISO,
                "isVideoHDRSupported": d.activeFormat.isVideoHDRSupported,
            ] as [String: Any],
        ]
    }

    private static func rect(_ r: CGRect) -> [String: Any] {
        ["x": r.origin.x, "y": r.origin.y, "width": r.size.width, "height": r.size.height]
    }

    private static func authorizationName(_ s: CLAuthorizationStatus) -> String {
        switch s {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorizedAlways: return "authorizedAlways"
        case .authorizedWhenInUse: return "authorizedWhenInUse"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }

    private static func bluetoothAuthName(_ s: CBManagerAuthorization) -> String {
        switch s {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .allowedAlways: return "allowedAlways"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }

    private static func avAuthName(_ s: AVAuthorizationStatus) -> String {
        switch s {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }

    private static func torchModeName(_ m: AVCaptureDevice.TorchMode) -> String {
        switch m {
        case .off: return "off"
        case .on: return "on"
        case .auto: return "auto"
        @unknown default: return "unknown(\(m.rawValue))"
        }
    }

    private static func referenceModeName(_ s: UIScreen.ReferenceDisplayModeStatus) -> String {
        switch s {
        case .notSupported: return "notSupported"
        case .notEnabled: return "notEnabled"
        case .limited: return "limited"
        case .enabled: return "enabled"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }
}
