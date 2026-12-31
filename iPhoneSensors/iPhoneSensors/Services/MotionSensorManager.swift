import Foundation
import CoreMotion
import Combine
import UserNotifications

@MainActor
class MotionSensorManager: ObservableObject {
    private let motionManager = CMMotionManager()
    private let pedometer = CMPedometer()
    private let altimeter = CMAltimeter()
    private let activityManager = CMMotionActivityManager()

    // MARK: - Published Properties
    @Published var accX: Double = 0
    @Published var accY: Double = 0
    @Published var accZ: Double = 0
    @Published var gyroX: Double = 0
    @Published var gyroY: Double = 0
    @Published var gyroZ: Double = 0
    @Published var magX: Double = 0
    @Published var magY: Double = 0
    @Published var magZ: Double = 0
    @Published var roll: Double = 0
    @Published var pitch: Double = 0
    @Published var yaw: Double = 0
    @Published var gravX: Double = 0
    @Published var gravY: Double = 0
    @Published var gravZ: Double = 0
    @Published var userAccX: Double = 0
    @Published var userAccY: Double = 0
    @Published var userAccZ: Double = 0
    @Published var rotX: Double = 0
    @Published var rotY: Double = 0
    @Published var rotZ: Double = 0
    @Published var calMagX: Double = 0
    @Published var calMagY: Double = 0
    @Published var calMagZ: Double = 0
    @Published var calMagAccuracy: String = "magaccuracy.unknown"
    @Published var quatW: Double = 1
    @Published var quatX: Double = 0
    @Published var quatY: Double = 0
    @Published var quatZ: Double = 0
    @Published var rotMat: [[Double]] = [[1,0,0],[0,1,0],[0,0,1]]

    @Published var steps: Int = 0
    @Published var distance: Double = 0
    @Published var floorsAscended: Int = 0
    @Published var floorsDescended: Int = 0
    @Published var pace: Double = 0
    @Published var cadence: Double = 0
    @Published var relativeAltitude: Double = 0
    @Published var pressure: Double = 0
    @Published var activityState: String = "activity.unknown"
    @Published var isWalking = false
    @Published var isRunning = false
    @Published var isCycling = false
    @Published var isAutomotive = false
    @Published var isStationary = false

    @Published var isAccelerometerAvailable = false
    @Published var isGyroscopeAvailable = false
    @Published var isMagnetometerAvailable = false
    @Published var isDeviceMotionAvailable = false
    @Published var isPedometerAvailable = false
    @Published var isAltimeterAvailable = false
    @Published var isActivityAvailable = false

    // MARK: - Latest raw SDK objects (read by SDKSnapshot / JSON inspector)
    // Plain stored properties (not @Published) so retaining them adds no extra
    // SwiftUI invalidation; the inspector polls them on its own timer.
    private(set) var lastAccelerometerData: CMAccelerometerData?
    private(set) var lastGyroData: CMGyroData?
    private(set) var magneticHistory = MagneticHistory<CMMagnetometerData>()
    private(set) var motionHistory = MagneticHistory<CMDeviceMotion>()
    private var magneticArrival: TimeInterval?
    var magneticTiming: MagneticTiming { MagneticTiming(magneticHistory, received: magneticArrival) }

    private(set) var lastMagnetometerData: CMMagnetometerData?
    private(set) var lastDeviceMotion: CMDeviceMotion?
    private(set) var lastAltitudeData: CMAltitudeData?
    private(set) var lastAbsoluteAltitudeData: CMAbsoluteAltitudeData?
    private(set) var lastPedometerData: CMPedometerData?
    private(set) var lastPedometerEvent: CMPedometerEvent?
    private(set) var todayPedometerData: CMPedometerData?
    private(set) var lastActivity: CMMotionActivity?
    /// Last error per SDK API, e.g. ["CMAltimeter.absolute": "..."]. Published so
    /// detail pages can show failures instead of waiting forever.
    @Published private(set) var lastErrors: [String: String] = [:]

    // MARK: - Attitude reference frame (CMAttitudeReferenceFrame)
    /// Default stays xMagneticNorthZVertical: Show-Off views rely on its yaw semantics.
    @Published private(set) var referenceFrame: CMAttitudeReferenceFrame = .xMagneticNorthZVertical
    @Published private(set) var availableReferenceFrames: CMAttitudeReferenceFrame = []
    /// Shown on the Device Motion page when a selected frame fails / is unavailable.
    @Published var referenceFrameError: String?
    nonisolated static let defaultReferenceFrame: CMAttitudeReferenceFrame = .xMagneticNorthZVertical
    /// CMDeviceMotion.heading (degrees, iOS 11+). Negative for arbitrary frames.
    @Published var deviceMotionHeading: Double = -1
    /// CMDeviceMotion.headingAccuracy (degrees, iOS 27+). nil when the OS doesn't provide it.
    @Published var deviceMotionHeadingAccuracy: Double?
    /// CMDeviceMotion.sensorLocation (iOS 14+).
    @Published var deviceMotionSensorLocation: String = "default"

    // MARK: - CMAltimeter absolute altitude (iOS 15+)
    @Published var isAbsoluteAltitudeAvailable = false
    @Published var absoluteAltitude: Double?
    @Published var absoluteAltitudeAccuracy: Double?
    @Published var absoluteAltitudePrecision: Double?

