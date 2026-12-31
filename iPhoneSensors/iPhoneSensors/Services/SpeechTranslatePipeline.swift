// ASR → Translate pipeline built only from Apple on-device frameworks:
//   Speech (SpeechAnalyzer / SpeechTranscriber)  →  Translation (TranslationSession).
//
// Why it is built this way (other model stacks time out on this chain):
//  • every finalized ASR segment is translated on its own, so latency is per sentence, not per recording;
//  • translation uses a view-less `TranslationSession(installedSource:target:)` (iOS 26): it never waits for
//    a SwiftUI host or a download prompt — if a language pack is missing we say so up front;
//  • each translation has a hard timeout that does NOT depend on the framework honouring cancellation
//    (continuation race), then one retry on a fresh session;
//  • a self-test synthesises speech with AVSpeechSynthesizer, so the whole chain can be exercised and
//    scored on-device with no microphone and no external audio.
// Nothing here uses the network.

import Foundation
import AVFoundation
import Speech
#if canImport(Translation)
import Translation
#endif

// MARK: - Timeout (race, not cooperative cancel)

enum AITimeout {
    struct TimedOut: LocalizedError {
        let seconds: Double
        var errorDescription: String? { L("Timed out after \(String(format: "%.0f", seconds)) s") }
    }

    /// Returns `op`'s result, or throws `TimedOut` after `seconds` even if `op` ignores cancellation.
    static func run<T: Sendable>(seconds: Double, onTimeout: @escaping @Sendable () -> Void = {},
                                 _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
            let once = NetOnce()
            let work = Task {
                do {
                    let v = try await op()
                    if once.claim() { cont.resume(returning: v) }
                } catch {
                    if once.claim() { cont.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0.01) * 1e9))
                if once.claim() {
                    work.cancel()
                    onTimeout()
                    cont.resume(throwing: TimedOut(seconds: seconds))
                }
            }
        }
    }
}

// MARK: - Scoring (pure)

enum PipelineScore {
    /// Word error rate (edit distance / reference length) on normalised tokens.
    /// CJK / Thai have no spaces, so they are compared per character.
    static func wer(reference: String, hypothesis: String) -> Double {
        let r = tokens(reference), h = tokens(hypothesis)
        guard !r.isEmpty else { return h.isEmpty ? 0 : 1 }
        var prev = Array(0...h.count)
        for i in 1...r.count {
            var cur = [i] + Array(repeating: 0, count: h.count)
            for j in 1...max(h.count, 1) where !h.isEmpty {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return Double(prev[h.count]) / Double(r.count)
    }

    static func tokens(_ s: String) -> [String] {
        let cleaned = s.lowercased().folding(options: [.diacriticInsensitive], locale: nil)
            .unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0.value > 0x2E7F ? Character($0) : " " }
        let text = String(cleaned)
        let spaced = text.split(separator: " ").map(String.init)
        let isUnspaced = text.unicodeScalars.contains { $0.value >= 0x0E00 && $0.value <= 0x0E7F || $0.value >= 0x3040 && $0.value <= 0x9FFF }
        return isUnspaced ? text.filter { $0 != " " }.map { String($0) } : spaced
    }

    static func grade(_ wer: Double) -> String {
        wer <= 0.10 ? L("excellent", meaning: "accuracy") : wer <= 0.25 ? L("good", meaning: "accuracy")
            : wer <= 0.5 ? L("fair", meaning: "accuracy") : L("poor", meaning: "accuracy")
    }

    /// Short test sentences per language so the self-test works for the language you pick.
    static func sample(for languageCode: String) -> String {
        switch languageCode {
        case "es": return "¿Dónde está la estación de tren más cercana? Me gustaría un café, por favor."
        case "fr": return "Où est la gare la plus proche ? Je voudrais un café, s'il vous plaît."
        case "de": return "Wo ist der nächste Bahnhof? Ich möchte bitte einen Kaffee."
        case "it": return "Dov'è la stazione dei treni più vicina? Vorrei un caffè, per favore."
        case "pt": return "Onde fica a estação de trem mais próxima? Eu gostaria de um café, por favor."
        case "ja": return "最寄りの駅はどこですか。コーヒーをお願いします。"
        case "zh": return "最近的火车站在哪里？请给我一杯咖啡。"
        case "ko": return "가장 가까운 기차역이 어디예요? 커피 한 잔 주세요."
        case "th": return "สถานีรถไฟที่ใกล้ที่สุดอยู่ที่ไหน ขอกาแฟหนึ่งแก้วค่ะ"
        default: return "Where is the nearest train station? I would like a coffee, please."
        }
    }
}

// MARK: - Segment model

struct PipelineSegment: Identifiable, Equatable {
    enum State: Equatable { case queued, translating, done, failed(String) }
    let id = UUID()
    let index: Int
    let source: String
    let asrAt: Date
    var translated: String?
    var state: State = .queued
    var translateMs: Double?
    var attempts = 0
    var timedOut = false
    /// ASR final → translation shown (includes queue wait).
    var endToEndMs: Double?
}

struct PipelineStats: Equatable {
    var segments = 0, done = 0, failed = 0, timeouts = 0
    var avgTranslateMs: Double?, maxTranslateMs: Double?, avgEndToEndMs: Double?

