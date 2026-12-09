import SwiftUI

struct ProcessorDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var sys: SystemSensorManager

    var body: some View {
        ScrollView {
            AdaptiveCardGrid(spacing: 20) {
                HStack(spacing: 24) {
                    CircularGauge(value: Double(sys.activeProcessorCount), maxValue: Double(max(1, sys.processorCount)), title: locManager.t("label.activeCores"), unit: locManager.t("unit.cores"), color: .purple, size: 130)
                    CircularGauge(value: sys.appCPUUsage ?? 0, maxValue: Double(max(1, sys.processorCount)) * 100, title: "App CPU", unit: "%", color: .indigo, size: 130)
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

                SDKSectionCard(title: "Per-Core Load", subtitle: "host_processor_info(PROCESSOR_CPU_LOAD_INFO)") {
                    if sys.perCoreLoad.isEmpty {
                        Text("Sampling… (needs two readings, 2 s apart)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(sys.perCoreLoad.enumerated()), id: \.offset) { i, load in
                            HStack(spacing: 10) {
                                Text("Core \(i)")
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
                    DataRow(label: "App CPU (all threads)", value: SDKFormat.number(sys.appCPUUsage, "%.1f", unit: "%"), icon: "gauge.with.dots.needle.33percent")
                    DataRow(label: "App threads", value: "\(sys.threadCount)", icon: "line.3.horizontal")
                }

                SDKSectionCard(title: "Platform", subtitle: "ProcessInfo · UIDevice") {
                    let p = ProcessInfo.processInfo
                    DataRow(label: "Model identifier", value: SystemSensorManager.hardwareModelIdentifier(), icon: "iphone")
                    DataRow(label: "OS version", value: p.operatingSystemVersionString, icon: "gearshape")
                    DataRow(label: "Interface idiom", value: SystemSensorManager.idiomName(UIDevice.current.userInterfaceIdiom), icon: "rectangle.on.rectangle")
                    DataRow(label: "iOS app on Mac", value: SDKFormat.yesNo(p.isiOSAppOnMac), icon: "laptopcomputer")
                    DataRow(label: "Mac Catalyst", value: SDKFormat.yesNo(p.isMacCatalystApp), icon: "macwindow")
                    if #available(iOS 26.1, *) {
                        DataRow(label: "iOS app on Vision", value: SDKFormat.yesNo(p.isiOSAppOnVision), icon: "visionpro")
                    }
                    DataRow(label: "Thermal state", value: SystemSensorManager.thermalName(sys.thermalState), icon: "thermometer.medium")
                }

                SensorLimitNote(text: "CPU frequency, chip name and performance/efficiency core types are not exposed by public iOS APIs. Per-core load is system-wide; per-app values only cover this app.")
            }
            .padding()
        }
        .appBackground()
        .loggerInlineCard(.uptime)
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
