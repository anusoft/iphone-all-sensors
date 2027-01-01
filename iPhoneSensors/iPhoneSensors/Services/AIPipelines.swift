// Shared building blocks for the multi-stage on-device AI pipelines
// (OCR → Translate, Text → Translate → Speech, Speech → Summary, Document → Q&A, Photo → Describe → Speech…).
//
// Every stage is an Apple on-device framework: Vision (OCR, classification), NaturalLanguage (language ID),
// Translation (view-less TranslationSession, iOS 26), AVSpeechSynthesizer (TTS), Speech (SpeechAnalyzer),
// FoundationModels (Apple Intelligence LLM). Each stage is timed, profiled, and bounded by a hard timeout.
// Nothing here uses the network.

import Foundation
import SwiftUI
import AVFoundation
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Errors

enum PipelineError: LocalizedError, Equatable {
    case packMissing(from: String, to: String)
    case unsupportedPair(from: String, to: String)
    case sameLanguage
    case emptyInput(String)
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .packMissing(let f, let t): return L("The \(f) → \(t) translation pack isn't downloaded yet.")
        case .unsupportedPair(let f, let t): return L("On-device translation doesn't support \(f) → \(t).")
        case .sameLanguage: return "Source and target language are the same — nothing to translate."
        case .emptyInput(let what): return L("No \(LS(what)) to work with.")
        case .unavailable(let why): return why
        }
    }
}

// MARK: - Stage runner

@MainActor
final class PipelineRun: ObservableObject {
    struct Stage: Identifiable, Equatable {
        enum State: Equatable { case running, done, failed(String), skipped(String) }
        let id = UUID()
        let name: String
        let icon: String
        var state: State = .running
        var ms: Double?
        var detail: String?
    }

    @Published private(set) var stages: [Stage] = []
    @Published private(set) var isRunning = false
    @Published var error: Error?

    var totalMs: Double { stages.compactMap(\.ms).reduce(0, +) }
    var errorText: String? { error?.localizedDescription }
    var packMissing: (from: String, to: String)? {
        if case .packMissing(let f, let t)? = error as? PipelineError { return (f, t) }
        return nil
    }

    func begin() { stages = []; error = nil; isRunning = true }
    func finish() { isRunning = false }

    /// Runs one stage, timing it and recording it in the AI Profiler. Errors mark the stage failed and rethrow.
    @discardableResult
    func step<T>(_ name: String, icon: String, detail: ((T) -> String?)? = nil,
                 _ op: () async throws -> T) async throws -> T {
        stages.append(Stage(name: name, icon: icon))
        let idx = stages.count - 1
        let t0 = CFAbsoluteTimeGetCurrent()
        do {
            let v = try await AIProfiler.shared.measure(tool: "pipeline", task: name) { try await op() }
            stages[idx].ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            stages[idx].state = .done
            stages[idx].detail = detail?(v)
            return v
        } catch {
            stages[idx].ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            stages[idx].state = .failed(error.localizedDescription)
            throw error
        }
    }

    func skip(_ name: String, icon: String, reason: String) {
        stages.append(Stage(name: name, icon: icon, state: .skipped(reason)))
    }

    /// Runs the whole chain; the first error stops it and is kept for the UI.
    func run(_ body: () async throws -> Void) async {
        begin()
        do { try await body() } catch { self.error = error }
        finish()
    }
}

// MARK: - Languages

enum PipelineLang {
    static func name(_ l: Locale.Language) -> String {
        ScreenText.names.localizedString(forIdentifier: l.minimalIdentifier) ?? l.minimalIdentifier
    }

    static func name(_ id: String) -> String {
        ScreenText.names.localizedString(forIdentifier: id) ?? id
    }

    /// Dominant language of `text` (NaturalLanguage), nil when too short / unknown.
    static func detect(_ text: String) -> Locale.Language? {
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let l = r.dominantLanguage, l != .undetermined else { return nil }
        return Locale.Language(identifier: l.rawValue)
    }

    static func sameBase(_ a: Locale.Language, _ b: Locale.Language) -> Bool {
        guard let x = a.languageCode?.identifier, let y = b.languageCode?.identifier else { return false }
        // zh-Hans vs zh-Hant are different targets
        return x == y && a.script?.identifier == b.script?.identifier
    }

    static func supported() async -> [Locale.Language] {
        #if canImport(Translation)
        if #available(iOS 18, *) {
            return await LanguageAvailability().supportedLanguages.sorted { name($0) < name($1) }
        }
        #endif
        return []
    }
}

// MARK: - Translator (view-less session per pair, timeout + one retry)

@MainActor
final class PipelineTranslator {
    static let shared = PipelineTranslator()

