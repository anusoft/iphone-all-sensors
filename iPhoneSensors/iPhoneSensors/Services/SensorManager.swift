import Foundation
import Combine

@MainActor
class SensorManager: ObservableObject {
    let motionManager = MotionSensorManager()
    let locationManager = LocationSensorManager()
    let environmentManager = EnvironmentSensorManager()
    let systemManager = SystemSensorManager()
    let healthManager = HealthSensorManager()
    let connectivityManager = ConnectivitySensorManager()
    let cameraManager = CameraSensorManager()

    @Published var isStarted = false
    private lazy var demoFeed = DemoSensorFeed()
    @Published private(set) var isThrottled = false
    @Published var throttleReason = ""
    private var powerChanges: AnyCancellable?

    init() {
        // Low Power Mode and heat come and go while the app runs, so the slower rate has to follow them.
        powerChanges = systemManager.$thermalState.combineLatest(systemManager.$isLowPowerModeEnabled)
            .sink { [weak self] thermal, lowPower in
                guard let self, self.isStarted else { return }
                self.updateThrottleState(thermal: thermal, lowPower: lowPower)
            }
    }

    func startAllSensors() {
        guard !isStarted else {
            appLog("[SensorManager] Already started, skipping")
            return
        }
        appLog("[SensorManager] ▶ Starting all sensors...")
        isStarted = true

        motionManager.startUpdates()
        appLog("[SensorManager] ✓ Motion manager started")

        locationManager.startUpdates()
        appLog("[SensorManager] ✓ Location manager started")

        environmentManager.startUpdates()
        environmentManager.subscribeToMotionAltitude(motionManager)
        appLog("[SensorManager] ✓ Environment manager started")

        systemManager.startUpdates()
        appLog("[SensorManager] ✓ System manager started")

        healthManager.startUpdates()
        appLog("[SensorManager] ✓ Health manager started")

        connectivityManager.startUpdates()
        appLog("[SensorManager] ✓ Connectivity manager started")

        cameraManager.startUpdates()
        appLog("[SensorManager] ✓ Camera manager started")

        updateThrottleState(thermal: systemManager.thermalState, lowPower: systemManager.isLowPowerModeEnabled)
        if DemoSensorFeed.isEnabled { demoFeed.start(self) }
        appLog("[SensorManager] ✅ All sensors started")
    }

    func stopAllSensors() {
        appLog("[SensorManager] ■ Stopping all sensors...")
        isStarted = false
        if DemoSensorFeed.isEnabled { demoFeed.stop() }
        motionManager.stopUpdates()
        locationManager.stopUpdates()
        environmentManager.stopUpdates()
        systemManager.stopUpdates()
        healthManager.stopUpdates()
        connectivityManager.stopUpdates()
        cameraManager.stopUpdates()
        appLog("[SensorManager] ✅ All sensors stopped")
    }

    /// Motion sensors run at 2 Hz instead of 10 Hz while the device is hot or saving power.
    /// A recording goes on at that rate: dropping its samples would lose data without a word.
    func updateThrottleState(thermal: ProcessInfo.ThermalState, lowPower: Bool) {
        let hot = thermal == .critical || thermal == .serious
        let reason = hot ? "power.thermalThrottling" : lowPower ? "power.lowPowerMode" : ""
        guard reason != throttleReason else { return }
        throttleReason = reason
        let slow = !reason.isEmpty
        guard slow != isThrottled else { return }
        isThrottled = slow
        motionManager.setThrottle(slow)
        appLog("[SensorManager] Motion rate \(slow ? "lowered: \(reason)" : "back to normal")")
    }

    // MARK: - Live value accessor (used by App Intents / Shortcuts)

    /// A formatted, human-readable snapshot of a single sensor's *current* live
    /// reading. Returns `nil` when the value isn't meaningfully available yet
    /// (e.g. location permission not granted, or no fix), so callers can report
    /// an honest "unavailable" instead of fabricating a number.
    func currentValue(for sensor: SensorType) -> String? {
        switch sensor {
        case .accelerometer:
            let m = (motionManager.accX * motionManager.accX
                     + motionManager.accY * motionManager.accY
                     + motionManager.accZ * motionManager.accZ).squareRoot()
            return String(format: "%.2f G", m)
        case .gyroscope:
            let m = (motionManager.gyroX * motionManager.gyroX
                     + motionManager.gyroY * motionManager.gyroY
                     + motionManager.gyroZ * motionManager.gyroZ).squareRoot()
            return String(format: "%.3f rad/s", m)
        case .magnetometer:
            let m = (motionManager.magX * motionManager.magX
                     + motionManager.magY * motionManager.magY
                     + motionManager.magZ * motionManager.magZ).squareRoot()
            return String(format: "%.1f µT", m)
        case .gps:
            guard locationManager.isAuthorized,
                  locationManager.latitude != 0 || locationManager.longitude != 0 else { return nil }
            return String(format: "%.5f, %.5f", locationManager.latitude, locationManager.longitude)
        case .compass:
            guard locationManager.isAuthorized, locationManager.headingValid else { return nil }
            return String(format: "%.0f°", locationManager.bestHeading)
        case .barometer:
            guard environmentManager.isAltimeterAvailable, environmentManager.pressure != 0 else { return nil }
            return String(format: "%.2f kPa", environmentManager.pressure)
        case .battery:
            guard systemManager.isBatteryMonitoringEnabled, systemManager.batteryLevel >= 0 else { return nil }
            return "\(Int((systemManager.batteryLevel * 100).rounded()))%"
        }
    }
}
