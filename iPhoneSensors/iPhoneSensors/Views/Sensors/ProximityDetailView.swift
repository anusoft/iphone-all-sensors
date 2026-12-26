import SwiftUI

struct ProximityDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var env: EnvironmentSensorManager

    var body: some View {
        ScrollView {
            AdaptiveCardGrid(spacing: 16) {
                LoggerInlineCard(sensorID: .proximity)
                VStack(spacing: 16) {
                    Image(systemName: "sensor.tag.radiowaves.forward")
                        .font(.system(size: 60))
                        .foregroundStyle(env.proximityState ? .red : .green)
                    Text(env.proximityState ? locManager.t("label.objectDetected") : locManager.t("label.noObject"))
                        .font(.title2)
                        .fontWeight(.bold)
                    StatusBadge(text: env.proximityState ? locManager.t("value.near") : locManager.t("value.far"), color: env.proximityState ? .red : .green)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.details"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.proximityState"), value: env.proximityState ? locManager.t("value.near") : locManager.t("value.far"), icon: "sensor.tag.radiowaves.forward")
                    DataRow(label: locManager.t("label.monitoring"), value: env.isProximityMonitoringEnabled ? locManager.t("value.enabled") : locManager.t("value.disabled"), icon: "checkmark.circle")
                    DataRow(label: locManager.t("dataviewer.session.device"), value: SystemSensorManager.idiomName(UIDevice.current.userInterfaceIdiom), icon: "iphone")
                }
                .glassCard()

                if !env.isProximityMonitoringEnabled {
                    SensorLimitNote(text: "Proximity monitoring could not be enabled: this device has no proximity sensor (iPad, simulator), so proximityState always reads “far”.")
                } else {
                    SensorLimitNote(text: "Cover the top of the screen (near the earpiece) to trigger it. iOS turns the display off while an object is near; only a near/far flag is exposed, not a distance.", icon: "info.circle")
                }
            }
            .padding()
        }
        .appBackground()
        .showOffEntry(sensorID: "20", accent: SO.proxAccent)
        .navigationTitle(locManager.t("label.proximitySensor"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }
}
