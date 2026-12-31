import SwiftUI
import UniformTypeIdentifiers
#if canImport(Translation)
import Translation
#endif

// MARK: - Pipelines hub

struct AIPipelineCase: Identifiable {
    enum Need { case none, translation, llm }
    let id: String
    let title: String
    let chain: [(String, String)]     // (label, SF symbol)
    let blurb: String
    let need: Need

    static var all: [AIPipelineCase] { [
        .init(id: "asr-translate", title: L("Speech → Translate"), chain: [(L("Speech"), "mic"), (L("Translate"), "translate")],
              blurb: L("Live captions in another language, sentence by sentence."), need: .translation),
        .init(id: "interpreter", title: L("Live interpreter"), chain: [(L("Speech"), "mic"), (L("Translate"), "translate"), (L("Speak"), "speaker.wave.2")],
              blurb: L("Hear every sentence spoken back in the other language."), need: .translation),
        .init(id: "ocr-translate", title: L("Photo text → Translate"), chain: [(L("OCR"), "text.viewfinder"), (L("Translate"), "translate"), (L("Overlay"), "rectangle.on.rectangle")],
              blurb: L("Signs, menus and documents translated in place on the photo."), need: .translation),
        .init(id: "text-translate-speak", title: L("Text → Translate → Speech"), chain: [(L("Detect"), "character.book.closed"), (L("Translate"), "translate"), (L("Speak"), "speaker.wave.2")],
              blurb: L("Type or paste, hear it in another language. Optional back-translation quality check."), need: .translation),
        .init(id: "ocr-speak", title: L("Read aloud"), chain: [(L("OCR"), "text.viewfinder"), (L("Speak"), "speaker.wave.2")],
              blurb: L("Reads the text in a photo out loud with the best installed voice."), need: .none),
        .init(id: "speech-summary", title: L("Speech → Summary"), chain: [(L("Speech"), "mic"), (L("Summarize"), "sparkles"), (L("Speak"), "speaker.wave.2")],
              blurb: L("Record or load a recording; get a summary and action items from Apple Intelligence."), need: .llm),
        .init(id: "doc-ask", title: L("Document → Ask"), chain: [(L("OCR"), "text.viewfinder"), (L("Apple Intelligence"), "sparkles")],
              blurb: L("Summarize a photographed document, pull out key facts, or ask a question about it."), need: .llm),
        .init(id: "photo-describe", title: L("Photo → Describe → Speech"), chain: [(L("Vision"), "eye"), (L("OCR"), "text.viewfinder"), (L("Describe"), "sparkles"), (L("Speak"), "speaker.wave.2")],
              blurb: L("Describes a photo out loud — what's in it and any text. Works without Apple Intelligence too."), need: .none),
    ] }

    var unavailableReason: String? {
        switch need {
        case .none: return nil
        case .translation: return PipelineTranslator.available ? nil : L("Needs iOS 26.")
        case .llm: return PipelineLLM.isAvailable ? nil : PipelineLLM.unavailableReason
        }
    }

    @ViewBuilder var destination: some View {
        if #available(iOS 26, *) {
            switch id {
            case "asr-translate": SpeechTranslateToolView()
            case "interpreter": SpeechTranslateToolView(interpreter: true)
            case "ocr-translate": OCRPipelineView(readAloudOnly: false)
            case "text-translate-speak": TextTranslateSpeakView()
            case "ocr-speak": OCRPipelineView(readAloudOnly: true)
            case "speech-summary": SpeechSummaryView()
            case "doc-ask": DocumentAskView()
            default: PhotoDescribeView()
            }
        } else {
            TBPage(title: title) { TBLimitNote(text: L("AI pipelines need iOS 26; this device runs iOS \(UIDevice.current.systemVersion).")) }
        }
    }
}

struct AIPipelinesHubView: View {
    private var usable: [AIPipelineCase] { AIPipelineCase.all.filter { $0.unavailableReason == nil } }
    private var blocked: [AIPipelineCase] { AIPipelineCase.all.filter { $0.unavailableReason != nil } }