    // MARK: - CMPedometer extras
    /// CMPedometerData.currentPace / currentCadence / averageActivePace; nil when not reported.
    @Published var currentPace: Double?
    @Published var currentCadence: Double?
    @Published var averageActivePace: Double?
    @Published var pedometerSessionStart: Date?
    @Published var lastPedometerEventType: String?
    @Published var lastPedometerEventDate: Date?
    @Published var todaySteps: Int?
    @Published var todayDistance: Double?
    @Published var todayFloorsAscended: Int?
    @Published var todayFloorsDescended: Int?

    // MARK: - CMMotionActivity extras
    /// CMMotionActivity.confidence raw value (0 low, 1 medium, 2 high); -1 before first update.
    @Published var activityConfidence: Int = -1
    @Published var activityStartDate: Date?
    @Published var activityHistory: [ActivitySegment] = []
    @Published var activityHistoryError: String?
    @Published var isLoadingActivityHistory = false

    struct ActivitySegment: Identifiable, Hashable {
        let id = UUID()
        let startDate: Date
        let types: [String]          // "walking", "running", ...
        let confidence: Int          // CMMotionActivityConfidence.rawValue
    }

    /// AirPods / Beats head-tracking (CMHeadphoneMotionManager). Started on demand.
    // Lazy: creating CMHeadphoneMotionManager can trigger the Motion & Fitness
    // prompt, so only build it when the Device Motion page / inspector needs it.
    private var headphonesStorage: HeadphoneMotionService?
    var headphones: HeadphoneMotionService {
        if let existing = headphonesStorage { return existing }
        let created = HeadphoneMotionService()
        headphonesStorage = created
        return created
    }

    /// Stream of sensor samples for the logging pipeline.
    let samplePublisher = PassthroughSubject<SensorSample, Never>()

    // Seismometer
    @Published var isSeismometerEnabled = false
    @Published var seismometerThreshold: Double = 1.5
    @Published var seismometerAlarmHistory: [SeismometerAlarm] = []
    private var lastAlarmTime: Date = .distantPast

    // Barometer Session Tracking
    @Published var isBarometerTracking = false
    @Published var barometerBaseline: Double = 0
    @Published var barometerMaxDelta: Double = 0
    @Published var barometerElevationChange: Double = 0
    @Published var barometerTrend: String = "stable"
    @Published var barometerWeatherPrediction: String = ""
    private var barometerTrackingStartTime: Date?
    private var barometerSessionValues: [Double] = []

    struct SeismometerAlarm: Identifiable, Codable {
        let id = UUID()
        let timestamp: Date
        let magnitude: Double
        let axis: String
    }

    private var isStarted = false
    /// Shared CMMotionManager update interval: 0.1 s normally, 0.5 s when throttled.
    /// (Previously each start function re-set 0.1 s, silently undoing the throttle.)
    private var updateInterval: TimeInterval = 0.1
    private var controllerClients = Set<UUID>()
    private var lastMotionPublication: TimeInterval?
    var controllerInterval: TimeInterval {
        controllerClients.isEmpty || updateInterval > 0.1 ? updateInterval : 1.0 / 60
    }

    // The cockpit consumes the latest sample on its display link. Keep the
    // published fields, history and recorder on their normal schedule.
    func setControllerActive(_ active: Bool, id: UUID) {
        let previous = controllerInterval
        if active { controllerClients.insert(id) } else { controllerClients.remove(id) }
        guard previous != controllerInterval else { return }
        motionManager.deviceMotionUpdateInterval = controllerInterval
    }

    private var accUpdateCount = 0
    private var gyroUpdateCount = 0
    private var dmUpdateCount = 0

    func startUpdates() {
        guard !isStarted else {
            appLog("[Motion] ⚠ Already started")
            return
        }
        isStarted = true
        appLog("[Motion] ═══════════════════════════════════")
        appLog("[Motion] STARTING MOTION SENSORS")
        appLog("[Motion] ═══════════════════════════════════")

        // Check availability
        isAccelerometerAvailable = motionManager.isAccelerometerAvailable
        isGyroscopeAvailable = motionManager.isGyroAvailable
        isMagnetometerAvailable = motionManager.isMagnetometerAvailable
        isDeviceMotionAvailable = motionManager.isDeviceMotionAvailable

        appLog("[Motion] Device capabilities:")
        appLog("[Motion]   Accelerometer: \(isAccelerometerAvailable ? "✅" : "❌")")
        appLog("[Motion]   Gyroscope: \(isGyroscopeAvailable ? "✅" : "❌")")
        appLog("[Motion]   Magnetometer: \(isMagnetometerAvailable ? "✅" : "❌")")
        appLog("[Motion]   DeviceMotion: \(isDeviceMotionAvailable ? "✅" : "❌")")

        startAccelerometer()
        startGyroscope()
        startMagnetometer()
        startDeviceMotion()
        startPedometer()
        startAltimeter()
        startActivity()

        appLog("[Motion] ═══════════════════════════════════")
        appLog("[Motion] ALL MOTION SENSORS INITIALIZED")
        appLog("[Motion] ═══════════════════════════════════")
    }

