import SwiftUI
import AVFoundation

struct TorchDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var cam: CameraSensorManager
    @State private var torchLevel: Float = 0

    var body: some View {
        ScrollView {
            AdaptiveCardGrid(spacing: 16) {
                LoggerInlineCard(sensorID: .torch)
                VStack(spacing: 16) {
                    Image(systemName: torchLevel > 0 ? "flashlight.on.fill" : "flashlight.off.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(torchLevel > 0 ? .yellow : .gray)
                    Text(torchLevel > 0 ? locManager.t("value.on") : locManager.t("value.off"))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.torchLevel"))
                        .font(.headline)
                    Slider(value: $torchLevel, in: 0...1)
                        .tint(.yellow)
                        .onChange(of: torchLevel) { _, newValue in
                            cam.setTorch(level: newValue)
                        }
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.details"))
                        .font(.headline)
                    DataRow(label: locManager.t("label.available"), value: cam.isTorchAvailable ? locManager.t("value.yes") : locManager.t("value.no"), icon: "flashlight.on.fill")
                    DataRow(label: locManager.t("label.level"), value: LocalizedDisplayValue.numberNoSpace("%.0f", Double(torchLevel) * 100, unitKey: "unit.percent", localization: locManager), icon: "slider.horizontal.3")
                }
                .glassCard()

                // Live AVCaptureDevice torch state (pull-style, 2 Hz).
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    SDKSectionCard(title: "Torch Hardware", subtitle: "AVCaptureDevice") {
                        if let d = AVCaptureDevice.default(for: .video), d.hasTorch {
                            DataRow(label: locManager.t("detail.torch.torchlevelActual"), value: String(format: "%.2f", d.torchLevel), icon: "dial.medium")
                            DataRow(label: locManager.t("detail.torch.istorchactive"), value: SDKFormat.yesNo(d.isTorchActive), icon: "bolt.fill")
                            DataRow(label: locManager.t("detail.torch.istorchavailable"), value: SDKFormat.yesNo(d.isTorchAvailable), icon: "checkmark.circle")
                            DataRow(label: locManager.t("detail.torch.maxAvailableLevel"), value: String(format: "%.2f", AVCaptureDevice.maxAvailableTorchLevel), icon: "arrow.up.to.line")
                            DataRow(label: locManager.t("detail.torch.autoModeSupported"), value: SDKFormat.yesNo(d.isTorchModeSupported(.auto)), icon: "a.circle")
                            if !d.isTorchAvailable {
                                SensorLimitNote(text: "The torch is temporarily unavailable (usually because the device is too hot or the camera is in use by another app).", icon: "thermometer.high")
                            }
                        } else {
                            SensorLimitNote(text: "No torch on this device (or simulator).")
                        }
                    }
                }
            }
            .padding()
        }
        .appBackground()
        .showOffEntry(sensorID: "21", accent: SO.torchAccent)
        .navigationTitle(locManager.t("sensor.torch"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
        .onAppear { torchLevel = cam.torchLevel }
    }
}
