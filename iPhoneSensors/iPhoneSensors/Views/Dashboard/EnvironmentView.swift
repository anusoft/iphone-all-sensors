import SwiftUI

struct EnvironmentView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject private var env: EnvironmentSensorManager
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let hasPressure = env.isAltimeterAvailable && env.pressure > 0
        return NavigationStack {
            ScrollView {
                AdaptivePanelGrid(maximumColumns: 2) {
                    VStack(spacing: 12) {
                        if hasPressure {
                            AdaptiveCardGrid(minWidth: 104) {
                                CircularGauge(value: env.pressure, maxValue: 120, title: locManager.t("label.pressure"), unit: locManager.t("unit.kpa"), color: .orange, size: 120)
                                CircularGauge(value: env.relativeAltitude, maxValue: 500, title: locManager.t("label.altitude"), unit: locManager.t("unit.meters"), color: .cyan, size: 120)
                            }
                            .glassCard()
                        }

                        AdaptiveCardGrid(minWidth: 264) {
                            NavigationLink {
                                BarometerDetailView()
                            } label: {
                                SystemReadingLabel(
                                    title: locManager.t("sensor.barometer"), icon: "barometer", color: .orange,
                                    reading: hasPressure ? LocalizedDisplayValue.number("%.1f", env.pressure, unitKey: "unit.kpa", localization: locManager) : locManager.t(env.isAltimeterAvailable ? "status.waiting" : "status.unavailable")
                                )
                            }

                            NavigationLink {
                                ProximityDetailView()
                            } label: {
                                SystemReadingLabel(
                                    title: locManager.t("label.proximitySensor"), icon: "sensor.tag.radiowaves.forward", color: .red,
                                    reading: locManager.t(env.isProximityMonitoringEnabled ? (env.proximityState ? "value.near" : "value.far") : "status.unavailable")
                                )
                            }

                            NavigationLink {
                                LightDetailView()
                            } label: {
                                SystemReadingLabel(
                                    title: locManager.t("sensor.brightness"), icon: "sun.max.fill", color: .yellow,
                                    reading: LocalizedDisplayValue.numberNoSpace("%.0f", env.screenBrightness * 100, unitKey: "unit.percent", localization: locManager)
                                )
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text(locManager.t("section.audioSession"))
                            .font(.headline)
                            .foregroundStyle(colorScheme == .dark ? .white : .primary)
                        DataRow(label: locManager.t("label.outputVolume"), value: LocalizedDisplayValue.numberNoSpace("%.0f", Double(env.audioVolume) * 100, unitKey: "unit.percent", localization: locManager), icon: "speaker.wave.2")
                        DataRow(label: locManager.t("label.category"), value: locManager.audioCategory(env.audioSessionCategory), icon: "speaker.wave.2")
                        DataRow(label: locManager.t("label.otherAudioPlaying"), value: env.isAudioSessionActive ? locManager.t("value.yes") : locManager.t("value.no"), icon: "speaker.wave.2")
                        ForEach(env.audioOutputDevices, id: \.self) { device in
                            DataRow(label: locManager.t("label.audioOutput"), value: device, icon: "speaker.wave.2")
                        }
                    }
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

extension LocalizationManager {
    /// The name of a raw audio session category such as "AVAudioSessionCategorySoloAmbient".
    func audioCategory(_ rawValue: String) -> String {
        let key = "audiocategory." + rawValue.replacingOccurrences(of: "AVAudioSessionCategory", with: "")
            .lowercased().replacingOccurrences(of: " ", with: "")
        let name = t(key)
        return name == key ? t("audiocategory.unknown") : name
    }
}