    private func startAccelerometer() {
        guard isAccelerometerAvailable else {
            appLog("[Motion] ❌ Accelerometer not available")
            return
        }
        motionManager.accelerometerUpdateInterval = updateInterval
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, error in
            guard let self = self else { return }
            if let error = error {
                appLog("[Motion] ❌ Accelerometer error: \(error.localizedDescription)")
                return
            }
            guard let data = data else {
                appLog("[Motion] ⚠ Accelerometer: nil data")
                return
            }
            self.accUpdateCount += 1
            self.lastAccelerometerData = data
            self.accX = data.acceleration.x
            self.accY = data.acceleration.y
            self.accZ = data.acceleration.z
            self.samplePublisher.send(SensorSample(
                sensorID: .accelerometer,
                payload: .acceleration(x: data.acceleration.x, y: data.acceleration.y, z: data.acceleration.z)))
            self.checkSeismometer()
            if self.accUpdateCount <= 3 || self.accUpdateCount % 100 == 0 {
                appLog("[Motion] 📊 Acc[\(self.accUpdateCount)]: x=\(String(format: "%.3f", data.acceleration.x)) y=\(String(format: "%.3f", data.acceleration.y)) z=\(String(format: "%.3f", data.acceleration.z))")
            }
        }
        appLog("[Motion] ✓ Accelerometer started (interval: 0.1s)")
    }

    private func checkSeismometer() {
        guard isSeismometerEnabled else { return }
        let mag = sqrt(accX * accX + accY * accY + accZ * accZ)
        guard mag >= seismometerThreshold else { return }
        // Debounce: minimum 2 seconds between alarms
        guard Date().timeIntervalSince(lastAlarmTime) >= 2.0 else { return }
        lastAlarmTime = Date()
        let axis: String
        if abs(accX) >= abs(accY) && abs(accX) >= abs(accZ) { axis = "X" }
        else if abs(accY) >= abs(accX) && abs(accY) >= abs(accZ) { axis = "Y" }
        else { axis = "Z" }
        let alarm = SeismometerAlarm(timestamp: Date(), magnitude: mag, axis: axis)
        seismometerAlarmHistory.append(alarm)
        // Keep only last 50 alarms
        if seismometerAlarmHistory.count > 50 {
            seismometerAlarmHistory.removeFirst(seismometerAlarmHistory.count - 50)
        }
        // Send local notification
        let content = UNMutableNotificationContent()
        let language = UserDefaults.standard.string(forKey: "appLanguage").flatMap(AppLanguage.init(rawValue:)) ?? .english
        content.title = Translations.get("seismometer.notificationTitle", language: language)
        content.body = String(format: Translations.get("seismometer.notificationBody", language: language), mag, axis)
        content.sound = .default
        let request = UNNotificationRequest(identifier: alarm.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
        appLog("[Motion] 🚨 Seismometer alarm: \(String(format: "%.3f", mag))G on \(axis) axis")
    }

    func startBarometerTracking() {
        isBarometerTracking = true
        barometerBaseline = pressure
        barometerMaxDelta = 0
        barometerElevationChange = 0
        barometerTrend = "stable"
        barometerWeatherPrediction = ""
        barometerTrackingStartTime = Date()
        barometerSessionValues = [pressure]
        appLog("[Motion] 📊 Barometer tracking started. Baseline: \(String(format: "%.2f", pressure)) kPa")
    }

    func stopBarometerTracking() {
        isBarometerTracking = false
        barometerTrackingStartTime = nil
        barometerSessionValues = []
        appLog("[Motion] 📊 Barometer tracking stopped")
    }

    private func updateBarometerTracking() {
        guard isBarometerTracking else { return }
        let delta = pressure - barometerBaseline
        barometerMaxDelta = max(barometerMaxDelta, abs(delta))
        // Elevation formula: h = 44330 * (1 - (P/P0)^(1/5.255))
        barometerElevationChange = 44330 * (1 - pow(pressure / barometerBaseline, 1.0 / 5.255))
        barometerSessionValues.append(pressure)
        // Trend analysis (last 10 values, min 5 min)
        if barometerSessionValues.count >= 10 {
            let recent = Array(barometerSessionValues.suffix(10))
            let first = recent.first ?? pressure
            let last = recent.last ?? pressure
            let diff = last - first
            if diff > 0.1 {
                barometerTrend = "rising"
                barometerWeatherPrediction = "barometer.weather.improving"
            } else if diff < -0.1 {
                barometerTrend = "falling"
                barometerWeatherPrediction = "barometer.weather.storm"
            } else {
                barometerTrend = "stable"
                barometerWeatherPrediction = "barometer.weather.stable"
            }
        }
    }

    private func startGyroscope() {
        guard isGyroscopeAvailable else {
            appLog("[Motion] ❌ Gyroscope not available")
            return
        }
        motionManager.gyroUpdateInterval = updateInterval
        motionManager.startGyroUpdates(to: .main) { [weak self] data, error in
            guard let self = self else { return }
            if let error = error {
                appLog("[Motion] ❌ Gyroscope error: \(error.localizedDescription)")
                return
            }
            guard let data = data else { return }
            self.gyroUpdateCount += 1
            self.lastGyroData = data
            self.gyroX = data.rotationRate.x
            self.gyroY = data.rotationRate.y
            self.gyroZ = data.rotationRate.z
            self.samplePublisher.send(SensorSample(
                sensorID: .gyroscope,
                payload: .rotationRate(x: data.rotationRate.x, y: data.rotationRate.y, z: data.rotationRate.z)))
            if self.gyroUpdateCount <= 3 || self.gyroUpdateCount % 100 == 0 {
                appLog("[Motion] 📊 Gyro[\(self.gyroUpdateCount)]: x=\(String(format: "%.3f", data.rotationRate.x)) y=\(String(format: "%.3f", data.rotationRate.y)) z=\(String(format: "%.3f", data.rotationRate.z))")
            }
        }
        appLog("[Motion] ✓ Gyroscope started")
    }

    private func startMagnetometer() {
        guard isMagnetometerAvailable else {
            appLog("[Motion] ❌ Magnetometer not available")
            return
        }
        motionManager.magnetometerUpdateInterval = updateInterval
        motionManager.startMagnetometerUpdates(to: .main) { [weak self] data, error in
            if let error = error {
                appLog("[Motion] ❌ Magnetometer error: \(error.localizedDescription)")
                return
            }
            guard let data = data else { return }
            guard data.timestamp > (self?.magneticHistory.samples.last?.time ?? -.infinity) else { return }
            self?.magneticArrival = ProcessInfo.processInfo.systemUptime
            self?.magneticHistory.append(data, at: data.timestamp)
            self?.lastMagnetometerData = data
            self?.magX = data.magneticField.x
            self?.magY = data.magneticField.y
            self?.magZ = data.magneticField.z
            self?.samplePublisher.send(SensorSample(
                sensorID: .magnetometer,
                payload: .magneticField(x: data.magneticField.x, y: data.magneticField.y, z: data.magneticField.z, accuracy: 0)))
        }
        appLog("[Motion] ✓ Magnetometer started")
    }

    private func startDeviceMotion() {
        guard isDeviceMotionAvailable else {
            appLog("[Motion] ❌ DeviceMotion not available")
            return
        }
        motionManager.deviceMotionUpdateInterval = controllerInterval
        let available = CMMotionManager.availableAttitudeReferenceFrames()
        availableReferenceFrames = available
        if !available.contains(referenceFrame) {
            // Fall back to the best frame this hardware supports.
            if available.contains(.xMagneticNorthZVertical) { referenceFrame = .xMagneticNorthZVertical }
            else if available.contains(.xArbitraryCorrectedZVertical) { referenceFrame = .xArbitraryCorrectedZVertical }
            else { referenceFrame = .xArbitraryZVertical }
        }
        motionManager.startDeviceMotionUpdates(using: referenceFrame, to: .main) { [weak self] data, error in
            guard let self = self else { return }
            if let error = error {
                self.lastErrors["CMMotionManager.deviceMotion"] = error.localizedDescription
                appLog("[Motion] ❌ DeviceMotion error: \(error.localizedDescription)")
                // A non-default frame (e.g. xTrueNorthZVertical without Location
                // permission) can fail; don't leave device motion frozen app-wide.
                if self.referenceFrame != Self.defaultReferenceFrame {
                    let failed = Self.referenceFrameName(self.referenceFrame)
                    self.referenceFrameError = L("\(failed) failed: \(error.localizedDescription). Reverted to \(Self.referenceFrameName(Self.defaultReferenceFrame)).")
                    DispatchQueue.main.async { [weak self] in self?.resetReferenceFrame() }
                }
                return
            }
            guard let data = data else {
                appLog("[Motion] ⚠ DeviceMotion: nil data")
                return
            }
            self.lastDeviceMotion = data
            if self.controllerInterval < self.updateInterval, let previous = self.lastMotionPublication,
               data.timestamp >= previous, data.timestamp - previous < self.updateInterval - 0.001 { return }
            self.lastMotionPublication = data.timestamp
            self.dmUpdateCount += 1
            self.motionHistory.append(data, at: data.timestamp)
            self.deviceMotionHeading = data.heading
            if #available(iOS 27.0, *) {
                self.deviceMotionHeadingAccuracy = data.headingAccuracy
            }
            self.deviceMotionSensorLocation = Self.sensorLocationName(data.sensorLocation)
            self.roll = data.attitude.roll
            self.pitch = data.attitude.pitch
            self.yaw = data.attitude.yaw
            self.gravX = data.gravity.x
            self.gravY = data.gravity.y
            self.gravZ = data.gravity.z
            self.userAccX = data.userAcceleration.x
            self.userAccY = data.userAcceleration.y
            self.userAccZ = data.userAcceleration.z
            self.rotX = data.rotationRate.x
            self.rotY = data.rotationRate.y
            self.rotZ = data.rotationRate.z
            self.calMagX = data.magneticField.field.x
            self.calMagY = data.magneticField.field.y
            self.calMagZ = data.magneticField.field.z
            self.calMagAccuracy = self.calibrationAccuracy(data.magneticField.accuracy)
            self.quatW = data.attitude.quaternion.w
            self.quatX = data.attitude.quaternion.x
            self.quatY = data.attitude.quaternion.y
            self.quatZ = data.attitude.quaternion.z
            let m = data.attitude.rotationMatrix
            self.rotMat = [[m.m11, m.m12, m.m13],[m.m21, m.m22, m.m23],[m.m31, m.m32, m.m33]]
            self.samplePublisher.send(SensorSample(
                sensorID: .deviceMotion,
                payload: .deviceMotion(DeviceMotionPayload(
                    roll: data.attitude.roll, pitch: data.attitude.pitch, yaw: data.attitude.yaw,
                    gravityX: data.gravity.x, gravityY: data.gravity.y, gravityZ: data.gravity.z,
                    userAccX: data.userAcceleration.x, userAccY: data.userAcceleration.y, userAccZ: data.userAcceleration.z,
                    rotationX: data.rotationRate.x, rotationY: data.rotationRate.y, rotationZ: data.rotationRate.z,
                    quatW: data.attitude.quaternion.w, quatX: data.attitude.quaternion.x,
                    quatY: data.attitude.quaternion.y, quatZ: data.attitude.quaternion.z,
                    calMagX: data.magneticField.field.x, calMagY: data.magneticField.field.y, calMagZ: data.magneticField.field.z,
                    calMagAccuracy: Int(data.magneticField.accuracy.rawValue)))))
            if self.dmUpdateCount <= 3 || self.dmUpdateCount % 100 == 0 {
                appLog("[Motion] 📊 DM[\(self.dmUpdateCount)]: roll=\(String(format: "%.2f", data.attitude.roll)) pitch=\(String(format: "%.2f", data.attitude.pitch)) yaw=\(String(format: "%.2f", data.attitude.yaw))")
            }
        }
        appLog("[Motion] ✓ DeviceMotion started")
    }

    private func startPedometer() {
        guard CMPedometer.isStepCountingAvailable() else {
            appLog("[Motion] ❌ Pedometer not available")
            return
        }
        isPedometerAvailable = true
        let sessionStart = Date()
        pedometerSessionStart = sessionStart
        pedometer.startUpdates(from: sessionStart) { [weak self] data, error in
            if let error = error {
                let message = error.localizedDescription, missing = Self.isNotAvailable(error)
                Task { @MainActor [weak self] in
                    self?.lastErrors["CMPedometer.updates"] = message
                    if missing { self?.isPedometerAvailable = false }
                }
                appLog("[Motion] ❌ Pedometer error: \(message)")
                return
            }
            guard let data = data else { return }
            Task { @MainActor [weak self] in
                self?.lastPedometerData = data
                self?.currentPace = data.currentPace?.doubleValue
                self?.currentCadence = data.currentCadence?.doubleValue
                self?.averageActivePace = data.averageActivePace?.doubleValue
                self?.steps = data.numberOfSteps.intValue
                self?.distance = data.distance?.doubleValue ?? 0
                self?.floorsAscended = data.floorsAscended?.intValue ?? 0
                self?.floorsDescended = data.floorsDescended?.intValue ?? 0
                self?.pace = data.currentPace?.doubleValue ?? 0
                self?.cadence = data.currentCadence?.doubleValue ?? 0
                self?.samplePublisher.send(SensorSample(
                    sensorID: .pedometer,
                    payload: .pedometer(PedometerPayload(
                        steps: data.numberOfSteps.intValue,
                        distance: data.distance?.doubleValue ?? 0,
                        floorsAscended: data.floorsAscended?.intValue ?? 0,
                        floorsDescended: data.floorsDescended?.intValue ?? 0,
                        pace: data.currentPace?.doubleValue,
                        cadence: data.currentCadence?.doubleValue))))
                appLog("[Motion] 🚶 Steps: \(data.numberOfSteps.intValue)")
            }
        }
        if CMPedometer.isPedometerEventTrackingAvailable() {
            pedometer.startEventUpdates { [weak self] event, error in
                let message = error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let message {
                        self.lastErrors["CMPedometer.events"] = message
                        return
                    }
                    guard let event else { return }
                    self.lastPedometerEvent = event
                    self.lastPedometerEventDate = event.date
                    self.lastPedometerEventType = Self.pedometerEventName(event.type)
                }
            }
        }
        refreshTodayPedometer()
        appLog("[Motion] ✓ Pedometer started")
    }

    /// Some iPads report that they can count steps and then answer every request
    /// with "not available".
    nonisolated static func isNotAvailable(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == CMErrorDomain && error.code == Int(CMErrorNotAvailable.rawValue)
    }

    /// CMPedometer.queryPedometerData(from:to:) for today since local midnight.
    func refreshTodayPedometer() {
        guard CMPedometer.isStepCountingAvailable() else { return }
        let start = Calendar.current.startOfDay(for: Date())
        pedometer.queryPedometerData(from: start, to: Date()) { [weak self] data, error in
            let message = error?.localizedDescription, missing = error.map(Self.isNotAvailable) ?? false
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let message {
                    self.lastErrors["CMPedometer.query"] = message
                    if missing { self.isPedometerAvailable = false }
                    return
                }
                guard let data else { return }
                self.todayPedometerData = data
                self.todaySteps = data.numberOfSteps.intValue
                self.todayDistance = data.distance?.doubleValue
                self.todayFloorsAscended = data.floorsAscended?.intValue
                self.todayFloorsDescended = data.floorsDescended?.intValue
            }
        }
    }

    private func startAltimeter() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else {
            appLog("[Motion] ❌ Altimeter not available")
            return
        }
        isAltimeterAvailable = true
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, error in
            if let error = error {
                appLog("[Motion] ❌ Altimeter error: \(error.localizedDescription)")
                return
            }
            guard let data = data else { return }
            self?.lastAltitudeData = data
            self?.relativeAltitude = data.relativeAltitude.doubleValue
            self?.pressure = data.pressure.doubleValue
            self?.samplePublisher.send(SensorSample(
                sensorID: .altimeter,
                payload: .altitude(relative: data.relativeAltitude.doubleValue, pressure: data.pressure.doubleValue)))
            self?.updateBarometerTracking()
        }
        appLog("[Motion] ✓ Altimeter started")
        startAbsoluteAltitude()
    }

    /// CMAltimeter.startAbsoluteAltitudeUpdates (iOS 15+) on the same CMAltimeter instance.
    private func startAbsoluteAltitude() {
        guard CMAltimeter.isAbsoluteAltitudeAvailable() else {
            isAbsoluteAltitudeAvailable = false
            appLog("[Motion] ❌ Absolute altitude not available")
            return
        }
        isAbsoluteAltitudeAvailable = true
        altimeter.startAbsoluteAltitudeUpdates(to: .main) { [weak self] data, error in
            guard let self else { return }
            if let error {
                self.lastErrors["CMAltimeter.absolute"] = error.localizedDescription
                return
            }
            guard let data else { return }
            self.lastAbsoluteAltitudeData = data
            self.absoluteAltitude = data.altitude
            self.absoluteAltitudeAccuracy = data.accuracy
            self.absoluteAltitudePrecision = data.precision
        }
        appLog("[Motion] ✓ Absolute altitude started")
    }

    private func startActivity() {
        guard CMMotionActivityManager.isActivityAvailable() else {
            appLog("[Motion] ❌ Activity not available")
            return
        }
        isActivityAvailable = true
        activityManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let activity = activity else { return }
            self?.lastActivity = activity
            self?.activityConfidence = activity.confidence.rawValue
            self?.activityStartDate = activity.startDate
            self?.activityState = activity.activityTypes
            self?.isWalking = activity.walking
            self?.isRunning = activity.running
            self?.isCycling = activity.cycling
            self?.isAutomotive = activity.automotive
            self?.isStationary = activity.stationary
            let stateString: String = {
                if activity.walking { return "walking" }
                if activity.running { return "running" }
                if activity.cycling { return "cycling" }
                if activity.automotive { return "automotive" }
                if activity.stationary { return "stationary" }
                return "unknown"
            }()
            self?.samplePublisher.send(SensorSample(
                sensorID: .motionActivity,
                payload: .activity(ActivityPayload(state: stateString, confidence: Int(activity.confidence.rawValue)))))
            appLog("[Motion] 🏃 Activity: \(activity.activityTypes)")
        }
        appLog("[Motion] ✓ Activity started")
        refreshActivityHistory()
    }

    /// CMMotionActivityManager.queryActivityStarting(from:to:to:) over the last
    /// `hours` (the system keeps up to 7 days of history).
    func refreshActivityHistory(hours: Double = 24) {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        isLoadingActivityHistory = true
        let end = Date()
        let start = end.addingTimeInterval(-hours * 3600)
        activityManager.queryActivityStarting(from: start, to: end, to: .main) { [weak self] activities, error in
            guard let self else { return }
            self.isLoadingActivityHistory = false
            if let error {
                self.activityHistoryError = error.localizedDescription
                return
            }
            self.activityHistoryError = nil
            let segments = (activities ?? []).map { a in
                ActivitySegment(startDate: a.startDate, types: a.activityTypeNames, confidence: a.confidence.rawValue)
            }
            // Collapse consecutive duplicates so the list reads as a timeline.
            var collapsed: [ActivitySegment] = []
            for seg in segments where collapsed.last?.types != seg.types {
                collapsed.append(seg)
            }
            self.activityHistory = Array(collapsed.suffix(60).reversed())
        }
    }

    func setThrottle(_ throttled: Bool) {
        let interval = throttled ? 0.5 : 0.1
        guard updateInterval != interval else { return }
        updateInterval = interval
        motionManager.accelerometerUpdateInterval = interval
        motionManager.gyroUpdateInterval = interval
        motionManager.magnetometerUpdateInterval = interval
        motionManager.deviceMotionUpdateInterval = controllerInterval
        if isStarted {
            // Restart with new interval
            motionManager.stopAccelerometerUpdates()
            motionManager.stopGyroUpdates()
            motionManager.stopMagnetometerUpdates()
            motionManager.stopDeviceMotionUpdates()
            startAccelerometer()
            startGyroscope()
            startMagnetometer()
            startDeviceMotion()
            appLog("[Motion] ⏱ Update interval changed to \(interval)s (throttled: \(throttled))")
        }
    }

    /// Switch the CMAttitudeReferenceFrame used for device motion and restart it.
    /// xTrueNorthZVertical additionally needs Location Services authorization.
    func setReferenceFrame(_ frame: CMAttitudeReferenceFrame) {
        guard frame != referenceFrame else { return }
        guard CMMotionManager.availableAttitudeReferenceFrames().contains(frame) else {
            referenceFrameError = L("\(Self.referenceFrameName(frame)) is not available on this device.")
            return
        }
        referenceFrame = frame
        referenceFrameError = nil
        guard isStarted, isDeviceMotionAvailable else { return }
        motionManager.stopDeviceMotionUpdates()
        startDeviceMotion()
        appLog("[Motion] 🧭 Reference frame → \(Self.referenceFrameName(frame))")
    }

    /// Restore the app-wide default frame (Show-Off, Magnetometer and the logger
    /// all assume xMagneticNorthZVertical yaw). Called when Device Motion closes.
    func resetReferenceFrame() {
        guard referenceFrame != Self.defaultReferenceFrame else { return }
        let available = CMMotionManager.availableAttitudeReferenceFrames()
        guard available.contains(Self.defaultReferenceFrame) else { return }
        referenceFrame = Self.defaultReferenceFrame
        guard isStarted, isDeviceMotionAvailable else { return }
        motionManager.stopDeviceMotionUpdates()
        startDeviceMotion()
    }

    /// Live CMMotionManager configuration / state for the JSON inspector.
    func motionManagerState() -> [String: Any] {
        var d: [String: Any] = [
            "isAccelerometerAvailable": motionManager.isAccelerometerAvailable,
            "isAccelerometerActive": motionManager.isAccelerometerActive,
            "accelerometerUpdateInterval": motionManager.accelerometerUpdateInterval,
            "isGyroAvailable": motionManager.isGyroAvailable,
            "isGyroActive": motionManager.isGyroActive,
            "gyroUpdateInterval": motionManager.gyroUpdateInterval,
            "isMagnetometerAvailable": motionManager.isMagnetometerAvailable,
            "isMagnetometerActive": motionManager.isMagnetometerActive,
            "magnetometerUpdateInterval": motionManager.magnetometerUpdateInterval,
            "isDeviceMotionAvailable": motionManager.isDeviceMotionAvailable,
            "isDeviceMotionActive": motionManager.isDeviceMotionActive,
            "deviceMotionUpdateInterval": motionManager.deviceMotionUpdateInterval,
            "attitudeReferenceFrame": Self.referenceFrameName(motionManager.attitudeReferenceFrame),
            "availableAttitudeReferenceFrames": Self.referenceFrameNames(CMMotionManager.availableAttitudeReferenceFrames()),
            "showsDeviceMovementDisplay": motionManager.showsDeviceMovementDisplay,
        ]
        if #available(iOS 27.2, *) {
            d["authorizationStatus"] = Self.authorizationName(CMMotionManager.authorizationStatus)
        }
        return d
    }

    func stopUpdates() {
        guard isStarted else { return }
        isStarted = false
        magneticHistory = MagneticHistory()
        motionHistory = MagneticHistory()
        magneticArrival = nil
        lastMotionPublication = nil
        lastDeviceMotion = nil
        motionManager.stopAccelerometerUpdates()
        motionManager.stopGyroUpdates()
        motionManager.stopMagnetometerUpdates()
        motionManager.stopDeviceMotionUpdates()
        pedometer.stopUpdates()
        if CMPedometer.isPedometerEventTrackingAvailable() { pedometer.stopEventUpdates() }
        altimeter.stopRelativeAltitudeUpdates()
        if CMAltimeter.isAbsoluteAltitudeAvailable() { altimeter.stopAbsoluteAltitudeUpdates() }
        activityManager.stopActivityUpdates()
        headphonesStorage?.stop()
        appLog("[Motion] ■ All stopped")
    }

    private func calibrationAccuracy(_ accuracy: CMMagneticFieldCalibrationAccuracy) -> String {
        switch accuracy {
        case .uncalibrated: return "magaccuracy.uncalibrated"
        case .low: return "magaccuracy.low"
        case .medium: return "magaccuracy.medium"
        case .high: return "magaccuracy.high"
        @unknown default: return "magaccuracy.unknown"
        }
    }
}

