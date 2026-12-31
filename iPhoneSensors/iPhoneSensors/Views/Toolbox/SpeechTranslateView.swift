import SwiftUI
import UniformTypeIdentifiers
#if canImport(Translation)
import Translation
#endif

// MARK: - Speech → Translate (Apple on-device ASR + Translation)

@available(iOS 26, *)
struct SpeechTranslateToolView: View {
    var interpreter = false
    @StateObject private var engine = SpeechTranslateEngine()
    @State private var micState = AIPermissions.microphone
    @State private var importing = false
    #if canImport(Translation)
    @State private var packConfig: TranslationSession.Configuration?
    #endif

    var body: some View {
        TBPage(title: interpreter ? L("Live interpreter") : L("Speech → Translate"),
               api: "Speech · SpeechAnalyzer · Translation · TranslationSession(installedSource:target:)" + (interpreter ? L(" · AVSpeechSynthesizer") : ""), sectioned: true) {
            TBLimitNote(text: L("Apple's on-device speech recognizer feeds each finished sentence to Apple's on-device translator. Every step has a hard timeout and a retry, and the self-test needs no microphone. Nothing leaves the device."),
                        icon: "lock.iphone")
            TBPanelGrid {
                languagePanel
                readinessPanel
                selfTestPanel
                livePanel
                filePanel
                resultsPanel
            }
            AILatestProfile(tool: "pipeline")
        }
        .task { engine.autoSpeak = interpreter; await engine.loadOptions() }
        .onChange(of: engine.sourceID) { _, _ in Task { await engine.refreshReadiness() } }
        .onChange(of: engine.targetID) { _, _ in Task { await engine.refreshReadiness() } }
        .onDisappear { Task { await engine.stopLive() } }
        .aiProfileSession(tool: "pipeline", task: L("Live speech → translate"), active: engine.isLive)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie]) { r in
            if case .success(let u) = r { Task { await engine.transcribeFile(u) } }
        }
        #if canImport(Translation)
        .translationTask(packConfig) { session in
            do { try await session.prepareTranslation() } catch { engine.errorText = error.localizedDescription }
            await engine.refreshReadiness()
        }
        #endif
    }

    // MARK: Panels

    private var busy: Bool { engine.isLive || engine.isFileRunning || engine.isSelfTesting }

    private var languagePanel: some View {
        TBPanel(title: L("Languages"), icon: "globe", accent: TB.ai) {
            Picker(L("Speak"), selection: $engine.sourceID) {
                ForEach(engine.sourceLocales, id: \.identifier) { l in
                    Text(SpeechToTextEngine.name(l) + (engine.installedSpeech.contains(l.identifier) ? "  ✓" : "")).tag(l.identifier)
                }
            }
            .pickerStyle(.menu).tint(TB.ai).disabled(busy)
            Picker(L("Translate to"), selection: $engine.targetID) {
                ForEach(engine.targetLanguages, id: \.minimalIdentifier) { l in
                    Text(SpeechTranslateEngine.langName(l)).tag(l.minimalIdentifier)
                }
            }
            .pickerStyle(.menu).tint(TB.ai).disabled(busy)
            Stepper(L("Timeout per sentence: \(Int(engine.timeoutSeconds)) s"), value: $engine.timeoutSeconds, in: 2...30)
                .font(.footnote)
        }
    }

    private var readinessPanel: some View {
        let ready = engine.readiness == .ready
        return TBPanel(title: L("Readiness"), icon: ready ? "checkmark.seal" : "exclamationmark.triangle", accent: ready ? .green : .yellow) {
            Text(LS(engine.readinessMessage)).font(.footnote).foregroundStyle(ready ? .green : .white)
                .fixedSize(horizontal: false, vertical: true)
            if engine.readiness == .needsSpeechModel {
                TBButton(title: L("Download speech model"), icon: "arrow.down.circle", accent: TB.ai, busy: engine.stt.downloadProgress != nil) {
                    Task { await engine.downloadSpeechModel() }
                }
                if let p = engine.stt.downloadProgress { ProgressView(value: p).tint(TB.ai) }
            }
            #if canImport(Translation)
            if case .needsTranslationPack = engine.readiness, let t = engine.targetLanguage {
                TBButton(title: L("Download translation pack"), icon: "arrow.down.circle", accent: TB.ai) {
                    packConfig = nil
                    packConfig = .init(source: engine.sourceLanguage, target: t)
                }
            }
            #endif
            if engine.readiness == .needsSpeechModel || engine.readiness == .unsupportedPair {
                NavigationLink { AIModelsView() } label: {
                    Label(L("Models & Voices"), systemImage: "square.stack.3d.up").font(.footnote.weight(.semibold)).foregroundStyle(TB.ai).frame(minHeight: 44)
                }
            }
        }
    }

    private var selfTestPanel: some View {
        TBPanel(title: L("Self-test (no microphone)"), icon: "checkmark.circle.badge.questionmark", accent: TB.ai,
                trailing: engine.isSelfTesting ? L("RUNNING") : nil) {
            Text(L("Speaks a sample sentence with the system voice into a file, transcribes it, translates it, and scores the transcript."))
                .font(.footnote).foregroundStyle(TB.dim)
            TBButton(title: L("Run self-test"), icon: "play.circle", accent: TB.ai, busy: engine.isSelfTesting) {
                Task { await engine.runSelfTest() }
            }
            .disabled(busy || engine.readiness != .ready)
            if let r = engine.selfTest {
                if let e = r.error { AIErrorNote(text: e) }
                TBRow(label: L("Spoken"), value: r.reference, translates: false)
                TBRow(label: L("Heard (ASR)"), value: r.transcript.isEmpty ? "—" : r.transcript, translates: false)
                TBRow(label: L("Translated"), value: r.translation.isEmpty ? "—" : r.translation, accent: r.translation.isEmpty ? .red : .green, translates: false)
                TBRow(label: L("Word error rate"), value: String(format: "%.0f%% — %@", r.wer * 100, PipelineScore.grade(r.wer)),
                      accent: r.wer <= 0.25 ? .green : .yellow)
                TBRow(label: L("Speech synthesis"), value: AIFormat.duration(r.synthMs / 1000) + " → " + LF("%.1f s audio", r.audioSeconds))
                TBRow(label: L("ASR"), value: AIFormat.duration(r.asrMs / 1000) + LF("  (%.2f× real time)", r.realTimeFactor))
                TBRow(label: L("Translation"), value: AIFormat.duration(r.translateMs / 1000), accent: r.timedOut ? .red : nil)
            }
        }
    }

    private var livePanel: some View {
        TBPanel(title: L("Live microphone"), icon: "mic", accent: TB.ai, trailing: engine.isLive ? (engine.isSpeaking ? L("SPEAKING") : L("LISTENING")) : nil) {
            Toggle(L("Speak each translation (interpreter)"), isOn: $engine.autoSpeak).tint(TB.ai).font(.footnote)
            if engine.autoSpeak {
                Text(L("While a translation is spoken the mic ignores what it hears, so it doesn't translate its own voice. Headphones work best.\(engine.echoDropped > 0 ? " Ignored \(engine.echoDropped) echo sentence(s)." : "")"))
                    .font(.caption2).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
            }
            AILevelMeter(level: engine.stt.level)
            if !engine.stt.volatile.isEmpty {
                Text(engine.stt.volatile).font(.footnote.italic()).foregroundStyle(TB.ai.opacity(0.85))
            }
            TBButton(title: engine.isLive ? L("Stop") : L("Start"), icon: engine.isLive ? "stop.fill" : "mic.fill",
                     accent: engine.isLive ? .red : TB.ai, busy: engine.stt.isBusy) {
                Task {
                    if engine.isLive { await engine.stopLive() } else { await engine.startLive() }
                    micState = AIPermissions.microphone
                }
            }
            .disabled(!engine.isLive && (engine.isFileRunning || engine.isSelfTesting))
            AIPermissionRow(title: L("Microphone"), state: micState) {
                _ = await AIPermissions.requestMicrophone()
                micState = AIPermissions.microphone
            }
            if !AIPermissions.hasMicrophoneHardware {
                TBLimitNote(text: L("No microphone here (Simulator). Use the self-test or an audio file."), icon: "mic.slash")
            }
            AIErrorNote(text: engine.errorText)
        }
    }

    private var filePanel: some View {
        TBPanel(title: L("Audio file"), icon: "waveform.badge.magnifyingglass", accent: TB.ai,
                trailing: engine.isFileRunning ? L("WORKING") : nil) {
            TBButton(title: L("Choose audio file…"), icon: "folder", accent: TB.ai, busy: engine.isFileRunning) { importing = true }
                .disabled(busy)
            if let ms = engine.fileASRMs { TBRow(label: L("ASR time"), value: AIFormat.duration(ms / 1000)) }
        }
    }

    private var resultsPanel: some View {
        let st = engine.stats
        return TBPanel(title: L("Transcript → translation"), icon: "text.bubble", accent: TB.ai,
                       trailing: st.segments == 0 ? nil : L("\(st.done)/\(st.segments) done")) {
            if engine.segments.isEmpty {
                Text(L("Sentences appear here as soon as the recognizer finalizes them.")).font(.footnote).foregroundStyle(TB.dim)
            }
            ForEach(engine.segments) { s in
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.source).font(.footnote).foregroundStyle(.white.opacity(0.8)).textSelection(.enabled)
                    switch s.state {
                    case .queued: Text(L("queued…")).font(.footnote).foregroundStyle(TB.dim)
                    case .translating: HStack { ProgressView().controlSize(.small); Text(L("translating (try \(s.attempts))…")).font(.footnote).foregroundStyle(TB.dim) }
                    case .done: Text(s.translated ?? "").font(.system(size: 16, weight: .semibold)).foregroundStyle(TB.ai).textSelection(.enabled)
                    case .failed(let m): Text("✗ \(m)").font(.footnote).foregroundStyle(.orange)
                    }
                    if let ms = s.translateMs {
                        Text(L("translate \(AIFormat.duration(ms / 1000))") + (s.endToEndMs.map { L(" · ASR→shown \(AIFormat.duration($0 / 1000))") } ?? "") + (s.attempts > 1 ? L(" · retried") : ""))
                            .font(TB.mono(10)).foregroundStyle(TB.dim)
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
            if st.segments > 0 {
                Divider()
                TBRow(label: L("Avg / max translate"), value: "\(st.avgTranslateMs.map { AIFormat.duration($0 / 1000) } ?? "—") / \(st.maxTranslateMs.map { AIFormat.duration($0 / 1000) } ?? "—")")
                TBRow(label: L("Timeouts / failures"), value: "\(st.timeouts) / \(st.failed)", accent: (st.timeouts + st.failed) > 0 ? .orange : .green)
                HStack(spacing: 12) {
                    Button { UIPasteboard.general.string = engine.transcriptText } label: {
                        Label(L("Copy"), systemImage: "doc.on.doc").font(.footnote.weight(.bold)).frame(minHeight: 44)
                    }.tint(TB.ai)
                    ShareLink(item: engine.transcriptText) {
                        Label(L("Share"), systemImage: "square.and.arrow.up").font(.footnote.weight(.bold)).frame(minHeight: 44)
                    }.tint(TB.ai)
                    Button(role: .destructive) { engine.reset() } label: {
                        Label(L("Clear"), systemImage: "trash").font(.footnote.weight(.bold)).frame(minHeight: 44)
                    }
                }
            }
        }
    }
}
