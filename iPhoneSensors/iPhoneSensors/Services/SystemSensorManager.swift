import Foundation
import UIKit
import AVFoundation
import Combine
import Darwin
import os

@MainActor
class SystemSensorManager: ObservableObject {
    @Published var batteryLevel: Float = 0
    @Published var batteryState: UIDevice.BatteryState = .unknown
    @Published var batteryStateKey: String = "battery.unknown"
    @Published var isBatteryMonitoringEnabled = false

    @Published var deviceName: String = ""
    @Published var deviceModel: String = ""
    @Published var deviceLocalizedModel: String = ""
    @Published var systemName: String = ""
    @Published var systemVersion: String = ""
    @Published var deviceUniqueId: String = ""
    @Published var deviceIdentifierForVendor: String = ""

    @Published var screenBounds: CGRect = .zero
    @Published var screenScale: CGFloat = 0
    @Published var screenNativeScale: CGFloat = 0
    @Published var screenBrightness: Double = 0
    @Published var isScreenCaptured = false

    @Published var isMultitaskingSupported = false
    @Published var thermalState: ProcessInfo.ThermalState = .nominal
    @Published var thermalStateKey: String = "thermal.nominal"
    @Published var processorCount: Int = 0
    @Published var activeProcessorCount: Int = 0
    @Published var physicalMemory: UInt64 = 0
    @Published var systemUptime: TimeInterval = 0
    @Published var isLowPowerModeEnabled = false

    @Published var totalDiskSpace: Int64 = 0
    @Published var freeDiskSpace: Int64 = 0
    @Published var usedDiskSpace: Int64 = 0

    @Published var isFrontCameraAvailable = false
    @Published var isRearCameraAvailable = false
    @Published var isFlashAvailable = false
    @Published var isCameraAccessAuthorized = false

    @Published var isNFCAvailable = false

    @Published var orientationKey: String = "orientation.unknown"
    @Published var isMultitaskGestureEnabled = true

    // MARK: - Extended SDK metrics (refreshed with the 2 s timer)

    /// os_proc_available_memory(): bytes this app may still allocate before hitting its jetsam limit.
    @Published var appAvailableMemory: UInt64 = 0
    /// task_info(TASK_VM_INFO).phys_footprint: this app's memory footprint (what Xcode's gauge shows).
    @Published var appMemoryFootprint: UInt64?
    /// host_statistics64(HOST_VM_INFO64) page counts × page size, in bytes.
    @Published var vmStatistics: VMStatistics?
    /// Sum of thread_basic_info.cpu_usage for this process, in percent (can exceed 100 on multi-core).
    @Published var appCPUUsage: Double?
    /// host_processor_info(PROCESSOR_CPU_LOAD_INFO) per-core busy fraction 0…1 since the previous sample.
    @Published var perCoreLoad: [Double] = []
    @Published var threadCount: Int = 0

    /// URLResourceValues volume capacities (bytes). nil when the key isn't reported.
    @Published var volumeAvailableCapacity: Int64?
    @Published var volumeAvailableForImportantUsage: Int64?
    @Published var volumeAvailableForOpportunisticUsage: Int64?
    @Published var volumeTotalCapacity: Int64?

    /// ProcessInfo.thermalStateDidChangeNotification transitions observed this session.
    @Published var thermalHistory: [ThermalTransition] = []

    struct VMStatistics: Equatable {
        var pageSize: UInt64
        var free: UInt64
        var active: UInt64
        var inactive: UInt64
        var wired: UInt64
        var compressed: UInt64
        var purgeable: UInt64
        var speculative: UInt64
        var used: UInt64 { active + inactive + wired + compressed }
    }