    var body: some View {
        TBPage(title: L("AI Pipelines"), api: "Speech · Vision · NaturalLanguage · Translation · AVSpeechSynthesizer · FoundationModels", showsCopy: false, sectioned: true) {
            TBLimitNote(text: L("Each pipeline chains Apple on-device models. Every stage shows how long it took; every stage has a timeout so nothing hangs. Nothing leaves the device."),
                        icon: "lock.iphone")
            AdaptiveCardGrid(minWidth: 270) {
                ForEach(usable) { c in card(c) }
            }
            if !blocked.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("NOT AVAILABLE ON THIS DEVICE")).font(.caption.weight(.heavy)).foregroundStyle(TB.dim)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
                AdaptiveCardGrid(minWidth: 270) {
                    ForEach(blocked) { c in card(c).opacity(0.6) }
                }
            }
        }
    }

    private func card(_ c: AIPipelineCase) -> some View {
        NavigationLink { c.destination } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(c.title).font(.headline).foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(TB.dim)
                }
                PipelineChainChips(chain: c.chain)
                Text(c.unavailableReason ?? c.blurb).font(.caption)
                    .foregroundStyle(c.unavailableReason == nil ? TB.dim : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(TB.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(TB.ai.opacity(0.22), lineWidth: 0.7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pipeline.\(c.id)")
    }
}

struct PipelineChainChips: View {
    let chain: [(String, String)]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { stages(icons: true) }
            HStack(spacing: 4) { stages(icons: false) }
            VStack(alignment: .leading, spacing: 4) { stages(icons: true, stacked: true) }
        }
    }

    private func stages(icons: Bool, stacked: Bool = false) -> some View {
        ForEach(Array(chain.enumerated()), id: \.offset) { i, stage in
            if i > 0 {
                Image(systemName: stacked ? "arrow.down" : "arrow.forward")
                    .font(.caption2).foregroundStyle(TB.dim)
            }
            HStack(spacing: 4) {
                if icons { Image(systemName: stage.1).accessibilityHidden(true) }
                Text(stage.0)
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(TB.ai.opacity(0.15), in: Capsule()).foregroundStyle(TB.ai)
        }
    }
}

// MARK: - Shared pipeline UI

/// Stage-by-stage timing for the last run.
struct PipelineStageStrip: View {
    @ObservedObject var run: PipelineRun

    var body: some View {
        if !run.stages.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(run.stages) { s in
                    HStack(spacing: 8) {
                        Image(systemName: s.icon).frame(width: 18).foregroundStyle(TB.ai)
                        Text(LS(s.name)).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        Spacer(minLength: 6)
                        switch s.state {
                        case .running: ProgressView().controlSize(.small)
                        case .done: Text(s.ms.map { AIFormat.duration($0 / 1000) } ?? "").font(TB.mono(11)).foregroundStyle(.green)
                        case .failed: Text(L("failed")).font(TB.mono(11)).foregroundStyle(.orange)
                        case .skipped(let why): Text(LS(why)).font(.caption2).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let d = s.detail { Text(d).font(.caption2).foregroundStyle(TB.dim).padding(.leading, 26) }
                    if case .failed(let m) = s.state { Text(LS(m)).font(.caption2).foregroundStyle(.orange).padding(.leading, 26) }
                }
                if !run.isRunning, run.stages.count > 1 {
                    Divider()
                    HStack {
                        Text(L("Total")).font(.footnote.weight(.bold)).foregroundStyle(.white)
                        Spacer()
                        Text(AIFormat.duration(run.totalMs / 1000)).font(TB.mono(12, .bold)).foregroundStyle(TB.ai)
                    }
                }
            }
            .padding(10)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
        }
    }
}

/// Target-language menu fed by LanguageAvailability.
struct PipelineLanguageMenu: View {
    let title: String
    @Binding var selection: String
    var includeAuto = false
    @State private var langs: [Locale.Language] = []

    var body: some View {
        Picker(title, selection: $selection) {
            if includeAuto { Text(L("Detect automatically")).tag("") }
            ForEach(langs, id: \.minimalIdentifier) { l in Text(PipelineLang.name(l)).tag(l.minimalIdentifier) }
        }
        .pickerStyle(.menu).tint(TB.ai)
        .task {
            if langs.isEmpty { langs = await PipelineLang.supported() }
            if selection.isEmpty, !includeAuto {
                let mine = Locale.current.language.languageCode?.identifier
                selection = langs.first(where: { $0.languageCode?.identifier == (mine == "en" ? "th" : "en") })?.minimalIdentifier
                    ?? langs.first?.minimalIdentifier ?? ""
            }
        }
    }
}

/// Shows the error and, for a missing language pack, a button that triggers the system download prompt.
@available(iOS 26, *)
struct PipelineErrorPanel: View {
    @ObservedObject var run: PipelineRun
    let from: Locale.Language?
    let to: Locale.Language?
    var onReady: () -> Void = {}
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        if let e = run.errorText {
            VStack(alignment: .leading, spacing: 8) {
                AIErrorNote(text: e)
                if run.packMissing != nil, let from, let to {
                    TBButton(title: L("Download translation pack"), icon: "arrow.down.circle", accent: TB.ai) {
                        config = nil
                        config = .init(source: from, target: to)
                    }
                }
            }
            .translationTask(config) { session in
                do { try await session.prepareTranslation(); onReady() } catch { run.error = error }
            }
        }
    }
}

// MARK: - OCR → Translate (and Read aloud)

@available(iOS 26, *)
struct OCRPipelineView: View {
    let readAloudOnly: Bool
    @StateObject private var run = PipelineRun()
    @StateObject private var speaker = PipelineSpeaker()
    @State private var image: UIImage?
    @State private var targetID = ""
    @State private var lines: [OCRLine] = []
    @State private var translated: [UUID: String] = [:]
    @State private var fullText = ""
    @State private var fullTranslation = ""
    @State private var detected: Locale.Language?
    @State private var perLine = true
    @State private var overlay = true
    @State private var autoSpeak = false
    @State private var timeout = 8.0

