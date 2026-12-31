import SwiftUI

struct EnvironmentDashboardCards: View {
    @EnvironmentObject var env: EnvironmentSensorManager
    @EnvironmentObject var locManager: LocalizationManager

    static let keys = ["sensor.barometer", "sensor.proximity", "sensor.brightness"]
    var matches: Set<String>? = nil

    var body: some View {
        AdaptiveCardGrid(minWidth: 260, spacing: 10) {
            if matches?.contains("sensor.barometer") ?? true {
                NavigationLink {
                    BarometerDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.barometer"),
                        icon: "barometer",
                        value: env.pressure > 0 ? String(format: "%.1f", env.pressure) : "",
                        unit: locManager.t("unit.kpa"),
                        color: .orange,
                        isAvailable: env.isAltimeterAvailable
                    )
                }
            }
            if matches?.contains("sensor.proximity") ?? true {
                NavigationLink {
                    ProximityDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.proximity"),
                        icon: "sensor.tag.radiowaves.forward",
                        value: env.isProximityMonitoringEnabled ? (env.proximityState ? locManager.t("value.near") : locManager.t("value.far")) : "",
                        unit: "",
                        color: .red,
                        isAvailable: env.isProximityMonitoringEnabled
                    )
                }
                .accessibilityIdentifier("dashboard.proximity")
            }
            if matches?.contains("sensor.brightness") ?? true {
                NavigationLink {
                    LightDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.brightness"),
                        icon: "sun.max.fill",
                        value: LocalizedDisplayValue.numberNoSpace("%.0f", env.screenBrightness * 100, unitKey: "unit.percent", localization: locManager),
                        unit: "",
                        color: .yellow,
                        isAvailable: true
                    )
                }
            }
        }
    }
}
