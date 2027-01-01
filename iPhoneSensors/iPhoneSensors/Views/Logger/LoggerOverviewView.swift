import SwiftUI
import Combine

struct LoggerOverviewView: View {
    @EnvironmentObject var loggingService: LoggingService
    @EnvironmentObject var localization: LocalizationManager
    @AppStorage(LoggingService.masterEnabledKey) private var masterEnabled = false
    @State private var sessionElapsed: TimeInterval = 0
    @State private var sessionTimer: AnyCancellable?
    @State private var showingDataViewer = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LoggerMasterToggle(isOn: $masterEnabled)
                }

                Section {
                    AdaptiveCardGrid(minWidth: 248) {
                        LoggerStatusHeaderView(elapsed: sessionElapsed)
                        LoggerSessionControl(style: .fullWidth)
                    }
                }
                .disabled(!masterEnabled)

                if masterEnabled {
                    Section(header: Text(localization.t("logger.bulk.section"))) {
                        HStack {
                            ReadingPair {
                                Label(localization.t("logger.bulk.allSensors"), systemImage: "square.stack.3d.up.fill")
                            } reading: {
                                Text(enabledSummary(for: SensorID.allCases))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            LoggerBulkActionMenu(ids: SensorID.allCases)
                        }
                    }

                    ForEach(SensorCategory.allCases, id: \.self) { cat in
                        let ids = SensorID.allCases.filter { $0.category == cat }
                        Section {
                            ForEach(ids, id: \.self) { id in
                                NavigationLink(destination: SensorLogConfigView(sensorID: id)) {
                                    SensorRowConfigPreview(sensorID: id)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button {
                                        loggingService.resetToDefaults([id])
                                    } label: {
                                        Label(localization.t("logger.resetSensor"), systemImage: "arrow.counterclockwise")
                                    }
                                    .tint(.orange)
                                }
                            }
                        } header: {
                            HStack {
                                ReadingPair {
                                    Text(localization.t("category.\(cat.rawValue)"))
                                } reading: {
                                    Text(enabledSummary(for: ids))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                LoggerBulkActionMenu(ids: ids)
                            }
                        }
                    }
                } else {
                    Section {
                        Label(localization.t("logger.master.disabledNote"), systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(localization.t("logger.title"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: { showingDataViewer = true }) {
                        Image(systemName: "chart.bar.doc.horizontal")
                    }
                    .accessibilityLabel(localization.t("dataviewer.title"))
                    .accessibilityIdentifier("logger.data")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: { showingSettings = true }) {
                        Image(systemName: "gear")
                    }
                    .accessibilityLabel(localization.t("logger.settings.title"))
                }
            }
            .sheet(isPresented: $showingDataViewer) { DataViewerView() }
            .sheet(isPresented: $showingSettings) { LoggerSettingsView() }
        }
        .onAppear {
            sessionTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { _ in
                Task { @MainActor in self.sessionElapsed = self.loggingService.sessionElapsed() }
            }
        }
        .onDisappear { sessionTimer?.cancel() }
#if DEBUG
        .task {
            // `--record` starts a real recording of every sensor, for store captures.
            guard CommandLine.arguments.contains("--record"), loggingService.activeSessionDisplayID == nil else { return }
            masterEnabled = true
            loggingService.resetToDefaults(SensorID.allCases)
            await loggingService.startSessionFromUI()
        }
#endif
    }

    /// "All on" / "All off" / "n of m on" summary for a set of sensors.
    private func enabledSummary(for ids: [SensorID]) -> String {
        let on = loggingService.sessionEnabledCount(in: ids)
        if on == 0 { return localization.t("logger.noneEnabled") }
        if on == ids.count { return localization.t("logger.allEnabled") }
        return String(format: localization.t("logger.someEnabled"), on, ids.count)
    }
}

/// Master enable/disable switch for the whole logging subsystem. Off by
/// default — logging is opt-in. Disabling it stops any active session.
struct LoggerMasterToggle: View {
    @Binding var isOn: Bool
    @EnvironmentObject var loggingService: LoggingService
    @EnvironmentObject var localization: LocalizationManager

