import SwiftUI

// MARK: - Toolbox hub
//
// Single entry point for the interactive toolboxes. Each toolbox owns its own
// engine (Services/*) and screen (Views/Toolbox/*); this hub only routes.

struct ToolboxItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color

    static let all: [ToolboxItem] = [
        .init(id: "network", title: "Network Toolbox",
              subtitle: "Wi-Fi · Cellular · VPN · IP geo · ping · traceroute · DNS",
              icon: "network", accent: TB.network),
        .init(id: "bluetooth", title: "Bluetooth Toolbox",
              subtitle: "BLE scanner · RSSI radar · GATT explorer · beacons",
              icon: "dot.radiowaves.left.and.right", accent: TB.bluetooth),
        .init(id: "nfc", title: "NFC Toolbox",
              subtitle: "Read · write · tag info · NDEF records",
              icon: "wave.3.right.circle", accent: TB.nfc),
        .init(id: "camera", title: "Manual Camera",
              subtitle: "ISO · shutter · focus · WB · RAW · lenses · depth",
              icon: "camera.aperture", accent: TB.camera),
        .init(id: "ai", title: "On-Device AI",
              subtitle: "Speech-to-text · TTS · OCR · Vision · language · LLM",
              icon: "brain.head.profile", accent: TB.ai),
    ]
}

struct ToolboxHubView: View {
    var body: some View {
        TBPage(title: Translations.get("toolbox.hub.toolbox", language: .current)) {
            ForEach(ToolboxItem.all) { item in
                // Direct destination links: the hub is pushed from a link inside the
                // Dashboard's LazyVStack, where value-based links fail to resolve a
                // `navigationDestination` registered here (yellow-triangle placeholder).
                NavigationLink {
                    ToolboxHubView.destination(for: item.id)
                } label: {
                    ToolboxRow(item: item)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("toolbox.row.\(item.id)")
            }
            TBLimitNote(text: "Everything runs on this device. Network tools only contact a host when you tap Run.",
                        icon: "lock.iphone")
        }
    }

    @ViewBuilder
    static func destination(for id: String) -> some View {
        switch id {
        case "network": NetworkToolboxView()
        case "bluetooth": BluetoothToolboxView()
        case "nfc": NFCToolboxView()
        case "camera": CameraToolboxView()
        case "ai": AIToolboxView()
        default: ToolboxPlaceholder(title: id)
        }
    }
}

private struct ToolboxRow: View {
    let item: ToolboxItem

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(item.accent)
                .frame(width: 46, height: 46)
                .background(item.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(TB.dim)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(TB.dim)
        }
        .padding(14)
        .background(TB.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(item.accent.opacity(0.22), lineWidth: 0.7))
        .contentShape(Rectangle())
    }
}

/// Dashboard card that pushes the Toolbox hub (Dashboard is already inside a NavigationStack).
struct DashboardToolboxButton: View {
    @EnvironmentObject private var locManager: LocalizationManager

    var body: some View {
        NavigationLink {
            ToolboxHubView()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.title3.weight(.bold))
                    .frame(width: 46, height: 46)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(locManager.t("toolbox.hub.toolbox"))
                        .font(.headline.weight(.heavy))
                    Text(locManager.t("toolbox.hub.networkBluetoothNfcCameraOnDevice"))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                        .opacity(0.86)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward")
                    .font(.headline.weight(.bold))
                    .opacity(0.74)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 82)
            .background(
                LinearGradient(colors: [Color(red: 0.05, green: 0.45, blue: 0.75), Color(red: 0.10, green: 0.75, blue: 0.62)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dashboard.toolbox")
    }
}

// MARK: - Deep link router
//
// `allsensors://1moby.allsensors/toolbox/<id>` (id = network|bluetooth|nfc|camera|ai)
// opens that toolbox over the current UI — e.g. from an NFC tag written by the
// NFC Toolbox's "app link" record.

struct ToolboxRoute: Identifiable, Equatable {
    let id: String
}

@MainActor
final class ToolboxRouter: ObservableObject {
    static let shared = ToolboxRouter()
    @Published var route: ToolboxRoute?

    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "allsensors" else { return false }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.first?.lowercased() == "toolbox" else { return false }
        let id = parts.count > 1 ? parts[1].lowercased() : "hub"
        guard id == "hub" || ToolboxItem.all.contains(where: { $0.id == id }) else { return false }
        route = ToolboxRoute(id: id)
        return true
    }
}

/// Full-screen host for a deep-linked toolbox, with a Done button.
struct ToolboxDeepLinkHost: View {
    let route: ToolboxRoute
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if route.id == "hub" { ToolboxHubView() } else { ToolboxHubView.destination(for: route.id) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(Translations.get("logger.settings.done", language: .current)) { dismiss() }
                }
            }
        }
    }
}
