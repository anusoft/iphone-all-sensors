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
        TBPage(title: "Toolbox") {
            ForEach(ToolboxItem.all) { item in
                NavigationLink(value: item) {
                    ToolboxRow(item: item)
                }
                .buttonStyle(.plain)
            }
            TBLimitNote(text: "Everything runs on this device. Network tools only contact a host when you tap Run.",
                        icon: "lock.iphone")
        }
        .navigationDestination(for: ToolboxItem.self) { item in
            ToolboxHubView.destination(for: item.id)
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
                    Text("Toolbox")
                        .font(.headline.weight(.heavy))
                    Text("Network · Bluetooth · NFC · Camera · On-device AI")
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
    }
}
