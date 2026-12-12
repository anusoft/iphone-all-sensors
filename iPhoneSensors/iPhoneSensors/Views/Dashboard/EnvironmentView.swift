import SwiftUI

struct EnvironmentView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject private var env: EnvironmentSensorManager
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let hasPressure = env.isAltimeterAvailable && env.pressure > 0
        let category = env.audioSessionCategory.replacingOccurrences(of: "AVAudioSessionCategory", with: "")
            .lowercased().replacingOccurrences(of: " ", with: "")
        let categoryKey = "audiocategory." + category
        return NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if hasPressure {
                        HStack(spacing: 16) {
                            CircularGauge(value: env.pressure, maxValue: 120, title: locManager.t("label.pressure"), unit: locManager.t("unit.kpa"), color: .orange, size: 120)
                            CircularGauge(value: env.relativeAltitude, maxValue: 500, title: locManager.t("label.altitude"), unit: locManager.t("unit.meters"), color: .cyan, size: 120)
                        }
                        .padding()
                        .glassCard()
                    }

                    AdaptiveCardGrid {
                    NavigationLink {
                        BarometerDetailView()
                    } label: {
                        HStack {
                            Image(systemName: "barometer")
                                .foregroundStyle(.orange)
                            Text(locManager.t("sensor.barometer"))
                                .foregroundStyle(colorScheme == .dark ? .white : .primary)
                            Spacer()
                            Text(hasPressure ? LocalizedDisplayValue.number("%.1f", env.pressure, unitKey: "unit.kpa", localization: locManager) : locManager.t(env.isAltimeterAvailable ? "status.waiting" : "status.unavailable"))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.tertiary)
                        }
                        .padding()
                        .dashboardRow()
                    }

                    NavigationLink {
                        ProximityDetailView()
                    } label: {
                        HStack {
                            Image(systemName: "sensor.tag.radiowaves.forward")
                                .foregroundStyle(.red)
                            Text(locManager.t("label.proximitySensor"))
                                .foregroundStyle(colorScheme == .dark ? .white : .primary)
                            Spacer()
                            Text(locManager.t(env.isProximityMonitoringEnabled ? (env.proximityState ? "value.near" : "value.far") : "status.unavailable"))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.tertiary)
                        }
                        .padding()
                        .dashboardRow()
                    }

                    NavigationLink {
                        LightDetailView()
                    } label: {
                        HStack {
                            Image(systemName: "sun.max.fill")
                                .foregroundStyle(.yellow)
                            Text(locManager.t("sensor.brightness"))
                                .foregroundStyle(colorScheme == .dark ? .white : .primary)
                            Spacer()
                            Text(LocalizedDisplayValue.numberNoSpace("%.0f", env.screenBrightness * 100, unitKey: "unit.percent", localization: locManager))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.tertiary)
                        }
                        .padding()
                        .dashboardRow()
                    }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text(locManager.t("section.audioSession"))
                            .font(.headline)
                            .foregroundStyle(colorScheme == .dark ? .white : .primary)
                        DataRow(label: locManager.t("label.outputVolume"), value: LocalizedDisplayValue.numberNoSpace("%.0f", Double(env.audioVolume) * 100, unitKey: "unit.percent", localization: locManager), icon: "speaker.wave.2")
                        DataRow(label: locManager.t("label.category"), value: locManager.t(categoryKey) == categoryKey ? locManager.t("audiocategory.unknown") : locManager.t(categoryKey), icon: "speaker.wave.2")
                        DataRow(label: locManager.t("label.otherAudioPlaying"), value: env.isAudioSessionActive ? locManager.t("value.yes") : locManager.t("value.no"), icon: "speaker.wave.2")
                        ForEach(env.audioOutputDevices, id: \.self) { device in
                            DataRow(label: locManager.t("label.audioOutput"), value: device, icon: "speaker.wave.2")
                        }
                    }
                    .padding()
                    .glassCard()
                }
                .responsivePage()
            }
            .systemSectionBar()
            .appBackground()
            .copyPageMenu(title: locManager.t("sensor.environment"))
            .navigationTitle(locManager.t("sensor.environment"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
        }
    }
}
