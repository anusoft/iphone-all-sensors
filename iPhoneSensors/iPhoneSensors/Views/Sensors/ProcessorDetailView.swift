import SwiftUI

struct ProcessorDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var sys: SystemSensorManager

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .uptime)
                AdaptiveCardGrid(minWidth: 104, spacing: 12) {
                    CircularGauge(value: Double(sys.activeProcessorCount), maxValue: Double(max(1, sys.processorCount)), title: locManager.t("label.activeCores"), unit: locManager.t("unit.cores"), color: .purple, size: 130)
                    CircularGauge(value: sys.appCPUUsage ?? 0, maxValue: Double(max(1, sys.processorCount)) * 100, title: locManager.t("detail.processor.appCpu"), unit: "%", color: .indigo, size: 130)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.info"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.totalCores"), value: "\(sys.processorCount)", icon: "cpu")
                    DataRow(label: locManager.t("label.activeCores"), value: "\(sys.activeProcessorCount)", icon: "cpu")
                    DataRow(label: locManager.t("label.uptime"), value: formatUptime(sys.systemUptime), icon: "clock")
                    DataRow(label: locManager.t("label.lowPowerMode"), value: sys.isLowPowerModeEnabled ? locManager.t("value.enabled") : locManager.t("value.disabled"), icon: "bolt.circle")
                }
                .glassCard()

                SDKSectionCard(title: L("Per-Core Load"), subtitle: "host_processor_info(PROCESSOR_CPU_LOAD_INFO)") {
                    if sys.perCoreLoad.isEmpty {
                        Text(locManager.t("detail.processor.samplingNeedsTwoReadings2S"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(sys.perCoreLoad.enumerated()), id: \.offset) { i, load in
                            HStack(spacing: 10) {
                                Text(String(format: locManager.t("detail.processor.coreIndex"), i))
                                    .font(.caption.monospaced())
                                    .frame(minWidth: 56, alignment: .leading)
                                ProgressView(value: min(max(load, 0), 1))
                                    .tint(load > 0.8 ? .red : load > 0.5 ? .orange : .green)
                                Text(String(format: "%3.0f%%", load * 100))
                                    .font(.caption.monospaced())
                                    .frame(minWidth: 44, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    DataRow(label: locManager.t("detail.processor.appCpuAllThreads"), value: SDKFormat.number(sys.appCPUUsage, "%.1f", unit: "%"), icon: "gauge.with.dots.needle.33percent")
                    DataRow(label: locManager.t("detail.processor.appThreads"), value: "\(sys.threadCount)", icon: "line.3.horizontal")
                }

                SDKSectionCard(title: L("Platform"), subtitle: "ProcessInfo · UIDevice") {
                    let p = ProcessInfo.processInfo
                    DataRow(label: locManager.t("detail.processor.modelIdentifier"), value: SystemSensorManager.hardwareModelIdentifier(), icon: "iphone")
                    DataRow(label: locManager.t("detail.processor.osVersion"), value: p.operatingSystemVersionString, icon: "gearshape")
                    DataRow(label: locManager.t("detail.processor.interfaceIdiom"), value: SystemSensorManager.idiomName(UIDevice.current.userInterfaceIdiom), icon: "rectangle.on.rectangle")
                    DataRow(label: locManager.t("detail.processor.iosAppOnMac"), value: SDKFormat.yesNo(p.isiOSAppOnMac), icon: "laptopcomputer")
                    DataRow(label: locManager.t("detail.processor.macCatalyst"), value: SDKFormat.yesNo(p.isMacCatalystApp), icon: "macwindow")
                    if #available(iOS 26.1, *) {
                        DataRow(label: locManager.t("detail.processor.iosAppOnVision"), value: SDKFormat.yesNo(p.isiOSAppOnVision), icon: "visionpro")
                    }
                    DataRow(label: locManager.t("detail.processor.thermalState"), value: LS(SystemSensorManager.thermalName(sys.thermalState)), icon: "thermometer.medium")
                }

                SensorLimitNote(text: L("CPU frequency, chip name and performance/efficiency core types are not exposed by public iOS APIs. Per-core load is system-wide; per-app values only cover this app."))
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "15", accent: SO.cpuAccent)
        .navigationTitle(locManager.t("sensor.processor"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    private func formatUptime(_ uptime: TimeInterval) -> String {
        let days = Int(uptime) / 86400
        let hours = (Int(uptime) % 86400) / 3600
        let minutes = (Int(uptime) % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h \(minutes)m" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }
}