    static func compute(_ segs: [PipelineSegment]) -> PipelineStats {
        var s = PipelineStats()
        s.segments = segs.count
        s.done = segs.filter { $0.state == .done }.count
        s.failed = segs.filter { if case .failed = $0.state { return true }; return false }.count
        s.timeouts = segs.filter(\.timedOut).count
        let tm = segs.compactMap(\.translateMs), e2e = segs.compactMap(\.endToEndMs)
        if !tm.isEmpty { s.avgTranslateMs = tm.reduce(0, +) / Double(tm.count); s.maxTranslateMs = tm.max() }
        if !e2e.isEmpty { s.avgEndToEndMs = e2e.reduce(0, +) / Double(e2e.count) }
        return s
    }
}

// MARK: - Engine

@MainActor
final class SpeechTranslateEngine: ObservableObject {
    enum Readiness: Equatable {
        case unknown, ready
        case needsSpeechModel
        case needsTranslationPack(String)   // status description
        case unsupportedPair
        case osTooOld
    }

    struct SelfTestResult: Equatable {
        var reference = ""
        var transcript = ""
        var translation = ""
        var wer = 0.0
        var audioSeconds = 0.0
        var synthMs = 0.0, asrMs = 0.0, translateMs = 0.0
        var timedOut = false
        var error: String?
        var realTimeFactor: Double { audioSeconds > 0 ? asrMs / 1000 / audioSeconds : 0 }
    }

    @Published var sourceID = Locale.current.identifier
    @Published var targetID = ""
    @Published var timeoutSeconds = 8.0
    @Published private(set) var segments: [PipelineSegment] = []
    @Published private(set) var readiness: Readiness = .unknown
    @Published private(set) var sourceLocales: [Locale] = []
    @Published private(set) var installedSpeech: Set<String> = []
    @Published private(set) var targetLanguages: [Locale.Language] = []
    @Published private(set) var isLive = false
    @Published private(set) var isFileRunning = false
    @Published private(set) var isSelfTesting = false
    @Published private(set) var selfTest: SelfTestResult?
    @Published private(set) var fileASRMs: Double?
    @Published var errorText: String?
    /// Interpreter mode: speak each translated sentence in the target language.
    @Published var autoSpeak = false
    @Published private(set) var echoDropped = 0
    @Published private(set) var isSpeaking = false
    let speaker = PipelineSpeaker()
    private var speakQueue: [String] = []
    private var speakWorker: Task<Void, Never>?

    let stt = SpeechToTextEngine()
    private var queue: [UUID] = []
    private var worker: Task<Void, Never>?
    private var sessionBox: SessionBox?
    private var sessionKey = ""
    private var counter = 0

    var stats: PipelineStats { PipelineStats.compute(segments) }
    func sourceName(_ id: String) -> String {
        SpeechToTextEngine.name(Locale(identifier: id)) + (installedSpeech.contains(id) ? "  ✓" : "")
    }

    var sourceLanguage: Locale.Language { Locale(identifier: sourceID).language }
    var targetLanguage: Locale.Language? { targetID.isEmpty ? nil : Locale.Language(identifier: targetID) }

