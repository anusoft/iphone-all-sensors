import SwiftUI
import Charts
import UniformTypeIdentifiers
import PhotosUI
import AVFoundation
import NaturalLanguage
import VisionKit
import Vision
#if canImport(Translation)
import Translation
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - On-Device AI hub
//
// Every sub-tool is its own screen and is gated by OS version / hardware /
// permission. Nothing here contacts a server; see Services/OnDeviceAI.swift.

struct AIToolboxView: View {
    @State private var caps: [AICapability] = []

    var body: some View {
        TBPage(title: L("On-Device AI"), api: "Speech · Vision · NaturalLanguage · Translation · FoundationModels", sectioned: true) {
            TBLimitNote(text: L("Every tool here runs locally on this device's Neural Engine / CPU. No audio, image or text leaves the device. Some models are system downloads that you start explicitly."),
                        icon: "lock.iphone")
            AdaptiveCardGrid(minWidth: 270) {
                ForEach(orderedTools.usable) { tool in toolLink(tool) }
            }
            sectionHeader(L("Utilities"), L("Models, voices and profiling for the tools above."))
            AdaptiveCardGrid(minWidth: 270) {
                ForEach(orderedTools.utilities) { tool in toolLink(tool) }
            }
            if !orderedTools.unavailable.isEmpty {
                sectionHeader(L("Not available on this device"), L("Missing hardware, OS version or Apple Intelligence. Open one to see why."))
                AdaptiveCardGrid(minWidth: 270) {
                    ForEach(orderedTools.unavailable) { tool in toolLink(tool).opacity(0.6) }
                }
            }
        }
        .task { caps = await AICapabilities.probe(includeImagePlayground: false) }
    }

    /// Working tools first (in their usual order), utilities next, unusable tools last.
    private var orderedTools: (usable: [AITool], utilities: [AITool], unavailable: [AITool]) {
        let utilities: [AITool] = [.models, .profiler, .capabilities]
        let tools = AITool.allCases.filter { !utilities.contains($0) }
        let bad = tools.filter { capability(for: $0)?.state == .unavailable }
        return (tools.filter { !bad.contains($0) }, utilities, bad)
    }

    private func toolLink(_ tool: AITool) -> some View {
        NavigationLink { tool.destination } label: { AIToolRow(tool: tool, capability: capability(for: tool)) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai.tool.\(tool.rawValue)")
    }

    private func sectionHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(TB.dim)
            Text(LS(subtitle)).font(.caption2).foregroundStyle(TB.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .accessibilityAddTraits(.isHeader)
    }

    private func capability(for tool: AITool) -> AICapability? {
        guard let key = tool.capabilityKey else { return nil }
        return caps.first { $0.engine == key }
    }
}

private enum AITool: String, CaseIterable, Identifiable {
    case stt, tts, ocr, vision, language, translation, pipeline, llm, sound, capabilities, models, profiler
    var id: String { rawValue }

    var title: String {
        switch self {
        case .stt: return L("Speech-to-Text")
        case .tts: return L("Text-to-Speech")
        case .ocr: return L("OCR · Live Text")
        case .vision: return L("Vision Lab")
        case .language: return L("Natural Language")
        case .translation: return L("Translation")
        case .llm: return L("Apple Intelligence LLM")
        case .sound: return L("Sound Classification")
        case .capabilities: return L("Capability Overview")
        case .pipeline: return L("AI Pipelines")
        case .models: return L("Models & Voices")
        case .profiler: return L("AI Profiler")
        }
    }

    var subtitle: String {
        switch self {
        case .stt: return L("SpeechAnalyzer · DictationTranscriber · SFSpeechRecognizer")
        case .tts: return L("Voices · personal voice · SSML · word highlight")
        case .ocr: return L("Text recognition · documents · DataScanner · Live Text")
        case .vision: return L("Faces · pose · barcodes · saliency · subject lift")
        case .language: return L("Language ID · tagging · sentiment · embeddings")
        case .translation: return L("On-device translation sessions + system sheet")
        case .llm: return L("Foundation Models chat · structured output · tools")
        case .sound: return L("300+ sound classes from the microphone")
        case .capabilities: return L("What's available on this device and why")
        case .pipeline: return L("Chained use cases: speech/photo/text → translate → speech, summaries, document Q&A, photo description")
        case .models: return L("Installed · to download · personal voices · how-to guides")
        case .profiler: return L("Time · CPU · RAM for every AI run this session")
        }
    }

    var icon: String {
        switch self {
        case .stt: return "waveform.and.mic"
        case .tts: return "speaker.wave.3"
        case .ocr: return "text.viewfinder"
        case .vision: return "eye.trianglebadge.exclamationmark"
        case .language: return "character.book.closed"
        case .translation: return "translate"
        case .llm: return AISymbol.intelligence
        case .sound: return "ear.badge.waveform"
        case .capabilities: return "checklist"
        case .pipeline: return "point.3.connected.trianglepath.dotted"
        case .models: return "square.stack.3d.up"
        case .profiler: return "stopwatch"
        }
    }

    var capabilityKey: String? {
        switch self {
        case .stt: return StT.analyzerKey
        case .tts: return L("Text-to-speech")
        case .ocr: return L("OCR")
        case .vision: return L("Vision lab")
        case .language: return L("Natural Language")
        case .translation: return L("Translation")
        case .llm: return L("Apple Intelligence LLM")
        case .sound: return L("Sound classification")
        case .capabilities, .models, .profiler, .pipeline: return nil
        }
    }

    @ViewBuilder var destination: some View {
        switch self {
        case .stt: SpeechToTextToolView()
        case .tts: TextToSpeechToolView()
        case .ocr: OCRToolView()
        case .vision: VisionLabToolView()
        case .language: NaturalLanguageToolView()
        case .translation: TranslationToolView()
        case .llm: LLMToolView()
        case .sound: SoundClassifierToolView()
        case .capabilities: AICapabilitiesView()
        case .pipeline: AIPipelinesHubView()
        case .models: AIModelsView()
        case .profiler: AIProfilerView()
        }
    }
}

private enum StT {
    static var analyzerKey: String {
        SpeechToTextEngine.analyzerOSAvailable ? L("Speech-to-text (SpeechAnalyzer)") : L("Speech-to-text (classic)")
    }
}

private enum AISymbol {
    /// `apple.intelligence` ships with SF Symbols 6 (iOS 18); fall back on iOS 17.
    static var intelligence: String {
        if #available(iOS 18, *) { return "apple.intelligence" }
        return "sparkles"
    }
}

private struct AIToolRow: View {
    let tool: AITool
    let capability: AICapability?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: tool.icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(TB.ai)
                .frame(width: 46, height: 46)
                .background(TB.ai.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(LS(tool.title)).font(.headline).foregroundStyle(.white)
                Text(LS(tool.subtitle)).font(.caption).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
                if let capability { AIStatePill(state: capability.state) }
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.forward").font(.footnote.weight(.bold)).foregroundStyle(TB.dim)
        }
        .padding(12)
        .frame(minHeight: 64)
        .background(TB.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(TB.stroke, lineWidth: 0.6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shared helpers

private struct AIStatePill: View {
    let state: AICapability.State
    var body: some View {
        switch state {
        case .available: TBPill(text: L("Ready"), color: .green)
        case .limited: TBPill(text: L("Limited"), color: .yellow)
        case .unavailable: TBPill(text: "N/A", color: .red)
        }
    }
}

struct AIPermissionRow: View {
    let title: String
    let state: AIPermissionState
    var request: (() async -> Void)?

    var body: some View {
        BadgeRows(spacing: 8) {
            Text(LS(title)).font(.footnote).foregroundStyle(TB.dim)
            TBPill(text: LS(state.rawValue), color: state.color)
            if state == .notDetermined, let request {
                Button(L("Ask", meaning: "permission")) { Task { await request() } }
                    .font(.footnote.weight(.bold))
                    .frame(minWidth: 44, minHeight: 44)
            } else if state == .denied || state == .restricted {
                Button(L("Settings")) { AIPermissions.openSettings() }
                    .font(.footnote.weight(.bold))
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .tint(TB.ai)
    }
}

struct AILevelMeter: View {
    let level: Float
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: [TB.ai, .pink, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, geo.size.width * CGFloat(level)))
                    .animation(.linear(duration: 0.08), value: level)
            }
        }
        .frame(height: 8)
        .accessibilityLabel(L("Input level"))
        .accessibilityValue(L("\(Int(level * 100)) percent"))
    }
}

struct AIErrorNote: View {
    let text: String?
    var body: some View {
        if let text {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(LS(text)).font(.caption).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct AIChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(LS(title))
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? .black : .white)
                .background(selected ? TB.ai : Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct AITextEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 110
    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 15))
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minHeight: minHeight)
            .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(TB.stroke, lineWidth: 0.6))
    }
}

struct AILabeledSlider: View {
    let label: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    var format: String = "%.2f"
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(LS(label)).font(.footnote).foregroundStyle(TB.dim)
                Spacer()
                Text(String(format: format, value)).font(TB.mono(12)).foregroundStyle(.white)
            }
            Slider(value: $value, in: range).tint(TB.ai)
                .accessibilityLabel(label)
        }
    }
}

// MARK: Image input (PhotosPicker + camera snapshot)