    private var target: Locale.Language? { targetID.isEmpty ? nil : Locale.Language(identifier: targetID) }

    var body: some View {
        TBPage(title: readAloudOnly ? L("Read aloud") : L("Photo text → Translate"),
               api: "Vision.RecognizeTextRequest · NLLanguageRecognizer · TranslationSession · AVSpeechSynthesizer") {
            TBPanel(title: L("Image"), icon: "photo", accent: TB.ai) {
                AIImageInput(image: $image)
                if let image {
                    AIOverlayImage(image: image, overlays: overlays)
                    if !readAloudOnly, perLine {
                        Toggle(L("Show translation on the photo"), isOn: $overlay).tint(TB.ai).font(.footnote)
                    }
                }
            }
            TBPanel(title: L("Options"), icon: "slider.horizontal.3", accent: TB.ai) {
                if !readAloudOnly {
                    PipelineLanguageMenu(title: L("Translate to"), selection: $targetID)
                    Picker(L("Mode"), selection: $perLine) {
                        Text(L("Line by line (overlay)")).tag(true)
                        Text(L("Whole text (better grammar)")).tag(false)
                    }
                    .toolboxSegments(minWidth: 424)
                    Stepper(L("Timeout per request: \(Int(timeout)) s"), value: $timeout, in: 2...30).font(.footnote)
                }
                Toggle(readAloudOnly ? L("Speak automatically") : L("Speak the translation when done"), isOn: $autoSpeak).tint(TB.ai).font(.footnote)
                TBButton(title: L("Run", meaning: "start"), icon: "play.fill", accent: TB.ai, busy: run.isRunning) { Task { await go() } }
                    .disabled(image == nil || run.isRunning)
            }
            TBPanel(title: L("Stages"), icon: "list.number", accent: TB.ai) {
                PipelineStageStrip(run: run)
                PipelineErrorPanel(run: run, from: detected, to: target) { Task { await go() } }
                if run.stages.isEmpty { Text(L("Pick a photo — the pipeline runs automatically.")).font(.footnote).foregroundStyle(TB.dim) }
            }
            if !lines.isEmpty { resultPanel }
        }
        .onChange(of: image) { _, _ in Task { await go() } }
        .onDisappear { speaker.stop() }
    }

    private var overlays: [AIOverlay] {
        lines.map { l in
            AIOverlay(shape: .rect(l.box), label: (!readAloudOnly && overlay && perLine) ? translated[l.id] : nil, color: TB.ai)
        }
    }

