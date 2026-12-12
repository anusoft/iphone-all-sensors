import Foundation
import UIKit

/// Synthetic, smoothly varying sensor values for App Store captures in the Simulator (which has no IMU,
/// compass, barometer or pedometer). Only active with the launch argument `--demo-sensors`; never in normal use.
/// Location comes from the Simulator's real CoreLocation feed (`xcrun simctl location … start`), not from here.
@MainActor
final class DemoSensorFeed {
    static var isEnabled: Bool {
        #if DEBUG && targetEnvironment(simulator)
        CommandLine.arguments.contains("--demo-sensors")
        #else
        false
        #endif
    }

    private var timer: Timer?
    private var t0: TimeInterval = 0
    private weak var sensors: SensorManager?

    func start(_ sensors: SensorManager) {
        stop()
        self.sensors = sensors
        t0 = ProcessInfo.processInfo.systemUptime - 40        // start mid-"walk" so charts and counters are already full
        let m = sensors.motionManager
        m.isAccelerometerAvailable = true; m.isGyroscopeAvailable = true; m.isMagnetometerAvailable = true
        m.isDeviceMotionAvailable = true; m.isPedometerAvailable = true; m.isAltimeterAvailable = true
        m.isActivityAvailable = true
        m.calMagAccuracy = "magaccuracy.high"
        sensors.locationManager.headingAvailable = true
        sensors.environmentManager.isAltimeterAvailable = true
        let s = sensors.systemManager
        s.batteryLevel = 0.82; s.batteryState = .charging; s.batteryStateKey = "battery.charging"; s.isBatteryMonitoringEnabled = true
        m.floorsAscended = 3; m.floorsDescended = 1
        m.cadence = 1.86; m.pace = 1 / (1.86 * 0.74)
        m.activityState = "activity.walking"; m.isWalking = true; m.isStationary = false
        sensors.locationManager.headingAccuracy = 5
        let tm = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.sensors != nil else { timer.invalidate(); return }
                self.tick()
            }
        }
        tm.tolerance = 0.005
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        sensors = nil
    }

    private func tick() {
        guard let sensors else { return }
        let t = ProcessInfo.processInfo.systemUptime - t0
        let v = DemoSignal.sample(t)
        let m = sensors.motionManager
        m.accX = v.acc.0; m.accY = v.acc.1; m.accZ = v.acc.2
        m.userAccX = v.userAcc.0; m.userAccY = v.userAcc.1; m.userAccZ = v.userAcc.2
        m.gravX = v.grav.0; m.gravY = v.grav.1; m.gravZ = v.grav.2
        m.gyroX = v.gyro.0; m.gyroY = v.gyro.1; m.gyroZ = v.gyro.2
        m.rotX = v.gyro.0; m.rotY = v.gyro.1; m.rotZ = v.gyro.2
        m.magX = v.mag.0; m.magY = v.mag.1; m.magZ = v.mag.2
        m.calMagX = v.mag.0; m.calMagY = v.mag.1; m.calMagZ = v.mag.2
        m.roll = v.roll; m.pitch = v.pitch; m.yaw = v.yaw
        let (cr, sr) = (cos(v.roll / 2), sin(v.roll / 2)), (cp, sp) = (cos(v.pitch / 2), sin(v.pitch / 2)), (cy, sy) = (cos(v.yaw / 2), sin(v.yaw / 2))
        m.quatW = cr * cp * cy + sr * sp * sy; m.quatX = sr * cp * cy - cr * sp * sy
        m.quatY = cr * sp * cy + sr * cp * sy; m.quatZ = cr * cp * sy - sr * sp * cy
        m.deviceMotionHeading = v.heading
        if m.steps != v.steps {
            m.steps = v.steps
            m.distance = Double(v.steps) * 0.74
        }
        // EnvironmentSensorManager already observes these two publishers.
        m.relativeAltitude = v.relAlt; m.pressure = v.kPa
        let l = sensors.locationManager
        l.heading = v.heading; l.magneticHeading = v.heading; l.trueHeading = (v.heading + 0.6).truncatingRemainder(dividingBy: 360)
        l.headingTimestamp = Date(); l.headingCount += 1
    }
}

/// Pure signal generator (deterministic for a given time — unit-testable).
enum DemoSignal {
    struct Sample {
        var acc: (Double, Double, Double); var userAcc: (Double, Double, Double); var grav: (Double, Double, Double)
        var gyro: (Double, Double, Double); var mag: (Double, Double, Double)
        var roll: Double; var pitch: Double; var yaw: Double
        var heading: Double; var steps: Int; var relAlt: Double; var kPa: Double
    }

    static func sample(_ t: Double) -> Sample {
        let step = 2 * Double.pi * 1.86                                   // ~1.86 steps/s walking cadence
        let roll = 0.18 * sin(t * 0.9) + 0.04 * sin(t * step)
        let pitch = -0.55 + 0.12 * sin(t * 0.6) + 0.03 * sin(t * step + 1)
        let yaw = 0.6 * sin(t * 0.15)
        let grav = (sin(roll) * cos(pitch), sin(pitch), -cos(roll) * cos(pitch))
        let userAcc = (0.12 * sin(t * step + 0.4), 0.22 * sin(t * step), 0.30 * sin(t * step * 2) + 0.05 * sin(t * 7.3))
        let gyro = (0.9 * cos(t * 0.6) * 0.12 + 0.35 * sin(t * step), 0.4 * sin(t * step + 2), 0.09 * cos(t * 0.15) + 0.2 * sin(t * 1.3))
        let heading = (128 + 18 * sin(t * 0.15) + 360).truncatingRemainder(dividingBy: 360)
        let h = heading * .pi / 180
        let mag = (28 * cos(h), -28 * sin(h), -36 + 1.5 * sin(t * 0.5))
        return Sample(acc: (grav.0 + userAcc.0, grav.1 + userAcc.1, grav.2 + userAcc.2), userAcc: userAcc, grav: grav,
                      gyro: gyro, mag: mag, roll: roll, pitch: pitch, yaw: yaw, heading: heading,
                      steps: 6_240 + Int(t * 1.86), relAlt: 12.4 + 0.6 * sin(t * 0.05), kPa: 101.28 - 0.007 * sin(t * 0.05))
    }
}
