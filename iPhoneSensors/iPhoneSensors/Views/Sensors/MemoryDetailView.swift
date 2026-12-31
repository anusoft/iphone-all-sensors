import SwiftUI

struct MemoryDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var sys: SystemSensorManager

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .disk)
                VStack(spacing: 16) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 50))
                        .foregroundStyle(.indigo)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(sys.physicalMemory), countStyle: .memory))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                    Text(locManager.t("section.totalPhysicalMemory"))
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.info"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.physicalMemory"), value: ByteCountFormatter.string(fromByteCount: Int64(sys.physicalMemory), countStyle: .memory), icon: "memorychip")
                    DataRow(label: locManager.t("detail.memory.rawBytes"), value: "\(sys.physicalMemory)", icon: "number")
                }
                .glassCard()

                SDKSectionCard(title: L("This App"), subtitle: "os_proc_available_memory() · task_vm_info.phys_footprint") {
                    DataRow(label: locManager.t("detail.memory.footprint"), value: SDKFormat.bytes(sys.appMemoryFootprint), icon: "app.badge")
                    DataRow(label: locManager.t("detail.memory.stillAvailableToApp"), value: SDKFormat.bytes(sys.appAvailableMemory), icon: "arrow.up.bin")
                    if let fp = sys.appMemoryFootprint, sys.appAvailableMemory > 0 {
                        let limit = Double(fp + sys.appAvailableMemory)
                        ProgressView(value: Double(fp), total: limit) {
                            Text(String(format: locManager.t("detail.memory.footprintVsJetsamLimit"), SDKFormat.bytes(UInt64(limit))))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .tint(.indigo)
                    }
                    if sys.appAvailableMemory == 0 {
                        SensorLimitNote(text: L("os_proc_available_memory() returns 0 when the process has no memory limit (for example in the simulator); on device it reports the real headroom."), icon: "info.circle")
                    }
                }

                SDKSectionCard(title: L("System VM"), subtitle: "host_statistics64(HOST_VM_INFO64)") {
                    if let vm = sys.vmStatistics {
                        memoryBar(vm)
                        DataRow(label: locManager.t("detail.memory.free"), value: SDKFormat.bytes(vm.free), icon: "circle")
                        DataRow(label: locManager.t("status.active"), value: SDKFormat.bytes(vm.active), icon: "circle.fill")
                        DataRow(label: locManager.t("detail.memory.inactive"), value: SDKFormat.bytes(vm.inactive), icon: "circle.lefthalf.filled")
                        DataRow(label: locManager.t("detail.memory.wired"), value: SDKFormat.bytes(vm.wired), icon: "lock")
                        DataRow(label: locManager.t("detail.memory.compressed"), value: SDKFormat.bytes(vm.compressed), icon: "rectangle.compress.vertical")
                        DataRow(label: locManager.t("detail.memory.purgeable"), value: SDKFormat.bytes(vm.purgeable), icon: "trash")
                        DataRow(label: locManager.t("detail.memory.pageSize"), value: SDKFormat.bytes(UInt64(vm.pageSize)), icon: "square.grid.3x3")
                    } else {
                        SensorLimitNote(text: L("VM statistics are unavailable right now."))
                    }
                    SensorLimitNote(text: L("Values come from Mach VM page counts; they are not a per-app breakdown. Other apps' memory use is not visible."), icon: "info.circle")
                }
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "14", accent: SO.memAccent)
        .navigationTitle(locManager.t("sensor.memory"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    private func memoryBar(_ vm: SystemSensorManager.VMStatistics) -> some View {
        let parts: [(Color, UInt64)] = [(.orange, vm.wired), (.indigo, vm.active), (.purple, vm.compressed), (.teal, vm.inactive), (.green, vm.free)]
        let total = max(1, parts.reduce(0) { $0 + $1.1 })
        return GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    Rectangle()
                        .fill(p.0)
                        .frame(width: geo.size.width * CGFloat(Double(p.1) / Double(total)))
                }
            }
        }
        .frame(height: 14)
        .clipShape(Capsule())
        .accessibilityLabel(locManager.t("detail.memory.memoryDistributionWiredActiveCompressedInactive"))
    }
}
