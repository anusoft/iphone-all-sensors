import SwiftUI

struct ProximityDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var env: EnvironmentSensorManager

    /// iOS refuses to turn monitoring on when the device has no sensor (every iPad).
    /// `proximityState` is then always false, which is not a reading.
    private var hasSensor: Bool { env.isProximityMonitoringEnabled }

    private var headline: String {
        guard hasSensor else { return locManager.t("detail.proximity.noSensor") }
        return locManager.t(env.proximityState ? "label.objectDetected" : "label.noObject")
    }

    private var reading: String {
        guard hasSensor else { return locManager.t("status.unavailable") }
        return locManager.t(env.proximityState ? "value.near" : "value.far")
    }

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .proximity)
                VStack(spacing: 16) {
                    Image(systemName: "sensor.tag.radiowaves.forward")
                        .font(.system(size: 60))
                        .foregroundStyle(hasSensor ? (env.proximityState ? .red : .green) : .secondary)
                    Text(headline)
                        .font(.title2)
                        .fontWeight(.bold)
                        .multilineTextAlignment(.center)
                    StatusBadge(text: reading, color: hasSensor ? (env.proximityState ? .red : .green) : .gray)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.details"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.proximityState"), value: reading, icon: "sensor.tag.radiowaves.forward")
                    DataRow(label: locManager.t("label.monitoring"), value: env.isProximityMonitoringEnabled ? locManager.t("value.enabled") : locManager.t("value.disabled"), icon: "checkmark.circle")
                    DataRow(label: locManager.t("dataviewer.session.device"), value: SystemSensorManager.idiomName(UIDevice.current.userInterfaceIdiom), icon: "iphone")
                }
                .glassCard()

                if !hasSensor {
                    SensorLimitNote(text: locManager.t("detail.proximity.noSensorNote"))
                } else {
                    SensorLimitNote(text: L("Cover the top of the screen (near the earpiece) to trigger it. iOS turns the display off while an object is near; only a near/far flag is exposed, not a distance."), icon: "info.circle")
                }
            }
            .responsivePage()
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