extension MotionSensorManager {
    nonisolated static func referenceFrameName(_ f: CMAttitudeReferenceFrame) -> String {
        switch f {
        case .xArbitraryZVertical: return "xArbitraryZVertical"
        case .xArbitraryCorrectedZVertical: return "xArbitraryCorrectedZVertical"
        case .xMagneticNorthZVertical: return "xMagneticNorthZVertical"
        case .xTrueNorthZVertical: return "xTrueNorthZVertical"
        default: return "rawValue(\(f.rawValue))"
        }
    }

    nonisolated static let allReferenceFrames: [CMAttitudeReferenceFrame] = [
        .xArbitraryZVertical, .xArbitraryCorrectedZVertical, .xMagneticNorthZVertical, .xTrueNorthZVertical,
    ]

    nonisolated static func referenceFrameNames(_ set: CMAttitudeReferenceFrame) -> [String] {
        allReferenceFrames.filter { set.contains($0) }.map(referenceFrameName)
    }

    nonisolated static func sensorLocationName(_ l: CMDeviceMotion.SensorLocation) -> String {
        switch l {
        case .default: return "default"
        case .headphoneLeft: return "headphoneLeft"
        case .headphoneRight: return "headphoneRight"
        @unknown default: return "unknown(\(l.rawValue))"
        }
    }

