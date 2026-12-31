// Per-sensor raw SDK JSON inspector UI (owned by the Sensors/JSON work package).
import SwiftUI
import UIKit

// MARK: - Entry button ("{ } SDK JSON") used by ShowOffEntryModifier

/// Compact button that presents the raw SDK JSON inspector for a sensor page.
struct SDKInspectorButton: View {
    let sensorID: String
    var accent: Color = .accentColor
    @State private var present = false

    var body: some View {
        Button {
            present = true
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text("{ }")
                        .font(.system(size: 14, weight: .heavy, design: .monospaced))
                    Text(Translations.get("sdkInspector.sdkJson", language: .current))
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(Translations.get("sdkInspector.sdkJson", language: .current))
                    .font(.system(size: 13, weight: .semibold))
                Image(systemName: "curlybraces")
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(.primary)
            .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(accent.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Translations.get("sdkInspector.showRawSdkJson", language: .current))
        .accessibilityHint(Translations.get("sdkInspector.opensTheLiveDataExactlyAs", language: .current))
        .sheet(isPresented: $present) {
            SDKInspectorView(sensorID: sensorID, accent: accent)
        }
    }
}

// MARK: - Inspector sheet

struct SDKInspectorView: View {
    let sensorID: String
    var accent: Color = TB.network

    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: SDKSnapshot?
    @State private var jsonText = ""
    @State private var paused = false
    @State private var query = ""
    @State private var lastUpdated = Date()