struct AIImageInput: View {
    @Binding var image: UIImage?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var loadError: String?
    @State private var cameraState = AIPermissions.camera

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveCardGrid(minWidth: 124, spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(L("Photo"), systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(.black)
                        .background(TB.ai, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Button {
                    if cameraState == .denied || cameraState == .restricted {
                        loadError = L("Camera access is \(LSInSentence(cameraState.rawValue)). Enable it in Settings.")
                    } else {
                        showCamera = true
                    }
                } label: {
                    Label(L("Camera"), systemImage: "camera")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(AIPermissions.hasCamera ? .black : TB.dim)
                        .background(AIPermissions.hasCamera ? TB.ai : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!AIPermissions.hasCamera)
            }
            if AIPermissions.hasCamera {
                AIPermissionRow(title: L("Camera"), state: cameraState) {
                    _ = await AIPermissions.requestCamera()
                    cameraState = AIPermissions.camera
                }
            } else {
                Text(L("No camera available (simulator) — use a photo.")).font(.caption2).foregroundStyle(TB.dim)
            }
            AIErrorNote(text: loadError)
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self), let ui = UIImage(data: data) {
                        image = AIImage.normalized(ui)
                        loadError = nil
                    } else {
                        loadError = L("Couldn't decode that image.")
                    }
                } catch {
                    loadError = error.localizedDescription
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            AICameraPicker { ui in
                if let ui { image = AIImage.normalized(ui) }
                showCamera = false
                cameraState = AIPermissions.camera
            }
            .ignoresSafeArea()
        }
    }
}

private struct AICameraPicker: UIViewControllerRepresentable {
    let completion: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (UIImage?) -> Void
        init(completion: @escaping (UIImage?) -> Void) { self.completion = completion }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            completion(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
    }
}

// MARK: Overlay canvas (Vision lower-left normalized → aspect-fit view rect)

struct AIOverlayImage: View {
    let image: UIImage
    var overlays: [AIOverlay] = []
    var mask: UIImage?
    var maskOnly = false

    var body: some View {
        GeometryReader { geo in
            let fit = Self.fitRect(image.size, in: geo.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: maskOnly ? (mask ?? image) : image)
                    .resizable()
                    .frame(width: fit.width, height: fit.height)
                    .offset(x: fit.minX, y: fit.minY)
                if let mask, !maskOnly {
                    Image(uiImage: mask)
                        .resizable()
                        .frame(width: fit.width, height: fit.height)
                        .offset(x: fit.minX, y: fit.minY)
                        .blendMode(.screen)
                }
                Canvas { ctx, _ in
                    for o in overlays { Self.draw(o, in: fit, ctx: &ctx) }
                }
                .allowsHitTesting(false)
            }
        }
        .aspectRatio(max(image.size.width, 1) / max(image.size.height, 1), contentMode: .fit)
        .frame(maxHeight: 460)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel(L("Analyzed image with \(overlays.count) overlays"))
    }

    static func fitRect(_ img: CGSize, in box: CGSize) -> CGRect {
        guard img.width > 0, img.height > 0 else { return .zero }
        let s = min(box.width / img.width, box.height / img.height)
        let w = img.width * s, h = img.height * s
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    static func map(_ p: CGPoint, _ r: CGRect) -> CGPoint {
        CGPoint(x: r.minX + p.x * r.width, y: r.minY + (1 - p.y) * r.height)
    }

    static func map(_ n: CGRect, _ r: CGRect) -> CGRect {
        CGRect(x: r.minX + n.minX * r.width, y: r.minY + (1 - n.maxY) * r.height,
               width: n.width * r.width, height: n.height * r.height)
    }

    static func draw(_ o: AIOverlay, in r: CGRect, ctx: inout GraphicsContext) {
        var labelPoint: CGPoint?
        switch o.shape {
        case .rect(let n):
            let rect = map(n, r)
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(o.color), lineWidth: 2)
            labelPoint = CGPoint(x: rect.minX + 2, y: rect.minY - 14)
        case .points(let pts):
            for p in pts {
                let m = map(p, r)
                ctx.fill(Path(ellipseIn: CGRect(x: m.x - 2.5, y: m.y - 2.5, width: 5, height: 5)), with: .color(o.color))
            }
        case .segments(let segs):
            var path = Path()
            for (a, b) in segs { path.move(to: map(a, r)); path.addLine(to: map(b, r)) }
            ctx.stroke(path, with: .color(o.color), lineWidth: 2.5)
            if let first = segs.first { labelPoint = map(first.0, r) }
        case .polygon(let pts):
            guard let first = pts.first else { break }
            var path = Path()
            path.move(to: map(first, r))
            for p in pts.dropFirst() { path.addLine(to: map(p, r)) }
            path.closeSubpath()
            ctx.fill(path, with: .color(o.color.opacity(0.15)))
            ctx.stroke(path, with: .color(o.color), lineWidth: 2)
            labelPoint = map(first, r)
        }
        if let label = o.label, let p = labelPoint {
            ctx.draw(Text(LS(label)).font(.system(size: 10, weight: .bold)).foregroundColor(o.color),
                     at: CGPoint(x: p.x, y: max(r.minY + 6, p.y)), anchor: .topLeading)
        }
    }
}

// MARK: - 1. Speech-to-text

private struct SpeechToTextToolView: View {
    @StateObject private var engine = SpeechToTextEngine()
    @State private var micState = AIPermissions.microphone
    @State private var speechState = AIPermissions.speech

    var body: some View {
        TBPage(title: L("Speech-to-Text"), api: "Speech · SpeechAnalyzer · SFSpeechRecognizer") {
            backendPanel
            localePanel
            livePanel
            AILatestProfile(tool: "stt")
            permissionsPanel
            TBLimitNote(text: L("Recognition is forced on-device: SpeechAnalyzer models run locally, and the classic recognizer is used only when supportsOnDeviceRecognition is true (requiresOnDeviceRecognition = true). Server recognition is never used."))
        }
        .task { await engine.refreshLocales() }
        .onChange(of: engine.backend) { _, _ in Task { await engine.refreshLocales() } }
        .onChange(of: engine.localeID) { _, _ in Task { await engine.refreshAssetStatus() } }
        .onDisappear { Task { await engine.stop() } }
        .aiProfileSession(tool: "stt", task: L("Live transcription"), active: engine.isRunning)
    }

    private var backendPanel: some View {
        TBPanel(title: L("Engine"), icon: "cpu", accent: TB.ai) {
            ForEach(engine.availableBackends) { b in
                Button {
                    if !engine.isRunning { engine.backend = b }
                } label: {
                    HStack {
                        Image(systemName: engine.backend == b ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(TB.ai)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LS(b.rawValue)).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(LS(b.subtitle)).font(.caption2).foregroundStyle(TB.dim)
                        }
                        Spacer()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(engine.isRunning)
            }
            if !SpeechToTextEngine.analyzerOSAvailable {
                TBLimitNote(text: L("SpeechAnalyzer / SpeechTranscriber need iOS 26. Using the classic on-device recognizer."))
            } else if !SpeechToTextEngine.analyzerSupported {
                TBLimitNote(text: L("SpeechTranscriber.isAvailable is false on this device; DictationTranscriber or the classic recognizer may still work."))
            }
        }
    }

    private var localePanel: some View {
        TBPanel(title: L("Language"), icon: "globe", accent: TB.ai, trailing: L("\(engine.locales.count) locales")) {
            TBChoice(title: L("Locale"), shown: engine.localeName(engine.localeID), selection: $engine.localeID, accent: TB.ai) {
                ForEach(engine.locales, id: \.identifier) { Text(engine.localeName($0.identifier)).tag($0.identifier) }
            }
            .disabled(engine.isRunning)
            TBRow(label: L("Model"), value: engine.assetStatus, accent: engine.assetInstalled ? .green : .yellow)
            if let p = engine.downloadProgress {
                ProgressView(value: p).tint(TB.ai)
            }
            if engine.backend != .legacy, !engine.assetInstalled, engine.onDeviceSupported != false {
                TBButton(title: L("Download model (system)"), icon: "arrow.down.circle", accent: TB.ai,
                         busy: engine.downloadProgress != nil) {
                    Task { await engine.downloadModel() }
                }
            }
        }
    }

    private var livePanel: some View {
        TBPanel(title: L("Live transcription"), icon: "waveform", accent: TB.ai,
                trailing: engine.isRunning ? L("LISTENING") : nil) {
            AILevelMeter(level: engine.level)
            ScrollView {
                (Text(engine.finalized).foregroundColor(.white)
                 + Text(engine.finalized.isEmpty || engine.volatile.isEmpty ? "" : " ")
                 + Text(engine.volatile).foregroundColor(TB.ai.opacity(0.85)).italic())
                    .font(.system(size: 17))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .frame(minHeight: 140, maxHeight: 280)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .center) {
                if engine.transcript.isEmpty {
                    Text(engine.isRunning ? L("Speak now…") : L("Tap Start and speak")).font(.footnote).foregroundStyle(TB.dim)
                }
            }
            Text(L("White = finalized · purple italic = volatile (partial) result")).font(.caption2).foregroundStyle(TB.dim)
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: engine.isRunning ? L("Stop") : L("Start"), icon: engine.isRunning ? "stop.fill" : "mic.fill",
                         accent: engine.isRunning ? .red : TB.ai, busy: engine.isBusy) {
                    Task {
                        await engine.toggle()
                        micState = AIPermissions.microphone
                        speechState = AIPermissions.speech
                    }
                }
                TBButton(title: L("Clear"), icon: "trash", accent: Color.white.opacity(0.6)) { engine.clear() }
                    .frame(maxWidth: 120)
            }
            AIErrorNote(text: engine.errorText)
        }
    }

    private var permissionsPanel: some View {
        TBPanel(title: L("Permissions"), icon: "hand.raised", accent: TB.ai) {
            AIPermissionRow(title: L("Microphone"), state: micState) {
                _ = await AIPermissions.requestMicrophone()
                micState = AIPermissions.microphone
            }
            AIPermissionRow(title: L("Speech recognition"), state: speechState) {
                speechState = await AIPermissions.requestSpeech()
            }
            if !AIPermissions.hasMicrophoneHardware {
                TBLimitNote(text: L("No audio input route is available (the simulator has no microphone)."), icon: "mic.slash")
            }
        }
    }
}

