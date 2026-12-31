// On-device AI engine: speech, TTS, OCR, Vision, NL, Translation, Foundation Models (owned by the AI work package).
//
// Everything here runs locally on the device. Nothing in this file opens a
// network connection: server speech recognition is refused, Private Cloud
// Compute models are not used, and the only downloads are system-managed
// on-device model assets that the user starts explicitly with a button.
//
// Verified against the iOS 27.2 SDK (Xcode 27.2). Availability:
//   SpeechAnalyzer / SpeechTranscriber / DictationTranscriber / AssetInventory  iOS 26
//   SFSpeechRecognizer (requiresOnDeviceRecognition)                             iOS 13+
//   AVSpeechSynthesizer personal voice + voiceTraits                             iOS 17
//   Vision Swift API (RecognizeTextRequest, aesthetics)                         iOS 18
//   RecognizeDocumentsRequest, DetectLensSmudgeRequest                          iOS 26
//   VNDetectHumanBodyPose3DRequest, VNGenerateForegroundInstanceMaskRequest     iOS 17
//   NLContextualEmbedding                                                       iOS 17
//   Translation (.translationTask)                                              iOS 18
//   .translationPresentation                                                    iOS 17.4
//   FoundationModels (SystemLanguageModel, LanguageModelSession)                iOS 26
//   SoundAnalysis SNClassifySoundRequest(.version1)                             iOS 15

import Foundation
import SwiftUI
import UIKit
@preconcurrency import AVFoundation
@preconcurrency import AVFAudio
import Speech
import Vision
import VisionKit
import NaturalLanguage
import SoundAnalysis
import CoreImage
#if canImport(Translation)
import Translation
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: - Errors

enum AIError: LocalizedError {
    case noMicrophone
    case permissionDenied(String)
    case unsupported(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noMicrophone: return "No audio input is available (the simulator has no microphone)."
        case .permissionDenied(let what): return L("\(LS(what)) permission was denied. Enable it in Settings.")
        case .unsupported(let why): return why
        case .failed(let why): return why
        }
    }
}

// MARK: - Permissions

enum AIPermissionState: String {
    case notDetermined = "Not asked"
    case granted = "Granted"
    case denied = "Denied"
    case restricted = "Restricted"

    var color: Color {
        switch self {
        case .granted: return .green
        case .notDetermined: return .yellow
        case .denied, .restricted: return .red
        }
    }
}

@MainActor
enum AIPermissions {
    static var microphone: AIPermissionState {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        case .undetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    static var speech: AIPermissionState {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    static func requestSpeech() async -> AIPermissionState {
        _ = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        return speech
    }

    static var camera: AIPermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    static func requestCamera() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    static var hasMicrophoneHardware: Bool {
        AVAudioSession.sharedInstance().isInputAvailable
    }

    static var hasCamera: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Audio session (single owner)

@MainActor
enum AIAudioSession {
    /// Mic capture (STT, sound classification). `.measurement` disables AGC/voice processing
    /// so levels and classifications reflect the real signal; `.defaultToSpeaker` keeps
    /// TTS out of the earpiece while the category is playAndRecord.
    static func activateForRecording() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
        try s.setActive(true, options: [])
    }

    static func activateForSpeech() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? s.setActive(true, options: [])
    }

    /// Call only after every engine using the session has stopped.
    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}

// MARK: - Mic capture (audio thread; not MainActor)

/// Owns an AVAudioEngine input tap. Callbacks run on the realtime audio thread,
/// so this class is deliberately not MainActor-isolated; level updates are
/// throttled and the consumer hops to the main actor itself.
final class AIMicCapture: @unchecked Sendable {
    /// Created lazily, after the audio session is active, and discarded on stop so each
    /// session picks up the current input route/format.
    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var bufferHandler: (@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void)?
    private var levelHandler: (@Sendable (Float) -> Void)?
    private var lastLevelTime: CFAbsoluteTime = 0

    var isRunning: Bool { engine?.isRunning ?? false }

    /// Valid input format, or nil when there is no usable input (simulator without mic).
    /// Call only after `AIAudioSession.activateForRecording()`.
    var inputFormat: AVAudioFormat? {
        let e = engine ?? AVAudioEngine()
        engine = e
        let f = e.inputNode.outputFormat(forBus: 0)
        return (f.sampleRate > 0 && f.channelCount > 0) ? f : nil
    }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void,
               onLevel: @escaping @Sendable (Float) -> Void) throws -> AVAudioFormat {
        guard let format = inputFormat, let engine else { throw AIError.noMicrophone }
        lock.lock(); bufferHandler = onBuffer; levelHandler = onLevel; lock.unlock()
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
            self?.handle(buffer, time)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        return format
    }

    func stop() {
        if let engine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        lock.lock(); bufferHandler = nil; levelHandler = nil; lock.unlock()
    }

    private func handle(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
        lock.lock()
        let bh = bufferHandler
        let lh = levelHandler
        lock.unlock()
        bh?(buffer, time)
        let now = CFAbsoluteTimeGetCurrent()
        if let lh, now - lastLevelTime > 0.05 {
            lastLevelTime = now
            lh(Self.normalizedLevel(buffer))
        }
    }

    /// RMS of channel 0 mapped from −60…0 dBFS to 0…1.
    static func normalizedLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        let ch = data[0]
        for i in 0..<n { sum += ch[i] * ch[i] }
        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 1e-7))
        return max(0, min(1, (db + 60) / 60))
    }
}

/// Converts tap buffers into the format a consumer (SpeechAnalyzer) requires.
final class AIBufferConverter: @unchecked Sendable {
    let target: AVAudioFormat
    private var converter: AVAudioConverter?

    init(target: AVAudioFormat) { self.target = target }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == target { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error || out.frameLength == 0 { return nil }
        return out
    }
}

// MARK: - Speech-to-text

@MainActor
final class SpeechToTextEngine: ObservableObject {
    enum Backend: String, CaseIterable, Identifiable {
        case speechTranscriber = "SpeechTranscriber"
        case dictationTranscriber = "DictationTranscriber"
        case legacy = "SFSpeechRecognizer"
        var id: String { rawValue }

        var subtitle: String {
            switch self {
            case .speechTranscriber: return "iOS 26 SpeechAnalyzer · long-form, on-device model"
            case .dictationTranscriber: return "iOS 26 SpeechAnalyzer · keyboard-dictation model"
            case .legacy: return "Classic recognizer forced on-device (requiresOnDeviceRecognition)"
            }
        }
    }

    @Published var backend: Backend
    @Published var localeID: String = Locale.current.identifier
    @Published private(set) var locales: [Locale] = []
    @Published private(set) var installedLocaleIDs: Set<String> = []
    @Published private(set) var finalized = ""
    @Published private(set) var volatile = ""
    @Published private(set) var isRunning = false
    @Published private(set) var isBusy = false
    @Published private(set) var level: Float = 0
    @Published private(set) var assetStatus = "—"
    @Published private(set) var assetInstalled = false
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var onDeviceSupported: Bool?
    @Published var errorText: String?
    /// Called on the main actor with each finalized recognition segment (used by the ASR → Translate pipeline).
    var onFinal: ((String) -> Void)?

    private let mic = AIMicCapture()
    private var stopRequested = false
    private var analyzerSession: AnyObject?
    private var legacyTask: SFSpeechRecognitionTask?
    private var legacyRequest: SFSpeechAudioBufferRecognitionRequest?
    private var progressObservation: NSKeyValueObservation?

    nonisolated static var analyzerSupported: Bool {
        if #available(iOS 26, *) { return SpeechTranscriber.isAvailable }
        return false
    }

