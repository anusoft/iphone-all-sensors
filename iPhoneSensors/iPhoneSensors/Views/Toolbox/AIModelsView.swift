import SwiftUI
import AVFoundation
import NaturalLanguage

// MARK: - Models & Voices hub

/// One place to see every on-device model / voice: ready, needs a download, custom/personal, unavailable —
/// plus step-by-step guides for the things an app cannot do itself (install voices, create a Personal Voice…).
struct AIModelsView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case ready = "Ready", download = "To download", custom = "Custom", unavailable = "Unavailable"
        var id: String { rawValue }
        var state: AIModelState {
            switch self {
            case .ready: return .ready
            case .download: return .needsDownload
            case .custom: return .custom
            case .unavailable: return .unavailable
            }
        }
    }

    @StateObject private var tts = TextToSpeechEngine()
    @StateObject private var stt = SpeechToTextEngine()
    @State private var items: [AIModelItem] = []
    @State private var loading = true
    @State private var tab: Tab = .ready
    @State private var busyID: String?
    @State private var message: String?

    private static let rowLimit = 40

    var body: some View {
        TBPage(title: L("Models & Voices"), api: "SpeechTranscriber · AVSpeechSynthesisVoice · LanguageAvailability · NLContextualEmbedding", sectioned: true) {
            TBLimitNote(text: L("Everything listed here runs on this device. Downloads are system-managed and only start when you tap a button. Apps can't install Enhanced/Premium voices or create Personal Voices — the guides below show where to do that."),
                        icon: "lock.iphone")
            summary
            Picker(L("State"), selection: $tab) {
                ForEach(Tab.allCases) { t in Text("\(LS(t.rawValue)) \(count(t))").tag(t) }
            }
            .toolboxSegments(minWidth: 516)
            .accessibilityIdentifier("sections")
            if loading { ProgressView().tint(TB.ai).frame(maxWidth: .infinity) }
            AIErrorNote(text: message)
            if tab == .custom { customPanel }
            let groups = AIModelCatalog.byKind(partition[tab.state] ?? [])
            if groups.isEmpty, !loading, tab != .custom {
                TBPanel { Text(L("Nothing here.")).font(.footnote).foregroundStyle(TB.dim) }
            }
            TBPanelGrid {
                ForEach(groups, id: \.0) { kind, xs in kindPanel(kind, xs) }
            }
            guides
        }
        .task { await reload() }
    }

    private var partition: [AIModelState: [AIModelItem]] { AIModelCatalog.partition(items) }
    private func count(_ t: Tab) -> String { loading ? "" : "(\(partition[t.state]?.count ?? 0))" }

    private var summary: some View {
        TBPanel(title: L("Overview"), icon: "square.stack.3d.up", accent: TB.ai) {
            ForEach(AIModelKind.allCases, id: \.self) { k in
                let xs = items.filter { $0.kind == k }
                if !xs.isEmpty {
                    ReadingPair {
                        Label(LS(k.rawValue), systemImage: k.icon).font(.footnote).foregroundStyle(.white)
                    } reading: {
                        Text(L("\(xs.filter { $0.state == .ready || $0.state == .custom }.count) ready · \(xs.filter { $0.state == .needsDownload }.count) to download"))
                            .font(TB.mono(10)).foregroundStyle(TB.dim)
                    }
                }
            }
        }
    }

    private func kindPanel(_ kind: AIModelKind, _ xs: [AIModelItem]) -> some View {
        TBPanel(title: LS(kind.rawValue), icon: kind.icon, accent: TB.ai, trailing: "\(xs.count)") {
            ForEach(xs.prefix(Self.rowLimit)) { item in row(item) }
            if xs.count > Self.rowLimit {
                Text(L("+ \(xs.count - Self.rowLimit) more — use the tool's own language picker to see all."))
                    .font(.caption2).foregroundStyle(TB.dim)
            }
        }
    }

    private func row(_ item: AIModelItem) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LS(item.title)).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                Text(LS(item.detail)).font(.caption2).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if item.action != .none {
                Button { Task { await perform(item) } } label: {
                    if busyID == item.id { ProgressView().controlSize(.small) }
                    else { Label(L("Get"), systemImage: "arrow.down.circle").font(.caption.weight(.bold)) }
                }
                .buttonStyle(.bordered).tint(TB.ai).disabled(busyID != nil)
                .frame(minHeight: 44)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Custom & personal

    private var customPanel: some View {
        TBPanel(title: L("Personal Voice"), icon: "person.crop.circle.badge.checkmark", accent: TB.ai) {
            TBRow(label: L("Authorization"), value: tts.personalVoiceStatus)
            if tts.personalVoiceStatus == "Not asked" {
                TBButton(title: L("Continue"), icon: "person.badge.key", accent: TB.ai) {
                    Task { await tts.requestPersonalVoice(); await reload() }
                }
            }
            if tts.voices.filter(\.isPersonal).isEmpty {
                Text(L("No Personal Voice available yet. Create one in Settings (guide below), then come back here."))
                    .font(.footnote).foregroundStyle(TB.dim)
            }
        }
    }

    // MARK: Guides

    private var guides: some View {
        TBPanel(title: L("How to add more"), icon: "questionmark.circle", accent: TB.ai) {
            ForEach(AIModelGuide.all) { g in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(g.steps.enumerated()), id: \.offset) { i, s in
                            Text("\(i + 1). \(s)").font(.caption).foregroundStyle(.white.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if g.opensSettings {
                            Button(L("Open Settings")) { AIPermissions.openSettings() }
                                .buttonStyle(.bordered).tint(TB.ai).frame(minHeight: 44)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Label(g.title, systemImage: g.icon).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                }
                .tint(TB.ai)
                .accessibilityIdentifier("ai.guide.\(g.id)")
            }
        }
    }

    // MARK: Actions

    private func reload() async {
        loading = true
        await tts.reloadVoices()
        items = await AIModelCatalog.load(voices: tts.voices)
        loading = false
    }

    private func perform(_ item: AIModelItem) async {
        busyID = item.id
        message = nil
        defer { busyID = nil }
        switch item.action {
        case .downloadSpeech(let localeID, _):
            stt.backend = .speechTranscriber
            stt.localeID = localeID
            await stt.downloadModel()
            message = stt.errorText
        case .downloadEmbedding(let script):
            if let e = NLContextualEmbedding(script: NLScript(rawValue: script)) {
                let r = await NLLab.requestContextualAssets(e)
                if !r.hasPrefix("Assets available") { message = r }
            }
        case .openSpokenContent:
            AIPermissions.openSettings()
        case .none:
            break
        }
        await reload()
    }
}

struct AIModelGuide: Identifiable {
    let id: String, title: String, icon: String, steps: [String]
    var opensSettings = true

    static var all: [AIModelGuide] { [
        .init(id: "voices", title: L("Install Enhanced / Premium voices"), icon: "speaker.wave.3",
              steps: [L("Open Settings › Accessibility › Spoken Content › Voices."),
                      L("Pick a language, then tap a voice. Voices marked Enhanced or Premium have a download button."),
                      L("Come back to All Sensors — new voices appear in the voice list automatically.")]),
        .init(id: "personal", title: L("Create a Personal Voice"), icon: "person.crop.circle.badge.checkmark",
              steps: [L("Open Settings › Accessibility › Personal Voice and tap Create a Personal Voice."),
                      L("Record the 150 prompts (about 15–30 minutes) — your voice is processed on-device while charging."),
                      L("Turn on Allow Apps to Request to Use in the same screen."),
                      L("In this screen open the Custom tab and tap Continue.")]),
        .init(id: "dictation", title: L("Add a speech-recognition language"), icon: "waveform.and.mic",
              steps: [L("Open the To download tab and tap Get next to a language — iOS downloads the model."),
                      L("Or open Speech-to-Text, choose the language, and tap Download model (system)."),
                      L("Keep the device on Wi-Fi; the model is stored by iOS and shared with other apps.")],
              opensSettings: false),
        .init(id: "translation", title: L("Install translation languages"), icon: "translate",
              steps: [L("Open Translation in the AI toolbox and run a translation for the language pair."),
                      L("iOS shows its download prompt the first time; confirm it."),
                      L("Or manage packs in Settings › Apps › Translate › Downloaded Languages.")]),
        .init(id: "apple-intelligence", title: L("Enable the Apple Intelligence model"), icon: "sparkles",
              steps: [L("Open Settings › Apple Intelligence & Siri and turn Apple Intelligence on."),
                      L("Wait for the model to finish downloading (Wi-Fi + charging helps)."),
                      L("Reopen this screen — the model moves to Ready.")]),
    ] }
}

// MARK: - Voice browser (used by Text-to-Speech)

/// Replaces the flat voice picker: search + quality filter, grouped by language (your languages first),
/// or by voice name to show voices that exist in several languages.
struct AIVoiceBrowser: View {
    @ObservedObject var tts: TextToSpeechEngine
    @State private var query = ""
    @State private var minQuality = 0
    @State private var personalOnly = false
    @State private var byName = false
    @State private var expanded: Set<String> = []

    private var preferred: [String] {
        Locale.preferredLanguages.map { AIVoiceCatalog.baseLanguage($0) }
    }

    private var filtered: [TextToSpeechEngine.Voice] {
        AIVoiceCatalog.filter(tts.voices, query: query, minQuality: minQuality, personalOnly: personalOnly)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TBField(placeholder: L("Search voice or language"), text: $query, keyboard: .default)
            BadgeRows {
                AIChip(title: L("All"), selected: minQuality == 0 && !personalOnly) { minQuality = 0; personalOnly = false }
                AIChip(title: L("Enhanced+"), selected: minQuality == 1) { minQuality = 1; personalOnly = false }
                AIChip(title: L("Premium"), selected: minQuality == 2) { minQuality = 2; personalOnly = false }
                AIChip(title: L("Personal"), selected: personalOnly) { personalOnly = true; minQuality = 0 }
            }
            Picker(L("Group by"), selection: $byName) {
                Text(L("By language")).tag(false)
                Text(L("By voice name")).tag(true)
            }
            .pickerStyle(.segmented)
            if byName { nameGroups } else { languageGroups }
            if filtered.isEmpty {
                Text(L("No voices match. Install more in Settings › Accessibility › Spoken Content › Voices."))
                    .font(.footnote).foregroundStyle(TB.dim)
            }
        }
        .onAppear { expandCurrent() }
    }

    private func expandCurrent() {
        if let v = tts.voices.first(where: { $0.id == tts.voiceID }) { expanded.insert(AIVoiceCatalog.baseLanguage(v.language)) }
        if let first = preferred.first { expanded.insert(first) }
    }

    private var languageGroups: some View {
        ForEach(AIVoiceCatalog.groupByLanguage(filtered, preferred: preferred)) { g in
            DisclosureGroup(isExpanded: Binding(
                get: { expanded.contains(g.languageCode) || !query.isEmpty },
                set: { if $0 { expanded.insert(g.languageCode) } else { expanded.remove(g.languageCode) } })
            ) {
                ForEach(g.voices) { v in voiceRow(v) }
            } label: {
                ReadingPair {
                    Text(LS(g.displayName)).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                } reading: {
                    Text("\(g.voices.count) · \(g.regions.joined(separator: " "))").font(TB.mono(10)).foregroundStyle(TB.dim)
                }
            }
            .tint(TB.ai)
        }
    }

    private var nameGroups: some View {
        let multi = AIVoiceCatalog.multiLanguageVoices(filtered)
        return VStack(alignment: .leading, spacing: 8) {
            if multi.isEmpty {
                Text(L("No voice name in this list is installed for more than one language. Voices are per-language on iOS; Personal Voices speak any language you choose."))
                    .font(.footnote).foregroundStyle(TB.dim)
            }
            ForEach(multi) { m in
                VStack(alignment: .leading, spacing: 4) {
                    Text(LS(m.name)).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    ForEach(m.variants) { v in voiceRow(v) }
                }
            }
        }
    }

    private func voiceRow(_ v: TextToSpeechEngine.Voice) -> some View {
        Button { tts.voiceID = v.id } label: {
            HStack(spacing: 8) {
                Image(systemName: tts.voiceID == v.id ? "checkmark.circle.fill" : "circle").foregroundStyle(TB.ai)
                ReadingPair {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(v.name).font(.footnote).foregroundStyle(.white)
                        Text(AIVoiceCatalog.languageName(v.language)).font(.caption2).foregroundStyle(TB.dim)
                    }
                } reading: {
                    BadgeRows {
                        if v.isPersonal { TBPill(text: L("Personal"), color: .purple) }
                        if v.isNovelty { TBPill(text: L("Novelty"), color: .orange) }
                        TBPill(text: v.quality, color: v.qualityRank == 2 ? .green : (v.qualityRank == 1 ? .teal : .gray))
                    }
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(tts.voiceID == v.id ? .isSelected : [])
    }
}
