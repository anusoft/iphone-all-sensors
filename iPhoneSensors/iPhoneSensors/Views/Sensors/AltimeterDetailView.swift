import SwiftUI

struct AltimeterDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var motion: MotionSensorManager

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .altimeter)
                AdaptiveCardGrid(minWidth: 104, spacing: 12) {
                    CircularGauge(value: motion.relativeAltitude, maxValue: 500, title: locManager.t("label.relativeAltitude"), unit: locManager.t("unit.meters"), color: .cyan, size: 130)
                    CircularGauge(value: motion.pressure, maxValue: 120, title: locManager.t("label.pressure"), unit: locManager.t("unit.kpa"), color: .orange, size: 130)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.barometricData"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.relativeAltitude"), value: LocalizedDisplayValue.number("%.2f", motion.relativeAltitude, unitKey: "unit.meters", localization: locManager), icon: "mountain.2")
                    DataRow(label: locManager.t("label.pressure"), value: LocalizedDisplayValue.number("%.2f", motion.pressure, unitKey: "unit.kpa", localization: locManager), icon: "barometer")
                    Divider()
                    Text(locManager.t("section.conversions"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.feet"), value: LocalizedDisplayValue.number("%.1f", motion.relativeAltitude * 3.28084, unitKey: "unit.feet", localization: locManager), icon: "ruler")
                    DataRow(label: locManager.t("label.inchesHg"), value: LocalizedDisplayValue.number("%.2f", motion.pressure * 0.2953, unitKey: "unit.inhg", localization: locManager), icon: "barometer")
                    DataRow(label: locManager.t("label.millibars"), value: LocalizedDisplayValue.number("%.1f", motion.pressure * 10, unitKey: "unit.mbar", localization: locManager), icon: "barometer")
                }
                .glassCard()

                if !motion.isAltimeterAvailable {
                    SensorLimitNote(text: L("This device (or the simulator) has no barometric altimeter: CMAltimeter.isRelativeAltitudeAvailable() is false, so the values above stay at 0."))
                }

                SDKSectionCard(title: L("Absolute Altitude"), subtitle: "CMAltimeter.startAbsoluteAltitudeUpdates → CMAbsoluteAltitudeData") {
                    if motion.isAbsoluteAltitudeAvailable {
                        DataRow(label: locManager.t("detail.altimeter.altitudeAboveSeaLevel"), value: SDKFormat.number(motion.absoluteAltitude, "%.1f", unit: "m"), icon: "mountain.2")
                        DataRow(label: locManager.t("section.accuracy"), value: SDKFormat.number(motion.absoluteAltitudeAccuracy, "±%.1f", unit: "m"), icon: "scope")
                        DataRow(label: locManager.t("detail.altimeter.precision"), value: SDKFormat.number(motion.absoluteAltitudePrecision, "±%.2f", unit: "m"), icon: "ruler")
                        DataRow(label: locManager.t("detail.altimeter.altitudeFeet"), value: SDKFormat.number(motion.absoluteAltitude.map { $0 * 3.28084 }, "%.0f", unit: "ft"), icon: "ruler")
                        if let err = motion.lastErrors["CMAltimeter.absolute"] {
                            SensorLimitNote(text: L("Absolute altitude error: \(err)"), icon: "exclamationmark.triangle")
                        } else if motion.absoluteAltitude == nil {
                            SensorLimitNote(text: L("Waiting for the first absolute fix. iOS fuses barometer + GPS, so it may take a moment outdoors."), icon: "hourglass")
                        }
                    } else {
                        SensorLimitNote(text: L("CMAltimeter.isAbsoluteAltitudeAvailable() is false: this hardware (or the simulator) does not provide absolute altitude."))
                    }
                }
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "07", accent: SO.altAccent)
        .navigationTitle(locManager.t("sensor.altimeter"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }
}