// MARK: - 2. Text-to-speech

private struct TextToSpeechToolView: View {
    @StateObject private var tts = TextToSpeechEngine()
    @State private var text = "All Sensors reads every sensor on this iPhone, completely on-device. Try a premium voice for the best quality."
    @State private var ssml = false
    
    private static let ssmlSample = """
    <speak>Hello! <break time="400ms"/> This is <emphasis level="strong">SSML</emphasis>. \
    <prosody rate="slow" pitch="+20%">Slow and high,</prosody> <prosody rate="fast">then fast.</prosody> \
    The value is <say-as interpret-as="characters">AI</say-as>.</speak>
    """

    var body: some View {
        TBPage(title: L("Text-to-Speech"), api: "AVFoundation · AVSpeechSynthesizer") {
            inputPanel
            voicePanel
            controlsPanel
            AILatestProfile(tool: "tts")
            personalPanel
        }
        .onDisappear { tts.stop() }
        .aiProfileSession(tool: "tts", task: L("Speech playback"), active: tts.isSpeaking)
    }

    private var inputPanel: some View {
        TBPanel(title: L("Text"), icon: "text.quote", accent: TB.ai) {
            BadgeRows(spacing: 8) {
                AIChip(title: L("Plain text"), selected: !ssml) { ssml = false }
                AIChip(title: L("SSML"), selected: ssml) {
                    ssml = true
                    if !text.contains("<speak") { text = Self.ssmlSample }
                }
            }
            if tts.isSpeaking {
                highlighted
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            } else {
                AITextEditor(text: $text)
            }
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: tts.isSpeaking ? L("Stop") : L("Speak"), icon: tts.isSpeaking ? "stop.fill" : "play.fill",
                         accent: tts.isSpeaking ? .red : TB.ai) {
                    if tts.isSpeaking { tts.stop() } else { tts.speak(text, ssml: ssml) }
                }
                if tts.isSpeaking {
                    TBButton(title: tts.isPaused ? L("Resume") : L("Pause"), icon: tts.isPaused ? "play" : "pause",
                             accent: Color.white.opacity(0.7)) { tts.pauseOrResume() }
                }
            }
            AIErrorNote(text: tts.errorText)
        }
    }

    /// Word highlighting driven by speechSynthesizer(_:willSpeakRangeOfSpeechString:).
    private var highlighted: Text {
        let s = tts.spokenText as NSString
        guard let r = tts.spokenRange, r.location != NSNotFound, NSMaxRange(r) <= s.length else {
            return Text(tts.spokenText).foregroundColor(.white)
        }
        let before = s.substring(to: r.location)
        let word = s.substring(with: r)
        let after = s.substring(from: NSMaxRange(r))
        return Text(before).foregroundColor(.white.opacity(0.6))
            + Text(word).foregroundColor(TB.ai).bold().underline()
            + Text(after).foregroundColor(.white)
    }

    private var voicePanel: some View {
        TBPanel(title: L("Voice"), icon: "person.wave.2", accent: TB.ai, trailing: L("\(tts.voices.count) installed")) {
            if let v = tts.voices.first(where: { $0.id == tts.voiceID }) {
                TBRow(label: L("Selected"), value: "\(v.name) · \(AIVoiceCatalog.languageName(v.language)) · \(LS(v.quality))",
                      accent: v.quality == "Default" ? nil : .green)
            }
            AIVoiceBrowser(tts: tts)
            NavigationLink { AIModelsView() } label: {
                Label(L("Models & Voices — what's installed, what to download, how to add more"), systemImage: "square.stack.3d.up")
                    .font(.footnote.weight(.semibold)).foregroundStyle(TB.ai).frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    private var controlsPanel: some View {
        TBPanel(title: L("Prosody"), icon: "slider.horizontal.3", accent: TB.ai) {
            AILabeledSlider(label: L("Rate"), value: $tts.rate,
                            range: AVSpeechUtteranceMinimumSpeechRate...AVSpeechUtteranceMaximumSpeechRate)
            AILabeledSlider(label: L("Pitch"), value: $tts.pitch, range: 0.5...2.0)
            AILabeledSlider(label: L("Volume"), value: $tts.volume, range: 0...1)
            if ssml {
                TBLimitNote(text: L("With SSML, <prosody> tags in the markup override these sliders for the tagged spans."), icon: "info.circle")
            }
        }
    }

    private var personalPanel: some View {
        TBPanel(title: L("Personal Voice"), icon: "person.crop.circle.badge.checkmark", accent: TB.ai) {
            TBRow(label: L("Authorization"), value: tts.personalVoiceStatus)
            if tts.personalVoiceStatus == "Not asked" {
                TBButton(title: L("Request Personal Voice access"), icon: "person.badge.key", accent: TB.ai) {
                    Task { await tts.requestPersonalVoice() }
                }
            }
            TBLimitNote(text: L("Personal Voice (iOS 17) must be created by the user in Settings › Accessibility › Personal Voice; it then appears in the voice list once authorized."), icon: "info.circle")
        }
    }
}

// MARK: - 3. OCR / Live Text

private struct OCRToolView: View {
    @State private var image: UIImage?
    @State private var accurate = true
    @State private var correction = true
    @State private var autoDetect = true
    @State private var language = ""
    @State private var languages: [String] = []
    @State private var lines: [OCRLine] = []
    @State private var docLines: [String] = []
    @State private var busy = false
    @State private var error: String?
    @State private var ms: Double = 0
    @State private var showScanner = false
    @State private var showLiveText = false
    @State private var cameraState = AIPermissions.camera
    @State private var scanned: [String] = []

    var body: some View {
        TBPage(title: L("OCR · Live Text"), api: "VisionKit · DataScannerViewController · ImageAnalyzer · Vision.VNRecognizeTextRequest") {
            scannerPanel
            TBPanel(title: L("Image"), icon: "photo", accent: TB.ai) {
                AIImageInput(image: $image)
                if let image {
                    AIOverlayImage(image: image, overlays: lines.map {
                        AIOverlay(shape: .rect($0.box), label: nil, color: TB.ai)
                    })
                    if ImageAnalyzer.isSupported {
                        TBButton(title: L("Open in Live Text (select text, lift subject)"), icon: "text.viewfinder", accent: Color.white.opacity(0.75)) {
                            showLiveText = true
                        }
                    }
                }
            }
            optionsPanel
            resultsPanel
            if OCREngine.documentsAvailable { documentPanel }
        }
        .task { languages = OCREngine.supportedLanguages(accurate: accurate) }
        .onChange(of: accurate) { _, a in languages = OCREngine.supportedLanguages(accurate: a) }
        .onChange(of: image) { _, _ in lines = []; docLines = []; Task { await recognize() } }
        .fullScreenCover(isPresented: $showScanner) {
            AIDataScannerSheet(items: $scanned)
        }
        .sheet(isPresented: $showLiveText) {
            if let image { AILiveTextSheet(image: image) }
        }
    }

    private var scannerPanel: some View {
        TBPanel(title: L("Live scanner"), icon: "camera.viewfinder", accent: TB.ai, trailing: L("DataScannerViewController")) {
            if DataScannerViewController.isSupported {
                TBButton(title: L("Scan text & barcodes live"), icon: "viewfinder", accent: TB.ai) { showScanner = true }
                    .disabled(cameraState == .denied || cameraState == .restricted)
                AIPermissionRow(title: L("Camera"), state: cameraState) {
                    _ = await AIPermissions.requestCamera()
                    cameraState = AIPermissions.camera
                }
                if cameraState == .granted, !DataScannerViewController.isAvailable {
                    TBLimitNote(text: L("Scanner is supported but currently unavailable (camera restricted by Screen Time or in use)."))
                }
                if !scanned.isEmpty {
                    TBConsole(lines: scanned, accent: TB.ai, minHeight: 80)
                }
            } else {
                TBLimitNote(text: L("DataScannerViewController isn't supported here (needs an A12 Bionic or newer device with a camera; never available in the simulator)."))
            }
        }
    }

    private func languageName(_ id: String) -> String {
        id.isEmpty ? L("Automatic / default") : (ScreenText.names.localizedString(forIdentifier: id) ?? id) + " (\(id))"
    }

    private var optionsPanel: some View {
        TBPanel(title: L("Recognition"), icon: "gearshape", accent: TB.ai, trailing: OCREngine.engineName) {
            BadgeRows(spacing: 8) {
                AIChip(title: L("Accurate"), selected: accurate) { accurate = true }
                AIChip(title: L("Fast"), selected: !accurate) { accurate = false }
            }
            Toggle(L("Language correction"), isOn: $correction).tint(TB.ai).font(.footnote)
            Toggle(L("Auto-detect language"), isOn: $autoDetect).tint(TB.ai).font(.footnote)
            TBChoice(title: L("Language"), shown: languageName(language), selection: $language, accent: TB.ai) {
                Text(languageName("")).tag("")
                ForEach(languages, id: \.self) { Text(languageName($0)).tag($0) }
            }
            Text(L("\(languages.count) recognition languages (\(accurate ? L("accurate") : L("fast")))")).font(.caption2).foregroundStyle(TB.dim)
            TBButton(title: L("Recognize text"), icon: "text.magnifyingglass", accent: TB.ai, busy: busy) {
                Task { await recognize() }
            }
            .disabled(image == nil)
        }
    }

    private var resultsPanel: some View {
        TBPanel(title: L("Results"), icon: "list.bullet.rectangle", accent: TB.ai,
                trailing: lines.isEmpty ? nil : L("\(lines.count) lines · \(Int(ms)) ms")) {
            AIErrorNote(text: error)
            AILatestProfile(tool: "ocr")
            if lines.isEmpty {
                Text(image == nil ? L("Pick a photo or take one.") : (busy ? L("Recognizing…") : L("No text found.")))
                    .font(.footnote).foregroundStyle(TB.dim)
            } else {
                ForEach(lines) { l in
                    HStack(alignment: .firstTextBaseline) {
                        Text(l.text).font(.system(size: 14)).foregroundStyle(.white).textSelection(.enabled)
                        Spacer(minLength: 8)
                        Text(String(format: "%.0f%%", l.confidence * 100)).font(TB.mono(11))
                            .foregroundStyle(l.confidence > 0.8 ? .green : .yellow)
                    }
                }
                Button {
                    UIPasteboard.general.string = lines.map(\.text).joined(separator: "\n")
                } label: {
                    Label(L("Copy all"), systemImage: "doc.on.doc").font(.footnote.weight(.bold)).frame(minHeight: 44)
                }
                .tint(TB.ai)
            }
        }
    }

    private var documentPanel: some View {
        TBPanel(title: L("Document structure"), icon: "tablecells", accent: TB.ai, trailing: L("iOS 26")) {
            TBButton(title: L("Read tables & lists"), icon: "doc.text.magnifyingglass", accent: Color.white.opacity(0.75), busy: busy) {
                Task {
                    guard let cg = image?.cgImage else { return }
                    busy = true
                    defer { busy = false }
                    do { docLines = try await AIProfiler.shared.measure(tool: "ocr", task: L("Document structure")) { try await OCREngine.recognizeDocument(cg) } } catch { docLines = [L("Error: \(error.localizedDescription)")] }
                }
            }
            .disabled(image == nil)
            if !docLines.isEmpty { TBConsole(lines: docLines, accent: TB.ai) }
        }
    }

    private func recognize() async {
        guard let cg = image?.cgImage, !busy else { return }
        busy = true
        error = nil
        let start = CFAbsoluteTimeGetCurrent()
        do {
            lines = try await AIProfiler.shared.measure(tool: "ocr", task: accurate ? L("Recognize text (accurate)") : L("Recognize text (fast)")) {
                try await OCREngine.recognize(cg, accurate: accurate, correction: correction, autoDetect: autoDetect,
                                              languages: language.isEmpty ? [] : [language])
            }
        } catch {
            self.error = error.localizedDescription
            lines = []
        }
        ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        busy = false
    }
}

private struct AIDataScannerSheet: View {
    @Binding var items: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        ZStack(alignment: .top) {
            AIDataScanner(items: $items, error: $error).ignoresSafeArea()
            HStack {
                Text(error ?? L("Point at text or a barcode · tap an item to keep it"))
                    .font(.footnote.weight(.semibold))
                    .padding(10)
                    .background(.ultraThinMaterial, in: Capsule())
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("Close scanner"))
            }
            .padding()
            .foregroundStyle(.white)
        }
        .preferredColorScheme(.dark)
    }
}

