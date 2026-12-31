import SwiftUI

struct BatteryDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var sys: SystemSensorManager

    /// UIDevice.batteryLevel is -1.0 when the state is unknown (simulator / monitoring off).
    private var levelKnown: Bool { sys.batteryLevel >= 0 }

    private var levelText: String {
        levelKnown
            ? LocalizedDisplayValue.numberNoSpace("%.0f", Double(sys.batteryLevel) * 100, unitKey: "unit.percent", localization: locManager)
            : "--"
    }

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .battery)
                VStack(spacing: 16) {
                    Image(systemName: levelKnown ? batteryIcon(level: sys.batteryLevel) : "battery.0percent")
                        .font(.system(size: 60))
                        .foregroundStyle(levelKnown ? batteryColor(level: sys.batteryLevel) : .gray)
                    Text(levelText)
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                    StatusBadge(text: locManager.t(sys.batteryStateKey), color: levelKnown ? batteryColor(level: sys.batteryLevel) : .gray)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.info"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.level"), value: levelText, icon: levelKnown ? batteryIcon(level: sys.batteryLevel) : "battery.0percent")
                    DataRow(label: locManager.t("label.state"), value: locManager.t(sys.batteryStateKey), icon: "bolt.fill")
                    DataRow(label: locManager.t("label.lowPowerMode"), value: sys.isLowPowerModeEnabled ? locManager.t("value.enabled") : locManager.t("value.disabled"), icon: "bolt.circle")
                    DataRow(label: locManager.t("label.monitoring"), value: sys.isBatteryMonitoringEnabled ? locManager.t("value.enabled") : locManager.t("value.disabled"), icon: "waveform.path.ecg")
                    DataRow(label: locManager.t("detail.battery.rawBatterylevel"), value: String(format: "%.2f", sys.batteryLevel), icon: "number")
                }
                .glassCard()

                VStack(spacing: 8) {
                    if !levelKnown {
                        SensorLimitNote(text: L("UIDevice reports batteryLevel = -1 (unknown). This happens in the simulator or while battery monitoring is off."))
                    }
                    SensorLimitNote(text: L("iOS only exposes the charge level and state. Battery health, cycle count, temperature, voltage and charging watts are not available to apps."))
                }
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "11", accent: SO.battAccent)
        .navigationTitle(locManager.t("sensor.battery"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    private func batteryIcon(level: Float) -> String {
        switch level {
        case ..<0.1: return "battery.0"
        case ..<0.25: return "battery.25"
        case ..<0.5: return "battery.50"
        case ..<0.75: return "battery.75"
        default: return "battery.100"
        }
    }

    private func batteryColor(level: Float) -> Color {
        switch level {
        case ..<0.2: return .red
        case ..<0.5: return .orange
        default: return .green
        }
    }
}