    nonisolated static var analyzerOSAvailable: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }

    init() {
        backend = Self.analyzerSupported ? .speechTranscriber : .legacy
    }

    var availableBackends: [Backend] {
        Self.analyzerOSAvailable ? Backend.allCases : [.legacy]
    }

    var transcript: String {
        [finalized, volatile].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func clear() {
        finalized = ""
        volatile = ""
    }

    // MARK: Locales + assets

    func refreshLocales() async {
        var list: [Locale] = []
        var installed: Set<String> = []
        switch backend {
        case .speechTranscriber:
            if #available(iOS 26, *) {
                list = await SpeechTranscriber.supportedLocales
                installed = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
            }
        case .dictationTranscriber:
            if #available(iOS 26, *) {
                list = await DictationTranscriber.supportedLocales
                installed = Set(await DictationTranscriber.installedLocales.map(\.identifier))
            }
        case .legacy:
            list = Array(SFSpeechRecognizer.supportedLocales())
        }
        locales = list.sorted { Self.name($0) < Self.name($1) }
        installedLocaleIDs = installed
        if !locales.contains(where: { $0.identifier == localeID }), let locale = Self.preferred(in: locales) {
            localeID = locale.identifier
        }
        await refreshAssetStatus()
    }

    /// The device's locale, else its language as spoken in the language's main region.
    /// The lists are sorted by name, which depends on the app language, so the first entry would be random.
    static func preferred(in locales: [Locale], for current: Locale = .current) -> Locale? {
        let sameLanguage = locales.filter { $0.language.languageCode == current.language.languageCode }
        let mainRegion = current.language.languageCode.flatMap {
            Locale.Language(identifier: Locale.Language(identifier: $0.identifier).maximalIdentifier).region
        }
        return locales.first { $0.identifier == current.identifier }
            ?? sameLanguage.first { $0.region == mainRegion }
            ?? sameLanguage.first ?? locales.first
    }

    /// The language with its region, and a tick when its model is on the device.
    func localeName(_ id: String) -> String {
        Self.name(Locale(identifier: id)) + (installedLocaleIDs.contains(id) ? "  ✓" : "")
    }

    static func name(_ locale: Locale) -> String {
        ScreenText.names.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    func refreshAssetStatus() async {
        let locale = Locale(identifier: localeID)
        switch backend {
        case .legacy:
            let rec = SFSpeechRecognizer(locale: locale)
            onDeviceSupported = rec?.supportsOnDeviceRecognition ?? false
            assetInstalled = onDeviceSupported == true
            assetStatus = onDeviceSupported == true ? "On-device model present" : "No on-device model for this locale"
        case .speechTranscriber, .dictationTranscriber:
            if #available(iOS 26, *) {
                guard let module = await makeModule(locale: locale) else {
                    assetStatus = "Locale not supported"
                    assetInstalled = false
                    onDeviceSupported = false
                    return
                }
                let status = await AssetInventory.status(forModules: [module])
                onDeviceSupported = status != .unsupported
                assetInstalled = status == .installed
                switch status {
                case .installed: assetStatus = "Installed"
                case .downloading: assetStatus = "Downloading…"
                case .supported: assetStatus = "Supported · not downloaded"
                case .unsupported: assetStatus = "Unsupported on this device"
                @unknown default: assetStatus = "Unknown"
                }
            }
        }
    }

    @available(iOS 26, *)
    private func makeModule(locale: Locale) async -> (any SpeechModule)? {
        switch backend {
        case .speechTranscriber:
            guard let l = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
            return SpeechTranscriber(locale: l, preset: .progressiveTranscription)
        case .dictationTranscriber:
            guard let l = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
            return DictationTranscriber(locale: l, preset: .progressiveShortDictation)
        case .legacy:
            return nil
        }
    }

    /// User-initiated system download of the on-device speech model.
    func downloadModel() async {
        guard #available(iOS 26, *), backend != .legacy else { return }
        errorText = nil
        guard let module = await makeModule(locale: Locale(identifier: localeID)) else {
            errorText = L("This locale isn't supported by \(backend.rawValue).")
            return
        }
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                downloadProgress = 0
                progressObservation = request.progress.observe(\.fractionCompleted) { [weak self] p, _ in
                    let v = p.fractionCompleted
                    Task { @MainActor in self?.downloadProgress = v }
                }
                try await request.downloadAndInstall()
            }
        } catch {
            errorText = L("Model download failed: \(error.localizedDescription)")
        }
        progressObservation = nil
        downloadProgress = nil
        await refreshLocales()
    }

    // MARK: Start / stop

    func toggle() async {
        if isRunning { await stop() } else { await start() }
    }

    func start() async {
        guard !isRunning, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        errorText = nil

        if AIPermissions.microphone == .notDetermined {
            _ = await AIPermissions.requestMicrophone()
        }
        guard AIPermissions.microphone == .granted else {
            errorText = AIError.permissionDenied("Microphone").localizedDescription
            return
        }
        stopRequested = false
        do {
            // Activate first: the input node only reports a valid format once a
            // record-capable category is active.
            try AIAudioSession.activateForRecording()
            guard mic.inputFormat != nil else { throw AIError.noMicrophone }
            switch backend {
            case .legacy:
                try await startLegacy()
            case .speechTranscriber, .dictationTranscriber:
                if #available(iOS 26, *) {
                    try await startAnalyzer()
                } else {
                    throw AIError.unsupported("SpeechAnalyzer requires iOS 26.")
                }
            }
            isRunning = true
            // The user left the screen / tapped Stop while we were starting.
            if stopRequested { await teardown() }
        } catch {
            errorText = error.localizedDescription
            await teardown()
        }
    }

    func stop() async {
        guard isRunning else {
            if isBusy { stopRequested = true }
            return
        }
        isBusy = true
        await teardown()
        isBusy = false
    }

    private func teardown() async {
        mic.stop()
        legacyRequest?.endAudio()
        legacyTask?.finish()
        legacyTask = nil
        legacyRequest = nil
        if #available(iOS 26, *), let session = analyzerSession as? AnalyzerSession {
            await session.finish()
        }
        analyzerSession = nil
        if !volatile.isEmpty {
            finalized = [finalized, volatile].filter { !$0.isEmpty }.joined(separator: " ")
            volatile = ""
        }
        isRunning = false
        level = 0
        AIAudioSession.deactivate()
    }

    // MARK: Legacy SFSpeechRecognizer (forced on-device)

    private func startLegacy() async throws {
        if AIPermissions.speech == .notDetermined { _ = await AIPermissions.requestSpeech() }
        guard AIPermissions.speech == .granted else { throw AIError.permissionDenied("Speech recognition") }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)) else {
            throw AIError.unsupported(L("No recognizer for \(localeID)."))
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw AIError.unsupported(L("On-device recognition isn't available for \(Self.name(Locale(identifier: localeID))). Server recognition is disabled in this toolbox, so nothing is sent off the device."))
        }
        guard recognizer.isAvailable else { throw AIError.unsupported("The recognizer is temporarily unavailable.") }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        legacyRequest = request
        legacyTask = recognizer.recognitionTask(with: request, resultHandler: Self.legacyHandler(engine: self))
        _ = try mic.start(onBuffer: Self.legacyBufferHandler(request: request),
                          onLevel: Self.levelHandler(engine: self))
    }

    nonisolated private static func legacyHandler(engine: SpeechToTextEngine) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { [weak engine] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let message = error.map { ($0 as NSError).localizedDescription }
            Task { @MainActor in engine?.applyLegacy(text: text, isFinal: isFinal, error: message) }
        }
    }

    nonisolated private static func legacyBufferHandler(request: SFSpeechAudioBufferRecognitionRequest) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in request.append(buffer) }
    }

    nonisolated static func levelHandler(engine: SpeechToTextEngine) -> @Sendable (Float) -> Void {
        { [weak engine] v in Task { @MainActor in engine?.level = v } }
    }

    private func applyLegacy(text: String?, isFinal: Bool, error: String?) {
        if let text {
            if isFinal {
                finalized = [finalized, text].filter { !$0.isEmpty }.joined(separator: " ")
                volatile = ""
                onFinal?(text)
            } else {
                volatile = text
            }
        }
        if let error, isRunning, text == nil {
            errorText = error
        }
    }

    // MARK: SpeechAnalyzer (iOS 26)

    @available(iOS 26, *)
    private func startAnalyzer() async throws {
        if AIPermissions.speech == .notDetermined { _ = await AIPermissions.requestSpeech() }
        let locale = Locale(identifier: localeID)
        guard let module = await makeModule(locale: locale) else {
            throw AIError.unsupported(L("\(Self.name(locale)) isn't supported by \(backend.rawValue)."))
        }
        let status = await AssetInventory.status(forModules: [module])
        guard status == .installed else {
            throw AIError.unsupported(L("The on-device model for \(Self.name(locale)) isn't installed. Tap “Download model” first."))
        }
        let session = try await AnalyzerSession.make(module: module, engine: self)
        analyzerSession = session
        _ = try mic.start(onBuffer: session.bufferHandler(), onLevel: Self.levelHandler(engine: self))
    }

    fileprivate func applyAnalyzer(text: String, isFinal: Bool) {
        if isFinal {
            finalized = [finalized, text].filter { !$0.isEmpty }.joined(separator: " ")
            volatile = ""
            onFinal?(text)
        } else {
            volatile = text
        }
    }

    fileprivate func applyAnalyzerError(_ message: String) {
        errorText = message
    }
}

@available(iOS 26, *)
private final class AnalyzerSession: @unchecked Sendable {
    let analyzer: SpeechAnalyzer
    let continuation: AsyncStream<AnalyzerInput>.Continuation
    let converter: AIBufferConverter?
    var resultsTask: Task<Void, Never>?

    private init(analyzer: SpeechAnalyzer, continuation: AsyncStream<AnalyzerInput>.Continuation, converter: AIBufferConverter?) {
        self.analyzer = analyzer
        self.continuation = continuation
        self.converter = converter
    }