private struct AIDataScanner: UIViewControllerRepresentable {
    @Binding var items: [String]
    @Binding var error: String?

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.text(), .barcode()], qualityLevel: .balanced,
                                           recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: true,
                                           isPinchToZoomEnabled: true, isGuidanceEnabled: true, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        DispatchQueue.main.async {
            do { try vc.startScanning() } catch { self.error = L("Scanner unavailable: \(error.localizedDescription)") }
        }
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: AIDataScanner
        init(_ parent: AIDataScanner) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            let line: String
            switch item {
            case .text(let t): line = "TEXT  \(t.transcript)"
            case .barcode(let b): line = "CODE  \(b.payloadStringValue ?? "<binary>")"
            @unknown default: line = "ITEM"
            }
            parent.items.append(line)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.error = L("Scanner became unavailable: \(error.localizedDescription)")
        }
    }
}

private struct AILiveTextSheet: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AILiveTextView(image: image)
                .background(Color.black)
                .navigationTitle(L("Live Text"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } }
                }
        }
        .preferredColorScheme(.dark)
    }
}

/// VisionKit ImageAnalysisInteraction on a UIImageView: long-press to select text,
/// data detectors (dates, phones, links) and subject lift. Visual Look Up is
/// deliberately not requested because it can query Apple's servers.
private struct AILiveTextView: UIViewRepresentable {
    let image: UIImage

    private static let types: ImageAnalysisInteraction.InteractionTypes = [.textSelection, .dataDetectors, .imageSubject]

    func makeUIView(context: Context) -> UIImageView {
        let v = UIImageView(image: image)
        v.contentMode = .scaleAspectFit
        v.isUserInteractionEnabled = true
        let interaction = ImageAnalysisInteraction()
        interaction.preferredInteractionTypes = Self.types
        v.addInteraction(interaction)
        context.coordinator.interaction = interaction
        context.coordinator.task = Task { @MainActor in
            let analyzer = ImageAnalyzer()
            let config = ImageAnalyzer.Configuration([.text, .machineReadableCode])
            if let analysis = try? await analyzer.analyze(image, configuration: config) {
                interaction.analysis = analysis
                interaction.preferredInteractionTypes = Self.types
            }
        }
        return v
    }

    func updateUIView(_ v: UIImageView, context: Context) {}

    static func dismantleUIView(_ v: UIImageView, coordinator: Coordinator) { coordinator.task?.cancel() }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var interaction: ImageAnalysisInteraction?
        var task: Task<Void, Never>?
    }
}

// MARK: - 4. Vision lab

private struct VisionLabToolView: View {
    @State private var image: UIImage?
    @State private var selected: VisionTask = .classify
    @State private var results: [VisionTask: VisionLabResult] = [:]
    @State private var running: Set<VisionTask> = []
    @State private var showMaskOnly = false
    @State private var runAllProgress: (done: Int, total: Int)?

    var body: some View {
        TBPage(title: L("Vision Lab"), api: "Vision · VNClassifyImageRequest · VNGenerateForegroundInstanceMaskRequest") {
            TBPanel(title: L("Image"), icon: "photo", accent: TB.ai) {
                AIImageInput(image: $image)
                if let image {
                    let r = results[selected]
                    AIOverlayImage(image: image, overlays: r?.overlays ?? [], mask: r?.mask,
                                   maskOnly: (showMaskOnly || selected == .subjectLift) && r?.mask != nil)
                    if r?.mask != nil, selected != .subjectLift {
                        Toggle(L("Show mask only"), isOn: $showMaskOnly).tint(TB.ai).font(.footnote)
                    }
                }
            }
            tasksPanel
            resultPanel
            if results.count > 1 || runAllProgress != nil { allResultsPanel }
        }
        .onChange(of: image) { _, _ in results = [:]; Task { await run(selected) } }
        .onChange(of: selected) { _, t in
            showMaskOnly = false
            if results[t] == nil { Task { await run(t) } }
        }
    }

    private var tasksPanel: some View {
        TBPanel(title: L("Analyses"), icon: "square.grid.2x2", accent: TB.ai) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(VisionTask.allCases) { t in
                    Button {
                        selected = t
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: t.icon)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(LS(t.title)).lineLimit(3).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                                if let h = Self.headline(results[t]) {
                                    Text(LS(h)).font(.caption2).lineLimit(1).foregroundStyle(selected == t ? .black.opacity(0.7) : TB.ai)
                                }
                            }
                            Spacer(minLength: 0)
                            if running.contains(t) { ProgressView().controlSize(.mini) }
                            else if results[t]?.error != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                            else if results[t] != nil { Image(systemName: "checkmark").foregroundStyle(.green) }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(selected == t ? .black : (t.isAvailableOnThisOS ? .white : TB.dim))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(selected == t ? TB.ai : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            TBButton(title: runAllProgress.map { L("Running \($0.done)/\($0.total)…") } ?? L("Run all"),
                     icon: "play.rectangle.on.rectangle", accent: Color.white.opacity(0.75), busy: runAllProgress != nil) {
                Task { await runAll() }
            }
            .disabled(image == nil)
        }
    }