    static var osSupported: Bool { if #available(iOS 26, *) { return true }; return false }

    // MARK: Setup

    func loadOptions() async {
        guard Self.osSupported else { readiness = .osTooOld; return }
        if #available(iOS 26, *) {
            sourceLocales = await SpeechTranscriber.supportedLocales.sorted { SpeechToTextEngine.name($0) < SpeechToTextEngine.name($1) }
            installedSpeech = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
            if !sourceLocales.contains(where: { $0.identifier == sourceID }) {
                sourceID = SpeechToTextEngine.preferred(in: sourceLocales)?.identifier ?? sourceID
            }
        }
        #if canImport(Translation)
        if #available(iOS 18, *) {
            targetLanguages = await LanguageAvailability().supportedLanguages.sorted { Self.langName($0) < Self.langName($1) }
            if targetID.isEmpty {
                targetID = targetLanguages.first(where: { $0.languageCode == "en" && sourceLanguage.languageCode != "en" })?.minimalIdentifier
                    ?? targetLanguages.first(where: { $0.languageCode == "th" })?.minimalIdentifier
                    ?? targetLanguages.first?.minimalIdentifier ?? ""
            }
        }
        #endif
        await refreshReadiness()
    }

    static func langName(_ l: Locale.Language) -> String {
        ScreenText.names.localizedString(forIdentifier: l.minimalIdentifier) ?? l.minimalIdentifier
    }