    static func make(module: any SpeechModule, engine: SpeechToTextEngine) async throws -> AnalyzerSession {
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .unbounded)
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.prepareToAnalyze(in: format)
        let session = AnalyzerSession(analyzer: analyzer, continuation: continuation,
                                      converter: format.map { AIBufferConverter(target: $0) })
        session.resultsTask = Self.consume(module: module, engine: engine)
        try await analyzer.start(inputSequence: stream)
        return session
    }

    private static func consume(module: any SpeechModule, engine: SpeechToTextEngine) -> Task<Void, Never> {
        // Holds the engine strongly only until the results sequence ends (on finish()).
        Task {
            do {
                if let t = module as? SpeechTranscriber {
                    for try await r in t.results {
                        await engine.applyAnalyzer(text: String(r.text.characters), isFinal: r.isFinal)
                    }
                } else if let d = module as? DictationTranscriber {
                    for try await r in d.results {
                        await engine.applyAnalyzer(text: String(r.text.characters), isFinal: r.isFinal)
                    }
                }
            } catch {
                await engine.applyAnalyzerError(error.localizedDescription)
            }
        }
    }

    func bufferHandler() -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        let continuation = self.continuation
        let converter = self.converter
        return { buffer, _ in
            let input: AVAudioPCMBuffer
            if let converter {
                // Never feed the analyzer a buffer in the wrong format: drop it instead.
                guard let converted = converter.convert(buffer) else { return }
                input = converted
            } else {
                input = buffer
            }
            continuation.yield(AnalyzerInput(buffer: input))
        }
    }

    func finish() async {
        continuation.finish()
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow()
        }
        _ = await resultsTask?.value
    }
}

// MARK: - Text-to-speech

@MainActor
final class TextToSpeechEngine: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    struct Voice: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let language: String
        let quality: String
        let isPersonal: Bool
        let isNovelty: Bool
    }

    @Published private(set) var voices: [Voice] = []
    @Published var voiceID: String = ""
    @Published var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    @Published var pitch: Float = 1.0
    @Published var volume: Float = 1.0
    @Published private(set) var isSpeaking = false
    @Published private(set) var isPaused = false
    @Published private(set) var spokenRange: NSRange?
    @Published private(set) var spokenText = ""
    @Published private(set) var personalVoiceStatus = "—"
    @Published var errorText: String?

    private let synth = AVSpeechSynthesizer()
    private var voicesObserver: NSObjectProtocol?

    override init() {
        super.init()
        synth.delegate = self
        Task { [weak self] in await self?.reloadVoices() }
        refreshPersonalVoiceStatus()
        voicesObserver = NotificationCenter.default.addObserver(
            forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.reloadVoices() }
        }
    }

    deinit {
        if let voicesObserver { NotificationCenter.default.removeObserver(voicesObserver) }
    }

    // The OS can block on its speech service. Keep one in-flight lookup
    // across the hub, browser and speaker, even if a caller times out.
    private static var inventory: Task<[Voice], Never>?

    static func installedVoices() async -> [Voice]? {
        if inventory == nil {
            inventory = Task.detached(priority: .utility) {
                let result = Self.readVoices()
                await MainActor.run { inventory = nil }
                return result
            }
        }
        guard let task = inventory else { return nil }
        return try? await AITimeout.run(seconds: 4) { await task.value }
    }

    nonisolated private static func readVoices() -> [Voice] {
        AVSpeechSynthesisVoice.speechVoices().map { v in
            let q: String
            switch v.quality {
            case .premium: q = "Premium"
            case .enhanced: q = "Enhanced"
            default: q = "Default"
            }
            return Voice(id: v.identifier, name: v.name, language: v.language, quality: q,
                         isPersonal: v.voiceTraits.contains(.isPersonalVoice),
                         isNovelty: v.voiceTraits.contains(.isNoveltyVoice))
        }
        .sorted { ($0.language, $0.name) < ($1.language, $1.name) }
    }

    func reloadVoices() async {
        guard let loaded = await Self.installedVoices() else {
            errorText = "Voice lookup timed out. Try again in Models & Voices."
            return
        }
        guard !Task.isCancelled else { return }
        voices = loaded
        if !voices.contains(where: { $0.id == voiceID }) {
            let lang = AVSpeechSynthesisVoice.currentLanguageCode()
            voiceID = voices.first { $0.language == lang }?.id ?? voices.first?.id ?? ""
        }
    }

    func refreshPersonalVoiceStatus() {
        switch AVSpeechSynthesizer.personalVoiceAuthorizationStatus {
        case .authorized: personalVoiceStatus = "Authorized"
        case .denied: personalVoiceStatus = "Denied"
        case .unsupported: personalVoiceStatus = "Unsupported on this device"
        case .notDetermined: personalVoiceStatus = "Not asked"
        @unknown default: personalVoiceStatus = "Unknown"
        }
    }

    func requestPersonalVoice() async {
        _ = await withCheckedContinuation { (c: CheckedContinuation<AVSpeechSynthesizer.PersonalVoiceAuthorizationStatus, Never>) in
            AVSpeechSynthesizer.requestPersonalVoiceAuthorization { c.resume(returning: $0) }
        }
        refreshPersonalVoiceStatus()
        await reloadVoices()
    }

    func speak(_ text: String, ssml: Bool) {
        errorText = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let utterance: AVSpeechUtterance
        if ssml {
            guard let u = AVSpeechUtterance(ssmlRepresentation: trimmed) else {
                errorText = "Invalid SSML. Wrap input in <speak>…</speak> and check tags."
                return
            }
            utterance = u
        } else {
            utterance = AVSpeechUtterance(string: trimmed)
        }
        utterance.voice = AVSpeechSynthesisVoice(identifier: voiceID)
        utterance.rate = rate
        utterance.pitchMultiplier = pitch
        utterance.volume = volume
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        AIAudioSession.activateForSpeech()
        spokenText = utterance.speechString
        spokenRange = nil
        synth.speak(utterance)
    }

    func pauseOrResume() {
        if synth.isPaused { synth.continueSpeaking() } else { synth.pauseSpeaking(at: .word) }
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = true; self.isPaused = false }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didPause u: AVSpeechUtterance) {
        Task { @MainActor in self.isPaused = true }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didContinue u: AVSpeechUtterance) {
        Task { @MainActor in self.isPaused = false }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in self.spokenRange = range }
    }

    private func finished() {
        isSpeaking = false
        isPaused = false
        spokenRange = nil
        AIAudioSession.deactivate()
    }
}

// MARK: - Image utilities

enum AIImage {
    /// Redraws into `.up` orientation and caps the long edge so Vision runs fast
    /// and normalized coordinates map 1:1 onto what the user sees.
    static func normalized(_ image: UIImage, maxDimension: CGFloat = 2048) -> UIImage {
        let size = image.size
        let scale = min(1, maxDimension / max(size.width, size.height, 1))
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        if image.imageOrientation == .up, scale == 1, image.cgImage != nil { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func uiImage(from pixelBuffer: CVPixelBuffer, tint: CIColor? = nil) -> UIImage? {
        var ci = CIImage(cvPixelBuffer: pixelBuffer)
        if let tint {
            let colored = CIImage(color: tint).cropped(to: ci.extent)
            ci = colored.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: ci.extent),
                kCIInputMaskImageKey: ci,
            ])
        }
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - OCR

struct OCRLine: Identifiable, Hashable {
    let id = UUID()
    let text: String
    let confidence: Float
    /// Normalized, lower-left origin (Vision convention).
    let box: CGRect
}

enum OCREngine {
    static var engineName: String {
        if #available(iOS 18, *) { return "RecognizeTextRequest (iOS 18 Swift Vision)" }
        return "VNRecognizeTextRequest"
    }

    static func supportedLanguages(accurate: Bool) -> [String] {
        if #available(iOS 18, *) {
            var r = RecognizeTextRequest()
            r.recognitionLevel = accurate ? .accurate : .fast
            return r.supportedRecognitionLanguages.map(\.maximalIdentifier)
        }
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = accurate ? .accurate : .fast
        return (try? r.supportedRecognitionLanguages()) ?? []
    }