    private var resultPanel: some View {
        TBPanel(title: readAloudOnly ? L("Text") : L("Original → translation"), icon: "text.bubble", accent: TB.ai,
                trailing: detected.map { L("detected \(PipelineLang.name($0))") }) {
            if readAloudOnly || !perLine {
                Text(fullText).font(.footnote).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                if !fullTranslation.isEmpty {
                    Text(fullTranslation).font(.system(size: 16, weight: .semibold)).foregroundStyle(TB.ai).textSelection(.enabled)
                }
            } else {
                ForEach(lines) { l in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.text).font(.caption).foregroundStyle(.white.opacity(0.75))
                        Text(translated[l.id] ?? "…").font(.footnote.weight(.semibold)).foregroundStyle(TB.ai)
                    }
                    .textSelection(.enabled)
                }
            }
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: speaker.isSpeaking ? L("Stop") : L("Speak original"), icon: "speaker.wave.2", accent: Color.white.opacity(0.7)) {
                    if speaker.isSpeaking { speaker.stop() } else { Task { await speakOriginal() } }
                }
                if !readAloudOnly, !translationText.isEmpty {
                    TBButton(title: L("Speak translation"), icon: "speaker.wave.3", accent: TB.ai) {
                        Task { await speakTranslation() }
                    }
                    .disabled(speaker.isSpeaking)
                }
            }
            Button { UIPasteboard.general.string = readAloudOnly ? fullText : "\(fullText)\n\n\(translationText)" } label: {
                Label(L("Copy"), systemImage: "doc.on.doc").font(.footnote.weight(.bold)).frame(minHeight: 44)
            }.tint(TB.ai)
        }
    }

    private var translationText: String {
        perLine ? PipelineOCR.readingOrder(lines).compactMap { translated[$0.id] }.joined(separator: "\n") : fullTranslation
    }

    private func go() async {
        guard let cg = image?.cgImage else { return }
        speaker.stop()
        lines = []; translated = [:]; fullText = ""; fullTranslation = ""; detected = nil
        await run.run {
            let found = try await run.step(L("Recognize text"), icon: "text.viewfinder", detail: { L("\($0.count) lines") }) {
                try await OCREngine.recognize(cg, accurate: true, correction: true, autoDetect: true, languages: [])
            }
            guard !found.isEmpty else { throw PipelineError.emptyInput(L("text in this photo")) }
            lines = PipelineOCR.readingOrder(found)
            fullText = PipelineOCR.paragraphs(found).joined(separator: "\n\n")
            let lang = try await run.step(L("Detect language"), icon: "character.book.closed", detail: { $0.map(PipelineLang.name) }) {
                PipelineLang.detect(fullText)
            }
            detected = lang
            if readAloudOnly {
                if autoSpeak { try await speakStage(fullText, language: lang?.minimalIdentifier ?? "en") }
                return
            }
            guard let target else { throw PipelineError.unavailable(L("Choose a target language.")) }
            guard let from = lang else { throw PipelineError.unavailable(L("Couldn't detect the language of the text.")) }
            try await PipelineTranslator.shared.ensureReady(from: from, to: target)
            if perLine {
                try await run.step(L("Translate \(lines.count) lines"), icon: "translate", detail: { (n: Int) in L("\(n) of \(lines.count) translated") }) {
                    var ok = 0
                    for l in lines {
                        if let t = try? await PipelineTranslator.shared.translate(l.text, from: from, to: target, timeout: timeout) {
                            translated[l.id] = t; ok += 1
                        }
                    }
                    if ok == 0 { throw AITimeout.TimedOut(seconds: timeout) }
                    return ok
                }
            } else {
                fullTranslation = try await run.step(L("Translate text"), icon: "translate") {
                    var parts: [String] = []
                    for p in PipelineOCR.paragraphs(found) {
                        parts.append(try await PipelineTranslator.shared.translate(p, from: from, to: target, timeout: timeout))
                    }
                    return parts.joined(separator: "\n\n")
                }
            }
            if autoSpeak { try await speakStage(translationText, language: target.minimalIdentifier) }
        }
    }

    private func speakStage(_ text: String, language: String) async throws {
        try await run.step(L("Speak"), icon: "speaker.wave.2", detail: { (r: PipelineSpeaker.Result) in
            L("\(r.voice) · first audio \(r.firstAudioMs.map { AIFormat.duration($0 / 1000) } ?? "—")")
        }) { await speaker.speak(text, language: language) }
    }

    private func speakOriginal() async { await speaker.speak(fullText, language: detected?.minimalIdentifier ?? "en") }
    private func speakTranslation() async { if let target { await speaker.speak(translationText, language: target.minimalIdentifier) } }
}

// MARK: - Text → Translate → Speech

@available(iOS 26, *)
struct TextTranslateSpeakView: View {
    @StateObject private var run = PipelineRun()
    @StateObject private var speaker = PipelineSpeaker()
    @State private var text = "Excuse me, could you tell me how to get to the train station? I'd like to buy a ticket to the airport."
    @State private var sourceID = ""
    @State private var targetID = ""
    @State private var output = ""
    @State private var backTranslation = ""
    @State private var roundTripWER: Double?
    @State private var detected: Locale.Language?
    @State private var speak = true
    @State private var roundTrip = false
    @State private var timeout = 8.0

    private var target: Locale.Language? { targetID.isEmpty ? nil : Locale.Language(identifier: targetID) }

