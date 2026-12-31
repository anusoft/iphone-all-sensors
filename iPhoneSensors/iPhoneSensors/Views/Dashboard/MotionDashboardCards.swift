import SwiftUI

struct MotionDashboardCards: View {
    @EnvironmentObject var motion: MotionSensorManager
    @EnvironmentObject var locManager: LocalizationManager

    static let keys = ["sensor.accelerometer", "sensor.gyroscope", "sensor.magnetometer", "sensor.deviceMotion", "sensor.pedometer", "sensor.altimeter", "sensor.activity"]
    var matches: Set<String>? = nil

    var body: some View {
        AdaptiveCardGrid(minWidth: 260, spacing: 10) {
            if matches?.contains("sensor.accelerometer") ?? true {
                NavigationLink {
                    AccelerometerDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.accelerometer"),
                        icon: "gyroscope",
                        value: formatAcc(),
                        unit: locManager.t("unit.g"),
                        color: .blue,
                        isAvailable: motion.isAccelerometerAvailable
                    )
                }
            }
            if matches?.contains("sensor.gyroscope") ?? true {
                NavigationLink {
                    GyroscopeDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.gyroscope"),
                        icon: "gyroscope",
                        value: formatGyro(),
                        unit: locManager.t("unit.rads"),
                        color: .indigo,
                        isAvailable: motion.isGyroscopeAvailable
                    )
                }
            }
            if matches?.contains("sensor.magnetometer") ?? true {
                NavigationLink {
                    MagnetometerDetailView()
                } label: {
                    let total = sqrt(motion.magX * motion.magX + motion.magY * motion.magY + motion.magZ * motion.magZ)
                    SensorCard(
                        title: locManager.t("sensor.magnetometer"),
                        icon: "sensor.tag.radiowaves.forward",
                        value: total > 0 ? String(format: "%.1f", total) : "",
                        unit: locManager.t("unit.ut"),
                        color: .purple,
                        isAvailable: motion.isMagnetometerAvailable
                    )
                }
            }
            if matches?.contains("sensor.deviceMotion") ?? true {
                NavigationLink {
                    DeviceMotionDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.deviceMotion"),
                        icon: "rotate.3d",
                        value: formatDeviceMotion(),
                        unit: "",
                        color: .teal,
                        isAvailable: motion.isDeviceMotionAvailable
                    )
                }
            }
            if matches?.contains("sensor.pedometer") ?? true {
                NavigationLink {
                    PedometerDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.pedometer"),
                        icon: "figure.walk",
                        value: motion.steps > 0 ? "\(motion.steps)" : "",
                        unit: locManager.t("unit.steps"),
                        color: .green,
                        isAvailable: motion.isPedometerAvailable
                    )
                }
            }
            if matches?.contains("sensor.altimeter") ?? true {
                NavigationLink {
                    AltimeterDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.altimeter"),
                        icon: "mountain.2",
                        value: motion.relativeAltitude != 0 ? String(format: "%.1f", motion.relativeAltitude) : "",
                        unit: locManager.t("unit.meters"),
                        color: .cyan,
                        isAvailable: motion.isAltimeterAvailable
                    )
                }
            }
            if matches?.contains("sensor.activity") ?? true {
                NavigationLink {
                    ActivityDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.activity"),
                        icon: "figure.run",
                        value: motion.activityState != "activity.unknown" ? motion.activityState.split(separator: ", ").map { locManager.t(String($0)) }.joined(separator: ", ") : "",
                        unit: "",
                        color: .orange,
                        isAvailable: motion.isActivityAvailable
                    )
                }
            }
        }
    }

    private func formatAcc() -> String {
        let mag = sqrt(motion.accX * motion.accX + motion.accY * motion.accY + motion.accZ * motion.accZ)
        return mag > 0.01 ? String(format: "%.2f", mag) : ""
    }

    private func formatGyro() -> String {
        let mag = sqrt(motion.gyroX * motion.gyroX + motion.gyroY * motion.gyroY + motion.gyroZ * motion.gyroZ)
        return mag > 0.01 ? String(format: "%.2f", mag) : ""
    }

    private func formatDeviceMotion() -> String {
        if motion.roll == 0 && motion.pitch == 0 && motion.yaw == 0 { return "" }
        return String(format: "%.0f° %.0f° %.0f°", motion.roll * 180 / .pi, motion.pitch * 180 / .pi, motion.yaw * 180 / .pi)
    }
}