    static func recognize(_ cg: CGImage, accurate: Bool, correction: Bool,
                          autoDetect: Bool, languages: [String]) async throws -> [OCRLine] {
        if #available(iOS 18, *) {
            var r = RecognizeTextRequest()
            r.recognitionLevel = accurate ? .accurate : .fast
            r.usesLanguageCorrection = correction
            r.automaticallyDetectsLanguage = autoDetect
            if !languages.isEmpty { r.recognitionLanguages = languages.map { Locale.Language(identifier: $0) } }
            let observations = try await r.perform(on: cg)
            return observations.compactMap { o in
                guard let top = o.topCandidates(1).first else { return nil }
                return OCRLine(text: top.string, confidence: top.confidence, box: o.boundingBox.cgRect)
            }
        }
        return try await Task.detached(priority: .userInitiated) {
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = accurate ? .accurate : .fast
            r.usesLanguageCorrection = correction
            r.automaticallyDetectsLanguage = autoDetect
            if !languages.isEmpty { r.recognitionLanguages = languages }
            try VNImageRequestHandler(cgImage: cg, orientation: .up).perform([r])
            return (r.results ?? []).compactMap { o in
                guard let top = o.topCandidates(1).first else { return nil }
                return OCRLine(text: top.string, confidence: top.confidence, box: o.boundingBox)
            }
        }.value
    }

    static var documentsAvailable: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }

    /// iOS 26 structured document reading: title, paragraphs, tables, lists, detected data.
    static func recognizeDocument(_ cg: CGImage) async throws -> [String] {
        guard #available(iOS 26, *) else { throw AIError.unsupported("RecognizeDocumentsRequest requires iOS 26.") }
        let docs = try await RecognizeDocumentsRequest().perform(on: cg)
        guard !docs.isEmpty else { return ["No document structure found."] }
        var out: [String] = []
        for (i, d) in docs.enumerated() {
            let c = d.document
            out.append(L("── Document \(i + 1) · confidence \(String(format: "%.2f", d.confidence))"))
            if let title = c.title?.transcript, !title.isEmpty { out.append(L("Title: \(title)")) }
            out.append(L("Paragraphs: \(c.paragraphs.count) · tables: \(c.tables.count) · lists: \(c.lists.count) · barcodes: \(c.barcodes.count)"))
            let detected = c.text.detectedData.count
            if detected > 0 { out.append(L("Detected data items (dates, links, phones…): \(detected)")) }
            for (ti, t) in c.tables.enumerated() {
                out.append(L("Table \(ti + 1): \(t.rows.count) rows × \(t.columns.count) columns"))
                for row in t.rows.prefix(12) {
                    out.append("  | " + row.map { $0.content.text.transcript.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |")
                }
            }
            for (li, l) in c.lists.enumerated() {
                out.append(L("List \(li + 1): \(l.items.count) items"))
                for item in l.items.prefix(12) { out.append("  \(item.markerString) \(item.itemString)") }
            }
            for p in c.paragraphs.prefix(8) {
                let s = p.transcript.replacingOccurrences(of: "\n", with: " ")
                if !s.isEmpty { out.append("¶ " + s) }
            }
        }
        return out
    }
}

// MARK: - Vision lab

struct AIOverlay: Identifiable {
    enum Shape {
        case rect(CGRect)
        case points([CGPoint])
        case segments([(CGPoint, CGPoint)])
        case polygon([CGPoint])
    }
    let id = UUID()
    let shape: Shape
    var label: String?
    var color: Color
}

struct VisionLabResult: Identifiable {
    let id = UUID()
    let task: VisionTask
    var lines: [String] = []
    var overlays: [AIOverlay] = []
    var mask: UIImage?
    var error: String?
    var ms: Double = 0
}

enum VisionTask: String, CaseIterable, Identifiable {
    case classify, faces, bodyPose, bodyPose3D, handPose, animals, barcodes, saliency,
         horizon, document, personSegmentation, subjectLift, aesthetics, lensSmudge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classify: return "Image classification"
        case .faces: return "Faces · landmarks · quality"
        case .bodyPose: return "Body pose (2D)"
        case .bodyPose3D: return "Body pose (3D)"
        case .handPose: return "Hand pose"
        case .animals: return "Animal recognition"
        case .barcodes: return "Barcodes (all symbologies)"
        case .saliency: return "Saliency"
        case .horizon: return "Horizon"
        case .document: return "Document segmentation"
        case .personSegmentation: return "Person segmentation"
        case .subjectLift: return "Subject lift (foreground mask)"
        case .aesthetics: return "Aesthetics score"
        case .lensSmudge: return "Lens smudge"
        }
    }

    var api: String {
        switch self {
        case .classify: return "VNClassifyImageRequest"
        case .faces: return "VNDetectFaceLandmarksRequest + VNDetectFaceCaptureQualityRequest"
        case .bodyPose: return "VNDetectHumanBodyPoseRequest"
        case .bodyPose3D: return "VNDetectHumanBodyPose3DRequest · iOS 17"
        case .handPose: return "VNDetectHumanHandPoseRequest"
        case .animals: return "VNRecognizeAnimalsRequest"
        case .barcodes: return "VNDetectBarcodesRequest"
        case .saliency: return "VNGenerateAttentionBasedSaliencyImageRequest"
        case .horizon: return "VNDetectHorizonRequest"
        case .document: return "VNDetectDocumentSegmentationRequest"
        case .personSegmentation: return "VNGeneratePersonSegmentationRequest"
        case .subjectLift: return "VNGenerateForegroundInstanceMaskRequest · iOS 17"
        case .aesthetics: return "CalculateImageAestheticsScoresRequest · iOS 18"
        case .lensSmudge: return "DetectLensSmudgeRequest · iOS 26"
        }
    }

    var minOS: Int {
        switch self {
        case .aesthetics: return 18
        case .lensSmudge: return 26
        default: return 17
        }
    }

    var isAvailableOnThisOS: Bool {
        switch self {
        case .aesthetics: if #available(iOS 18, *) { return true } else { return false }
        case .lensSmudge: if #available(iOS 26, *) { return true } else { return false }
        default: return true
        }
    }

    var icon: String {
        switch self {
        case .classify: return "tag"
        case .faces: return "face.smiling"
        case .bodyPose, .bodyPose3D: return "figure.walk"
        case .handPose: return "hand.raised"
        case .animals: return "pawprint"
        case .barcodes: return "barcode.viewfinder"
        case .saliency: return "eye"
        case .horizon: return "level"
        case .document: return "doc.viewfinder"
        case .personSegmentation: return "person.crop.rectangle"
        case .subjectLift: return "person.and.background.dotted"
        case .aesthetics: return "sparkles"
        case .lensSmudge: return "camera.filters"
        }
    }
}