    var body: some View {
        TBPage(title: L("Text → Translate → Speech"), api: "NLLanguageRecognizer · TranslationSession · AVSpeechSynthesizer") {
            TBPanel(title: L("Text"), icon: "text.quote", accent: TB.ai) {
                AITextEditor(text: $text)
                PipelineLanguageMenu(title: L("From"), selection: $sourceID, includeAuto: true)
                PipelineLanguageMenu(title: L("To"), selection: $targetID)
                Toggle(L("Speak the translation"), isOn: $speak).tint(TB.ai).font(.footnote)
                Toggle(L("Back-translate to check quality"), isOn: $roundTrip).tint(TB.ai).font(.footnote)
                if speak { AILabeledSlider(label: L("Speech rate"), value: $speaker.rate, range: 0.3...0.65) }
                Stepper(L("Timeout: \(Int(timeout)) s"), value: $timeout, in: 2...30).font(.footnote)
                TBButton(title: L("Translate"), icon: "play.fill", accent: TB.ai, busy: run.isRunning) { Task { await go() } }
                    .disabled(run.isRunning || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            TBPanel(title: L("Stages"), icon: "list.number", accent: TB.ai) {
                PipelineStageStrip(run: run)
                PipelineErrorPanel(run: run, from: detected, to: target) { Task { await go() } }
                if run.stages.isEmpty { Text(L("Tap Translate.")).font(.footnote).foregroundStyle(TB.dim) }
            }
            if !output.isEmpty {
                TBPanel(title: L("Result"), icon: "text.bubble", accent: TB.ai) {
                    Text(output).font(.system(size: 18, weight: .semibold)).foregroundStyle(TB.ai).textSelection(.enabled)
                    if !backTranslation.isEmpty {
                        TBRow(label: L("Back-translation"), value: backTranslation, translates: false)
                        if let w = roundTripWER {
                            TBRow(label: L("Round-trip drift"), value: LF("%.0f%% words changed — %@", w * 100, PipelineScore.grade(w)),
                                  accent: w <= 0.25 ? .green : .yellow)
                        }
                    }
                    AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                        TBButton(title: speaker.isSpeaking ? L("Stop") : L("Speak again"), icon: "speaker.wave.2", accent: TB.ai) {
                            if speaker.isSpeaking { speaker.stop() } else if let target { Task { await speaker.speak(output, language: target.minimalIdentifier) } }
                        }
                        Button { UIPasteboard.general.string = output } label: {
                            Label(L("Copy"), systemImage: "doc.on.doc").font(.footnote.weight(.bold)).frame(minHeight: 44)
                        }.tint(TB.ai)
                    }
                }
            }
        }
        .onDisappear { speaker.stop() }
    }

    private func go() async {
        speaker.stop()
        output = ""; backTranslation = ""; roundTripWER = nil
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        await run.run {
            let from: Locale.Language
            if sourceID.isEmpty {
                guard let d = try await run.step(L("Detect language"), icon: "character.book.closed", detail: { $0.map(PipelineLang.name) }, {
                    PipelineLang.detect(input)
                }) else { throw PipelineError.unavailable(L("Couldn't detect the language — pick it in From.")) }
                from = d
            } else {
                from = Locale.Language(identifier: sourceID)
                run.skip(L("Detect language"), icon: "character.book.closed", reason: PipelineLang.name(from))
            }
            detected = from
            guard let target else { throw PipelineError.unavailable(L("Choose a target language.")) }
            try await PipelineTranslator.shared.ensureReady(from: from, to: target)
            output = try await run.step(L("Translate"), icon: "translate", detail: { L("\($0.count) characters") }) {
                try await PipelineTranslator.shared.translate(input, from: from, to: target, timeout: timeout)
            }
            if roundTrip {
                do {
                    try await PipelineTranslator.shared.ensureReady(from: target, to: from)
                    backTranslation = try await run.step(L("Back-translate"), icon: "arrow.uturn.backward") {
                        try await PipelineTranslator.shared.translate(output, from: target, to: from, timeout: timeout)
                    }
                    roundTripWER = PipelineScore.wer(reference: input, hypothesis: backTranslation)
                } catch {
                    run.skip(L("Back-translate"), icon: "arrow.uturn.backward", reason: error.localizedDescription)
                }
            }
            if speak {
                try await run.step(L("Speak"), icon: "speaker.wave.2", detail: { (r: PipelineSpeaker.Result) in
                    L("\(r.voice) · first audio \(r.firstAudioMs.map { AIFormat.duration($0 / 1000) } ?? "—")")
                }) { await speaker.speak(output, language: target.minimalIdentifier) }
            }
        }
    }
}

// MARK: - Speech → Summary (Apple Intelligence)

@available(iOS 26, *)
struct SpeechSummaryView: View {
    private enum SummaryKind: String, CaseIterable, Identifiable {
        case summary = "Summary", actions = "Action items", minutes = "Meeting notes"
        var id: String { rawValue }
        var instruction: String {
            switch self {
            case .summary: return "Summarize the transcript in 3–5 short bullet points. Only use facts from the transcript."
            case .actions: return "List every action item or to-do in the transcript as bullet points with the owner if mentioned. If there are none, say so."
            case .minutes: return "Write brief meeting notes: a one-line topic, key points as bullets, decisions, and open questions. Only use the transcript."
            }
        }
    }

    @StateObject private var stt = SpeechToTextEngine()
    @StateObject private var run = PipelineRun()
    @StateObject private var speaker = PipelineSpeaker()
    @State private var transcript = ""
    @State private var task: SummaryKind = .summary
    @State private var answerLang = ""
    @State private var result = ""
    @State private var speak = false
    @State private var importing = false
    @State private var fileBusy = false

