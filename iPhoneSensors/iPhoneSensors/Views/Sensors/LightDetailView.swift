import SwiftUI

struct LightDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var env: EnvironmentSensorManager

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .brightness)
                VStack(spacing: 16) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(.yellow)
                    Text(LocalizedDisplayValue.numberNoSpace("%.0f", env.screenBrightness * 100, unitKey: "unit.percent", localization: locManager))
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                    Text(locManager.t("section.screenBrightness"))
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.adjustBrightness"))
                        .font(.headline)
                    Slider(value: Binding(
                        get: { env.screenBrightness },
                        set: { env.setScreenBrightness($0) }
                    ), in: 0...1)
                    .tint(.yellow)
                }
                .glassCard()

                // Pull-style UIScreen values; TimelineView keeps EDR headroom live
                // (it changes with ambient light and HDR content on XDR displays).
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let screen = UIScreen.main
                    SDKSectionCard(title: L("Display"), subtitle: "UIScreen") {
                        DataRow(label: locManager.t("detail.light.currentEdrHeadroom"), value: String(format: "%.2f×", screen.currentEDRHeadroom), icon: "sun.max.trianglebadge.exclamationmark")
                        DataRow(label: locManager.t("detail.light.potentialEdrHeadroom"), value: String(format: "%.2f×", screen.potentialEDRHeadroom), icon: "sparkles")
                        DataRow(label: locManager.t("detail.light.referenceMode"), value: Self.referenceModeName(screen.referenceDisplayModeStatus), icon: "checkmark.seal")
                        DataRow(label: locManager.t("detail.light.maxFrameRate"), value: LocalizedDisplayValue.number("%.0f", Double(screen.maximumFramesPerSecond), unitKey: "unit.hz", localization: locManager), icon: "speedometer")
                        DataRow(label: locManager.t("detail.light.softwareDimming"), value: SDKFormat.yesNo(screen.wantsSoftwareDimming), icon: "moon")
                        DataRow(label: locManager.t("detail.light.nativeResolution"), value: "\(Int(screen.nativeBounds.width))×\(Int(screen.nativeBounds.height)) @\(String(format: "%.0f", screen.nativeScale))x", icon: "rectangle.dashed")
                    }
                }

                SensorLimitNote(text: L("iOS has no public ambient-light sensor (lux) API. This page shows screen brightness, which follows auto-brightness, plus the display's EDR headroom (higher in bright surroundings on HDR screens)."))
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "19", accent: SO.lightAccent)
        .navigationTitle(locManager.t("label.ambientLight"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    static func referenceModeName(_ s: UIScreen.ReferenceDisplayModeStatus) -> String {
        switch s {
        case .notSupported: return L("Not supported")
        case .notEnabled: return L("Not enabled")
        case .limited: return L("Limited")
        case .enabled: return L("Enabled")
        @unknown default: return L("Unknown")
        }
    }
}