    nonisolated static func authorizationName(_ s: CMAuthorizationStatus) -> String {
        switch s {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }

    nonisolated static func pedometerEventName(_ t: CMPedometerEventType) -> String {
        switch t {
        case .pause: return "pause"
        case .resume: return "resume"
        @unknown default: return "unknown(\(t.rawValue))"
        }
    }

    nonisolated static func confidenceName(_ raw: Int) -> String {
        switch raw {
        case 0: return "low"
        case 1: return "medium"
        case 2: return "high"
        default: return "--"
        }
    }

    nonisolated static func calibrationName(_ a: CMMagneticFieldCalibrationAccuracy) -> String {
        switch a {
        case .uncalibrated: return "uncalibrated"
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        @unknown default: return "unknown(\(a.rawValue))"
        }
    }
}

// MARK: - AirPods / Beats head tracking

/// Wraps CMHeadphoneMotionManager (iOS 14+) and, on iOS 18+, CMHeadphoneActivityManager.
/// Started only on demand from the Device Motion page (stopped on disappear).
@MainActor
final class HeadphoneMotionService: NSObject, ObservableObject, CMHeadphoneMotionManagerDelegate {
    private let manager = CMHeadphoneMotionManager()
    private var activityManagerBox: AnyObject?

    @Published private(set) var isRunning = false
    @Published private(set) var isConnected = false
    @Published private(set) var lastError: String?
    @Published private(set) var updateCount = 0
    @Published private(set) var roll: Double = 0
    @Published private(set) var pitch: Double = 0
    @Published private(set) var yaw: Double = 0
    @Published private(set) var sensorLocation = "--"
    @Published private(set) var activityAvailable = false
    @Published private(set) var activityStatus = "--"
    @Published private(set) var activitySummary = "--"
    private(set) var lastMotion: CMDeviceMotion?