    var body: some View {
        TBPage(title: L("Speech → Summary"), api: "SpeechAnalyzer · FoundationModels.LanguageModelSession · AVSpeechSynthesizer") {
            if !PipelineLLM.isAvailable { TBLimitNote(text: PipelineLLM.unavailableReason) }
            TBPanel(title: L("1 · Get a transcript"), icon: "mic", accent: TB.ai, trailing: stt.isRunning ? L("LISTENING") : nil) {
                Picker(L("Language"), selection: $stt.localeID) {
                    ForEach(stt.locales, id: \.identifier) { l in
                        Text(SpeechToTextEngine.name(l) + (stt.installedLocaleIDs.contains(l.identifier) ? "  ✓" : "")).tag(l.identifier)
                    }
                }
                .pickerStyle(.menu).tint(TB.ai).disabled(stt.isRunning)
                AILevelMeter(level: stt.level)
                AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                    TBButton(title: stt.isRunning ? L("Stop") : L("Record"), icon: stt.isRunning ? "stop.fill" : "mic.fill",
                             accent: stt.isRunning ? .red : TB.ai, busy: stt.isBusy) {
                        Task { await stt.toggle(); if !stt.isRunning { transcript = stt.transcript } }
                    }
                    TBButton(title: L("Audio file…"), icon: "folder", accent: Color.white.opacity(0.7), busy: fileBusy) { importing = true }
                        .disabled(stt.isRunning)
                }
                if !stt.assetInstalled, stt.backend != .legacy {
                    TBButton(title: L("Download speech model"), icon: "arrow.down.circle", accent: TB.ai, busy: stt.downloadProgress != nil) {
                        Task { await stt.downloadModel() }
                    }
                }
                AIErrorNote(text: stt.errorText)
                AITextEditor(text: Binding(get: { stt.isRunning ? stt.transcript : transcript }, set: { transcript = $0 }), minHeight: 90)
                Text(L("You can also type or paste a transcript.")).font(.caption2).foregroundStyle(TB.dim)
            }
            TBPanel(title: L("2 · Apple Intelligence"), icon: "sparkles", accent: TB.ai) {
                Picker(L("Task"), selection: $task) { ForEach(SummaryKind.allCases) { Text(LS($0.rawValue)).tag($0) } }.toolboxSegments(minWidth: 348)
                Picker(L("Answer in"), selection: $answerLang) {
                    Text(L("Same as the transcript")).tag("")
                    ForEach(PipelineLLM.supportedLanguages(), id: \.minimalIdentifier) { l in Text(PipelineLang.name(l)).tag(l.minimalIdentifier) }
                }
                .pickerStyle(.menu).tint(TB.ai)
                Toggle(L("Read the result aloud"), isOn: $speak).tint(TB.ai).font(.footnote)
                TBButton(title: L("Run", meaning: "start"), icon: "play.fill", accent: TB.ai, busy: run.isRunning) { Task { await go() } }
                    .disabled(run.isRunning || stt.isRunning || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !PipelineLLM.isAvailable)
                PipelineStageStrip(run: run)
                AIErrorNote(text: run.errorText)
                if !result.isEmpty {
                    Text(result).font(.system(size: 15)).foregroundStyle(.white).textSelection(.enabled)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                    ShareLink(item: L("\(result)\n\n— Transcript —\n\(transcript)")) {
                        Label(L("Share"), systemImage: "square.and.arrow.up").font(.footnote.weight(.bold)).frame(minHeight: 44)
                    }.tint(TB.ai)
                }
            }
        }
        .task {
            stt.backend = SpeechToTextEngine.analyzerSupported ? .speechTranscriber : .legacy
            await stt.refreshLocales()
        }
        .onChange(of: stt.localeID) { _, _ in Task { await stt.refreshAssetStatus() } }
        .onDisappear { Task { await stt.stop() }; speaker.stop() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie]) { r in
            guard case .success(let url) = r else { return }
            Task { await transcribe(url) }
        }
    }

    private func transcribe(_ url: URL) async {
        fileBusy = true
        defer { fileBusy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        await run.run {
            let texts = try await run.step(L("Transcribe file"), icon: "waveform", detail: { L("\($0.count) segments") }) {
                try await SpeechTranslateEngine.transcribe(fileURL: url, localeID: stt.localeID)
            }
            transcript = texts.joined(separator: " ")
        }
    }

    private func go() async {
        speaker.stop()
        result = ""
        let (input, clipped) = PipelineLLM.clip(transcript)
        let lang = answerLang.isEmpty ? nil : Locale.Language(identifier: answerLang)
        await run.run {
            if clipped { run.skip(L("Trim input"), icon: "scissors", reason: L("first \(PipelineLLM.maxInputChars) characters")) }
            result = try await run.step(task.rawValue, icon: "sparkles", detail: { L("\($0.count) characters") }) {
                try await PipelineLLM.respond(instructions: "You turn speech transcripts into useful notes. \(task.instruction)" + PipelineLLM.answerLanguageClause(lang),
                                              prompt: L("Transcript:\n\(input)"))
            }
            if speak {
                let l = lang?.minimalIdentifier ?? PipelineLang.detect(result)?.minimalIdentifier ?? "en"
                try await run.step(L("Speak"), icon: "speaker.wave.2") { await speaker.speak(result.replacingOccurrences(of: "•", with: ""), language: l) }
            }
        }
    }
}

// MARK: - Document → Ask (OCR → Apple Intelligence)

