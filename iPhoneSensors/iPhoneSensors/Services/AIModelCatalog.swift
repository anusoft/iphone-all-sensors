// Catalog of the on-device models / voices the AI Toolbox can use, organised by state:
// ready to use · needs a system download · custom / personal · unavailable.
//
// Pure grouping logic (voices by language, partitioning) is separated from the async system
// probes so it is unit-testable. Nothing here downloads anything or contacts a server;
// downloads are only started by explicit buttons in the UI.

import Foundation
import AVFoundation
import Speech
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AIModelState: String, CaseIterable {
    case ready = "Ready to use"
    case needsDownload = "Needs download"
    case custom = "Custom & personal"
    case unavailable = "Not available on this device"
}

enum AIModelKind: String, CaseIterable {
    case speech = "Speech recognition"
    case voice = "Text-to-speech voices"
    case translation = "Translation languages"
    case embedding = "Language embeddings"
    case system = "Built-in models"

    var icon: String {
        switch self {
        case .speech: return "waveform.and.mic"
        case .voice: return "speaker.wave.3"
        case .translation: return "translate"
        case .embedding: return "character.book.closed"
        case .system: return "cpu"
        }
    }
}

struct AIModelItem: Identifiable, Hashable {
    enum Action: Hashable {
        case downloadSpeech(localeID: String, backend: String)
        case downloadEmbedding(script: String)
        case openSpokenContent        // Settings can't be deep-linked per page → opens Settings
        case none
    }
    let id: String
    let kind: AIModelKind
    let title: String
    let detail: String
    let state: AIModelState
    var languageCode: String? = nil
    var action: Action = .none
}

enum AIModelCatalog {
    /// Items for one state, preserving order.
    static func partition(_ items: [AIModelItem]) -> [AIModelState: [AIModelItem]] {
        Dictionary(grouping: items, by: \.state)
    }

    /// Items grouped by kind (stable order = AIModelKind.allCases).
    static func byKind(_ items: [AIModelItem]) -> [(AIModelKind, [AIModelItem])] {
        AIModelKind.allCases.compactMap { k in
            let xs = items.filter { $0.kind == k }
            return xs.isEmpty ? nil : (k, xs)
        }
    }

    // MARK: Probes

    @MainActor
    static func load(voices: [TextToSpeechEngine.Voice]) async -> [AIModelItem] {
        var out: [AIModelItem] = []
        out += await speechItems()
        out += voiceItems(voices)
        out += await translationItems()
        out += embeddingItems()
        out += systemItems()
        return out
    }

    private static func langName(_ id: String) -> String {
        ScreenText.names.localizedString(forIdentifier: id) ?? id
    }