    func refreshReadiness() async {
        guard Self.osSupported else { readiness = .osTooOld; return }
        guard #available(iOS 26, *) else { return }
        installedSpeech = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
        guard let match = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: sourceID)) else {
            readiness = .needsSpeechModel; return
        }
        guard installedSpeech.contains(match.identifier) else { readiness = .needsSpeechModel; return }
        #if canImport(Translation)
        guard let target = targetLanguage else { readiness = .unknown; return }
        let st = await LanguageAvailability().status(from: sourceLanguage, to: target)
        switch st {
        case .installed: readiness = .ready
        case .supported: readiness = .needsTranslationPack("Language pack not downloaded")
        case .unsupported: readiness = .unsupportedPair
        @unknown default: readiness = .unknown
        }
        #endif
    }

    func downloadSpeechModel() async {
        stt.backend = .speechTranscriber
        stt.localeID = sourceID
        await stt.refreshLocales()
        await stt.downloadModel()
        errorText = stt.errorText
        await refreshReadiness()
    }

    // MARK: Segments → translation queue

    func reset() {
        worker?.cancel(); worker = nil
        queue = []; segments = []; counter = 0; fileASRMs = nil; selfTest = nil
    }

    func enqueue(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        counter += 1
        let seg = PipelineSegment(index: counter, source: t, asrAt: Date())
        segments.append(seg)
        queue.append(seg.id)
        if worker == nil { worker = Task { await drain() } }
    }

    private func say(_ text: String) {
        speakQueue.append(text)
        guard speakWorker == nil else { return }
        speakWorker = Task { [weak self] in
            while let self, !Task.isCancelled, !self.speakQueue.isEmpty {
                let t = self.speakQueue.removeFirst()
                self.isSpeaking = true
                await self.speaker.speak(t, language: self.targetID)
                self.isSpeaking = false
            }
            self?.speakWorker = nil
        }
    }

    private func drain() async {
        while !queue.isEmpty, !Task.isCancelled {
            let id = queue.removeFirst()
            await translate(id)
        }
        worker = nil
    }

    private func update(_ id: UUID, _ f: (inout PipelineSegment) -> Void) {
        if let i = segments.firstIndex(where: { $0.id == id }) { f(&segments[i]) }
    }

    private func translate(_ id: UUID) async {
        guard let seg = segments.first(where: { $0.id == id }) else { return }
        update(id) { $0.state = .translating }
        var lastError = "unknown error"
        for attempt in 1...2 {
            update(id) { $0.attempts = attempt }
            let t0 = CFAbsoluteTimeGetCurrent()
            do {
                let out = try await translateText(seg.source, timeout: timeoutSeconds)
                let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                let e2e = Date().timeIntervalSince(seg.asrAt) * 1000
                update(id) { $0.translated = out; $0.translateMs = ms; $0.endToEndMs = e2e; $0.state = .done }
                if autoSpeak, isLive { say(out) }
                return
            } catch let e as AITimeout.TimedOut {
                lastError = e.localizedDescription
                update(id) { $0.timedOut = true }
                dropSession()           // a hung session is never reused
            } catch {
                lastError = error.localizedDescription
                dropSession()
            }
        }
        update(id) { $0.state = .failed(lastError) }
    }

    // MARK: Translation (view-less session, iOS 26)

    private final class SessionBox: @unchecked Sendable {
        #if canImport(Translation)
        private var _session: AnyObject?
        init(_ s: AnyObject?) { _session = s }
        @available(iOS 26, *) var session: TranslationSession? { _session as? TranslationSession }
        func cancel() { if #available(iOS 26, *) { session?.cancel() } }
        #else
        init(_ s: AnyObject?) {}
        func cancel() {}
        #endif
    }

    private func dropSession() { sessionBox?.cancel(); sessionBox = nil }

    func translateText(_ text: String, timeout: Double) async throws -> String {
        #if canImport(Translation)
        guard #available(iOS 26, *), let target = targetLanguage else { throw AIError.unsupported("Translation without a view needs iOS 26.") }
        let key = "\(sourceLanguage.minimalIdentifier)>\(target.minimalIdentifier)"
        let box: SessionBox
        if let current = sessionBox, sessionKey == key {
            box = current
        } else {
            dropSession()
            box = SessionBox(TranslationSession(installedSource: sourceLanguage, target: target))
            sessionBox = box
            sessionKey = key
        }
        return try await AIProfiler.shared.measure(tool: "pipeline", task: "Translate segment") {
            try await AITimeout.run(seconds: timeout, onTimeout: { box.cancel() }) {
                guard let s = box.session else { throw AIError.unsupported("No translation session.") }
                return try await s.translate(text).targetText
            }
        }
        #else
        throw AIError.unsupported("Translation framework unavailable.")
        #endif
    }

    // MARK: Live microphone

    func startLive() async {
        errorText = nil
        await refreshReadiness()
        guard readiness == .ready else { errorText = readinessMessage; return }
        stt.backend = .speechTranscriber
        stt.localeID = sourceID
        echoDropped = 0
        speaker.managesAudioSession = false
        stt.onFinal = { [weak self] t in
            guard let self else { return }
            // Interpreter: whatever the mic hears while we're talking is our own voice.
            if self.autoSpeak, self.speaker.isEchoWindow() { self.echoDropped += 1; return }
            self.enqueue(t)
        }
        await stt.start()
        isLive = stt.isRunning
        if let e = stt.errorText { errorText = e }
    }

    func stopLive() async {
        speakWorker?.cancel(); speakWorker = nil; speakQueue = []
        speaker.stop()
        isSpeaking = false
        await stt.stop()
        speaker.managesAudioSession = true
        stt.onFinal = nil
        isLive = false
    }

    // MARK: Audio file

    func transcribeFile(_ url: URL) async {
        errorText = nil
        guard #available(iOS 26, *) else { errorText = "Needs iOS 26."; return }
        await refreshReadiness()
        guard readiness == .ready else { errorText = readinessMessage; return }
        isFileRunning = true
        defer { isFileRunning = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let t0 = CFAbsoluteTimeGetCurrent()
            let texts = try await AIProfiler.shared.measure(tool: "pipeline", task: "Transcribe file") {
                try await Self.transcribe(fileURL: url, localeID: sourceID)
            }
            fileASRMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            texts.forEach { enqueue($0) }
            await waitForQueue()
        } catch {
            errorText = L("Transcription failed: \(error.localizedDescription)")
        }
    }

    @available(iOS 26, *)
    nonisolated static func transcribe(fileURL: URL, localeID: String) async throws -> [String] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw AIError.unsupported(L("Locale \(localeID) isn't supported by SpeechTranscriber."))
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let file = try AVAudioFile(forReading: fileURL)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task { () -> [String] in
            var out: [String] = []
            for try await r in transcriber.results where r.isFinal { out.append(String(r.text.characters)) }
            return out
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collector.cancel()
            throw error
        }
        return try await collector.value
    }

    private func waitForQueue() async {
        while worker != nil || !queue.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    // MARK: Self-test (TTS → ASR → Translate, fully on-device)

    func runSelfTest() async {
        guard #available(iOS 26, *) else { errorText = "Needs iOS 26."; return }
        errorText = nil
        await refreshReadiness()
        guard readiness == .ready else { errorText = readinessMessage; return }
        isSelfTesting = true
        defer { isSelfTesting = false }
        reset()
        var r = SelfTestResult()
        let lang = sourceLanguage.languageCode?.identifier ?? "en"
        r.reference = PipelineScore.sample(for: lang)
        do {
            let t0 = CFAbsoluteTimeGetCurrent()
            let (url, secs) = try await Self.synthesize(text: r.reference, localeID: sourceID)
            r.synthMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            r.audioSeconds = secs
            defer { try? FileManager.default.removeItem(at: url) }
            let t1 = CFAbsoluteTimeGetCurrent()
            let texts = try await AIProfiler.shared.measure(tool: "pipeline", task: "Self-test ASR") {
                try await AITimeout.run(seconds: max(timeoutSeconds * 3, 20)) {
                    try await Self.transcribe(fileURL: url, localeID: self.sourceID)
                }
            }
            r.asrMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000
            r.transcript = texts.joined(separator: " ")
            r.wer = PipelineScore.wer(reference: r.reference, hypothesis: r.transcript)
            texts.forEach { enqueue($0) }
            await waitForQueue()
            r.translation = segments.compactMap(\.translated).joined(separator: " ")
            r.translateMs = segments.compactMap(\.translateMs).reduce(0, +)
            r.timedOut = segments.contains(where: \.timedOut)
            if r.transcript.isEmpty { r.error = "ASR returned no text (the synthesized voice may be missing for this language)." }
            else if r.translation.isEmpty { r.error = segments.compactMap { if case .failed(let m) = $0.state { return m }; return nil }.first ?? "Translation produced nothing." }
        } catch {
            r.error = error.localizedDescription
        }
        selfTest = r
    }

    /// Speak `text` into a temporary CAF file with AVSpeechSynthesizer.write (no speaker, no mic).
    nonisolated static func synthesize(text: String, localeID: String) async throws -> (URL, Double) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-test-\(UUID().uuidString).caf")
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.main.async {
                let synth = AVSpeechSynthesizer()
                let utt = AVSpeechUtterance(string: text)
                let bcp = localeID.replacingOccurrences(of: "_", with: "-")
                utt.voice = AVSpeechSynthesisVoice(language: bcp)
                    ?? AVSpeechSynthesisVoice(language: String(bcp.split(separator: "-").first ?? "en"))
                var file: AVAudioFile?
                var frames: AVAudioFramePosition = 0
                var rate = 22050.0
                let once = NetOnce()
                synth.write(utt) { buffer in
                    guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                    if pcm.frameLength == 0 {
                        // Empty buffer = end of utterance.
                        if once.claim() {
                            withExtendedLifetime(synth) {}
                            if file == nil { cont.resume(throwing: AIError.unsupported(L("No synthesized audio (is a voice installed for \(localeID)?)."))) }
                            else { cont.resume(returning: (url, Double(frames) / rate)) }
                        }
                        return
                    }
                    do {
                        if file == nil { file = try AVAudioFile(forWriting: url, settings: pcm.format.settings); rate = pcm.format.sampleRate }
                        try file?.write(from: pcm)
                        frames += AVAudioFramePosition(pcm.frameLength)
                    } catch {
                        if once.claim() { cont.resume(throwing: error) }
                    }
                }
            }
        }
    }

    // MARK: Output

    var readinessMessage: String {
        switch readiness {
        case .ready: return "Ready"
        case .unknown: return "Checking…"
        case .needsSpeechModel: return "The on-device speech model for this language isn't installed — tap “Download speech model”."
        case .needsTranslationPack(let s): return L("\(LS(s)). Tap “Download translation pack”.")
        case .unsupportedPair: return "This language pair isn't supported by on-device translation."
        case .osTooOld: return "Needs iOS 26 (SpeechAnalyzer + view-less TranslationSession)."
        }
    }

    var transcriptText: String {
        segments.map { "\($0.index). \($0.source)\n   → \($0.translated ?? "—")" }.joined(separator: "\n")
    }
}