@available(iOS 26, *)
struct DocumentAskView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case summarize = "Summarize", facts = "Key facts", ask = "Ask"
        var id: String { rawValue }
    }

    @StateObject private var run = PipelineRun()
    @StateObject private var speaker = PipelineSpeaker()
    @State private var image: UIImage?
    @State private var docText = ""
    @State private var mode: Mode = .summarize
    @State private var question = "What is the total amount and the due date?"
    @State private var answerLang = ""
    @State private var answer = ""

    var body: some View {
        TBPage(title: L("Document → Ask"), api: "Vision.RecognizeTextRequest · FoundationModels.LanguageModelSession") {
            if !PipelineLLM.isAvailable { TBLimitNote(text: PipelineLLM.unavailableReason) }
            TBPanel(title: L("Document"), icon: "doc.text.viewfinder", accent: TB.ai) {
                AIImageInput(image: $image)
                if let image { AIOverlayImage(image: image) }
                if !docText.isEmpty {
                    DisclosureGroup(L("Recognized text (\(docText.count) characters)")) {
                        Text(docText).font(.caption).foregroundStyle(.white.opacity(0.8)).textSelection(.enabled)
                    }
                    .tint(TB.ai).font(.footnote)
                }
            }
            TBPanel(title: L("Ask Apple Intelligence"), icon: "sparkles", accent: TB.ai) {
                Picker(L("Mode"), selection: $mode) { ForEach(Mode.allCases) { Text(LS($0.rawValue)).tag($0) } }.toolboxSegments(minWidth: 264)
                if mode == .ask { TBField(placeholder: L("Your question"), text: $question, keyboard: .default) }
                Picker(L("Answer in"), selection: $answerLang) {
                    Text(L("Same as the document")).tag("")
                    ForEach(PipelineLLM.supportedLanguages(), id: \.minimalIdentifier) { l in Text(PipelineLang.name(l)).tag(l.minimalIdentifier) }
                }
                .pickerStyle(.menu).tint(TB.ai)
                TBButton(title: L("Run", meaning: "start"), icon: "play.fill", accent: TB.ai, busy: run.isRunning) { Task { await go() } }
                    .disabled(image == nil || run.isRunning || !PipelineLLM.isAvailable)
                PipelineStageStrip(run: run)
                AIErrorNote(text: run.errorText)
                if !answer.isEmpty {
                    Text(answer).font(.system(size: 15)).foregroundStyle(.white).textSelection(.enabled)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                    AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                        TBButton(title: speaker.isSpeaking ? L("Stop") : L("Read aloud"), icon: "speaker.wave.2", accent: Color.white.opacity(0.7)) {
                            if speaker.isSpeaking { speaker.stop() }
                            else { Task { await speaker.speak(answer, language: answerLang.isEmpty ? (PipelineLang.detect(answer)?.minimalIdentifier ?? "en") : answerLang) } }
                        }
                        Button { UIPasteboard.general.string = answer } label: {
                            Label(L("Copy"), systemImage: "doc.on.doc").font(.footnote.weight(.bold)).frame(minHeight: 44)
                        }.tint(TB.ai)
                    }
                }
            }
            TBLimitNote(text: L("The on-device model can be wrong — check amounts, dates and names against the document."), icon: "exclamationmark.bubble")
        }
        .onChange(of: image) { _, _ in docText = ""; answer = "" }
        .onDisappear { speaker.stop() }
    }

    private func go() async {
        guard let cg = image?.cgImage else { return }
        answer = ""
        let lang = answerLang.isEmpty ? nil : Locale.Language(identifier: answerLang)
        await run.run {
            if docText.isEmpty {
                let lines = try await run.step(L("Recognize text"), icon: "text.viewfinder", detail: { L("\($0.count) lines") }) {
                    try await OCREngine.recognize(cg, accurate: true, correction: true, autoDetect: true, languages: [])
                }
                guard !lines.isEmpty else { throw PipelineError.emptyInput(L("text in this photo")) }
                docText = PipelineOCR.paragraphs(lines).joined(separator: "\n\n")
            } else {
                run.skip(L("Recognize text"), icon: "text.viewfinder", reason: L("reused"))
            }
            let (input, clipped) = PipelineLLM.clip(docText)
            if clipped { run.skip(L("Trim input"), icon: "scissors", reason: L("first \(PipelineLLM.maxInputChars) characters")) }
            let instr: String
            switch mode {
            case .summarize: instr = "Summarize this document in 3–5 bullet points. Only use information in the document."
            case .facts: instr = "Extract the key facts from this document as 'Label: value' lines — names, organisations, dates, amounts, totals, reference numbers, addresses, phone numbers. Skip anything not present."
            case .ask: instr = "Answer the user's question using only the document. If the answer isn't in the document, say you can't find it."
            }
            let prompt = mode == .ask ? "Document:\n\(input)\n\nQuestion: \(question)" : "Document:\n\(input)"
            answer = try await run.step(mode.rawValue, icon: "sparkles", detail: { L("\($0.count) characters") }) {
                try await PipelineLLM.respond(instructions: "You read OCR text from photographed documents. OCR may contain small errors. " + instr + PipelineLLM.answerLanguageClause(lang),
                                              prompt: prompt)
            }
        }
    }
}

