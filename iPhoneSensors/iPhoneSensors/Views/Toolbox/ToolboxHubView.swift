import SwiftUI
import AVFoundation
import CoreNFC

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

    static var all: [ToolboxItem] { [
        .init(id: "sign", title: L("ป้ายไฟ · LED Sign"),
              subtitle: L("Scrolling text · Touch drawing · Neon, fire, water & 3D"),
              icon: "textformat.abc.dottedunderline", accent: .pink),
        .init(id: "network", title: L("Network Toolbox"),
              subtitle: L("Wi-Fi · VPN · IP geo · ping · trace · dig · secure DNS · netcat · WebSocket · SIP · router"),
              icon: "network", accent: TB.network),
        .init(id: "bluetooth", title: L("Bluetooth Toolbox"),
              subtitle: L("BLE scanner · RSSI radar · GATT explorer · beacons"),
              icon: "dot.radiowaves.left.and.right", accent: TB.bluetooth),
        .init(id: "nfc", title: L("NFC Toolbox"),
              subtitle: L("Read · write · tag info · NDEF records"),
              icon: "wave.3.right.circle", accent: TB.nfc),
        .init(id: "camera", title: L("Manual Camera"),
              subtitle: L("ISO · shutter · focus · WB · RAW · lenses · depth"),
              icon: "camera.aperture", accent: TB.camera),
        .init(id: "ai", title: L("On-Device AI"),
              subtitle: L("Speech-to-text · TTS · OCR · Vision · language · LLM"),
              icon: "brain.head.profile", accent: TB.ai),
    ] }
}

/// Static, permission-free hardware checks so unusable toolboxes sink to the bottom of the hub.
enum ToolboxAvailability {
    static func check(_ id: String) -> (ok: Bool, reason: String?) {
        switch id {
        case "nfc":
            return NFCReaderSession.readingAvailable ? (true, nil)
                : (false, L("This device can't read NFC tags (no NFC reader — iPads and the Simulator). Open it to see what is still possible."))
        case "camera":
            let has = AVCaptureDevice.default(for: .video) != nil
            return has ? (true, nil) : (false, L("No camera available (Simulator or restricted device)."))
        default:
            return (true, nil)
        }
    }
}

struct ToolboxHubView: View {
    private var available: [ToolboxItem] { ToolboxItem.all.filter { ToolboxAvailability.check($0.id).ok } }
    private var unavailable: [ToolboxItem] { ToolboxItem.all.filter { !ToolboxAvailability.check($0.id).ok } }

    var body: some View {
        TBPage(title: Translations.get("toolbox.hub.toolbox", language: .current), showsCopy: false, sectioned: true) {
            AdaptiveCardGrid(minWidth: 270) {
                ForEach(available) { item in row(item) }
            }
            if !unavailable.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("NOT AVAILABLE ON THIS DEVICE")).font(.caption.weight(.heavy)).foregroundStyle(TB.dim)
                    Text(L("Still openable — each page explains what is and isn't possible.")).font(.caption2).foregroundStyle(TB.dim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
                AdaptiveCardGrid(minWidth: 270) {
                    ForEach(unavailable) { item in row(item) }
                }
            }
            TBLimitNote(text: L("Everything runs on this device. Network tools only contact a host when you tap Run."),
                        icon: "lock.iphone")
        }
    }

    private func row(_ item: ToolboxItem) -> some View {
        let a = ToolboxAvailability.check(item.id)
        // Direct destination links (value-based links failed to resolve their
        // destination when the hub was pushed from a lazy container).
        return NavigationLink {
            // Tools are full working screens: give them the whole height.
            ToolboxHubView.destination(for: item.id)
                .toolbar(.hidden, for: .tabBar)
        } label: {
            ToolboxRow(item: item, unavailableReason: a.reason)
        }
        .buttonStyle(.plain)
        .opacity(a.ok ? 1 : 0.6)
        .accessibilityIdentifier("toolbox.row.\(item.id)")
    }

    @ViewBuilder
    static func destination(for id: String) -> some View {
        switch id {
        case "sign": LightSignView()
        case "network": NetworkToolboxView()
        case "bluetooth": BluetoothToolboxView()
        case "nfc": NFCToolboxView()
        case "camera": CameraToolboxView()
        case "ai": AIToolboxView()
        case "pipelines": AIPipelinesHubView()
        default:
            if id.hasPrefix("pipeline:"), let c = AIPipelineCase.all.first(where: { "pipeline:" + $0.id == id }) {
                c.destination
            } else {
                ToolboxPlaceholder(title: id)
            }
        }
    }
}

private struct ToolboxRow: View {
    let item: ToolboxItem
    var unavailableReason: String?
    @AppStorage("appLanguage") private var language: AppLanguage = .english

    private var subtitle: String {
        if item.id == "sign" && language == .thai {
            return "ข้อความวิ่ง · วาดด้วยนิ้ว · นีออน ไฟ น้ำ และ 3 มิติ"
        }
        return item.subtitle
    }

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
                Text(unavailableReason ?? subtitle)
                    .font(.caption)
                    .foregroundStyle(unavailableReason == nil ? TB.dim : .orange)
                    .fixedSize(horizontal: false, vertical: true)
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

// MARK: - Deep link router
//
// `allsensors://1moby.allsensors/toolbox/<id>` (id = sign|network|bluetooth|nfc|camera|ai)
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