    var body: some View {
        NavigationStack {
            ScrollView {
                AdaptivePanelGrid(minWidth: 300, maximumColumns: 2) {
                    VStack(spacing: 12) {
                        header
                        if let notes = snapshot?.notes, !notes.isEmpty {
                            ForEach(notes, id: \.self) { TBLimitNote(text: $0) }
                        }
                    }
                    jsonPanel
                }
                .padding(16)
                .frame(maxWidth: 1160)
                .frame(maxWidth: .infinity)
            }
            .background(TB.bg.ignoresSafeArea())
            .navigationTitle(Translations.get("sdkInspector.sdkJson", language: .current))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(TB.bg, for: .navigationBar)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Filter keys"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(Translations.get("logger.settings.done", language: .current)) { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        paused.toggle()
                    } label: {
                        Image(systemName: paused ? "play.fill" : "pause.fill")
                    }
                    .accessibilityLabel(paused ? L("Resume live updates") : L("Pause live updates"))

                    Menu {
                        Button { Clipboard.copy(jsonText, what: "raw JSON") } label: {
                            Label(Translations.get("dataviewer.entry.copyJSON", language: .current), systemImage: "curlybraces")
                        }
                        Button { Clipboard.copy(snapshot?.api ?? "", what: "API name") } label: {
                            Label(cl("copy.api"), systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        Button {
                            let api = snapshot?.api ?? "SDK"
                            let docs = snapshot?.docs ?? ""
                            Clipboard.copy("API: \(api)\nDocs: \(docs)\n\n\(jsonText)", what: "API + JSON")
                        } label: { Label(cl("copy.apiJson"), systemImage: "doc.on.doc.fill") }
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel(Translations.get("dataviewer.entry.copyJSON", language: .current))

                    ShareLink(item: jsonText,
                              subject: Text("\(snapshot?.api ?? "SDK") JSON"),
                              preview: SharePreview("\(snapshot?.api ?? "SDK") JSON")) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(Translations.get("sdkInspector.shareJson", language: .current))
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(accent)
        .copyToast()
        // Structural 2 Hz refresh loop: restarts only when `paused` flips, so
        // frequent parent re-renders (10 Hz motion pages) can't reset it.
        .task(id: paused) {
            if snapshot == nil || !paused { takeSnapshot() }
            while !paused, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !paused, !Task.isCancelled else { break }
                takeSnapshot()
            }
        }
        // Filtering while paused re-renders the held snapshot (no new sample).
        .onChange(of: query) { _, _ in render() }
    }

    // MARK: Sections

    private var header: some View {
        TBPanel(title: snapshot?.framework ?? "SDK", icon: "curlybraces", accent: accent,
                trailing: paused ? L("PAUSED") : L("LIVE · 2 Hz")) {
            Text(snapshot?.api ?? "…")
                .font(TB.mono(15, .bold))
                .foregroundStyle(.white)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let docs = snapshot?.docs, let url = URL(string: docs) {
                Link(destination: url) {
                    Label(Translations.get("sdkInspector.appleDocumentation", language: .current), systemImage: "book")
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .tint(accent)
            }
            BadgeRows(spacing: 8) {
                TBPill(text: paused ? "Paused" : "Live", color: paused ? .orange : .green)
                TBPill(text: L("Sensor \(sensorID)"), color: accent)
                Text(lastUpdated, format: .dateTime.hour().minute().second())
                    .font(TB.mono(11))
                    .foregroundStyle(TB.dim)
            }
        }
    }

    private var jsonPanel: some View {
        TBPanel(title: query.isEmpty ? "Payload" : L("Payload · filtered “\(query)”"),
                icon: "doc.plaintext", accent: accent,
                trailing: L("\(jsonText.count) chars")) {
            Text(jsonText.isEmpty ? "{}" : jsonText)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(accent.opacity(0.95))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: Data

    private func takeSnapshot() {
        snapshot = SDKSnapshotBuilder.build(sensorID: sensorID, sensors: AppDelegate.sensorManager)
        lastUpdated = Date()
        render()
    }

    private func render() {
        guard let snap = snapshot else { return }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: Any = q.isEmpty ? snap.json : (SDKJSONFilter.filter(snap.json, query: q) ?? [String: Any]())
        jsonText = TBJSON.string(payload)
    }
}

// MARK: - Key filter

enum SDKJSONFilter {
    /// Keeps every key whose name contains `query` (case-insensitive) together with
    /// its whole subtree, plus the ancestors needed to reach it. Returns nil when
    /// nothing matches.
    static func filter(_ value: Any, query: String) -> Any? {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                if k.localizedCaseInsensitiveContains(query) {
                    out[k] = v
                } else if let sub = filter(v, query: query) {
                    out[k] = sub
                }
            }
            return out.isEmpty ? nil : out
        }
        if let arr = value as? [Any] {
            let kept = arr.compactMap { filter($0, query: query) }
            return kept.isEmpty ? nil : kept
        }
        return nil
    }
}

// MARK: - Shared helpers for detail views (adaptive light/dark)

/// Honest platform-limit callout for the (light/dark adaptive) sensor detail pages.
/// Toolbox pages use `TBLimitNote`; detail views can run in light mode, so this
/// variant uses semantic colors.
struct SensorLimitNote: View {
    let text: String
    var icon: String = "lock.shield"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// Titled card with DataRow-style content, used for the new SDK sections.
struct SDKSectionCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

/// Formatting helpers shared by the detail views.
enum SDKFormat {
    static func bytes(_ v: UInt64?) -> String {
        guard let v else { return "--" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: v), countStyle: .memory)
    }

    static func fileBytes(_ v: Int64?) -> String {
        guard let v else { return "--" }
        return ByteCountFormatter.string(fromByteCount: v, countStyle: .file)
    }

    static func number(_ v: Double?, _ format: String, unit: String = "") -> String {
        guard let v, v.isFinite else { return "--" }
        let s = String(format: format, v)
        return unit.isEmpty ? s : "\(s) \(unit)"
    }

    static func yesNo(_ b: Bool) -> String { b ? L("Yes") : L("No") }

    static func time(_ d: Date?) -> String {
        guard let d else { return "--" }
        return d.formatted(date: .omitted, time: .standard)
    }
}

// MARK: - Copy kit

func cl(_ key: String) -> String { Translations.get(key, language: .current) }
//
// Every informative row (`DataRow` on sensor pages, `TBRow` in the Toolbox) reports its
// label + value up the view tree through `CopySectionsKey`. A page-level menu
// (`CopyMenu`) reads what is currently displayed and offers: displayed data, raw JSON,
// API name, or everything. Rows also have a long-press menu to copy one field, panels
// have a copy button for their section, and consoles copy their whole log.

struct CopyItem: Equatable {
    let label: String
    let value: String
}

struct CopySection: Equatable {
    var title: String?
    var items: [CopyItem]
}

struct CopySectionsKey: PreferenceKey {
    static var defaultValue: [CopySection] = []
    static func reduce(value: inout [CopySection], nextValue: () -> [CopySection]) {
        value.append(contentsOf: nextValue())
    }
}

/// Reference box so preference updates (10 Hz on motion pages) never invalidate views;
/// the menu reads it only when tapped.
final class CopyBox {
    var sections: [CopySection] = []
}

enum Clipboard {
    @MainActor
    static func copy(_ text: String, what: String) {
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        CopyToastCenter.shared.show(cl("copy.copied"))
    }
}

@MainActor
final class CopyToastCenter: ObservableObject {
    static let shared = CopyToastCenter()
    @Published var message: String?
    private var generation = 0

    func show(_ text: String) {
        generation += 1
        let mine = generation
        message = text
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard let self, self.generation == mine else { return }
            self.message = nil
        }
    }
}

struct CopyToastModifier: ViewModifier {
    @ObservedObject private var center = CopyToastCenter.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message = center.message {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
                        .padding(.bottom, 92)   // clears the floating tab bar on sensor pages
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(message)
                        .accessibilityIdentifier("copy.toast")
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: center.message)
    }
}

extension View {
    /// Shows a short "Copied …" confirmation over this view.
    func copyToast() -> some View { modifier(CopyToastModifier()) }

    /// Long-press to copy this field (value, or "label: value"), and report it to the page menu.
    func copyable(label: String, value: String) -> some View {
        modifier(CopyableModifier(label: label, value: value))
    }
}

struct CopyableModifier: ViewModifier {
    let label: String
    let value: String

