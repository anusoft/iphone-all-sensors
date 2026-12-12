import SwiftUI

enum ShowOff3DShortcut: String, CaseIterable, Identifiable {
    case models
    case magneticMap

    var id: String { rawValue }
    var sensorID: String { self == .models ? "06" : "05" }
    var variant: Int { self == .models ? 1 : 4 }
    var icon: String { self == .models ? "cube" : "viewfinder" }
    var accent: Color { self == .models ? SO.motionAccent : SO.magAccent }

    func matches(_ query: String, language: AppLanguage) -> Bool {
        let sensor = SOSensors.all[SOSensors.index(of: sensorID)]
        let terms = [
            title(language: language),
            title(language: .english),
            sensor.localizedVariantName(at: variant, language: language),
            sensor.localizedTitle(language: language),
            Translations.get("showoff.3d.title", language: language),
        ]
        let keywords = self == .models
            ? ["USDZ", "OBJ", "3D phone", "3D model import"]
            : ["LiDAR", "magnetic detector", "magnetometer", "magnetic field map"]
        return (terms + keywords).contains { $0.localizedStandardContains(query) }
    }

    func title(language: AppLanguage) -> String {
        Translations.get("showoff.3d.\(rawValue)", language: language)
    }
}

struct ShowOff3DShortcuts: View {
    var shortcuts = ShowOff3DShortcut.allCases
    var onSelect: ((ShowOff3DShortcut) -> Void)?

    @EnvironmentObject private var localization: LocalizationManager
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var layout: AnyLayout {
        if sizeClass == .regular && !typeSize.isAccessibilitySize {
            AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        } else {
            AnyLayout(VStackLayout(spacing: 8))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localization.t("showoff.3d.title"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            layout {
                ForEach(shortcuts) { shortcut in
                    ShowOff3DShortcutButton(shortcut: shortcut, onSelect: onSelect)
                }
            }
        }
    }
}

struct ShowOff3DShortcutButton: View {
    let shortcut: ShowOff3DShortcut
    var onSelect: ((ShowOff3DShortcut) -> Void)?

    @EnvironmentObject private var localization: LocalizationManager
    @State private var presenting = false

    var body: some View {
        Button {
            if let onSelect { onSelect(shortcut) } else { presenting = true }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: shortcut.icon)
                    .font(.headline)
                    .foregroundStyle(shortcut.accent)
                    .frame(width: 36, height: 36)
                    .background(shortcut.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shortcut.title(language: localization.currentLanguage))
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: shortcut == .models ? "USDZ · OBJ" : "AR")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .appMaterialSurface(cornerRadius: 14, material: .thinMaterial)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("showoff.3d.\(shortcut.rawValue)")
        .fullScreenCover(isPresented: $presenting) {
            ShowOffMode(initialSensorID: shortcut.sensorID, initialVariant: shortcut.variant, showsTutorial: false)
        }
    }
}