enum VisionLab {
    static func run(_ task: VisionTask, image: UIImage) async -> VisionLabResult {
        let start = CFAbsoluteTimeGetCurrent()
        var result = VisionLabResult(task: task)
        guard let cg = image.cgImage else {
            result.error = "Image has no bitmap data."
            return result
        }
        do {
            switch task {
            case .aesthetics:
                if #available(iOS 18, *) {
                    let o = try await CalculateImageAestheticsScoresRequest().perform(on: cg)
                    result.lines = [
                        L("Overall score: \(String(format: "%+.3f", o.overallScore))  (−1 … +1)"),
                        L("Utility image (screenshot, receipt, document…): \(o.isUtility ? L("yes") : L("no"))"),
                    ]
                } else {
                    throw AIError.unsupported("Requires iOS 18.")
                }
            case .lensSmudge:
                if #available(iOS 26, *) {
                    let o = try await DetectLensSmudgeRequest().perform(on: cg)
                    result.lines = [
                        L("Smudge confidence: \(String(format: "%.3f", o.confidence))"),
                        o.confidence > 0.5 ? "Likely smudged lens — wipe the camera." : "Lens looks clean.",
                    ]
                } else {
                    throw AIError.unsupported("Requires iOS 26.")
                }
            default:
                result = try await Task.detached(priority: .userInitiated) {
                    try runVN(task, cg: cg)
                }.value
            }
        } catch {
            result.error = error.localizedDescription
        }
        result.ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        return result
    }

    private static func pct(_ v: Float) -> String { String(format: "%.0f%%", v * 100) }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    nonisolated private static func runVN(_ task: VisionTask, cg: CGImage) throws -> VisionLabResult {
        var r = VisionLabResult(task: task)
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
        switch task {
        case .classify:
            let req = VNClassifyImageRequest()
            try handler.perform([req])
            let top = (req.results ?? []).filter { $0.confidence > 0.01 }.prefix(12)
            r.lines = top.map { "\($0.identifier.replacingOccurrences(of: "_", with: " "))  \(pct($0.confidence))" }
            if r.lines.isEmpty { r.lines = ["No confident labels."] }

        case .faces:
            let lm = VNDetectFaceLandmarksRequest()
            let q = VNDetectFaceCaptureQualityRequest()
            try handler.perform([lm, q])
            let faces = lm.results ?? []
            let qualities = q.results ?? []
            r.lines.append(L("Faces: \(faces.count)"))
            for (i, f) in faces.enumerated() {
                let bb = f.boundingBox
                r.overlays.append(AIOverlay(shape: .rect(bb), label: L("Face \(i + 1)"), color: .pink))
                if let pts = f.landmarks?.allPoints?.normalizedPoints {
                    let mapped = pts.map { CGPoint(x: bb.minX + $0.x * bb.width, y: bb.minY + $0.y * bb.height) }
                    r.overlays.append(AIOverlay(shape: .points(mapped), color: .yellow))
                }
                var desc = L("Face \(i + 1): roll \(deg(f.roll)) · yaw \(deg(f.yaw)) · pitch \(deg(f.pitch))")
                if let match = qualities.min(by: { dist($0.boundingBox, bb) < dist($1.boundingBox, bb) }),
                   let quality = match.faceCaptureQuality {
                    desc += L(" · capture quality \(String(format: "%.2f", quality))")
                }
                r.lines.append(desc)
            }

        case .bodyPose:
            let req = VNDetectHumanBodyPoseRequest()
            try handler.perform([req])
            let bodies = req.results ?? []
            r.lines.append(L("People: \(bodies.count)"))
            for (i, b) in bodies.enumerated() {
                let pts = (try? b.recognizedPoints(.all)) ?? [:]
                let good = pts.filter { $0.value.confidence > 0.3 }
                r.overlays.append(AIOverlay(shape: .points(good.values.map(\.location)), color: .green))
                r.overlays.append(AIOverlay(shape: .segments(bones(good, bodyBones)), color: .green))
                r.lines.append(L("Person \(i + 1): \(good.count)/\(pts.count) joints · confidence \(pct(b.confidence))"))
            }

        case .bodyPose3D:
            let req = VNDetectHumanBodyPose3DRequest()
            try handler.perform([req])
            let bodies = req.results ?? []
            r.lines.append(L("People (3D): \(bodies.count)"))
            for (i, b) in bodies.enumerated() {
                let height = String(format: "%.2f m", b.bodyHeight)
                let estimation = b.heightEstimation == .measured ? "measured (depth)" : "reference (1.8 m assumed)"
                r.lines.append(L("Person \(i + 1): height \(height) · \(LS(estimation)) · \(b.availableJointNames.count) joints"))
                var pts: [CGPoint] = []
                for j in b.availableJointNames {
                    if let p = try? b.pointInImage(j) { pts.append(p.location) }
                    if let p3 = try? b.recognizedPoint(j), j == .centerHead {
                        let t = p3.position.columns.3
                        r.lines.append(L("  head @ x \(String(format: "%.2f", t.x)) y \(String(format: "%.2f", t.y)) z \(String(format: "%.2f", t.z)) m (root-relative)"))
                    }
                }
                r.overlays.append(AIOverlay(shape: .points(pts), color: .mint))
            }

        case .handPose:
            let req = VNDetectHumanHandPoseRequest()
            req.maximumHandCount = 4
            try handler.perform([req])
            let hands = req.results ?? []
            r.lines.append(L("Hands: \(hands.count)"))
            for (i, h) in hands.enumerated() {
                let pts = ((try? h.recognizedPoints(.all)) ?? [:]).filter { $0.value.confidence > 0.3 }
                r.overlays.append(AIOverlay(shape: .points(pts.values.map(\.location)), color: .orange))
                let side: String
                switch h.chirality {
                case .left: side = L("left", meaning: "hand")
                case .right: side = L("right", meaning: "hand")
                default: side = L("unknown")
                }
                r.lines.append(L("Hand \(i + 1): \(side) · \(pts.count) joints"))
            }

        case .animals:
            let req = VNRecognizeAnimalsRequest()
            try handler.perform([req])
            let animals = req.results ?? []
            r.lines.append(L("Animals: \(animals.count)"))
            for a in animals {
                let label = a.labels.first.map { "\($0.identifier) \(pct($0.confidence))" } ?? "animal"
                r.overlays.append(AIOverlay(shape: .rect(a.boundingBox), label: label, color: .orange))
                r.lines.append(label)
            }

        case .barcodes:
            let req = VNDetectBarcodesRequest()
            if let all = try? req.supportedSymbologies() { req.symbologies = all }
            try handler.perform([req])
            let codes = req.results ?? []
            r.lines.append(L("Codes: \(codes.count) · searching \(req.symbologies.count) symbologies"))
            for c in codes {
                let sym = c.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: "")
                let payload = c.payloadStringValue ?? L("<binary \(c.payloadData?.count ?? 0) bytes>")
                r.overlays.append(AIOverlay(shape: .rect(c.boundingBox), label: sym, color: .cyan))
                r.lines.append("\(sym): \(payload)")
            }

        case .saliency:
            let attention = VNGenerateAttentionBasedSaliencyImageRequest()
            let objectness = VNGenerateObjectnessBasedSaliencyImageRequest()
            try handler.perform([attention, objectness])
            if let a = attention.results?.first {
                r.mask = AIImage.uiImage(from: a.pixelBuffer, tint: CIColor(red: 1, green: 0.2, blue: 0.6, alpha: 0.85))
                for o in a.salientObjects ?? [] {
                    r.overlays.append(AIOverlay(shape: .rect(o.boundingBox), label: "attention", color: .pink))
                }
                r.lines.append(L("Attention regions: \(a.salientObjects?.count ?? 0)"))
            }
            if let o = objectness.results?.first {
                for s in o.salientObjects ?? [] {
                    r.overlays.append(AIOverlay(shape: .rect(s.boundingBox), label: "object", color: .cyan))
                }
                r.lines.append(L("Objectness regions: \(o.salientObjects?.count ?? 0)"))
            }

        case .horizon:
            let req = VNDetectHorizonRequest()
            try handler.perform([req])
            if let h = req.results?.first {
                let angle = h.angle
                r.lines.append(L("Horizon angle: \(String(format: "%.2f°", angle * 180 / .pi))"))
                let dx = cos(angle) * 0.5, dy = sin(angle) * 0.5
                r.overlays.append(AIOverlay(shape: .segments([(CGPoint(x: 0.5 - dx, y: 0.5 - dy), CGPoint(x: 0.5 + dx, y: 0.5 + dy))]),
                                            label: "horizon", color: .yellow))
            } else {
                r.lines.append("No horizon detected.")
            }

        case .document:
            let req = VNDetectDocumentSegmentationRequest()
            try handler.perform([req])
            if let d = req.results?.first {
                r.overlays.append(AIOverlay(shape: .polygon([d.topLeft, d.topRight, d.bottomRight, d.bottomLeft]),
                                            label: L("document \(pct(d.confidence))"), color: .cyan))
                r.lines.append(L("Document quad found · confidence \(pct(d.confidence))"))
            } else {
                r.lines.append("No document found.")
            }

        case .personSegmentation:
            let req = VNGeneratePersonSegmentationRequest()
            req.qualityLevel = .balanced
            try handler.perform([req])
            if let m = req.results?.first {
                r.mask = AIImage.uiImage(from: m.pixelBuffer, tint: CIColor(red: 0.3, green: 1, blue: 0.6, alpha: 0.7))
                r.lines.append(L("Person mask \(CVPixelBufferGetWidth(m.pixelBuffer))×\(CVPixelBufferGetHeight(m.pixelBuffer))"))
            } else {
                r.lines.append("No person found.")
            }

        case .subjectLift:
            let req = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([req])
            if let m = req.results?.first {
                let buffer = try m.generateMaskedImage(ofInstances: m.allInstances, from: handler, croppedToInstancesExtent: false)
                r.mask = AIImage.uiImage(from: buffer)
                r.lines.append(L("Foreground instances: \(m.allInstances.count) — subject lifted (background removed)"))
            } else {
                r.lines.append("No foreground subject found.")
            }

        case .aesthetics, .lensSmudge:
            break
        }
        return r
    }

    private static func deg(_ n: NSNumber?) -> String {
        guard let n else { return "–" }
        return String(format: "%.0f°", n.doubleValue * 180 / .pi)
    }

    private static func dist(_ a: CGRect, _ b: CGRect) -> CGFloat {
        hypot(a.midX - b.midX, a.midY - b.midY)
    }

    private static let bodyBones: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [
        (.nose, .neck), (.neck, .leftShoulder), (.neck, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.neck, .root), (.root, .leftHip), (.root, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
    ]

    private static func bones(_ pts: [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint],
                              _ pairs: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)]) -> [(CGPoint, CGPoint)] {
        pairs.compactMap { a, b in
            guard let pa = pts[a], let pb = pts[b] else { return nil }
            return (pa.location, pb.location)
        }
    }
}

// MARK: - Natural Language

enum NLLab {
    static func languageHypotheses(_ text: String, max: Int = 6) -> [(String, Double)] {
        let r = NLLanguageRecognizer()
        r.processString(text)
        return r.languageHypotheses(withMaximum: max)
            .sorted { $0.value > $1.value }
            .map { (name(for: $0.key), $0.value) }
    }

