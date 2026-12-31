import SwiftUI
import CoreMotion

struct PedometerDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var motion: MotionSensorManager

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .pedometer)
                AdaptiveCardGrid(minWidth: 104, spacing: 12) {
                    CircularGauge(value: Double(motion.steps), maxValue: 10000, title: locManager.t("label.steps"), unit: locManager.t("unit.steps"), color: .green, size: 120)
                    CircularGauge(value: motion.distance, maxValue: 10000, title: locManager.t("label.distance"), unit: locManager.t("unit.meters"), color: .blue, size: 120)
                }
                .glassCard()

                AdaptiveCardGrid(minWidth: 116) {
                    StatBox(title: locManager.t("label.floorsUp"), value: "\(motion.floorsAscended)", icon: "arrow.up.circle.fill", color: .green)
                    StatBox(title: locManager.t("label.floorsDown"), value: "\(motion.floorsDescended)", icon: "arrow.down.circle.fill", color: .orange)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.details"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.stepCount"), value: "\(motion.steps)", icon: "figure.walk")
                    DataRow(label: locManager.t("label.distance"), value: LocalizedDisplayValue.number("%.1f", motion.distance, unitKey: "unit.meters", localization: locManager), icon: "ruler")
                    DataRow(label: locManager.t("label.floorsAscended"), value: "\(motion.floorsAscended)", icon: "arrow.up.circle")
                    DataRow(label: locManager.t("label.floorsDescended"), value: "\(motion.floorsDescended)", icon: "arrow.down.circle")
                    // CMPedometerData.currentPace / currentCadence are nil until the
                    // user is actually moving; show "--" rather than hiding the row.
                    DataRow(label: locManager.t("label.currentPace"),
                            value: motion.currentPace.map { LocalizedDisplayValue.number("%.2f", $0, unitKey: "unit.secondsPerMeter", localization: locManager) } ?? "--",
                            icon: "timer")
                    DataRow(label: locManager.t("detail.pedometer.paceMinKm"), value: Self.minPerKm(motion.currentPace), icon: "timer")
                    DataRow(label: locManager.t("detail.pedometer.averageActivePace"), value: Self.minPerKm(motion.averageActivePace), icon: "speedometer")
                    DataRow(label: locManager.t("label.cadence"),
                            value: motion.currentCadence.map { LocalizedDisplayValue.number("%.1f", $0, unitKey: "unit.stepsPerSecond", localization: locManager) } ?? "--",
                            icon: "metronome")
                    DataRow(label: locManager.t("detail.pedometer.cadenceStepsMin"), value: SDKFormat.number(motion.currentCadence.map { $0 * 60 }, "%.0f"), icon: "metronome")
                    DataRow(label: locManager.t("detail.pedometer.sessionStarted"), value: SDKFormat.time(motion.pedometerSessionStart), icon: "clock")
                }
                .glassCard()

                SDKSectionCard(title: L("Today"), subtitle: "CMPedometer.queryPedometerData(from: midnight, to: now)") {
                    DataRow(label: locManager.t("label.steps"), value: motion.todaySteps.map { "\($0)" } ?? "--", icon: "figure.walk")
                    DataRow(label: locManager.t("label.distance"), value: SDKFormat.number(motion.todayDistance.map { $0 / 1000 }, "%.2f", unit: "km"), icon: "ruler")
                    DataRow(label: locManager.t("label.floorsAscended"), value: motion.todayFloorsAscended.map { "\($0)" } ?? "--", icon: "arrow.up.circle")
                    DataRow(label: locManager.t("label.floorsDescended"), value: motion.todayFloorsDescended.map { "\($0)" } ?? "--", icon: "arrow.down.circle")
                    Button {
                        motion.refreshTodayPedometer()
                    } label: {
                        Label(locManager.t("detail.pedometer.refresh"), systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!motion.isPedometerAvailable)
                }

                SDKSectionCard(title: L("Pedometer Events"), subtitle: "CMPedometer.startEventUpdates → CMPedometerEvent") {
                    DataRow(label: locManager.t("detail.pedometer.lastEvent"), value: LS(motion.lastPedometerEventType ?? "--"), icon: motion.lastPedometerEventType == "pause" ? "pause.circle" : "play.circle")
                    DataRow(label: locManager.t("detail.pedometer.eventTime"), value: SDKFormat.time(motion.lastPedometerEventDate), icon: "clock")
                    if !CMPedometer.isPedometerEventTrackingAvailable() {
                        SensorLimitNote(text: L("Pedometer pause/resume events are not available on this device."))
                    }
                }

                SDKSectionCard(title: L("Capabilities"), subtitle: "CMPedometer class availability") {
                    DataRow(label: locManager.t("detail.pedometer.stepCounting"), value: SDKFormat.yesNo(CMPedometer.isStepCountingAvailable()), icon: "figure.walk")
                    DataRow(label: locManager.t("label.distance"), value: SDKFormat.yesNo(CMPedometer.isDistanceAvailable()), icon: "ruler")
                    DataRow(label: locManager.t("detail.pedometer.floorCounting"), value: SDKFormat.yesNo(CMPedometer.isFloorCountingAvailable()), icon: "stairs")
                    DataRow(label: locManager.t("detail.pedometer.pace"), value: SDKFormat.yesNo(CMPedometer.isPaceAvailable()), icon: "timer")
                    DataRow(label: locManager.t("label.cadence"), value: SDKFormat.yesNo(CMPedometer.isCadenceAvailable()), icon: "metronome")
                    DataRow(label: locManager.t("label.authorization"), value: LS(MotionSensorManager.authorizationName(CMPedometer.authorizationStatus())), icon: "lock.shield")
                    if CMPedometer.authorizationStatus() == .denied {
                        SensorLimitNote(text: L("Motion & Fitness access is denied. Enable it in Settings › Privacy & Security › Motion & Fitness."))
                    }
                    // Some iPads list step counting as supported, then refuse every request.
                    if CMPedometer.isStepCountingAvailable(), !motion.isPedometerAvailable,
                       (motion.lastErrors["CMPedometer.updates"] ?? motion.lastErrors["CMPedometer.query"]) != nil {
                        SensorLimitNote(text: L("This device lists step counting as supported but does not deliver step data, so the values on this page stay at zero."))
                    }
                }
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "09", accent: SO.pedAccent)
        .navigationTitle(locManager.t("sensor.pedometer"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    /// CMPedometer pace is seconds per meter; convert to min:sec per km.
    static func minPerKm(_ secondsPerMeter: Double?) -> String {
        guard let s = secondsPerMeter, s > 0, s.isFinite else { return "--" }
        let perKm = s * 1000
        return String(format: "%d:%02d", Int(perKm) / 60, Int(perKm) % 60) + " /km"
    }
}

struct StatBox: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
                .monospacedDigit()
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 12)
    }
}