    private var resultPanel: some View {
        TBPanel(title: selected.title, icon: selected.icon, accent: TB.ai,
                trailing: results[selected].map { "\(Int($0.ms)) ms" }) {
            Text(selected.api).font(TB.mono(11)).foregroundStyle(TB.dim)
            AILatestProfile(tool: "vision", task: selected.title)
            if !selected.isAvailableOnThisOS {
                TBLimitNote(text: L("Requires iOS \(selected.minOS); this device runs iOS \(UIDevice.current.systemVersion)."))
            } else if image == nil {
                Text(L("Pick a photo to analyze.")).font(.footnote).foregroundStyle(TB.dim)
            } else if let r = results[selected] {
                AIErrorNote(text: r.error.map { L("\($0)\n(Some Vision models are unavailable in the simulator.)") })
                ForEach(Array(r.lines.enumerated()), id: \.offset) { _, line in
                    Text(LS(line)).font(TB.mono(12)).foregroundStyle(.white).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ProgressView().tint(TB.ai)
            }
        }
    }

    /// One-line summary shown on each task button and in the all-results list.
    static func headline(_ r: VisionLabResult?) -> String? {
        guard let r else { return nil }
        if r.error != nil { return "failed" }
        guard let first = r.lines.first else { return L("no result") }
        return first.count > 34 ? String(first.prefix(34)) + "…" : first
    }

    private func runAll() async {
        let tasks = VisionTask.allCases.filter(\.isAvailableOnThisOS)
        runAllProgress = (0, tasks.count)
        for (i, t) in tasks.enumerated() {
            await run(t)
            runAllProgress = (i + 1, tasks.count)
        }
        runAllProgress = nil
    }

    private var allResultsPanel: some View {
        let done = VisionTask.allCases.compactMap { results[$0] }
        let failed = done.filter { $0.error != nil }.count
        let total = done.reduce(0.0) { $0 + $1.ms }
        return TBPanel(title: L("All results"), icon: "list.bullet.rectangle", accent: TB.ai,
                       trailing: L("\(done.count - failed) ok · \(failed) failed · \(Int(total)) ms")) {
            ForEach(VisionTask.allCases) { t in
                if let r = results[t] {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.api).font(TB.mono(10)).foregroundStyle(TB.dim)
                            if let e = r.error { Text(LS(e)).font(.caption).foregroundStyle(.orange) }
                            ForEach(Array(r.lines.enumerated()), id: \.offset) { _, l in
                                Text(LS(l)).font(TB.mono(11)).foregroundStyle(.white).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if !r.overlays.isEmpty || r.mask != nil {
                                Button(L("Show on image")) { selected = t }.buttonStyle(.bordered).tint(TB.ai).frame(minHeight: 44)
                            }
                            AILatestProfile(tool: "vision", task: t.title)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: r.error == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(r.error == nil ? .green : .orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(LS(t.title)).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                                Text(Self.headline(r) ?? "").font(.caption2).foregroundStyle(TB.dim).lineLimit(1)
                            }
                            Spacer()
                            Text("\(Int(r.ms)) ms").font(TB.mono(10)).foregroundStyle(TB.dim)
                        }
                    }
                    .tint(TB.ai)
                } else if !t.isAvailableOnThisOS {
                    HStack {
                        Image(systemName: "minus.circle").foregroundStyle(TB.dim)
                        Text(LS(t.title)).font(.footnote).foregroundStyle(TB.dim)
                        Spacer()
                        Text(L("iOS \(t.minOS)+")).font(TB.mono(10)).foregroundStyle(TB.dim)
                    }
                    .frame(minHeight: 36)
                }
            }
        }
    }

    private func run(_ t: VisionTask) async {
        guard let image, t.isAvailableOnThisOS, !running.contains(t) else { return }
        running.insert(t)
        let r = await AIProfiler.shared.measure(tool: "vision", task: t.title) { await VisionLab.run(t, image: image) }
        results[t] = r
        running.remove(t)
    }
}

// MARK: - 5. Natural Language

private struct NaturalLanguageToolView: View {
    @State private var text = "Tim Cook presented the new iPhone in Cupertino on Monday. The cameras are amazing, but the battery life is disappointing."
    @State private var hypotheses: [(String, Double)] = []
    @State private var tokens: [String] = []
    @State private var unit: NLTokenUnit = .word
    @State private var tagged: [NLLab.TaggedToken] = []
    @State private var sentiment: Double?
    @State private var wordA = "phone"
    @State private var wordB = "camera"
    @State private var sentenceB = "The new handset has excellent cameras but poor battery."
    @State private var embedLines: [String] = []
    @State private var contextual: NLLab.ContextualInfo?
    @State private var contextualStatus = ""
    @State private var busy = false

    private var language: NLLanguage { NLLab.dominantLanguage(text) ?? .english }

    var body: some View {
        TBPage(title: L("Natural Language"), api: "NaturalLanguage · NLTagger · NLLanguageRecognizer · NLEmbedding") {
            TBPanel(title: L("Input"), icon: "text.alignleft", accent: TB.ai) {
                AITextEditor(text: $text)
                TBButton(title: L("Analyze"), icon: "wand.and.stars", accent: TB.ai) { analyze() }
            }
            AILatestProfile(tool: "language")
            languagePanel
            sentimentPanel
            tokensPanel
            tagsPanel
            embeddingsPanel
            contextualPanel
        }
        .onAppear { analyze() }
    }

    private func analyze() {
        let run = AIProfiler.shared.begin(tool: "language", task: L("Analyze text"))
        defer { AIProfiler.shared.end(run) }
        hypotheses = NLLab.languageHypotheses(text)
        tokens = NLLab.tokens(text, unit: unit)
        tagged = NLLab.tag(text)
        sentiment = NLLab.sentiment(text)
        refreshContextualInfo()
    }

    private var languagePanel: some View {
        TBPanel(title: L("Language identification"), icon: "globe", accent: TB.ai, trailing: L("NLLanguageRecognizer")) {
            ForEach(Array(hypotheses.enumerated()), id: \.offset) { _, h in
                HStack {
                    Text(h.0).font(.footnote).foregroundStyle(.white)
                    Spacer()
                    ProgressView(value: h.1).tint(TB.ai).frame(width: 90)
                    Text(String(format: "%.1f%%", h.1 * 100)).font(TB.mono(11)).foregroundStyle(TB.dim).frame(width: 56, alignment: .trailing)
                }
            }
        }
    }

    private var sentimentPanel: some View {
        TBPanel(title: L("Sentiment"), icon: "face.smiling", accent: TB.ai, trailing: L("NLTagger .sentimentScore")) {
            if let s = sentiment {
                HStack {
                    Text(s > 0.2 ? L("Positive") : (s < -0.2 ? L("Negative") : L("Neutral"))).font(.headline)
                        .foregroundStyle(s > 0.2 ? .green : (s < -0.2 ? .red : .yellow))
                    Spacer()
                    Text(String(format: "%+.2f", s)).font(TB.mono(18, .bold)).foregroundStyle(.white)
                }
                ProgressView(value: (s + 1) / 2).tint(s >= 0 ? .green : .red)
                    .accessibilityLabel(L("Sentiment from negative to positive"))
            } else {
                TBLimitNote(text: L("No sentiment model for this language."))
            }
        }
    }

    private var tokensPanel: some View {
        TBPanel(title: L("Tokenization"), icon: "scissors", accent: TB.ai, trailing: L("\(tokens.count) tokens")) {
            BadgeRows(spacing: 8) {
                AIChip(title: L("Words"), selected: unit == .word) { unit = .word; tokens = NLLab.tokens(text, unit: .word) }
                AIChip(title: L("Sentences"), selected: unit == .sentence) { unit = .sentence; tokens = NLLab.tokens(text, unit: .sentence) }
                AIChip(title: L("Paragraphs"), selected: unit == .paragraph) { unit = .paragraph; tokens = NLLab.tokens(text, unit: .paragraph) }
            }
            TBConsole(lines: tokens.enumerated().map { "\($0.offset + 1)\t\($0.element)" }, accent: TB.ai, minHeight: 80)
        }
    }

    private var tagsPanel: some View {
        TBPanel(title: L("Tagging · lemma · entities"), icon: "tag", accent: TB.ai, trailing: L("NLTagger")) {
            ForEach(tagged) { t in
                HStack(spacing: 8) {
                    Text(t.token).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    Text(Self.wordClass(t.lexical)).font(TB.mono(10)).foregroundStyle(TB.ai)
                    if t.lemma.lowercased() != t.token.lowercased() {
                        Text("→ \(t.lemma)").font(TB.mono(10)).foregroundStyle(TB.dim)
                    }
                    Spacer()
                    if let e = t.entity { TBPill(text: e, color: .orange) }
                }
            }
        }
    }

    private static func wordClass(_ tag: String) -> String {
        switch tag {
        case "Noun": L("Noun", meaning: "word class")
        case "Verb": L("Verb", meaning: "word class")
        case "Adjective": L("Adjective", meaning: "word class")
        case "Adverb": L("Adverb", meaning: "word class")
        case "Pronoun": L("Pronoun", meaning: "word class")
        case "Determiner": L("Determiner", meaning: "word class")
        case "Particle": L("Particle", meaning: "word class")
        case "Preposition": L("Preposition", meaning: "word class")
        case "Number": L("Number", meaning: "word class")
        case "Conjunction": L("Conjunction", meaning: "word class")
        case "Interjection": L("Interjection", meaning: "word class")
        case "Classifier": L("Classifier", meaning: "word class")
        case "Idiom": L("Idiom", meaning: "word class")
        case "OtherWord": L("Other word", meaning: "word class")
        default: tag
        }
    }