    struct ThermalTransition: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let state: String
    }

    private var previousCoreTicks: [[UInt32]] = []

    /// Stream of sensor samples for the logging pipeline.
    let samplePublisher = PassthroughSubject<SensorSample, Never>()

    private var timer: Timer?
    private var isStarted = false
    private var observers: [NSObjectProtocol] = []

    func startUpdates() {
        guard !isStarted else {
            appLog("[System] ⚠ Already started")
            return
        }
        isStarted = true
        appLog("[System] ── Starting System Sensors ──")

        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        isBatteryMonitoringEnabled = true
        batteryLevel = device.batteryLevel
        batteryState = device.batteryState
        batteryStateKey = batteryStateString(device.batteryState)

        deviceName = device.name
        deviceModel = device.model
        deviceLocalizedModel = device.localizedModel
        systemName = device.systemName
        systemVersion = device.systemVersion
        deviceIdentifierForVendor = device.identifierForVendor?.uuidString ?? "N/A"

        appLog("[System] Device metadata captured")
        appLog("[System] Model: \(deviceModel)")
        appLog("[System] System: \(systemName) \(systemVersion)")
        appLog("[System] Battery: \(batteryLevel * 100)% (\(batteryStateKey))")
        appLog("[System] Identifier for vendor captured")

        screenBounds = UIScreen.main.bounds
        screenScale = UIScreen.main.scale
        screenNativeScale = UIScreen.main.nativeScale
        screenBrightness = UIScreen.main.brightness

        appLog("[System] Screen: \(Int(screenBounds.width))x\(Int(screenBounds.height)) @\(screenScale)x")

        let processInfo = ProcessInfo.processInfo
        isMultitaskingSupported = true
        thermalState = processInfo.thermalState
        thermalStateKey = thermalStateString(processInfo.thermalState)
        processorCount = processInfo.processorCount
        activeProcessorCount = processInfo.activeProcessorCount
        physicalMemory = processInfo.physicalMemory
        systemUptime = processInfo.systemUptime
        isLowPowerModeEnabled = processInfo.isLowPowerModeEnabled

        appLog("[System] Processor: \(activeProcessorCount)/\(processorCount) cores")
        appLog("[System] Memory: \(ByteCountFormatter.string(fromByteCount: Int64(physicalMemory), countStyle: .memory))")
        appLog("[System] Thermal: \(thermalStateKey)")
        appLog("[System] Low Power Mode: \(isLowPowerModeEnabled)")
        appLog("[System] Uptime: \(String(format: "%.0f", systemUptime))s")

        updateDiskSpace()
        updateCameraInfo()
        updateOrientation()
        thermalHistory = [ThermalTransition(date: Date(), state: thermalStateLowercase(thermalState))]
        refreshExtendedMetrics()

        let obs1 = NotificationCenter.default.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                let level = UIDevice.current.batteryLevel
                self.batteryLevel = level
                self.samplePublisher.send(SensorSample(
                    sensorID: .battery,
                    payload: .battery(level: Double(level),
                                      state: self.batteryStateLowercase(UIDevice.current.batteryState))))
                appLog("[System] 🔋 Battery: \(level * 100)%")
            }
        }
        let obs2 = NotificationCenter.default.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                let state = UIDevice.current.batteryState
                self.batteryState = state
                self.batteryStateKey = self.batteryStateString(state)
                self.samplePublisher.send(SensorSample(
                    sensorID: .battery,
                    payload: .battery(level: Double(UIDevice.current.batteryLevel),
                                      state: self.batteryStateLowercase(state))))
                appLog("[System] 🔋 Battery state: \(self.batteryStateKey)")
            }
        }
        let obs3 = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.updateOrientation()
                self.samplePublisher.send(SensorSample(
                    sensorID: .orientation,
                    payload: .orientation(name: self.orientationLowercase(UIDevice.current.orientation))))
            }
        }
        let obs4 = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                let state = ProcessInfo.processInfo.thermalState
                self.thermalState = state
                self.thermalStateKey = self.thermalStateString(state)
                self.thermalHistory.append(ThermalTransition(date: Date(), state: self.thermalStateLowercase(state)))
                if self.thermalHistory.count > 50 { self.thermalHistory.removeFirst(self.thermalHistory.count - 50) }
                self.samplePublisher.send(SensorSample(
                    sensorID: .thermal,
                    payload: .thermal(state: self.thermalStateLowercase(state))))
                appLog("[System] 🌡️ Thermal state: \(self.thermalStateKey)")
            }
        }

        // Low Power Mode changes are pushed via NSProcessInfoPowerStateDidChange (iOS 9+);
        // previously only picked up by the 2 s poll.
        let obs5 = NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                self.isLowPowerModeEnabled = lowPower
                self.samplePublisher.send(SensorSample(
                    sensorID: .lowPower,
                    payload: .lowPower(enabled: lowPower)))
            }
        }

        observers = [obs1, obs2, obs3, obs4, obs5]

        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                let uptime = ProcessInfo.processInfo.systemUptime
                self.systemUptime = uptime
                self.screenBrightness = UIScreen.main.brightness
                let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                self.isLowPowerModeEnabled = lowPower
                self.updateDiskSpace()
                self.refreshExtendedMetrics()
                self.samplePublisher.send(SensorSample(
                    sensorID: .disk,
                    payload: .disk(total: self.totalDiskSpace, free: self.freeDiskSpace)))
                self.samplePublisher.send(SensorSample(
                    sensorID: .uptime,
                    payload: .uptime(seconds: uptime)))
                self.samplePublisher.send(SensorSample(
                    sensorID: .lowPower,
                    payload: .lowPower(enabled: lowPower)))
            }
        }

        appLog("[System] ✅ System sensors initialization complete")
    }

    func stopUpdates() {
        guard isStarted else { return }
        isStarted = false
        appLog("[System] ■ Stopping system sensors")
        timer?.invalidate()
        timer = nil
        UIDevice.current.isBatteryMonitoringEnabled = false
        isBatteryMonitoringEnabled = false
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    private func updateDiskSpace() {
        let paths = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)
        if let path = paths.last {
            if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path) {
                totalDiskSpace = (attrs[.systemSize] as? Int64) ?? 0
                freeDiskSpace = (attrs[.systemFreeSize] as? Int64) ?? 0
                usedDiskSpace = totalDiskSpace - freeDiskSpace
            }
        }
        // URL volume keys: "important usage" is what Settings › Storage reports as
        // available (includes purgeable space the system can reclaim).
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityForOpportunisticUsageKey,
        ]
        if let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys) {
            volumeTotalCapacity = values.volumeTotalCapacity.map(Int64.init)
            volumeAvailableCapacity = values.volumeAvailableCapacity.map(Int64.init)
            volumeAvailableForImportantUsage = values.volumeAvailableCapacityForImportantUsage
            volumeAvailableForOpportunisticUsage = values.volumeAvailableCapacityForOpportunisticUsage
        }
    }

    /// Memory / CPU metrics from Mach + libsystem (all public, sandbox-safe).
    func refreshExtendedMetrics() {
        appAvailableMemory = UInt64(os_proc_available_memory())
        appMemoryFootprint = Self.readMemoryFootprint()
        vmStatistics = Self.readVMStatistics()
        let cpu = Self.readAppCPU()
        appCPUUsage = cpu?.usage
        threadCount = cpu?.threads ?? 0
        if let ticks = Self.readCoreTicks() {
            if previousCoreTicks.count == ticks.count {
                perCoreLoad = zip(ticks, previousCoreTicks).map { now, prev in
                    // CPU_STATE_USER, SYSTEM, IDLE, NICE
                    let d = (0..<4).map { Double(now[$0] &- prev[$0]) }
                    let total = d.reduce(0, +)
                    return total > 0 ? (d[0] + d[1] + d[3]) / total : 0
                }
            }
            previousCoreTicks = ticks
        }
    }

    private func updateCameraInfo() {
        isFrontCameraAvailable = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil
        isRearCameraAvailable = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
        isFlashAvailable = AVCaptureDevice.default(for: .video)?.hasFlash ?? false
        appLog("[System] 📷 Front camera: \(isFrontCameraAvailable), Rear: \(isRearCameraAvailable), Flash: \(isFlashAvailable)")
    }

    private func updateOrientation() {
        switch UIDevice.current.orientation {
        case .portrait: orientationKey = "orientation.portrait"
        case .portraitUpsideDown: orientationKey = "orientation.portraitupsidedown"
        case .landscapeLeft: orientationKey = "orientation.landscapeleft"
        case .landscapeRight: orientationKey = "orientation.landscaperight"
        case .faceUp: orientationKey = "orientation.faceup"
        case .faceDown: orientationKey = "orientation.facedown"
        case .unknown: orientationKey = "orientation.unknown"
        @unknown default: orientationKey = "orientation.unknown"
        }
    }

    private func batteryStateString(_ state: UIDevice.BatteryState) -> String {
        switch state {
        case .unknown: return "battery.unknown"
        case .unplugged: return "battery.unplugged"
        case .charging: return "battery.charging"
        case .full: return "battery.full"
        @unknown default: return "battery.unknown"
        }
    }

    private func thermalStateString(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "thermal.nominal"
        case .fair: return "thermal.fair"
        case .serious: return "thermal.serious"
        case .critical: return "thermal.critical"
        @unknown default: return "thermal.unknown"
        }
    }

    private func batteryStateLowercase(_ state: UIDevice.BatteryState) -> String {
        switch state {
        case .unknown: return "unknown"
        case .unplugged: return "unplugged"
        case .charging: return "charging"
        case .full: return "full"
        @unknown default: return "unknown"
        }
    }

    private func thermalStateLowercase(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "nominal"
        }
    }

    private func orientationLowercase(_ orientation: UIDeviceOrientation) -> String {
        switch orientation {
        case .portrait: return "portrait"
        case .portraitUpsideDown: return "portraitUpsideDown"
        case .landscapeLeft: return "landscapeLeft"
        case .landscapeRight: return "landscapeRight"
        case .faceUp: return "faceUp"
        case .faceDown: return "faceDown"
        case .unknown: return "unknown"
        @unknown default: return "unknown"
        }
    }
}

