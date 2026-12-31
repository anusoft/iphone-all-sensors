import SwiftUI

struct DiskDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var sys: SystemSensorManager

    var body: some View {
        let totalSpace = sys.totalDiskSpace
        let freeSpace = sys.freeDiskSpace
        let usedSpace = sys.usedDiskSpace
        let usagePercent = totalSpace > 0 ? Double(usedSpace) / Double(totalSpace) : 0

        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .disk)
                VStack(spacing: 16) {
                    Text(ScreenText.bytes(freeSpace, style: .file))
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle(.green)
                    Text(locManager.t("section.freeSpace"))
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .glassCard()

                VStack(spacing: 12) {
                    Text(locManager.t("section.storageUsage"))
                        .font(.headline)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.2)).frame(height: 24)
                            RoundedRectangle(cornerRadius: 8).fill(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing)).frame(width: CGFloat(usagePercent) * geo.size.width, height: 24)
                        }
                    }
                    .frame(height: 24)
                    HStack {
                        Text("\(locManager.t("disk.used")): \(ScreenText.bytes(usedSpace, style: .file))")
                        Spacer()
                        Text("\(locManager.t("disk.total")): \(ScreenText.bytes(totalSpace, style: .file))")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.details"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.totalSpace"), value: ScreenText.bytes(sys.totalDiskSpace, style: .file), icon: "internaldrive")
                    DataRow(label: locManager.t("label.freeSpace"), value: ScreenText.bytes(sys.freeDiskSpace, style: .file), icon: "internaldrive")
                    DataRow(label: locManager.t("label.usedSpace"), value: ScreenText.bytes(sys.usedDiskSpace, style: .file), icon: "internaldrive")
                }
                .glassCard()

                SDKSectionCard(title: L("Volume Capacity"), subtitle: "URLResourceValues volume…Capacity keys") {
                    DataRow(label: locManager.t("detail.disk.totalCapacity"), value: SDKFormat.fileBytes(sys.volumeTotalCapacity), icon: "externaldrive")
                    DataRow(label: locManager.t("status.available"), value: SDKFormat.fileBytes(sys.volumeAvailableCapacity), icon: "externaldrive.badge.checkmark")
                    DataRow(label: locManager.t("detail.disk.availableImportantUse"), value: SDKFormat.fileBytes(sys.volumeAvailableForImportantUsage), icon: "star")
                    DataRow(label: locManager.t("detail.disk.availableOpportunistic"), value: SDKFormat.fileBytes(sys.volumeAvailableForOpportunisticUsage), icon: "clock.arrow.circlepath")
                    SensorLimitNote(text: L("“Important use” is the capacity iOS will make available for important resources, which can include space it frees on demand. “Available” is space free right now."), icon: "info.circle")
                }
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "13", accent: SO.diskAccent)
        .navigationTitle(locManager.t("sensor.storage"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }
}