    private var embeddingsPanel: some View {
        TBPanel(title: L("Embeddings"), icon: "point.3.connected.trianglepath.dotted", accent: TB.ai, trailing: L("NLEmbedding")) {
            HStack {
                TBField(placeholder: L("word A"), text: $wordA, keyboard: .default)
                TBField(placeholder: L("word B"), text: $wordB, keyboard: .default)
            }
            TBField(placeholder: L("Compare input with sentence…"), text: $sentenceB, keyboard: .default)
            TBButton(title: L("Compare"), icon: "arrow.left.arrow.right", accent: Color.white.opacity(0.75)) {
                var out: [String] = []
                let lang = language
                if let d = NLLab.wordDistance(wordA, wordB, language: lang) {
                    out.append(L("Word cosine distance \(wordA)↔\(wordB): \(String(format: "%.3f", d))  (0 = identical, 2 = opposite)"))
                } else {
                    out.append(L("Word embedding: unavailable for \(lang.rawValue) or word not in vocabulary."))
                }
                if let n = NLLab.wordNeighbors(wordA, language: lang), !n.isEmpty {
                    out.append(L("Neighbors of “\(wordA)”: ") + n.map { "\($0.0) (\(String(format: "%.2f", $0.1)))" }.joined(separator: ", "))
                }
                if let d = NLLab.sentenceDistance(text, sentenceB, language: lang) {
                    out.append(L("Sentence distance (input ↔ sentence): \(String(format: "%.3f", d))"))
                } else {
                    out.append(L("Sentence embedding: unavailable for \(lang.rawValue)."))
                }
                embedLines = out
            }
            ForEach(Array(embedLines.enumerated()), id: \.offset) { _, l in
                Text(l).font(TB.mono(11)).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var contextualPanel: some View {
        TBPanel(title: L("Contextual embedding"), icon: "brain", accent: TB.ai, trailing: L("NLContextualEmbedding · iOS 17")) {
            if let c = contextual {
                TBRow(label: L("Model"), value: c.modelID)
                TBRow(label: L("Dimension · max tokens"), value: "\(c.dimension) · \(c.maxSequence)")
                TBRow(label: L("Assets"), value: c.hasAssets ? L("Installed") : L("Not downloaded"), accent: c.hasAssets ? .green : .yellow)
                if !c.hasAssets {
                    TBButton(title: L("Download model assets (system)"), icon: "arrow.down.circle", accent: TB.ai, busy: busy) {
                        Task {
                            guard let e = NLLab.contextual(for: language) else { return }
                            busy = true
                            contextualStatus = await NLLab.requestContextualAssets(e)
                            busy = false
                            refreshContextualInfo()
                        }
                    }
                } else {
                    TBButton(title: L("Similarity: input ↔ sentence"), icon: "function", accent: Color.white.opacity(0.75), busy: busy) {
                        Task {
                            guard let e = NLLab.contextual(for: language) else { return }
                            busy = true
                            let lang = language, a = text, b = sentenceB
                            let result = await Task.detached { () -> String in
                                do {
                                    let (sim, la, lb) = try NLLab.contextualSimilarity(e, a, b, language: lang)
                                    return L("Cosine similarity \(String(format: "%.3f", sim)) (mean-pooled; \(la) & \(lb) tokens)")
                                } catch { return L("Error: \(error.localizedDescription)") }
                            }.value
                            contextualStatus = result
                            busy = false
                        }
                    }
                }
            } else {
                TBLimitNote(text: L("No contextual embedding model for \(language.rawValue)."))
            }
            if !contextualStatus.isEmpty {
                Text(LS(contextualStatus)).font(TB.mono(11)).foregroundStyle(.white)
            }
        }
    }

    private func refreshContextualInfo() {
        contextual = NLLab.contextual(for: language).map(NLLab.contextualInfo)
    }
}

// MARK: - 6. Translation

private struct TranslationToolView: View {
    var body: some View {
        TBPage(title: L("Translation"), api: "Translation · TranslationSession · LanguageAvailability") {
            #if canImport(Translation)
            if #available(iOS 18, *) {
                TranslationSessionPanel()
            } else {
                TBLimitNote(text: L("Programmatic TranslationSession needs iOS 18; this device runs iOS \(UIDevice.current.systemVersion)."))
            }
            if #available(iOS 17.4, *) {
                TranslationSheetPanel()
            } else {
                TBLimitNote(text: L("The system translation sheet needs iOS 17.4."))
            }
            #else
            TBLimitNote(text: L("The Translation framework isn't available in this build."))
            #endif
            AILatestProfile(tool: "translation")
            TBLimitNote(text: L("Translation runs fully on-device once a language pack is installed. Missing packs are downloaded by iOS after you confirm its prompt. The simulator often can't download packs."), icon: "lock.iphone")
        }
    }
}

#if canImport(Translation)
@available(iOS 17.4, *)
private struct TranslationSheetPanel: View {
    @State private var text = "Le capteur de pression mesure l'altitude relative."
    @State private var show = false