    /// The menu stays the same while the reading changes, so it looks the value up when tapped.
    private final class Reading { var value = "" }
    @State private var reading = Reading()

    func body(content: Content) -> some View {
        reading.value = value
        return content
            .contentShape(Rectangle())
            .contextMenu {
                Steady(key: label) {
                    Button { Clipboard.copy(reading.value, what: label) } label: {
                        Label(cl("copy.value"), systemImage: "doc.on.doc")
                    }
                    Button { Clipboard.copy("\(label): \(reading.value)", what: "field") } label: {
                        Label(cl("copy.field"), systemImage: "text.alignleft")
                    }
                }
            }
            .preference(key: CopySectionsKey.self,
                        value: [CopySection(title: nil, items: [CopyItem(label: label, value: value)])])
    }
}

enum CopyFormat {
    /// Merges neighbouring sections that share a title (rows outside a panel have none).
    static func merged(_ sections: [CopySection]) -> [CopySection] {
        var out: [CopySection] = []
        for s in sections where !s.items.isEmpty {
            if let last = out.last, last.title == s.title {
                out[out.count - 1].items += s.items
            } else {
                out.append(s)
            }
        }
        return out
    }

    static func text(_ sections: [CopySection]) -> String {
        merged(sections).map { s in
            let lines = s.items.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
            if let t = s.title, !t.isEmpty { return "## \(t)\n\(lines)" }
            return lines
        }.joined(separator: "\n\n")
    }

    /// Structured JSON of what the page shows (used by Toolbox pages, which have no SDK snapshot).
    static func json(title: String, api: String?, sections: [CopySection]) -> String {
        var out: [String: Any] = ["page": title]
        if let api { out["api"] = api }
        // Ordered arrays (TBJSON sorts dictionary keys, which would scramble rows and log lines).
        out["sections"] = merged(sections).map { s -> [String: Any] in
            ["title": s.title ?? "", "fields": s.items.map { ["label": $0.label, "value": $0.value] }]
        }
        return TBJSON.string(out)
    }
}

/// Toolbar / header menu: displayed data, raw JSON, API name, everything.
struct CopyMenu: View {
    let box: CopyBox
    let title: String
    var api: String? = nil
    /// Sensor pages: raw JSON + API name come from the live SDK snapshot.
    var sensorID: String? = nil
    var accent: Color = .accentColor
    /// Pages whose data isn't built from rows (Manual Camera) supply their own raw JSON.
    var rawJSON: (() -> String)? = nil

    private struct Payload { var api: String?; var docs: String?; var json: String; var text: String }

    private func payload() -> Payload {
        let text = CopyFormat.text(box.sections)
        if let sensorID {
            let snap = SDKSnapshotBuilder.build(sensorID: sensorID, sensors: AppDelegate.sensorManager)
            return Payload(api: snap.api, docs: snap.docs, json: TBJSON.string(snap.json), text: text)
        }
        if let rawJSON { return Payload(api: api, docs: nil, json: rawJSON(), text: text) }
        return Payload(api: api, docs: nil,
                       json: CopyFormat.json(title: title, api: api, sections: box.sections), text: text)
    }

    var body: some View {
        Menu {
            Button {
                let p = payload()
                Clipboard.copy(p.text.isEmpty ? "(nothing displayed)" : p.text, what: "displayed data")
            } label: { Label(cl("copy.displayed"), systemImage: "list.bullet.rectangle") }

            Button {
                Clipboard.copy(payload().json, what: "raw JSON")
            } label: { Label(cl("copy.json"), systemImage: "curlybraces") }

            if api != nil || sensorID != nil {
                Button {
                    let p = payload()
                    Clipboard.copy(p.api ?? title, what: "API name")
                } label: { Label(cl("copy.api"), systemImage: "chevron.left.forwardslash.chevron.right") }
            }

            Button {
                let p = payload()
                var parts = ["# \(title)"]
                if let a = p.api { parts.append("API: \(a)") }
                if let d = p.docs, !d.isEmpty { parts.append("Docs: \(d)") }
                parts.append("\n## Displayed data\n\(p.text.isEmpty ? "(nothing displayed)" : p.text)")
                parts.append("\n## Raw JSON\n\(p.json)")
                Clipboard.copy(parts.joined(separator: "\n"), what: "everything")
            } label: { Label(cl("copy.all"), systemImage: "doc.on.doc.fill") }
        } label: {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(cl("copy.menu"))
        .accessibilityIdentifier("copy.menu")
    }
}

/// Adds the page-level copy menu (top-right) + toast to any page built from `DataRow`s.
struct CopyPageModifier: ViewModifier {
    let title: String
    var api: String? = nil
    @State private var box = CopyBox()

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(CopySectionsKey.self) { box.sections = $0 }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { CopyMenu(box: box, title: title, api: api) }
            }
            .copyToast()
    }
}

extension View {
    func copyPageMenu(title: String, api: String? = nil) -> some View {
        modifier(CopyPageModifier(title: title, api: api))
    }
}