    private static func speechItems() async -> [AIModelItem] {
        var out: [AIModelItem] = []
        if #available(iOS 26, *), SpeechTranscriber.isAvailable {
            let supported = await SpeechTranscriber.supportedLocales
            let installed = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
            for l in supported.sorted(by: { langName($0.identifier) < langName($1.identifier) }) {
                let ok = installed.contains(l.identifier)
                out.append(.init(id: "stt.\(l.identifier)", kind: .speech, title: langName(l.identifier),
                                 detail: ok ? "SpeechTranscriber model installed" : "SpeechTranscriber · system download",
                                 state: ok ? .ready : .needsDownload,
                                 languageCode: l.language.languageCode?.identifier,
                                 action: ok ? .none : .downloadSpeech(localeID: l.identifier, backend: "SpeechTranscriber")))
            }
        } else {
            for l in SFSpeechRecognizer.supportedLocales().sorted(by: { langName($0.identifier) < langName($1.identifier) }) {
                let onDevice = SFSpeechRecognizer(locale: l)?.supportsOnDeviceRecognition ?? false
                out.append(.init(id: "stt.\(l.identifier)", kind: .speech, title: langName(l.identifier),
                                 detail: onDevice ? "Classic recognizer · on-device" : "Server-only locale — not used by this app",
                                 state: onDevice ? .ready : .unavailable,
                                 languageCode: l.language.languageCode?.identifier))
            }
        }
        return out
    }

    /// One item per voice language (aggregated) so the list stays short; voices are browsed in the voice picker.
    static func voiceItems(_ voices: [TextToSpeechEngine.Voice]) -> [AIModelItem] {
        var out: [AIModelItem] = AIVoiceCatalog.groupByLanguage(voices, preferred: []).map { g in
            let hq = g.voices.filter { $0.qualityRank > 0 }.count
            return AIModelItem(id: "tts.\(g.languageCode)", kind: .voice, title: g.displayName,
                               detail: L("\(g.voices.count) voices") + (hq > 0 ? L(" · \(hq) enhanced/premium") : L(" · standard only")),
                               state: .ready, languageCode: g.languageCode)
        }
        let personal = voices.filter(\.isPersonal)
        for v in personal {
            out.append(.init(id: "tts.personal.\(v.id)", kind: .voice, title: v.name,
                             detail: L("Personal Voice · \(AIVoiceCatalog.languageName(v.language))"),
                             state: .custom, languageCode: AIVoiceCatalog.baseLanguage(v.language)))
        }
        return out
    }

    private static func translationItems() async -> [AIModelItem] {
        #if canImport(Translation)
        guard #available(iOS 18, *) else { return [] }
        let avail = LanguageAvailability()
        let langs = await avail.supportedLanguages
        let pivot = Locale.Language(identifier: "en")
        var out: [AIModelItem] = []
        for l in langs.sorted(by: { langName($0.minimalIdentifier) < langName($1.minimalIdentifier) }) where l.languageCode != pivot.languageCode {
            let st = await avail.status(from: pivot, to: l)
            let name = langName(l.minimalIdentifier)
            switch st {
            case .installed:
                out.append(.init(id: "tr.\(l.minimalIdentifier)", kind: .translation, title: name,
                                 detail: L("English ⇄ \(name) pack installed"), state: .ready, languageCode: l.languageCode?.identifier))
            case .supported:
                out.append(.init(id: "tr.\(l.minimalIdentifier)", kind: .translation, title: name,
                                 detail: "Downloads when you translate (system prompt)", state: .needsDownload,
                                 languageCode: l.languageCode?.identifier))
            default: break
            }
        }
        return out
        #else
        return []
        #endif
    }

    private static func embeddingItems() -> [AIModelItem] {
        let scripts: [(NLScript, String)] = [
            (.latin, "Latin scripts (English, French, German, Spanish…)"), (.cyrillic, "Cyrillic (Russian, Ukrainian…)"),
            (.simplifiedChinese, "Chinese · Japanese · Korean"), (.arabic, "Arabic"), (.devanagari, "Indic (Hindi, Tamil…)"), (.thai, "Thai"),
        ]
        return scripts.compactMap { (script, title) in
            guard let e = NLContextualEmbedding(script: script) else { return nil }
            return AIModelItem(id: "nl.\(script.rawValue)", kind: .embedding, title: title,
                               detail: e.hasAvailableAssets ? "Contextual embedding installed" : "System download (user-initiated)",
                               state: e.hasAvailableAssets ? .ready : .needsDownload,
                               action: e.hasAvailableAssets ? .none : .downloadEmbedding(script: script.rawValue))
        }
    }

    private static func systemItems() -> [AIModelItem] {
        var out: [AIModelItem] = [
            .init(id: "sys.vision", kind: .system, title: "Vision models", detail: "Built into iOS — classification, faces, pose, saliency, barcodes", state: .ready),
            .init(id: "sys.sound", kind: .system, title: "Sound classifier", detail: "SNClassifierIdentifier.version1 · 300+ classes built into iOS", state: .ready),
            .init(id: "sys.ocr", kind: .system, title: "Text recognition", detail: "Built into iOS — Fast and Accurate models", state: .ready),
        ]
        out.append(llmItem())
        return out
    }
}