    var body: some View {
        TBPanel(title: L("System translation sheet"), icon: "rectangle.on.rectangle", accent: TB.ai, trailing: L(".translationPresentation")) {
            TBField(placeholder: L("Text"), text: $text, keyboard: .default)
            TBButton(title: L("Show translation sheet"), icon: "translate", accent: Color.white.opacity(0.75)) { show = true }
                .translationPresentation(isPresented: $show, text: text) { replacement in
                    text = replacement
                }
        }
    }
}

@available(iOS 18, *)
private struct TranslationSessionPanel: View {
    @State private var source = "The barometer measures air pressure, which the phone uses to estimate relative altitude."
    @State private var output = ""
    @State private var languages: [Locale.Language] = []
    @State private var sourceID = ""      // "" = auto-detect
    @State private var targetID = ""
    @State private var status = ""
    @State private var packInstalled = false
    @State private var config: TranslationSession.Configuration?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        TBPanel(title: L("Translation session"), icon: "translate", accent: TB.ai, trailing: L("\(languages.count) languages")) {
            AITextEditor(text: $source, minHeight: 90)
            Picker(L("From"), selection: $sourceID) {
                Text(L("Detect automatically")).tag("")
                ForEach(languages, id: \.maximalIdentifier) { l in Text(Self.name(l)).tag(l.maximalIdentifier) }
            }
            .pickerStyle(.menu).tint(TB.ai)
            Picker(L("To"), selection: $targetID) {
                ForEach(languages, id: \.maximalIdentifier) { l in Text(Self.name(l)).tag(l.maximalIdentifier) }
            }
            .pickerStyle(.menu).tint(TB.ai)
            TBRow(label: L("Pair status"), value: status.isEmpty ? "—" : status,
                  accent: packInstalled ? .green : .yellow)
            AdaptiveCardGrid(minWidth: 136, spacing: 10) {
                TBButton(title: L("Translate"), icon: "arrow.right", accent: TB.ai, busy: busy) { trigger() }
                TBButton(title: L("Check"), icon: "checkmark.shield", accent: Color.white.opacity(0.7)) {
                    Task { await checkStatus() }
                }
                .frame(maxWidth: 130)
            }
            AIErrorNote(text: error)
            if !output.isEmpty {
                Text(output).font(.system(size: 16)).foregroundStyle(.white).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .translationTask(config) { session in
            await run(session)
        }
        .task {
            languages = await LanguageAvailability().supportedLanguages.sorted { Self.name($0) < Self.name($1) }
            if targetID.isEmpty {
                let preferred = Locale.current.language
                targetID = languages.first(where: { $0.languageCode == preferred.languageCode && $0.languageCode != "en" })?.maximalIdentifier
                    ?? languages.first(where: { $0.languageCode == "es" })?.maximalIdentifier
                    ?? languages.first?.maximalIdentifier ?? ""
            }
            await checkStatus()
        }
        .onChange(of: targetID) { _, _ in Task { await checkStatus() } }
        .onChange(of: sourceID) { _, _ in Task { await checkStatus() } }
    }

    static func name(_ l: Locale.Language) -> String {
        ScreenText.names.localizedString(forIdentifier: l.minimalIdentifier) ?? l.minimalIdentifier
    }

    private var sourceLang: Locale.Language? { sourceID.isEmpty ? nil : Locale.Language(identifier: sourceID) }
    private var targetLang: Locale.Language? { targetID.isEmpty ? nil : Locale.Language(identifier: targetID) }

    private func checkStatus() async {
        let a = LanguageAvailability()
        do {
            let st: LanguageAvailability.Status
            if let s = sourceLang {
                st = await a.status(from: s, to: targetLang)
            } else {
                st = try await a.status(for: source, to: targetLang)
            }
            packInstalled = st == .installed
            switch st {
            case .installed: status = "Installed (on-device)"
            case .supported: status = "Supported · pack not downloaded"
            case .unsupported: status = "Unsupported pair"
            @unknown default: status = L("Unknown")
            }
        } catch {
            packInstalled = false
            status = L("Couldn't detect source language")
        }
    }

    private func trigger() {
        error = nil
        busy = true
        if config == nil || config?.source != sourceLang || config?.target != targetLang {
            config = .init(source: sourceLang, target: targetLang)
        } else {
            config?.invalidate()
        }
    }

    private func run(_ session: TranslationSession) async {
        let prof = AIProfiler.shared.begin(tool: "translation", task: L("Translate text"))
        defer { AIProfiler.shared.end(prof) }
        do {
            // Both calls show the system download prompt if a language pack is missing.
            // prepareTranslation() throws unableToIdentifyLanguage when the source is nil
            // (auto-detect), so only call it with an explicit source; translate() handles detection.
            if sourceLang != nil { try await session.prepareTranslation() }
            let r = try await session.translate(source)
            output = r.targetText
            packInstalled = true
            status = L("Installed (on-device) · \(Self.name(r.sourceLanguage)) → \(Self.name(r.targetLanguage))")
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}
#endif

// MARK: - 7. Apple Intelligence LLM

private struct LLMToolView: View {
    @EnvironmentObject private var sensorManager: SensorManager

    var body: some View {
        TBPage(title: L("Apple Intelligence"), api: "FoundationModels · LanguageModelSession · SystemLanguageModel") {
            #if canImport(FoundationModels)
            if #available(iOS 26, *) {
                LLMPanel(snapshot: AISensorSnapshot.make(sensorManager))
            } else {
                unavailable
            }
            #else
            unavailable
            #endif
        }
    }

    private var unavailable: some View {
        TBPanel(title: L("Foundation Models"), icon: AISymbol.intelligence, accent: TB.ai) {
            TBLimitNote(text: L("The on-device Apple Intelligence model (FoundationModels) requires iOS 26 on an Apple Intelligence–capable device. This device runs iOS \(UIDevice.current.systemVersion)."))
        }
    }
}

/// Real, live readings from the app's sensor managers (no fabricated values).
private enum AISensorSnapshot {
    static func make(_ sm: SensorManager) -> @Sendable () async -> [String: String] {
        { [weak sm] in
            guard let sm else { return [:] }
            return await values(sm)
        }
    }

    @MainActor
    static func values(_ sm: SensorManager) -> [String: String] {
        var v: [String: String] = [:]
        let sys = sm.systemManager
        if sys.batteryLevel >= 0, sys.isBatteryMonitoringEnabled {
            v["battery"] = "\(Int((sys.batteryLevel * 100).rounded()))% (\(sys.batteryStateKey.replacingOccurrences(of: "battery.", with: "")))"
        } else {
            v["battery"] = "no data (battery monitoring unavailable)"
        }
        v["thermal"] = sys.thermalStateKey.replacingOccurrences(of: "thermal.", with: "")
        let m = sm.motionManager
        if m.isRunning {
            let d = 180 / Double.pi
            v["motion"] = String(format: "roll %.0f°, pitch %.0f°, yaw %.0f°; acceleration x %.2f y %.2f z %.2f g",
                                 m.roll * d, m.pitch * d, m.yaw * d, m.accX, m.accY, m.accZ)
        } else {
            v["motion"] = "no data (motion updates not running)"
        }
        let env = sm.environmentManager
        if env.isAltimeterAvailable, env.pressure > 0 {
            v["pressure"] = String(format: "%.2f kPa, relative altitude %.1f m", env.pressure, env.relativeAltitude)
        } else {
            v["pressure"] = "no data (barometer unavailable)"
        }
        let loc = sm.locationManager
        if loc.hasFix {
            v["location"] = String(format: "lat %.4f, lon %.4f, altitude %.0f m, ±%.0f m", loc.latitude, loc.longitude, loc.altitude, loc.horizontalAccuracy)
        } else {
            v["location"] = "no fix"
        }
        let steps = sm.healthManager.stepCount
        v["steps"] = steps > 0 ? "\(Int(steps)) steps today" : "no data"
        return v
    }
}

#if canImport(FoundationModels)
@available(iOS 26, *)
private struct LLMPanel: View {
    @StateObject private var llm: LLMChatEngine
    @State private var prompt = ""
    @FocusState private var focused: Bool

    init(snapshot: @escaping @Sendable () async -> [String: String]) {
        _llm = StateObject(wrappedValue: LLMChatEngine(snapshot: snapshot))
    }

    var body: some View {
        Group {
            availabilityPanel
            if llm.model.isAvailable {
                configPanel
                chatPanel
                AILatestProfile(tool: "llm")
                digestPanel
            }
        }
        .onAppear { llm.prewarm() }
        .aiProfileSession(tool: "llm", task: L("Generate response"), active: llm.isResponding)
        .onDisappear { llm.stop() }
    }

    private var availabilityPanel: some View {
        let (state, detail) = LLMAvailability.describe(llm.availability)
        return TBPanel(title: L("System language model"), icon: AISymbol.intelligence, accent: TB.ai) {
            HStack {
                Text(L("Availability")).font(.footnote).foregroundStyle(TB.dim)
                Spacer()
                AIStatePill(state: state)
            }
            Text(LS(detail)).font(.footnote).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            if llm.model.isAvailable {
                TBRow(label: L("Context window"), value: L("\(llm.model.contextSize) tokens"))
                TBRow(label: L("Languages"), value: "\(llm.model.supportedLanguages.count)")
            }
            if state == .limited {
                TBButton(title: L("Open Settings"), icon: "gear", accent: Color.white.opacity(0.6)) { AIPermissions.openSettings() }
            }
            #if targetEnvironment(simulator)
            TBLimitNote(text: L("The simulator uses the host Mac's Apple Intelligence model only when the Mac itself has Apple Intelligence enabled."))
            #endif
        }
    }

    private var configPanel: some View {
        TBPanel(title: L("Session"), icon: "slider.horizontal.3", accent: TB.ai) {
            Text(L("Instructions")).font(.footnote).foregroundStyle(TB.dim)
            AITextEditor(text: $llm.instructions, minHeight: 70)
            Toggle(L("Tool calling: readSensor (live values)"), isOn: $llm.useTool).tint(TB.ai).font(.footnote)
            Text(L("Changing instructions or tools starts a fresh session.")).font(.caption2).foregroundStyle(TB.dim)
        }
    }

    private var chatPanel: some View {
        TBPanel(title: L("Chat (streaming)"), icon: "bubble.left.and.bubble.right", accent: TB.ai,
                trailing: llm.isResponding ? L("GENERATING") : nil) {
            if llm.messages.isEmpty {
                Text(L("Try: “What's my battery level and is the phone lying flat?”")).font(.footnote).foregroundStyle(TB.dim)
            }
            ForEach(llm.messages) { m in
                AIChatBubble(message: m)
            }
            AIErrorNote(text: llm.errorText)
            HStack(spacing: 8) {
                TextField(L("Ask the on-device model…"), text: $prompt, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .padding(10)
                    .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                    .submitLabel(.send)
                    .onSubmit(send)
                Button(action: llm.isResponding ? llm.stop : send) {
                    Image(systemName: llm.isResponding ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(TB.ai)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(llm.isResponding ? L("Stop generating") : L("Send"))
            }
            Button(L("Reset conversation"), role: .destructive) { llm.reset() }
                .font(.footnote).frame(minHeight: 44)
        }
    }

    private func send() {
        llm.send(prompt)
        prompt = ""
        focused = false
    }

    private var digestPanel: some View {
        TBPanel(title: L("Structured output"), icon: "curlybraces", accent: TB.ai, trailing: L("@Generable SensorDigest")) {
            Text(L("Feeds the live sensor readings to the model and asks it to fill a typed Swift struct (guided generation)."))
                .font(.caption).foregroundStyle(TB.dim)
            TBButton(title: L("Summarize my sensors"), icon: "sparkles", accent: TB.ai, busy: llm.digestBusy) {
                Task { await llm.summarizeSensors() }
            }
            if let d = llm.digest {
                TBRow(label: "headline", value: d.headline, translates: false)
                TBRow(label: "likelyContext", value: d.likelyContext, translates: false)
                TBRow(label: L("battery"), value: d.battery, translates: false)
                TBRow(label: L("confidence"), value: "\(d.confidence)")
                ForEach(Array(d.observations.enumerated()), id: \.offset) { i, o in
                    TBRow(label: L("observations[\(i)]"), value: o, translates: false)
                }
            }
        }
    }
}

@available(iOS 26, *)
private struct AIChatBubble: View {
    let message: LLMChatEngine.Message

    var body: some View {
        switch message.role {
        case .system:
            Text(message.text).font(.caption2).foregroundStyle(TB.dim).frame(maxWidth: .infinity)
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(message.text).font(.subheadline).foregroundStyle(.black)
                    .padding(10).background(TB.ai, in: RoundedRectangle(cornerRadius: 14))
            }
        case .assistant, .tool:
            HStack {
                Text(message.text.isEmpty ? "…" : message.text).font(.subheadline).foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(10).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                Spacer(minLength: 40)
            }
        }
    }
}
#endif

// MARK: - 8. Sound classification

private struct SoundClassifierToolView: View {
    private enum Source: String, CaseIterable, Identifiable { case mic = "Microphone", file = "Audio file"; var id: String { rawValue } }

    @StateObject private var engine = SoundClassifierEngine()
    @State private var micState = AIPermissions.microphone
    @State private var source: Source = .mic
    @State private var threshold = 0.5
    @State private var importing = false
    @State private var showAllChunks = false

    var body: some View {
        TBPage(title: L("Sound Classification"), api: "SoundAnalysis · SNClassifySoundRequest · SNAudioStreamAnalyzer · SNAudioFileAnalyzer", sectioned: true) {
            Picker(L("Source"), selection: $source) {
                ForEach(Source.allCases) { Text(LS($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(engine.isRunning || engine.isAnalyzingFile)
            TBPanelGrid {
                if source == .mic { livePanel } else { filePanel }
                AILatestProfile(tool: "sound")
                if !engine.chunks.isEmpty {
                    timelinePanel
                    summaryPanel
                    chunksPanel
                }
                permissionsPanel
            }
        }
        .onDisappear { engine.stop() }
        .aiProfileSession(tool: "sound", task: L("Live classification"), active: engine.isRunning)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie, .mpeg4Audio, .wav, .mp3]) { result in
            switch result {
            case .success(let url): Task { await engine.classify(fileURL: url) }
            case .failure(let e): engine.errorText = e.localizedDescription
            }
        }
    }

    // MARK: Sources

    private var livePanel: some View {
        TBPanel(title: L("Live classifier"), icon: "ear.badge.waveform", accent: TB.ai,
                trailing: engine.isRunning ? L("LISTENING") : L("\(engine.knownCount) classes")) {
            AILevelMeter(level: engine.level)
            TBButton(title: engine.isRunning ? L("Stop") : L("Start listening"), icon: engine.isRunning ? "stop.fill" : "mic.fill",
                     accent: engine.isRunning ? .red : TB.ai) {
                Task { await engine.toggle(); micState = AIPermissions.microphone }
            }
            AIErrorNote(text: engine.errorText)
            nowPlaying(idleText: engine.isRunning ? L("Listening… results every ~\(String(format: "%.1f", engine.windowSeconds / 2)) s") : L("Start to classify ambient sound."))
        }
    }

    private var filePanel: some View {
        TBPanel(title: L("Audio file"), icon: "waveform.badge.magnifyingglass", accent: TB.ai,
                trailing: engine.isAnalyzingFile ? L("ANALYZING") : nil) {
            Text(L("Pick any audio (or video) file from Files. It is analysed on this device in the same ~\(String(format: "%.1f", engine.windowSeconds)) s windows as the microphone."))
                .font(.footnote).foregroundStyle(TB.dim)
            if engine.isAnalyzingFile {
                ProgressView(value: engine.fileProgress ?? 0).tint(TB.ai)
                Text("\(LS(engine.sourceName)) · \(Int((engine.fileProgress ?? 0) * 100))%").font(TB.mono(11)).foregroundStyle(TB.dim)
                TBButton(title: L("Cancel"), icon: "xmark", accent: .red) { engine.cancelFile() }
            } else {
                TBButton(title: L("Choose audio file…"), icon: "folder", accent: TB.ai) { importing = true }
            }
            AIErrorNote(text: engine.errorText)
            if !engine.isAnalyzingFile, !engine.chunks.isEmpty { Text(L("Analysed: \(LS(engine.sourceName))")).font(.caption).foregroundStyle(TB.dim) }
        }
    }

    @ViewBuilder
    private func nowPlaying(idleText: String) -> some View {
        if engine.labels.isEmpty {
            Text(LS(idleText)).font(.footnote).foregroundStyle(TB.dim)
        }
        ForEach(engine.labels) { l in
            HStack {
                Text(SoundTimeline.pretty(l.id)).font(.footnote).foregroundStyle(.white)
                Spacer()
                ProgressView(value: l.confidence).tint(TB.ai).frame(width: 110)
                Text("\(Int(l.confidence * 100))%").font(TB.mono(11)).foregroundStyle(TB.dim).frame(width: 40, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Timeline / history

    private var segments: [SoundSegment] { SoundTimeline.segments(engine.chunks, threshold: threshold) }

    private var timelinePanel: some View {
        let segs = segments
        let labels = Array(Set(segs.map(\.label))).sorted()
        let total = max(engine.chunks.last?.end ?? 1, 1)
        return TBPanel(title: L("Timeline"), icon: "chart.bar.xaxis", accent: TB.ai,
                       trailing: L("\(SoundTimeline.clock(total)) · \(engine.chunks.count) windows")) {
            if segs.isEmpty {
                Text(L("No sound above \(Int(threshold * 100))% yet — lower the threshold to see more."))
                    .font(.footnote).foregroundStyle(TB.dim)
            } else {
                Chart(segs) { s in
                    BarMark(xStart: .value(L("Start"), s.start), xEnd: .value(L("End"), max(s.end, s.start + 0.2)),
                            y: .value(L("Sound"), SoundTimeline.pretty(s.label)), height: .fixed(14))
                        .foregroundStyle(by: .value(L("Sound"), SoundTimeline.pretty(s.label)))
                        .opacity(0.45 + 0.55 * s.meanConfidence)
                }
                .chartLegend(.hidden)
                .chartXScale(domain: 0...total)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { v in
                    AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(SoundTimeline.clock(d)).font(.caption2) } }
                } }
                .frame(height: CGFloat(min(max(labels.count, 2), 10)) * 30 + 40)
                .accessibilityLabel(L("Timeline of detected sounds"))
            }
            HStack {
                Text(L("Min confidence")).font(.footnote).foregroundStyle(TB.dim)
                Slider(value: $threshold, in: 0.1...0.95, step: 0.05).tint(TB.ai)
                Text("\(Int(threshold * 100))%").font(TB.mono(11)).foregroundStyle(.white).frame(width: 40, alignment: .trailing)
            }
        }
    }

    private var summaryPanel: some View {
        let sum = SoundTimeline.summary(engine.chunks, threshold: threshold)
        return TBPanel(title: L("What was heard"), icon: "list.number", accent: TB.ai, trailing: L("\(sum.count) sounds")) {
            ForEach(sum.prefix(12)) { s in
                HStack {
                    Text(SoundTimeline.pretty(s.label)).font(.footnote).foregroundStyle(.white)
                    Spacer()
                    Text(L("\(String(format: "%.1f", s.seconds)) s · peak \(Int(s.peak * 100))% · \(SoundTimeline.clock(s.firstSeen))–\(SoundTimeline.clock(s.lastSeen))"))
                        .font(TB.mono(10)).foregroundStyle(TB.dim)
                }
                .accessibilityElement(children: .combine)
            }
            if sum.isEmpty { Text(L("Nothing above the threshold.")).font(.footnote).foregroundStyle(TB.dim) }
        }
    }

    private var chunksPanel: some View {
        let ordered = engine.chunks.reversed() as [SoundChunk]
        let shown = showAllChunks ? ordered : Array(ordered.prefix(30))
        return TBPanel(title: L("Every window"), icon: "clock", accent: TB.ai, trailing: "\(engine.chunks.count)") {
            ForEach(shown) { c in
                DisclosureGroup {
                    ForEach(Array(c.scores.enumerated()), id: \.offset) { _, sc in
                        HStack {
                            Text(SoundTimeline.pretty(sc.label)).font(.caption).foregroundStyle(.white)
                            Spacer()
                            Text("\(Int(sc.confidence * 100))%").font(TB.mono(10)).foregroundStyle(TB.dim)
                        }
                    }
                } label: {
                    HStack {
                        Text("\(SoundTimeline.clock(c.start))–\(SoundTimeline.clock(c.end))").font(TB.mono(11)).foregroundStyle(TB.dim)
                        Text(c.top.map { SoundTimeline.pretty($0.label) } ?? "—").font(.footnote).foregroundStyle(.white).lineLimit(1)
                        Spacer()
                        Text(c.top.map { "\(Int($0.confidence * 100))%" } ?? "").font(TB.mono(11)).foregroundStyle(TB.ai)
                    }
                }
                .tint(TB.ai)
            }
            if ordered.count > 30 {
                Button(showAllChunks ? L("Show fewer") : L("Show all \(ordered.count)")) { showAllChunks.toggle() }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
            }
            HStack(spacing: 10) {
                ShareLink(item: SoundTimeline.csv(engine.chunks, source: engine.sourceName)) {
                    Label(L("Export CSV"), systemImage: "square.and.arrow.up").font(.footnote.weight(.bold)).frame(minHeight: 44)
                }
                .tint(TB.ai)
                Button(role: .destructive) { engine.clearTimeline() } label: {
                    Label(L("Clear"), systemImage: "trash").font(.footnote.weight(.bold)).frame(minHeight: 44)
                }
            }
        }
    }

    private var permissionsPanel: some View {
        TBPanel(title: L("Details"), icon: "hand.raised", accent: TB.ai) {
            if source == .mic {
                AIPermissionRow(title: L("Microphone"), state: micState) {
                    _ = await AIPermissions.requestMicrophone()
                    micState = AIPermissions.microphone
                }
            }
            TBRow(label: L("Classifier"), value: "SNClassifierIdentifier.version1")
            TBRow(label: L("Window"), value: LF("%.2f s · 50%% overlap", engine.windowSeconds))
            if source == .mic, !AIPermissions.hasMicrophoneHardware {
                TBLimitNote(text: L("No audio input route is available (the simulator has no microphone). Use Audio file instead."), icon: "mic.slash")
            }
        }
    }
}

// MARK: - 9. Capability overview

private struct AICapabilitiesView: View {
    @State private var caps: [AICapability] = []
    @State private var loading = true

    var body: some View {
        TBPage(title: L("AI Capabilities"), api: "FoundationModels.SystemLanguageModel.availability · Speech · Vision · NaturalLanguage") {
            TBPanel(title: L("Device"), icon: "iphone", accent: TB.ai) {
                TBRow(label: L("Model"), value: UIDevice.current.model)
                TBRow(label: "iOS", value: UIDevice.current.systemVersion)
                #if targetEnvironment(simulator)
                TBRow(label: L("Environment"), value: L("Simulator"), accent: .yellow)
                #endif
                TBRow(label: L("Microphone"), value: LS(AIPermissions.microphone.rawValue), accent: AIPermissions.microphone.color)
                TBRow(label: L("Camera"), value: LS(AIPermissions.camera.rawValue), accent: AIPermissions.camera.color)
                TBRow(label: L("Speech recognition"), value: LS(AIPermissions.speech.rawValue), accent: AIPermissions.speech.color)
                if [AIPermissions.microphone, AIPermissions.camera, AIPermissions.speech].contains(where: { $0 == .denied || $0 == .restricted }) {
                    TBButton(title: L("Open Settings"), icon: "gear", accent: Color.white.opacity(0.6)) { AIPermissions.openSettings() }
                }
            }
            if loading { ProgressView().tint(TB.ai) }
            ForEach(caps) { c in
                TBPanel {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(LS(c.engine)).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(c.api).font(TB.mono(10)).foregroundStyle(TB.ai)
                            Text(LS(c.detail)).font(.caption).foregroundStyle(TB.dim).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        AIStatePill(state: c.state)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            TBLimitNote(text: L("Status is read without prompting for permissions or loading models. Nothing on this screen uses the network."), icon: "info.circle")
        }
        .task {
            caps = await AICapabilities.probe()
            loading = false
        }
    }
}