    static func dominantLanguage(_ text: String) -> NLLanguage? {
        NLLanguageRecognizer.dominantLanguage(for: text)
    }

    static func name(for lang: NLLanguage) -> String {
        let n = ScreenText.names.localizedString(forLanguageCode: lang.rawValue) ?? lang.rawValue
        return "\(n) (\(lang.rawValue))"
    }

    static func tokens(_ text: String, unit: NLTokenUnit) -> [String] {
        let t = NLTokenizer(unit: unit)
        t.string = text
        return t.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
    }

    struct TaggedToken: Identifiable {
        let id = UUID()
        let token: String
        let lexical: String
        let lemma: String
        let entity: String?
    }

    static func tag(_ text: String) -> [TaggedToken] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .nameType, .lemma])
        tagger.string = text
        let range = text.startIndex..<text.endIndex
        let options: NLTagger.Options = [.omitWhitespace, .omitPunctuation, .joinNames]
        var out: [TaggedToken] = []
        tagger.enumerateTags(in: range, unit: .word, scheme: .lexicalClass, options: options) { tag, r in
            let token = String(text[r])
            let lemma = tagger.tag(at: r.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? token
            let entity = tagger.tag(at: r.lowerBound, unit: .word, scheme: .nameType).0
            let entityName: String?
            switch entity {
            case .some(.personalName): entityName = "Person"
            case .some(.placeName): entityName = "Place"
            case .some(.organizationName): entityName = "Organization"
            default: entityName = nil
            }
            out.append(TaggedToken(token: token, lexical: tag?.rawValue ?? "–", lemma: lemma, entity: entityName))
            return true
        }
        return out
    }

    /// −1 (negative) … +1 (positive), or nil when the model has no opinion / language unsupported.
    static func sentiment(_ text: String) -> Double? {
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        tagger.string = text
        guard let raw = tagger.tag(at: text.startIndex, unit: .paragraph, scheme: .sentimentScore).0?.rawValue else { return nil }
        return Double(raw)
    }

    static func wordNeighbors(_ word: String, language: NLLanguage) -> [(String, Double)]? {
        guard let e = NLEmbedding.wordEmbedding(for: language) else { return nil }
        return e.neighbors(for: word.lowercased(), maximumCount: 8)
    }

    static func wordDistance(_ a: String, _ b: String, language: NLLanguage) -> Double? {
        guard let e = NLEmbedding.wordEmbedding(for: language),
              e.contains(a.lowercased()), e.contains(b.lowercased()) else { return nil }
        return e.distance(between: a.lowercased(), and: b.lowercased())
    }

    static func sentenceDistance(_ a: String, _ b: String, language: NLLanguage) -> Double? {
        guard let e = NLEmbedding.sentenceEmbedding(for: language) else { return nil }
        return e.distance(between: a, and: b)
    }

    // MARK: Contextual embeddings (iOS 17, transformer model; assets are a system download)

    struct ContextualInfo {
        var modelID = "–"
        var dimension = 0
        var maxSequence = 0
        var hasAssets = false
        var languages: [String] = []
    }

    static func contextual(for language: NLLanguage) -> NLContextualEmbedding? {
        NLContextualEmbedding(language: language)
    }

    static func contextualInfo(_ e: NLContextualEmbedding) -> ContextualInfo {
        ContextualInfo(modelID: e.modelIdentifier, dimension: e.dimension, maxSequence: e.maximumSequenceLength,
                       hasAssets: e.hasAvailableAssets, languages: e.languages.map(\.rawValue))
    }

    static func requestContextualAssets(_ e: NLContextualEmbedding) async -> String {
        await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            e.requestAssets { result, error in
                switch result {
                case .available: c.resume(returning: "Assets available")
                case .notAvailable: c.resume(returning: "Assets not available on this device")
                case .error: c.resume(returning: L("Download error: \(error?.localizedDescription ?? L("unknown"))"))
                @unknown default: c.resume(returning: "Unknown result")
                }
            }
        }
    }

    /// Mean-pooled contextual vectors → cosine similarity.
    static func contextualSimilarity(_ e: NLContextualEmbedding, _ a: String, _ b: String, language: NLLanguage) throws -> (Double, Int, Int) {
        try e.load()
        func pooled(_ s: String) throws -> ([Double], Int) {
            let res = try e.embeddingResult(for: s, language: language)
            var sum = [Double](repeating: 0, count: e.dimension)
            var count = 0
            res.enumerateTokenVectors(in: s.startIndex..<s.endIndex) { v, _ in
                for i in 0..<min(v.count, sum.count) { sum[i] += v[i] }
                count += 1
                return true
            }
            return (count > 0 ? sum.map { $0 / Double(count) } : sum, res.sequenceLength)
        }
        let (va, la) = try pooled(a)
        let (vb, lb) = try pooled(b)
        return (cosine(va, vb), la, lb)
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<min(a.count, b.count) { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        guard na > 0, nb > 0 else { return 0 }
        return dot / (sqrt(na) * sqrt(nb))
    }
}

// MARK: - Sound classification

private final class AISoundObserver: NSObject, SNResultsObserving, @unchecked Sendable {
    /// (window start s, window duration s, top-8 (label, confidence))
    let onResult: @Sendable (Double, Double, [(String, Double)]) -> Void
    let onError: @Sendable (String) -> Void

    init(onResult: @escaping @Sendable (Double, Double, [(String, Double)]) -> Void, onError: @escaping @Sendable (String) -> Void) {
        self.onResult = onResult
        self.onError = onError
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let r = result as? SNClassificationResult else { return }
        let top = r.classifications.prefix(8).map { ($0.identifier, $0.confidence) }
        let tr = r.timeRange
        onResult(tr.start.seconds.isFinite ? tr.start.seconds : 0, tr.duration.seconds.isFinite ? tr.duration.seconds : 0, Array(top))
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        onError(error.localizedDescription)
    }
}

/// Owns the stream analyzer + its serial queue (never touched from the main actor while running).
private final class AISoundCore: @unchecked Sendable {
    let analyzer: SNAudioStreamAnalyzer
    let observer: AISoundObserver
    let queue = DispatchQueue(label: "allsensors.ai.sound")

    init(format: AVAudioFormat, request: SNClassifySoundRequest, observer: AISoundObserver) throws {
        analyzer = SNAudioStreamAnalyzer(format: format)
        self.observer = observer
        try analyzer.add(request, withObserver: observer)
    }

    func bufferHandler() -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { [self] buffer, time in
            queue.async { self.analyzer.analyze(buffer, atAudioFramePosition: time.sampleTime) }
        }
    }

    func finish() {
        queue.sync { analyzer.completeAnalysis() }
    }
}

/// Owns a file analyzer; `analyze` runs on SoundAnalysis's own queue.
private final class AISoundFileCore: @unchecked Sendable {
    let analyzer: SNAudioFileAnalyzer
    let observer: AISoundObserver
    init(url: URL, request: SNClassifySoundRequest, observer: AISoundObserver) throws {
        analyzer = try SNAudioFileAnalyzer(url: url)
        self.observer = observer
        try analyzer.add(request, withObserver: observer)
    }
    func run() async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            analyzer.analyze { c.resume(returning: $0) }
        }
    }
    func cancel() { analyzer.cancelAnalysis() }
}

@MainActor
final class SoundClassifierEngine: ObservableObject {
    struct Label: Identifiable { let id: String; let confidence: Double }

    @Published private(set) var labels: [Label] = []
    @Published private(set) var isRunning = false
    @Published private(set) var level: Float = 0
    @Published private(set) var knownCount = 0
    @Published private(set) var windowSeconds: Double = 0
    @Published private(set) var history: [String] = []
    @Published var errorText: String?
    /// Every analysis window of the current session / file (capped), for the timeline.
    @Published private(set) var chunks: [SoundChunk] = []
    @Published private(set) var sourceName = "Microphone"
    @Published private(set) var fileProgress: Double?
    @Published private(set) var isAnalyzingFile = false

    static let maxChunks = 4000
    private let mic = AIMicCapture()
    private var core: AISoundCore?
    private var fileCore: AISoundFileCore?
    private var cancelled = false
    private var baseTime: Double?
    private var fileDuration: Double = 0