// MARK: - Mach / libsystem readers (public APIs, sandbox-safe)

extension SystemSensorManager {
    /// task_info(TASK_VM_INFO).phys_footprint
    nonisolated static func readMemoryFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : nil
    }

    /// host_statistics64(HOST_VM_INFO64)
    nonisolated static func readVMStatistics() -> VMStatistics? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let page = UInt64(vm_kernel_page_size)
        return VMStatistics(
            pageSize: page,
            free: UInt64(stats.free_count) * page,
            active: UInt64(stats.active_count) * page,
            inactive: UInt64(stats.inactive_count) * page,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            purgeable: UInt64(stats.purgeable_count) * page,
            speculative: UInt64(stats.speculative_count) * page)
    }

    /// Sum of thread_basic_info.cpu_usage across this task's threads.
    nonisolated static func readAppCPU() -> (usage: Double, threads: Int)? {
        var threadList: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threadList, &threadCount) == KERN_SUCCESS,
              let threads = threadList else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(threadCount) * MemoryLayout<thread_t>.stride))
        }
        var total = 0.0
        for i in 0..<Int(threadCount) {
            var info = thread_basic_info()
            var infoCount = mach_msg_type_number_t(THREAD_INFO_MAX)
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
                    thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &infoCount)
                }
            }
            guard kr == KERN_SUCCESS else { continue }
            if info.flags & TH_FLAGS_IDLE == 0 {
                total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100
            }
        }
        return (total, Int(threadCount))
    }

    /// host_processor_info(PROCESSOR_CPU_LOAD_INFO): cumulative ticks per core
    /// [user, system, idle, nice].
    nonisolated static func readCoreTicks() -> [[UInt32]]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(cpuCount)).map { core in
            (0..<stride).map { UInt32(bitPattern: info[core * stride + $0]) }
        }
    }

    nonisolated static func thermalName(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }

    nonisolated static func batteryStateName(_ s: UIDevice.BatteryState) -> String {
        switch s {
        case .unknown: return "unknown"
        case .unplugged: return "unplugged"
        case .charging: return "charging"
        case .full: return "full"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }

    nonisolated static func idiomName(_ i: UIUserInterfaceIdiom) -> String {
        switch i {
        case .phone: return "phone"
        case .pad: return "pad"
        case .tv: return "tv"
        case .carPlay: return "carPlay"
        case .mac: return "mac"
        case .vision: return "vision"
        case .unspecified: return "unspecified"
        @unknown default: return "unknown(\(i.rawValue))"
        }
    }

    /// Hardware model identifier from uname(), e.g. "iPhone17,2" (simulator → "arm64").
    nonisolated static func hardwareModelIdentifier() -> String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var sys = utsname()
        uname(&sys)
        return withUnsafeBytes(of: &sys.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
