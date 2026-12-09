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
            HStack(spacing: 6) {
                Text("{ }")
                    .font(.system(size: 14, weight: .heavy, design: .monospaced))
                Text(Translations.get("sdkInspector.sdkJson", language: .current))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(accent)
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
    @State private var copied = false
    @State private var lastUpdated = Date()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if let notes = snapshot?.notes, !notes.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(notes, id: \.self) { TBLimitNote(text: $0) }
                        }
                    }
                    jsonPanel
                }
                .padding(16)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .background(TB.bg.ignoresSafeArea())
            .navigationTitle(Translations.get("sdkInspector.sdkJson", language: .current))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(TB.bg, for: .navigationBar)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Filter keys")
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
                    .accessibilityLabel(paused ? "Resume live updates" : "Pause live updates")

                    Button {
                        UIPasteboard.general.string = jsonText
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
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
                trailing: paused ? "PAUSED" : "LIVE · 2 Hz") {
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
            HStack(spacing: 8) {
                TBPill(text: paused ? "Paused" : "Live", color: paused ? .orange : .green)
                TBPill(text: "Sensor \(sensorID)", color: accent)
                Spacer(minLength: 0)
                Text(lastUpdated, format: .dateTime.hour().minute().second())
                    .font(TB.mono(11))
                    .foregroundStyle(TB.dim)
            }
        }
    }

    private var jsonPanel: some View {
        TBPanel(title: query.isEmpty ? "Payload" : "Payload · filtered “\(query)”",
                icon: "doc.plaintext", accent: accent,
                trailing: "\(jsonText.count) chars") {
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

    static func yesNo(_ b: Bool) -> String { b ? "Yes" : "No" }

    static func time(_ d: Date?) -> String {
        guard let d else { return "--" }
        return d.formatted(date: .omitted, time: .standard)
    }
}