    private final class Box: @unchecked Sendable {
        let session: AnyObject
        init(_ s: AnyObject) { session = s }
        func cancel() {
            #if canImport(Translation)
            if #available(iOS 26, *) { (session as? TranslationSession)?.cancel() }
            #endif
        }
    }
    private var boxes: [String: Box] = [:]

    nonisolated static var available: Bool { if #available(iOS 26, *) { return true }; return false }

    /// Throws `PipelineError.packMissing` / `.unsupportedPair` before any session is created.
    func ensureReady(from: Locale.Language, to: Locale.Language) async throws {
        if PipelineLang.sameBase(from, to) { throw PipelineError.sameLanguage }
        #if canImport(Translation)
        guard #available(iOS 26, *) else { throw PipelineError.unavailable("Pipelines need iOS 26 (view-less TranslationSession).") }
        switch await LanguageAvailability().status(from: from, to: to) {
        case .installed: return
        case .supported: throw PipelineError.packMissing(from: PipelineLang.name(from), to: PipelineLang.name(to))
        default: throw PipelineError.unsupportedPair(from: PipelineLang.name(from), to: PipelineLang.name(to))
        }
        #else
        throw PipelineError.unavailable("Translation framework unavailable.")
        #endif
    }

    func translate(_ text: String, from: Locale.Language, to: Locale.Language, timeout: Double = 8) async throws -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        #if canImport(Translation)
        guard #available(iOS 26, *) else { throw PipelineError.unavailable("Needs iOS 26.") }
        let key = "\(from.minimalIdentifier)>\(to.minimalIdentifier)"
        var last: Error = AITimeout.TimedOut(seconds: timeout)
        for _ in 0..<2 {
            let box = boxes[key] ?? Box(TranslationSession(installedSource: from, target: to))
            boxes[key] = box
            do {
                return try await AITimeout.run(seconds: timeout, onTimeout: { box.cancel() }) {
                    guard let s = box.session as? TranslationSession else { throw PipelineError.unavailable("No session") }
                    return try await s.translate(t).targetText
                }
            } catch {
                last = error
                box.cancel()
                boxes[key] = nil            // never reuse a session that timed out or failed
            }
        }
        throw last
        #else
        throw PipelineError.unavailable("Translation framework unavailable.")
        #endif
    }
}

// MARK: - Speaker (TTS with best installed voice, awaitable)

@MainActor
final class PipelineSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    struct Result: Equatable { var firstAudioMs: Double?; var totalMs: Double; var voice: String }

    @Published private(set) var isSpeaking = false
    @Published private(set) var spokenRange: NSRange?
    @Published private(set) var spokenText = ""
    @Published var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    private(set) var lastEnded: Date?
    /// Off while the mic is recording (interpreter): the playAndRecord session is already active and must stay so.
    var managesAudioSession = true

    private let synth = AVSpeechSynthesizer()
    private var cont: CheckedContinuation<Void, Never>?
    private var t0 = 0.0
    private var firstAt: Double?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Highest-quality installed voice for a BCP-47 language (exact region preferred, then the user's region).
    static func bestVoice(for language: String, voices: [TextToSpeechEngine.Voice]) -> AVSpeechSynthesisVoice? {
        let all = voices.map {
            PipelineVoicePick.Candidate(id: $0.id, language: $0.language,
                                        quality: $0.quality == "Premium" ? 2 : ($0.quality == "Enhanced" ? 1 : 0),
                                        novelty: $0.isNovelty)
        }
        guard let id = PipelineVoicePick.pick(all, language: language, userRegion: Locale.current.region?.identifier) else { return nil }
        return AVSpeechSynthesisVoice(identifier: id)
    }

    private var speechRequest = UUID()

    /// Speaks and returns when finished (or stopped).
    @discardableResult
    func speak(_ text: String, language: String) async -> Result {
        stop()
        let request = speechRequest
        let voices = await TextToSpeechEngine.installedVoices() ?? []
        guard request == speechRequest, !Task.isCancelled else {
            return Result(firstAudioMs: nil, totalMs: 0, voice: "cancelled")
        }
        let utt = AVSpeechUtterance(string: text)
        let voice = Self.bestVoice(for: language, voices: voices)
        utt.voice = voice
        utt.rate = rate
        if managesAudioSession { AIAudioSession.activateForSpeech() }
        spokenText = text
        spokenRange = nil
        t0 = CFAbsoluteTimeGetCurrent()
        firstAt = nil
        isSpeaking = true
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            cont = c
            synth.speak(utt)
        }
        let total = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        return Result(firstAudioMs: firstAt.map { ($0 - t0) * 1000 }, totalMs: total,
                      voice: voice.map { "\($0.name) (\($0.language))" } ?? "system default")
    }

    func stop() {
        speechRequest = UUID()
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    /// True while speaking or within `guardSeconds` after speech ended — the mic would hear our own voice.
    func isEchoWindow(guardSeconds: Double = 0.6, now: Date = Date()) -> Bool {
        PipelineEcho.suppress(isSpeaking: isSpeaking, lastEnded: lastEnded, now: now, guardSeconds: guardSeconds)
    }

    private func done() {
        isSpeaking = false
        spokenRange = nil
        lastEnded = Date()
        if managesAudioSession { AIAudioSession.deactivate() }
        let c = cont; cont = nil
        c?.resume()
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        let now = CFAbsoluteTimeGetCurrent()
        Task { @MainActor in if self.firstAt == nil { self.firstAt = now } }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in self.spokenRange = range }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.done() }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.done() }
    }
}

