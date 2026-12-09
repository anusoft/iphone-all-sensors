import SwiftUI

struct LightDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var env: EnvironmentSensorManager

    var body: some View {
        ScrollView {
            AdaptiveCardGrid(spacing: 20) {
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
                    SDKSectionCard(title: "Display", subtitle: "UIScreen") {
                        DataRow(label: "Current EDR headroom", value: String(format: "%.2f×", screen.currentEDRHeadroom), icon: "sun.max.trianglebadge.exclamationmark")
                        DataRow(label: "Potential EDR headroom", value: String(format: "%.2f×", screen.potentialEDRHeadroom), icon: "sparkles")
                        DataRow(label: "Reference mode", value: Self.referenceModeName(screen.referenceDisplayModeStatus), icon: "checkmark.seal")
                        DataRow(label: "Max frame rate", value: "\(screen.maximumFramesPerSecond) Hz", icon: "speedometer")
                        DataRow(label: "Software dimming", value: SDKFormat.yesNo(screen.wantsSoftwareDimming), icon: "moon")
                        DataRow(label: "Native resolution", value: "\(Int(screen.nativeBounds.width))×\(Int(screen.nativeBounds.height)) @\(String(format: "%.0f", screen.nativeScale))x", icon: "rectangle.dashed")
                    }
                }

                SensorLimitNote(text: "iOS has no public ambient-light sensor (lux) API. This page shows screen brightness, which follows auto-brightness, plus the display's EDR headroom (higher in bright surroundings on HDR screens).")
            }
            .padding()
        }
        .appBackground()
        .loggerInlineCard(.brightness)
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
        case .notSupported: return "Not supported"
        case .notEnabled: return "Not enabled"
        case .limited: return "Limited"
        case .enabled: return "Enabled"
        @unknown default: return "Unknown"
        }
    }
}