    init() {
        if let r = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
            knownCount = r.knownClassifications.count
            windowSeconds = r.windowDuration.seconds
        }
    }

    func toggle() async {
        if isRunning { stop() } else { await start() }
    }

    func start() async {
        errorText = nil
        cancelled = false
        if AIPermissions.microphone == .notDetermined { _ = await AIPermissions.requestMicrophone() }
        guard AIPermissions.microphone == .granted else {
            errorText = AIError.permissionDenied("Microphone").localizedDescription
            return
        }
        // stop() ran (screen dismissed) while the permission prompt was up.
        guard !isRunning, !cancelled else { return }
        do {
            // Activate first, then read the input format from the same engine the tap uses,
            // so the stream analyzer and the tap agree on the format.
            try AIAudioSession.activateForRecording()
            guard let format = mic.inputFormat else { throw AIError.noMicrophone }
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.overlapFactor = 0.5
            resetTimeline(source: "Microphone")
            let observer = AISoundObserver(onResult: Self.resultHandler(self), onError: Self.errorHandler(self))
            let core = try AISoundCore(format: format, request: request, observer: observer)
            self.core = core
            _ = try mic.start(onBuffer: core.bufferHandler(), onLevel: Self.levelHandler(self))
            isRunning = true
        } catch {
            errorText = error.localizedDescription
            stop()
        }
    }

    func stop() {
        cancelled = true
        cancelFile()
        mic.stop()
        core?.finish()
        core = nil
        isRunning = false
        level = 0
        AIAudioSession.deactivate()
    }

    nonisolated private static func resultHandler(_ e: SoundClassifierEngine) -> @Sendable (Double, Double, [(String, Double)]) -> Void {
        { [weak e] start, dur, top in
            let labels = top.map { Label(id: $0.0, confidence: $0.1) }
            Task { @MainActor in e?.apply(labels, start: start, duration: dur) }
        }
    }

    func resetTimeline(source: String) {
        chunks = []; history = []; labels = []; baseTime = nil; fileProgress = nil; sourceName = source
    }

    func clearTimeline() { resetTimeline(source: sourceName) }

    /// Classify an audio file picked from Files (any format AVAudioFile can read), fully on-device.
    func classify(fileURL url: URL) async {
        if isRunning { stop() }
        cancelFile()
        errorText = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        resetTimeline(source: url.lastPathComponent)
        do {
            let file = try AVAudioFile(forReading: url)
            fileDuration = Double(file.length) / max(file.processingFormat.sampleRate, 1)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.overlapFactor = 0.5
            let observer = AISoundObserver(onResult: Self.resultHandler(self), onError: Self.errorHandler(self))
            let core = try AISoundFileCore(url: url, request: request, observer: observer)
            fileCore = core
            baseTime = 0   // file time is absolute
            isAnalyzingFile = true
            fileProgress = 0
            let ok = await AIProfiler.shared.measure(tool: "sound", task: L("Analyze file (\(AIFormat.duration(fileDuration)) audio)")) {
                await core.run()
            }
            if !ok, fileCore != nil, errorText == nil { errorText = "Analysis was cancelled or failed." }
            if ok { fileProgress = 1 }
        } catch {
            errorText = L("Can't read this audio file: \(error.localizedDescription)")
        }
        isAnalyzingFile = false
        fileCore = nil
    }

    func cancelFile() {
        fileCore?.cancel()
        fileCore = nil
        isAnalyzingFile = false
    }

    nonisolated private static func errorHandler(_ e: SoundClassifierEngine) -> @Sendable (String) -> Void {
        { [weak e] msg in Task { @MainActor in e?.errorText = msg } }
    }

    nonisolated private static func levelHandler(_ e: SoundClassifierEngine) -> @Sendable (Float) -> Void {
        { [weak e] v in Task { @MainActor in e?.level = v } }
    }

    private func apply(_ new: [Label], start: Double, duration: Double) {
        if baseTime == nil { baseTime = start }
        let rel = max(0, start - (baseTime ?? 0))
        chunks.append(SoundChunk(start: rel, duration: duration,
                                 scores: new.prefix(5).map { .init(label: $0.id, confidence: $0.confidence) }))
        if chunks.count > Self.maxChunks { chunks.removeFirst(chunks.count - Self.maxChunks) }
        if isAnalyzingFile, fileDuration > 0 { fileProgress = min(1, (rel + duration) / fileDuration) }
        labels = new
        if let top = new.first, top.confidence > 0.6 {
            let line = "\(Date().formatted(date: .omitted, time: .standard))  \(top.id.replacingOccurrences(of: "_", with: " "))  \(Int(top.confidence * 100))%"
            if history.last?.contains(top.id.replacingOccurrences(of: "_", with: " ")) != true {
                history.append(line)
                if history.count > 60 { history.removeFirst(history.count - 60) }
            }
        }
    }
}

// MARK: - Capability overview

struct AICapability: Identifiable {
    enum State { case available, limited, unavailable }
    let id = UUID()
    let engine: String
    let api: String
    let state: State
    let detail: String
}

enum AICapabilities {
    /// Read-only probe: never prompts for permission and never loads a model.
    @MainActor
    static func probe(includeImagePlayground: Bool = true) async -> [AICapability] {
        var out: [AICapability] = []
        let os = UIDevice.current.systemVersion
        let isSim: Bool = {
            #if targetEnvironment(simulator)
            return true
            #else
            return false
            #endif
        }()

        // Speech-to-text
        if #available(iOS 26, *) {
            let ok = SpeechTranscriber.isAvailable
            out.append(.init(engine: "Speech-to-text (SpeechAnalyzer)", api: "SpeechTranscriber · DictationTranscriber",
                             state: ok ? .available : .unavailable,
                             detail: ok ? "On-device model; assets via AssetInventory" : "SpeechTranscriber isn't supported on this device."))
        } else {
            out.append(.init(engine: "Speech-to-text (SpeechAnalyzer)", api: "SpeechTranscriber", state: .unavailable,
                             detail: L("Requires iOS 26 (running \(os)).")))
        }
        let legacy = SFSpeechRecognizer()
        let legacyOnDevice = legacy?.supportsOnDeviceRecognition ?? false
        out.append(.init(engine: "Speech-to-text (classic)", api: "SFSpeechRecognizer on-device",
                         state: legacyOnDevice ? (AIPermissions.speech == .denied ? .limited : .available) : .unavailable,
                         detail: legacyOnDevice ? L("Speech permission: \(LS(AIPermissions.speech.rawValue))") : L("No on-device model for \(Locale.current.identifier).")))

        // Microphone
        let micHW = AIPermissions.hasMicrophoneHardware
        out.append(.init(engine: "Microphone", api: "AVAudioEngine input",
                         state: !micHW ? .unavailable : (AIPermissions.microphone == .granted ? .available : .limited),
                         detail: micHW ? L("Permission: \(LS(AIPermissions.microphone.rawValue))") : L("No audio input route\(isSim ? L(" (simulator)") : "").")))

        // TTS
        if let voices = await TextToSpeechEngine.installedVoices() {
            let enhanced = voices.filter { $0.quality != "Default" }.count
            let personal = voices.filter(\.isPersonal).count
            out.append(.init(engine: "Text-to-speech", api: "AVSpeechSynthesizer", state: voices.isEmpty ? .unavailable : .available,
                             detail: L("\(voices.count) voices · \(enhanced) enhanced/premium · \(personal) personal")))
        } else {
            out.append(.init(engine: "Text-to-speech", api: "AVSpeechSynthesizer", state: .limited,
                             detail: "Voice lookup timed out. Refresh in Models & Voices."))
        }

        // OCR
        out.append(.init(engine: "OCR", api: OCREngine.engineName, state: .available,
                         detail: L("\(OCREngine.supportedLanguages(accurate: true).count) languages (accurate)")))
        out.append(.init(engine: "Document reading", api: "RecognizeDocumentsRequest",
                         state: OCREngine.documentsAvailable ? .available : .unavailable,
                         detail: OCREngine.documentsAvailable ? "Tables, lists, paragraphs" : "Requires iOS 26."))
        let scannerOK = DataScannerViewController.isSupported
        let scannerReady = DataScannerViewController.isAvailable
        out.append(.init(engine: "Live Text scanner", api: "DataScannerViewController",
                         state: scannerOK ? (scannerReady ? .available : .limited) : .unavailable,
                         detail: !scannerOK ? L("Needs A12+ device with a camera\(isSim ? L(" (simulator unsupported)") : "").")
                                 : (scannerReady ? "Ready" : L("Camera permission needed (\(LS(AIPermissions.camera.rawValue)))."))))
        out.append(.init(engine: "Live Text on images", api: "ImageAnalyzer · ImageAnalysisInteraction",
                         state: ImageAnalyzer.isSupported ? .available : .unavailable,
                         detail: ImageAnalyzer.isSupported ? "Select text, data detectors, subject lift" : "Not supported on this device."))

        // Vision
        let visionAvail = VisionTask.allCases.filter(\.isAvailableOnThisOS).count
        out.append(.init(engine: "Vision lab", api: "VN* + Swift Vision", state: .available,
                         detail: L("\(visionAvail)/\(VisionTask.allCases.count) analyses available on iOS \(os)")))

        // NL
        let ce = NLContextualEmbedding(language: .english)
        out.append(.init(engine: "Natural Language", api: "NLTagger · NLEmbedding · NLContextualEmbedding", state: .available,
                         detail: L("Contextual embedding assets: \(ce?.hasAvailableAssets == true ? L("installed") : L("not downloaded"))")))

