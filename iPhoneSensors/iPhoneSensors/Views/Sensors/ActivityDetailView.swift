import SwiftUI
import CoreMotion

struct ActivityDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var motion: MotionSensorManager

    private var localizedActivityState: String {
        motion.activityState
            .split(separator: ", ")
            .map { locManager.t(String($0)) }
            .joined(separator: ", ")
    }

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .motionActivity)
                VStack(spacing: 16) {
                    Text(locManager.t("section.currentActivity"))
                        .font(.headline)
                    Text(localizedActivityState)
                        .font(.title)
                        .fontWeight(.bold)
                        .foregroundStyle(.blue)
                }
                .glassCard()

                AdaptiveCardGrid(minWidth: 136, spacing: 12) {
                    ActivityTile(title: locManager.t("activity.stationary"), icon: "figure.stand", isActive: motion.isStationary, color: .gray)
                    ActivityTile(title: locManager.t("activity.walking"), icon: "figure.walk", isActive: motion.isWalking, color: .green)
                    ActivityTile(title: locManager.t("activity.running"), icon: "figure.run", isActive: motion.isRunning, color: .orange)
                    ActivityTile(title: locManager.t("activity.cycling"), icon: "figure.outdoor.cycle", isActive: motion.isCycling, color: .blue)
                    ActivityTile(title: locManager.t("activity.automotive"), icon: "car.fill", isActive: motion.isAutomotive, color: .purple)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("label.status"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.available"), value: motion.isActivityAvailable ? locManager.t("value.yes") : locManager.t("value.no"), icon: "checkmark.circle")
                    DataRow(label: locManager.t("detail.activity.confidence"), value: LS(MotionSensorManager.confidenceName(motion.activityConfidence)), icon: "gauge.medium")
                    DataRow(label: locManager.t("detail.activity.since"), value: SDKFormat.time(motion.activityStartDate), icon: "clock")
                    DataRow(label: locManager.t("label.authorization"), value: LS(MotionSensorManager.authorizationName(CMMotionActivityManager.authorizationStatus())), icon: "lock.shield")
                    if !motion.isActivityAvailable {
                        SensorLimitNote(text: L("Motion activity is not available on this device (or the simulator)."))
                    } else if CMMotionActivityManager.authorizationStatus() == .denied {
                        SensorLimitNote(text: L("Motion & Fitness access is denied. Enable it in Settings › Privacy & Security › Motion & Fitness."))
                    }
                }
                .glassCard()

                SDKSectionCard(title: L("Last 24 Hours"), subtitle: "CMMotionActivityManager.queryActivityStarting(from:to:to:)") {
                    if motion.isLoadingActivityHistory {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if let err = motion.activityHistoryError {
                        SensorLimitNote(text: err, icon: "exclamationmark.triangle")
                    } else if motion.activityHistory.isEmpty {
                        Text(locManager.t("detail.activity.noActivityHistoryRecordedYet"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(motion.activityHistory.prefix(25)) { seg in
                            HStack(spacing: 10) {
                                Text(seg.startDate.formatted(date: .omitted, time: .shortened))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 64, alignment: .leading)
                                Text(seg.types.isEmpty ? L("unknown") : seg.types.map(LS).joined(separator: ", "))
                                    .font(.subheadline)
                                Spacer(minLength: 4)
                                Text(LS(MotionSensorManager.confidenceName(seg.confidence)))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(seg.confidence >= 2 ? .green : seg.confidence == 1 ? .orange : .secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Button {
                        motion.refreshActivityHistory()
                    } label: {
                        Label(locManager.t("detail.activity.refreshHistory"), systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!motion.isActivityAvailable)
                }
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "10", accent: SO.activityAccent)
        .navigationTitle(locManager.t("sensor.activity"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }
}

struct ActivityTile: View {
    let title: String
    let icon: String
    let isActive: Bool
    let color: Color

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title)
                .foregroundStyle(isActive ? color : .gray.opacity(0.4))
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(isActive ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(isActive ? color.opacity(0.1) : Color.gray.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isActive ? color : Color.clear, lineWidth: 2)
        )
    }
}