    var body: some View {
        Toggle(isOn: Binding(
            get: { isOn },
            set: { newValue in
                isOn = newValue
                if !newValue {
                    // Turning logging off ends any session in progress.
                    Task { await loggingService.stopSessionFromUI() }
                }
            })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(localization.t("logger.master.title"))
                    .font(.body.weight(.semibold))
                Text(localization.t("logger.master.subtitle"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .tint(.green)
    }
}

/// Bulk-action menu applied to a set of sensors (all sensors, or one
/// category). Enables/disables, sets format/interval, or resets to defaults
/// in a single store write.
struct LoggerBulkActionMenu: View {
    let ids: [SensorID]
    @EnvironmentObject var loggingService: LoggingService
    @EnvironmentObject var localization: LocalizationManager

    private let bulkIntervals = [0, 100, 250, 500, 1_000, 2_000, 5_000]

    var body: some View {
        Menu {
            Button {
                loggingService.setSessionEnabled(true, for: ids)
            } label: {
                Label(localization.t("logger.bulk.enableAll"), systemImage: "checkmark.circle")
            }
            Button {
                loggingService.setSessionEnabled(false, for: ids)
            } label: {
                Label(localization.t("logger.bulk.disableAll"), systemImage: "xmark.circle")
            }

            Menu {
                ForEach(LogFormat.allCases, id: \.self) { fmt in
                    Button(localization.t(fmt.localizationKey)) {
                        loggingService.setSessionFormat(fmt, for: ids)
                    }
                }
            } label: {
                Label(localization.t("logger.bulk.setFormat"), systemImage: "doc.badge.gearshape")
            }

            Menu {
                ForEach(bulkIntervals, id: \.self) { ms in
                    Button(intervalLabel(ms)) {
                        loggingService.setSessionInterval(ms, for: ids)
                    }
                }
            } label: {
                Label(localization.t("logger.bulk.setInterval"), systemImage: "timer")
            }

            Divider()

            Button(role: .destructive) {
                loggingService.resetToDefaults(ids)
            } label: {
                Label(localization.t("logger.bulk.reset"), systemImage: "arrow.counterclockwise")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .imageScale(.large)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(localization.t("logger.bulk.section"))
    }

    private func intervalLabel(_ ms: Int) -> String {
        ms == 0 ? localization.t("logger.interval.everySample") : LocalizedDisplayValue.number("%.0f", Double(ms), unitKey: "unit.ms", localization: localization)
    }
}

struct SensorRowConfigPreview: View {
    let sensorID: SensorID
    @EnvironmentObject var loggingService: LoggingService
    @EnvironmentObject var localization: LocalizationManager

    var body: some View {
        HStack {
            Image(systemName: iconName(for: sensorID))
            ReadingPair {
                Text(localization.t(sensorID.localizationKey))
            } reading: {
                pill(cfg: loggingService.configStore.config(for: sensorID).session)
                    .font(.caption)
            }
        }
    }

    @ViewBuilder
    private func pill(cfg: PerStreamConfig) -> some View {
        switch cfg {
        case .off:
            Text(localization.t("logger.sessionOff"))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15))
                .clipShape(Capsule())
        case let .on(format, ms, _):
            Text("\(format.rawValue) @ \(intervalLabel(ms))")
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.blue.opacity(0.15))
                .clipShape(Capsule())
        }
    }

    private func intervalLabel(_ ms: Int) -> String {
        ms == 0 ? localization.t("logger.interval.everySample") : LocalizedDisplayValue.number("%.0f", Double(ms), unitKey: "unit.ms", localization: localization)
    }

    private func iconName(for id: SensorID) -> String {
        switch id.category {
        case .motion:       return "gyroscope"
        case .location:     return "location"
        case .environment:  return "leaf"
        case .system:       return "cpu"
        case .connectivity: return "wifi"
        case .camera:       return "camera"
        case .health:       return "heart"
        }
    }
}