        // Translation
        #if canImport(Translation)
        if #available(iOS 18, *) {
            let langs = await LanguageAvailability().supportedLanguages
            out.append(.init(engine: "Translation", api: "TranslationSession (.translationTask)",
                             state: langs.isEmpty ? .limited : .available,
                             detail: L("\(langs.count) languages; packs download on demand\(isSim ? L(" · often unavailable in the simulator") : "")")))
        } else if #available(iOS 17.4, *) {
            out.append(.init(engine: "Translation", api: ".translationPresentation", state: .limited,
                             detail: "System sheet only; programmatic sessions need iOS 18."))
        } else {
            out.append(.init(engine: "Translation", api: "Translation", state: .unavailable, detail: "Requires iOS 17.4+."))
        }
        #endif

        // Foundation Models
        out.append(foundationModelsCapability())

        // Image Playground (instantiates ImageCreator, so only on the overview screen)
        if includeImagePlayground { out.append(await imagePlaygroundCapability()) }

        // Sound
        let soundOK = (try? SNClassifySoundRequest(classifierIdentifier: .version1)) != nil
        out.append(.init(engine: "Sound classification", api: "SNClassifySoundRequest(.version1)",
                         state: soundOK ? (micHW ? .available : .limited) : .unavailable,
                         detail: soundOK ? L("Built-in classifier\(micHW ? "" : L("; needs a microphone"))") : "Classifier unavailable."))
        return out
    }

    static func foundationModelsCapability() -> AICapability {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            let (state, detail) = LLMAvailability.describe(SystemLanguageModel.default.availability)
            return .init(engine: "Apple Intelligence LLM", api: "FoundationModels · SystemLanguageModel", state: state, detail: detail)
        }
        #endif
        return .init(engine: "Apple Intelligence LLM", api: "FoundationModels", state: .unavailable, detail: "Requires iOS 26.")
    }

    @MainActor
    static func imagePlaygroundCapability() async -> AICapability {
        #if canImport(ImagePlayground)
        if #available(iOS 18.4, *) {
            do {
                let creator = try await ImageCreator()
                return .init(engine: "Image generation", api: "ImagePlayground · ImageCreator", state: .available,
                             detail: L("\(creator.availableStyles.count) styles (not exercised here)"))
            } catch {
                return .init(engine: "Image generation", api: "ImagePlayground · ImageCreator", state: .unavailable,
                             detail: error.localizedDescription)
            }
        }
        #endif
        return .init(engine: "Image generation", api: "ImagePlayground", state: .unavailable, detail: "Requires iOS 18.4 + Apple Intelligence.")
    }
}

// MARK: - Foundation Models (Apple Intelligence on-device LLM)

#if canImport(FoundationModels)

@available(iOS 26, *)
enum LLMAvailability {
    static func describe(_ a: SystemLanguageModel.Availability) -> (AICapability.State, String) {
        switch a {
        case .available:
            return (.available, "On-device ~3B model ready")
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return (.unavailable, "Device not eligible — Apple Intelligence needs iPhone 15 Pro / A17 Pro, M-series iPad or newer.")
            case .appleIntelligenceNotEnabled:
                return (.limited, "Apple Intelligence is turned off — enable it in Settings › Apple Intelligence & Siri.")
            case .modelNotReady:
                return (.limited, "Model not ready — it is still downloading or preparing. Try again later (keep the device on Wi-Fi and charging).")
            @unknown default:
                return (.unavailable, L("Unavailable (\(String(describing: reason)))."))
            }
        @unknown default:
            return (.unavailable, "Unknown availability state.")
        }
    }
}

/// Structured output demo: the model fills this struct directly (guided generation).
@available(iOS 26, *)
@Generable(description: "A short digest of the device's current sensor readings")
struct SensorDigest {
    @Guide(description: "One-sentence headline describing the device's situation")
    var headline: String
    @Guide(description: "Likely activity or posture of the device, e.g. resting on a table, in a pocket, being carried while walking")
    var likelyContext: String
    @Guide(description: "Battery assessment in a few words")
    var battery: String
    @Guide(description: "Up to three notable observations from the readings", .maximumCount(3))
    var observations: [String]
    @Guide(description: "Overall confidence of this digest from 0 to 100", .range(0...100))
    var confidence: Int
}

/// Tool calling demo: the model can ask for a live sensor value.
@available(iOS 26, *)
struct SensorReadingTool: Tool {
    let name = "readSensor"
    let description = "Reads a live value from the device's sensors. Use it whenever the user asks about battery, thermal state, motion/orientation, pressure/altitude, location or steps."

    @Generable
    struct Arguments {
        @Guide(description: "Which sensor to read", .anyOf(["battery", "thermal", "motion", "pressure", "location", "steps", "all"]))
        var sensor: String
    }

    let snapshot: @Sendable () async -> [String: String]

    func call(arguments: Arguments) async throws -> String {
        let values = await snapshot()
        if arguments.sensor == "all" {
            return values.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        }
        return values[arguments.sensor] ?? "no data for \(arguments.sensor)"
    }
}

@available(iOS 26, *)
@MainActor
final class LLMChatEngine: ObservableObject {
    struct Message: Identifiable {
        enum Role { case user, assistant, tool, system }
        let id = UUID()
        let role: Role
        var text: String
    }

    @Published var instructions = "You are a concise assistant inside the All Sensors app. Answer in at most four sentences."
    @Published var useTool = true
    @Published private(set) var messages: [Message] = []
    @Published private(set) var isResponding = false
    @Published private(set) var digest: SensorDigest?
    @Published private(set) var digestBusy = false
    @Published var errorText: String?

    let model = SystemLanguageModel.default
    private var session: LanguageModelSession?
    private var sessionKey = ""
    private var streamTask: Task<Void, Never>?
    let snapshot: @Sendable () async -> [String: String]

    init(snapshot: @escaping @Sendable () async -> [String: String]) {
        self.snapshot = snapshot
    }

    var availability: SystemLanguageModel.Availability { model.availability }

    private func currentSession() -> LanguageModelSession {
        let key = "\(instructions)|\(useTool)"
        if let session, key == sessionKey { return session }
        let tools: [any Tool] = useTool ? [SensorReadingTool(snapshot: snapshot)] : []
        let s = LanguageModelSession(model: model, tools: tools, instructions: instructions)
        session = s
        sessionKey = key
        return s
    }

    func prewarm() {
        guard model.isAvailable else { return }
        currentSession().prewarm()
    }

    func reset() {
        streamTask?.cancel()
        session = nil
        messages = []
        digest = nil
        errorText = nil
    }

    func send(_ prompt: String) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isResponding else { return }
        errorText = nil
        if sessionKey != "\(instructions)|\(useTool)", !messages.isEmpty {
            messages.append(Message(role: .system, text: "New session (instructions or tools changed)"))
        }
        let s = currentSession()
        messages.append(Message(role: .user, text: text))
        messages.append(Message(role: .assistant, text: ""))
        let replyID = messages[messages.count - 1].id
        isResponding = true
        streamTask = Task { [weak self] in
            do {
                let stream = s.streamResponse(to: text)
                for try await snap in stream {
                    // Snapshots are cumulative: assign, don't append.
                    self?.setReply(replyID, snap.content)
                }
            } catch is CancellationError {
            } catch {
                self?.errorText = Self.describe(error)
                if self?.messages.first(where: { $0.id == replyID })?.text.isEmpty == true { self?.setReply(replyID, "—") }
            }
            self?.isResponding = false
        }
    }

    func stop() {
        streamTask?.cancel()
        isResponding = false
    }

    /// Bounds-safe: the conversation may have been reset while a stream was in flight.
    private func setReply(_ id: UUID, _ text: String) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[i].text = text
    }

    func summarizeSensors() async {
        guard !digestBusy else { return }
        digestBusy = true
        errorText = nil
        defer { digestBusy = false }
        let values = await snapshot()
        let readings = values.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        do {
            let s = LanguageModelSession(model: model, instructions: "You summarize raw phone sensor readings. Only use the values given; say 'unknown' when a value is missing.")
            let response = try await s.respond(to: "Sensor readings:\n\(readings)", generating: SensorDigest.self)
            digest = response.content
        } catch {
            errorText = Self.describe(error)
        }
    }

    static func describe(_ error: Error) -> String {
        // GenerationError / LanguageModelError are LocalizedErrors with
        // specific messages (guardrail, context window, unsupported locale…).
        let ns = error as NSError
        if let reason = ns.localizedFailureReason, !reason.isEmpty {
            return "\(error.localizedDescription) — \(reason)"
        }
        return error.localizedDescription
    }
}

#endif