// MARK: - Photo → Describe → Speech

@available(iOS 26, *)
struct PhotoDescribeView: View {
    @StateObject private var run = PipelineRun()
    @StateObject private var speaker = PipelineSpeaker()
    @State private var image: UIImage?
    @State private var description = ""
    @State private var useLLM = PipelineLLM.isAvailable
    @State private var speak = true
    @State private var answerLang = ""

    var body: some View {
        TBPage(title: L("Photo → Describe → Speech"), api: "Vision.VNClassifyImageRequest · RecognizeTextRequest · FoundationModels · AVSpeechSynthesizer") {
            TBPanel(title: L("Photo"), icon: "photo", accent: TB.ai) {
                AIImageInput(image: $image)
                if let image { AIOverlayImage(image: image) }
            }
            TBPanel(title: L("Options"), icon: "slider.horizontal.3", accent: TB.ai) {
                Toggle(L("Write a natural description with Apple Intelligence"), isOn: $useLLM).tint(TB.ai).font(.footnote)
                    .disabled(!PipelineLLM.isAvailable)
                if !PipelineLLM.isAvailable {
                    Text(L("Apple Intelligence isn't available here — a plain description is built from the Vision labels instead."))
                        .font(.caption2).foregroundStyle(TB.dim)
                } else {
                    Picker(L("Language"), selection: $answerLang) {
                        Text(L("Device language")).tag("")
                        ForEach(PipelineLLM.supportedLanguages(), id: \.minimalIdentifier) { l in Text(PipelineLang.name(l)).tag(l.minimalIdentifier) }
                    }
                    .pickerStyle(.menu).tint(TB.ai).disabled(!useLLM)
                }
                Toggle(L("Speak the description"), isOn: $speak).tint(TB.ai).font(.footnote)
                TBButton(title: L("Describe"), icon: "play.fill", accent: TB.ai, busy: run.isRunning) { Task { await go() } }
                    .disabled(image == nil || run.isRunning)
            }
            TBPanel(title: L("Stages"), icon: "list.number", accent: TB.ai) {
                PipelineStageStrip(run: run)
                AIErrorNote(text: run.errorText)
                if !description.isEmpty {
                    Text(description).font(.system(size: 16)).foregroundStyle(.white).textSelection(.enabled)
                    TBButton(title: speaker.isSpeaking ? L("Stop") : L("Speak again"), icon: "speaker.wave.2", accent: TB.ai) {
                        if speaker.isSpeaking { speaker.stop() } else { Task { await speaker.speak(description, language: speakLanguage) } }
                    }
                }
            }
        }
        .onChange(of: image) { _, _ in Task { await go() } }
        .onDisappear { speaker.stop() }
    }

    private var speakLanguage: String {
        answerLang.isEmpty ? (useLLM ? Locale.current.language.minimalIdentifier : "en") : answerLang
    }

    private func go() async {
        guard let image, let cg = image.cgImage else { return }
        speaker.stop()
        description = ""
        await run.run {
            let labels = try await run.step(L("Classify scene"), icon: "eye", detail: { $0.prefix(4).joined(separator: ", ") }) {
                let r = await VisionLab.run(.classify, image: image)
                if let e = r.error { throw PipelineError.unavailable(e) }
                return r.lines.prefix(6).map { $0.components(separatedBy: "  ").first ?? $0 }
            }
            let lines = try await run.step(L("Read text"), icon: "text.viewfinder", detail: { L("\($0.count) lines") }) {
                try await OCREngine.recognize(cg, accurate: false, correction: true, autoDetect: true, languages: [])
            }
            let text = PipelineOCR.readingOrder(lines).map(\.text).joined(separator: " ")
            if useLLM, PipelineLLM.isAvailable {
                let lang = answerLang.isEmpty ? Locale.current.language : Locale.Language(identifier: answerLang)
                description = try await run.step(L("Describe"), icon: "sparkles") {
                    try await PipelineLLM.respond(
                        instructions: "You describe photos for someone who can't see them, in 2–3 short sentences. Use only the given labels and text; say what is likely, not certain." + PipelineLLM.answerLanguageClause(lang),
                        prompt: "Scene labels (most confident first): \(labels.joined(separator: ", "))\nText visible in the photo: \(text.isEmpty ? "none" : String(text.prefix(800)))")
                }
            } else {
                description = PhotoDescribeView.template(labels: labels, text: text)
                run.skip(L("Describe"), icon: "sparkles", reason: L("template (no Apple Intelligence)"))
            }
            if speak {
                try await run.step(L("Speak"), icon: "speaker.wave.2") { await speaker.speak(description, language: speakLanguage) }
            }
        }
    }

    static func template(labels: [String], text: String) -> String {
        var s = labels.isEmpty ? "I couldn't recognise the scene." : "This looks like \(labels.prefix(3).joined(separator: ", "))."
        if !text.isEmpty { s += " The text reads: \(text.prefix(300))" }
        return s
    }
}