/// Pure echo guard (unit-tested).
enum PipelineEcho {
    static func suppress(isSpeaking: Bool, lastEnded: Date?, now: Date, guardSeconds: Double) -> Bool {
        if isSpeaking { return true }
        guard let e = lastEnded else { return false }
        return now.timeIntervalSince(e) < guardSeconds
    }
}

/// Pure voice ranking (unit-tested).
enum PipelineVoicePick {
    struct Candidate: Equatable { let id: String; let language: String; let quality: Int; var novelty = false }

    static func pick(_ voices: [Candidate], language: String, userRegion: String?) -> String? {
        let want = language.replacingOccurrences(of: "_", with: "-").lowercased()
        let wantBase = String(want.split(separator: "-").first ?? Substring(want))
        let wantParts = want.split(separator: "-")
        let wantRegion = wantParts.count > 1 ? wantParts.last.map(String.init) : nil
        let scored: [(Int, Candidate)] = voices.compactMap { v in
            let lang = v.language.lowercased()
            let base = String(lang.split(separator: "-").first ?? Substring(lang))
            guard base == wantBase, !v.novelty else { return nil }
            let parts = lang.split(separator: "-")
            let region = parts.count > 1 ? parts.last.map(String.init) ?? "" : ""
            var s = v.quality * 10
            if let wantRegion, region == wantRegion { s += 25 }
            if let ur = userRegion?.lowercased(), region == ur { s += 3 }
            return (s, v)
        }
        return scored.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.id < $1.1.id }.first?.1.id
    }
}

// MARK: - Apple Intelligence (FoundationModels)

enum PipelineLLM {
    /// Rough input cap so prompts stay inside the ~4K-token context window.
    static let maxInputChars = 6000

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    static var unavailableReason: String {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) { return LS(LLMAvailability.describe(SystemLanguageModel.default.availability).1) }
        #endif
        return L("Apple Intelligence needs iOS 26 on an eligible device.")
    }

    static func supportedLanguages() -> [Locale.Language] {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            return SystemLanguageModel.default.supportedLanguages.sorted { PipelineLang.name($0) < PipelineLang.name($1) }
        }
        #endif
        return []
    }

    static func clip(_ s: String) -> (String, Bool) {
        s.count > maxInputChars ? (String(s.prefix(maxInputChars)), true) : (s, false)
    }

    /// One-shot response on a fresh session, bounded by a hard timeout.
    static func respond(instructions: String, prompt: String, timeout: Double = 45) async throws -> String {
        #if canImport(FoundationModels)
        guard #available(iOS 26, *), isAvailable else { throw PipelineError.unavailable(unavailableReason) }
        return try await AITimeout.run(seconds: timeout) {
            let s = LanguageModelSession(instructions: instructions)
            return try await s.respond(to: prompt).content
        }
        #else
        throw PipelineError.unavailable(unavailableReason)
        #endif
    }

    static func answerLanguageClause(_ l: Locale.Language?) -> String {
        guard let l else { return "" }
        return " Write your answer in \(Locale(identifier: "en").localizedString(forIdentifier: l.minimalIdentifier) ?? l.minimalIdentifier)."
    }
}

// MARK: - OCR helpers

enum PipelineOCR {
    /// Lines sorted top-to-bottom, left-to-right (Vision boxes are lower-left origin).
    static func readingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        lines.sorted { a, b in
            let dy = (b.box.midY - a.box.midY)
            if abs(dy) > min(a.box.height, b.box.height) * 0.5 { return a.box.midY > b.box.midY }
            return a.box.minX < b.box.minX
        }
    }

    /// Joins lines into paragraphs: a vertical gap larger than ~1.2 line heights starts a new paragraph.
    static func paragraphs(_ lines: [OCRLine]) -> [String] {
        let ordered = readingOrder(lines)
        var out: [String] = []
        var cur: [String] = []
        var prev: OCRLine?
        for l in ordered {
            if let p = prev {
                let gap = p.box.minY - l.box.maxY
                if gap > max(p.box.height, l.box.height) * 1.2 { out.append(cur.joined(separator: " ")); cur = [] }
            }
            cur.append(l.text)
            prev = l
        }
        if !cur.isEmpty { out.append(cur.joined(separator: " ")) }
        return out
    }
}