    var isDeviceMotionAvailable: Bool { manager.isDeviceMotionAvailable }
    var isDeviceMotionActive: Bool { manager.isDeviceMotionActive }
    var isConnectionStatusActive: Bool { manager.isConnectionStatusActive }
    var authorizationStatus: CMAuthorizationStatus { CMHeadphoneMotionManager.authorizationStatus() }

    func start() {
        guard !isRunning else { return }
        lastError = nil
        guard manager.isDeviceMotionAvailable else {
            lastError = "Headphone motion is not available on this device."
            return
        }
        isRunning = true
        manager.delegate = self
        manager.startConnectionStatusUpdates()
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                self.lastError = error.localizedDescription
                return
            }
            guard let motion else { return }
            self.lastMotion = motion
            self.updateCount += 1
            self.isConnected = true
            self.roll = motion.attitude.roll
            self.pitch = motion.attitude.pitch
            self.yaw = motion.attitude.yaw
            self.sensorLocation = MotionSensorManager.sensorLocationName(motion.sensorLocation)
        }
        if #available(iOS 18.0, *) { startHeadphoneActivity() }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        manager.stopConnectionStatusUpdates()
        if #available(iOS 18.0, *), let am = activityManagerBox as? CMHeadphoneActivityManager {
            am.stopActivityUpdates()
            am.stopStatusUpdates()
        }
    }

    /// Single cached CMHeadphoneActivityManager (avoid allocating one per inspector poll).
    @available(iOS 18.0, *)
    private var headphoneActivityManager: CMHeadphoneActivityManager {
        if let am = activityManagerBox as? CMHeadphoneActivityManager { return am }
        let am = CMHeadphoneActivityManager()
        activityManagerBox = am
        return am
    }

    @available(iOS 18.0, *)
    private func startHeadphoneActivity() {
        let am = headphoneActivityManager
        activityAvailable = am.isActivityAvailable
        if am.isStatusAvailable {
            am.startStatusUpdates(to: .main) { [weak self] status, error in
                let message = error?.localizedDescription
                let name: String
                switch status {
                case .connected: name = "connected"
                case .disconnected: name = "disconnected"
                @unknown default: name = "unknown(\(status.rawValue))"
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let message { self.lastError = message; return }
                    self.activityStatus = name
                }
            }
        }
        if am.isActivityAvailable {
            am.startActivityUpdates(to: .main) { [weak self] activity, error in
                let message = error?.localizedDescription
                let summary: String? = activity.map { a in
                    let names = a.activityTypeNames
                    return (names.isEmpty ? "unknown" : names.joined(separator: ", "))
                        + " · " + MotionSensorManager.confidenceName(a.confidence.rawValue)
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let message { self.lastError = message; return }
                    if let summary { self.activitySummary = summary }
                }
            }
        }
    }

    /// iOS 18+ CMHeadphoneActivityManager flags for the inspector.
    func headphoneActivityInfo() -> [String: Any] {
        guard #available(iOS 18.0, *) else { return ["available": false, "note": "Requires iOS 18"] }
        let am = headphoneActivityManager
        return [
            "authorizationStatus": MotionSensorManager.authorizationName(CMHeadphoneActivityManager.authorizationStatus()),
            "isActivityAvailable": am.isActivityAvailable,
            "isActivityActive": am.isActivityActive,
            "isStatusAvailable": am.isStatusAvailable,
            "isStatusActive": am.isStatusActive,
            "status": activityStatus,
            "activity": activitySummary,
        ]
    }

    nonisolated func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor [weak self] in self?.isConnected = true }
    }

    nonisolated func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor [weak self] in self?.isConnected = false }
    }
}

extension CMMotionActivity {
    /// Plain SDK property names that are true, e.g. ["walking"].
    var activityTypeNames: [String] {
        var t: [String] = []
        if stationary { t.append("stationary") }
        if walking { t.append("walking") }
        if running { t.append("running") }
        if cycling { t.append("cycling") }
        if automotive { t.append("automotive") }
        if unknown { t.append("unknown") }
        return t
    }

    var activityTypes: String {
        var types: [String] = []
        if stationary { types.append("activity.stationary") }
        if walking { types.append("activity.walking") }
        if running { types.append("activity.running") }
        if cycling { types.append("activity.cycling") }
        if automotive { types.append("activity.automotive") }
        if unknown { types.append("activity.unknown") }
        return types.isEmpty ? "activity.unknown" : types.joined(separator: ", ")
    }
}