private extension AIModelCatalog {
    static func llmItem() -> AIModelItem {
        let title = "Apple Intelligence language model"
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            let (st, detail) = LLMAvailability.describe(SystemLanguageModel.default.availability)
            let state: AIModelState = st == .available ? .ready : (st == .limited ? .needsDownload : .unavailable)
            return AIModelItem(id: "sys.llm", kind: .system, title: title, detail: detail, state: state)
        }
        #endif
        return AIModelItem(id: "sys.llm", kind: .system, title: title, detail: "Requires iOS 26 and an Apple Intelligence-eligible device.", state: .unavailable)
    }
}

// MARK: - Voice grouping (pure)

struct AIVoiceLanguageGroup: Identifiable {
    var id: String { languageCode }
    let languageCode: String        // "en"
    let displayName: String         // "English"
    let voices: [TextToSpeechEngine.Voice]
    let regions: [String]           // ["en-US", "en-GB"]
}

/// A voice name that exists in several languages (e.g. "Samantha" never does, but Siri-family and some
/// Premium voices ship per-language variants with the same name).
struct AIMultiLanguageVoice: Identifiable {
    var id: String { name }
    let name: String
    let variants: [TextToSpeechEngine.Voice]
    var languages: [String] { variants.map(\.language) }
}

extension TextToSpeechEngine.Voice {
    var qualityRank: Int { quality == "Premium" ? 2 : (quality == "Enhanced" ? 1 : 0) }
}

enum AIVoiceCatalog {
    static func baseLanguage(_ bcp47: String) -> String {
        String(bcp47.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(bcp47)).lowercased()
    }

    static func languageName(_ bcp47: String) -> String {
        ScreenText.names.localizedString(forIdentifier: bcp47.replacingOccurrences(of: "_", with: "-")) ?? bcp47
    }

    /// Groups voices by base language. `preferred` base codes (user's languages) sort first, then A→Z by name.
    /// Inside a group: premium → enhanced → default, then name.
    static func groupByLanguage(_ voices: [TextToSpeechEngine.Voice], preferred: [String]) -> [AIVoiceLanguageGroup] {
        let prefOrder = Dictionary(uniqueKeysWithValues: preferred.enumerated().map { ($1.lowercased(), $0) })
        let groups = Dictionary(grouping: voices, by: { baseLanguage($0.language) }).map { code, vs -> AIVoiceLanguageGroup in
            let sorted = vs.sorted { a, b in
                if a.qualityRank != b.qualityRank { return a.qualityRank > b.qualityRank }
                if a.language != b.language { return a.language < b.language }
                return a.name < b.name
            }
            let name = ScreenText.names.localizedString(forLanguageCode: code) ?? code
            return AIVoiceLanguageGroup(languageCode: code, displayName: name.capitalized, voices: sorted,
                                        regions: Array(Set(vs.map(\.language))).sorted())
        }
        return groups.sorted { a, b in
            let pa = prefOrder[a.languageCode] ?? Int.max, pb = prefOrder[b.languageCode] ?? Int.max
            if pa != pb { return pa < pb }
            return a.displayName < b.displayName
        }
    }

    /// Voices whose name appears in more than one language.
    static func multiLanguageVoices(_ voices: [TextToSpeechEngine.Voice]) -> [AIMultiLanguageVoice] {
        Dictionary(grouping: voices, by: \.name)
            .filter { Set($0.value.map { baseLanguage($0.language) }).count > 1 }
            .map { AIMultiLanguageVoice(name: $0.key, variants: $0.value.sorted { $0.language < $1.language }) }
            .sorted { $0.name < $1.name }
    }

    static func filter(_ voices: [TextToSpeechEngine.Voice], query: String, minQuality: Int, personalOnly: Bool) -> [TextToSpeechEngine.Voice] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return voices.filter { v in
            (!personalOnly || v.isPersonal) && v.qualityRank >= minQuality &&
            (q.isEmpty || "\(v.name) \(v.language) \(languageName(v.language)) \(v.quality)".lowercased().contains(q))
        }
    }
}
