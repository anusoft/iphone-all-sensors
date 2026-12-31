import SwiftUI

struct ThermalDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var sys: SystemSensorManager

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .thermal)
                VStack(spacing: 16) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 60))
                        .foregroundStyle(thermalColor(state: sys.thermalState))
                    Text(locManager.t(sys.thermalStateKey))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                    StatusBadge(text: locManager.t(sys.thermalStateKey), color: thermalColor(state: sys.thermalState))
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.info"))
                        .font(.headline)
                    DataRow(label: locManager.t("sensor.thermal"), value: locManager.t(sys.thermalStateKey), icon: "thermometer.medium")
                    DataRow(label: locManager.t("label.lowPowerMode"), value: sys.isLowPowerModeEnabled ? locManager.t("value.enabled") : locManager.t("value.disabled"), icon: "bolt.circle")
                    DataRow(label: locManager.t("detail.thermal.rawValue"), value: "\(sys.thermalState.rawValue) (\(SystemSensorManager.thermalName(sys.thermalState)))", icon: "number")
                }
                .glassCard()

                SDKSectionCard(title: L("State Changes"), subtitle: "ProcessInfo.thermalStateDidChangeNotification") {
                    if sys.thermalHistory.isEmpty {
                        Text(locManager.t("detail.thermal.noTransitionsObservedYet"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sys.thermalHistory.reversed()) { t in
                            HStack {
                                Text(t.date.formatted(date: .omitted, time: .standard))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(LS(t.state))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                SensorLimitNote(text: L("iOS exposes only the coarse thermal state (nominal / fair / serious / critical). Actual component temperatures in °C are not available to apps."))
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "12", accent: SO.thermAccent)
        .navigationTitle(locManager.t("sensor.thermal"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    private func thermalColor(state: ProcessInfo.ThermalState) -> Color {
        switch state {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        @unknown default: return .gray
        }
    }
}
