import SwiftUI
import UIKit

enum SignMotion: String, CaseIterable, Codable {
    case left, right, up, down, still
}

enum SignEffect: String, CaseIterable, Codable {
    case neon, led, fire, snow, water, rainbow, chrome, orbit
    case glass, liquid, iridescent, kinetic, splitFlap, emboss, letterpress, glitch
    case paper, risograph, plush, gold, echo, fireworks, neonTrail, starTrail

    var isTrail: Bool { self == .neonTrail || self == .starTrail }
}

/// Points are normalized independently on each axis of a 2:1 board.
/// A single point makes a dot. Width is relative to the board's height.
struct SignStroke: Codable, Equatable {
    var points: [CGPoint]
    var hue: Double
    var width: Double
}

struct SignDesign: Codable, Equatable {
    var text = "HELLO"
    var fontName = ""
    var size = 0.65
    var hue = 0.51
    var effect: SignEffect = .neon
    var motion: SignMotion = .left
    var speed = 80.0
    var strokes: [SignStroke] = []
    // Drafts saved before trail controls have neither key.
    var trailLength: Double?
    var trailSpeed: Double?

    static let characterLimit = 160
    static let strokeLimit = 256
    static let pointLimit = 16_384
    static let sizes = 0.2...1.0
    static let speeds = 20.0...300.0
    static let widths = 0.008...0.1
    static let trailLengths = 0.1...0.9
    static let trailSpeeds = 0.25...2.5

    var resolvedTrailLength: Double {
        get { trailLength ?? 0.35 }
        set { trailLength = newValue }
    }

    var resolvedTrailSpeed: Double {
        get { trailSpeed ?? 1 }
        set { trailSpeed = newValue }
    }

    var isEmpty: Bool {
        strokes.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // Bound a paste before the stage shapes the text, keeping composed
    // characters (including Thai vowel marks and emoji sequences) together.
    var message: String {
        get { text }
        set { text = String(newValue.prefix(Self.characterLimit)) }
    }
}

// MARK: - One private, on-device draft

actor SignDraftStore {
    static let shared = SignDraftStore()
    private let directory: URL
    private var file: URL { directory.appending(path: "draft.json") }

    init(directory: URL = URL.documentsDirectory.appending(path: "LightSign", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    func load() throws -> SignDesign? {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
        let design = try JSONDecoder().decode(SignDesign.self, from: data)
        guard isValid(design) else { throw CocoaError(.fileReadCorruptFile) }
        return design
    }

    func save(_ design: SignDesign) throws {
        guard isValid(design) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var folder = directory
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try folder.setResourceValues(settings)
        try JSONEncoder().encode(design).write(to: file, options: [.atomic, .completeFileProtection])
    }

    // Validate the stored geometry before passing it to the renderer.
    private func isValid(_ design: SignDesign) -> Bool {
        guard design.text.count <= SignDesign.characterLimit,
              SignDesign.sizes.contains(design.size), SignDesign.speeds.contains(design.speed),
              SignDesign.trailLengths.contains(design.resolvedTrailLength),
              SignDesign.trailSpeeds.contains(design.resolvedTrailSpeed),
              (0...1).contains(design.hue), design.strokes.count <= SignDesign.strokeLimit else { return false }
        var remaining = SignDesign.pointLimit
        for stroke in design.strokes {
            remaining -= stroke.points.count
            guard remaining >= 0, !stroke.points.isEmpty, SignDesign.widths.contains(stroke.width),
                  (0...1).contains(stroke.hue),
                  stroke.points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return false }
        }
        return true
    }
}

struct SignWords {
    let language: AppLanguage
    func callAsFunction(_ english: String, _ thai: String) -> String {
        language == .thai ? thai : english
    }
}

private enum SignTool: String, CaseIterable {
    case text, draw, effects, motion

    func title(_ words: SignWords) -> String {
        switch self {
        case .text: words("Text", "ข้อความ")
        case .draw: words("Draw", "วาด")
        case .effects: words("Effects", "เอฟเฟกต์")
        case .motion: words("Motion", "การเลื่อน")
        }
    }

    var icon: String {
        switch self {
        case .text: "textformat"
        case .draw: "pencil.tip"
        case .effects: "sparkles"
        case .motion: "arrow.left.and.right"
        }
    }
}

private enum SignEffectGroup: CaseIterable {
    case classic, glass, type, texture, light

    func title(_ words: SignWords) -> String {
        switch self {
        case .classic: words("Classics", "คลาสสิก")
        case .glass: words("Glass & metal", "กระจกและโลหะ")
        case .type: words("Lettering", "ตัวอักษร")
        case .texture: words("Textures", "พื้นผิว")
        case .light: words("Light & trails", "พลุและเส้นแสง")
        }
    }
}

private extension SignEffect {
    var group: SignEffectGroup {
        switch self {
        case .neon, .led, .fire, .snow, .water, .rainbow, .chrome, .orbit: .classic
        case .glass, .liquid, .iridescent: .glass
        case .kinetic, .splitFlap, .emboss, .letterpress, .glitch: .type
        case .paper, .risograph, .plush, .gold: .texture
        case .echo, .fireworks, .neonTrail, .starTrail: .light
        }
    }

    func title(_ words: SignWords) -> String {
        switch self {
        case .neon: words("Neon glow", "นีออน")
        case .led: words("Retro LED", "ไฟ LED")
        case .fire: words("Fire", "เปลวไฟ")
        case .snow: words("Snow", "หิมะ")
        case .water: words("Water", "สายน้ำ")
        case .rainbow: words("Rainbow", "สายรุ้ง")
        case .chrome: words("3D Chrome", "โครม 3D")
        case .orbit: words("3D Orbit", "วงโคจร 3D")
        case .glass: words("Frosted glass", "กระจกฝ้า")
        case .liquid: words("Liquid chrome", "โครมเหลว")
        case .iridescent: words("Iridescent", "โลหะสีรุ้ง")
        case .kinetic: words("Kinetic type", "อักษรเคลื่อนไหว")
        case .splitFlap: words("Split-flap", "ป้ายพลิก")
        case .emboss: words("Emboss", "ปั๊มนูน")
        case .letterpress: words("Letterpress", "ปั๊มจม")
        case .glitch: words("RGB glitch", "กลิตช์ RGB")
        case .paper: words("Paper cutout", "กระดาษตัด")
        case .risograph: words("Risograph", "พิมพ์ริโซ")
        case .plush: words("Puffy 3D", "ลูกโป่ง 3D")
        case .gold: words("Gold foil", "ฟอยล์ทอง")
        case .echo: words("Outline stack", "เส้นขอบซ้อน")
        case .fireworks: words("Fireworks", "พลุ")
        case .neonTrail: words("Neon trail", "เส้นนีออน")
        case .starTrail: words("Star trail", "เส้นแสงดาว")
        }
    }

    var badge: (icon: String, tint: Color) {
        switch self {
        case .neon: ("bolt.horizontal.fill", .pink)
        case .led: ("circle.grid.3x3.fill", .yellow)
        case .fire: ("flame.fill", .orange)
        case .snow: ("snowflake", .cyan)
        case .water: ("water.waves", .blue)
        case .rainbow: ("rainbow", .mint)
        case .chrome: ("cube.fill", .white)
        case .orbit: ("globe.americas.fill", .purple)
        case .glass: ("square.on.square", .cyan)
        case .liquid: ("drop.fill", .mint)
        case .iridescent: ("circle.hexagongrid.fill", .purple)
        case .kinetic: ("textformat.size", .pink)
        case .splitFlap: ("rectangle.split.1x2.fill", .yellow)
        case .emboss: ("square.3.layers.3d.top.filled", .cyan)
        case .letterpress: ("square.3.layers.3d.bottom.filled", .orange)
        case .glitch: ("waveform", .mint)
        case .paper: ("scissors", .orange)
        case .risograph: ("printer.fill", .pink)
        case .plush: ("balloon.fill", .purple)
        case .gold: ("seal.fill", .yellow)
        case .echo: ("square.stack.3d.up", .mint)
        case .fireworks: ("fireworks", .orange)
        case .neonTrail: ("scribble.variable", .pink)
        case .starTrail: ("sparkles", .cyan)
        }
    }

    func paletteNote(_ words: SignWords) -> String? {
        switch self {
        case .fire, .snow, .water, .gold:
            words("This effect uses its own colors. Switch to Neon glow to see your original colors.",
                  "เอฟเฟกต์นี้ใช้สีเฉพาะตัว เลือกนีออนเพื่อดูสีเดิม")
        case .rainbow:
            words("Rainbow cycles through the spectrum.", "สายรุ้งจะเปลี่ยนสีไปเรื่อย ๆ")
        default:
            nil
        }
    }
}

// MARK: - Editor

struct LightSignView: View {
    var draftStore: SignDraftStore = .shared
    @AppStorage("appLanguage") private var language: AppLanguage = .english
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @ScaledMetric(relativeTo: .footnote) private var effectWidth: CGFloat = 92
    @State private var design = SignDesign()
    @State private var signRotation = SignRotation()
    @State private var tool = SignTool.text
    @State private var inkHue = 0.93
    @State private var inkWidth = 0.035
    @State private var redo: [SignStroke] = []
    @State private var previewPlaying = false
    @State private var showingPlayer = false
    @FocusState private var editingText: Bool

    @State private var restored = false
    @State private var saved = SignDesign()
    @State private var pendingSave: Task<Void, Never>?
    @State private var draftError: String?

    private var words: SignWords { SignWords(language: language) }

    var body: some View {
        editorLayout
            .signWindow(signRotation)
            .background(TB.bg.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .tint(TB.network)
            .navigationTitle(words("LED Sign", "ป้ายไฟ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SignOrientationButton()
                }
            }
            .toolbarBackground(TB.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .disabled(!restored)
            .task { await restore() }
            .onChange(of: reduceMotion) { _, value in if value { previewPlaying = false } }
            .onChange(of: design) { scheduleSave() }
            .onChange(of: phase) { _, value in if value != .active { flushSave() } }
            .onDisappear { flushSave() }
            .fullScreenCover(isPresented: $showingPlayer) {
                SignPlayer(design: design, words: words, playing: !reduceMotion || previewPlaying)
            }
            .environment(signRotation)
    }

    private var editorLayout: some View {
        let margin: CGFloat = 14
        return GeometryReader { geometry in
            let size = geometry.size
            // The keyboard consumes height, but doesn't turn the window.
            // Keep the same columns while editing and shrink the preview instead.
            let window = signRotation.windowSize
            let insets = geometry.safeAreaInsets
            let containerWidth = size.width + 2 * margin + insets.leading + insets.trailing
            // Respect a smaller embedding container when the editor isn't window-wide.
            let shape = abs(window.width - containerWidth) < 1 ? window : size
            let wide = shape.width > shape.height && size.width >= 504
            // In short, nearly square windows put playback beside the sign.
            // Reserve room for a stroke and at least one row of controls.
            let compact = !wide && size.height < 390
            let gap: CGFloat = compact ? 6 : 14
            let layout = wide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                : AnyLayout(VStackLayout(spacing: gap))
            let width = wide ? min((size.width - 20) * 0.48, 680) : min(size.width, 760)
            let stackedHeight = compact ? max(44, size.height * 0.22) : min(width * 0.54 + 54, size.height * 0.40)
            let height = wide ? size.height : stackedHeight
            layout {
                preview(compact: compact)
                    .frame(width: width, height: max(0, height))
                editor(height: wide ? size.height : size.height - height - gap)
                    .frame(maxWidth: wide ? 580 : 760, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 8)
    }

    // Keep the whole design in view while editing ink, text or materials.
    // The effects still animate. Motion and the player use the actual scroll.
    private var previewDesign: SignDesign {
        var copy = design
        if tool == .draw || tool == .effects || editingText ||
            (tool == .text && (design.effect.isTrail || signRotation.mode != .auto)) {
            copy.motion = .still
        }
        return copy
    }

    private func preview(compact: Bool) -> some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 10))
        return layout {
            ZStack {
                Color.black
                if design.isEmpty {
                    Text(words("Enter a message or draw below", "พิมพ์ข้อความหรือวาดรูปด้านล่าง"))
                        .font(.subheadline)
                        .foregroundStyle(TB.dim)
                        .multilineTextAlignment(.center)
                        .padding(8)
                } else {
                    GeometryReader { panel in
                        let size = panel.size
                        let aspect = signRotation.previewAspect
                        SignStage(design: previewDesign, playing: previewPlaying && !showingPlayer && phase == .active)
                            .frame(width: aspect.map { min(size.width, size.height * $0) } ?? size.width,
                                   height: aspect.map { min(size.height, size.width / $0) } ?? size.height)
                            .overlay {
                                if aspect != nil { Rectangle().strokeBorder(TB.stroke) }
                            }
                            .position(x: size.width / 2, y: size.height / 2)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(.rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(TB.stroke)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words("Preview", "ตัวอย่าง"))
            .accessibilityValue([design.text, design.effect.title(words)].joined(separator: ", "))
            .accessibilityIdentifier("sign.preview")

            HStack(spacing: 8) {
                Button {
                    editingText = false
                    previewPlaying.toggle()
                } label: {
                    Image(systemName: previewPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                        .background(TB.panel, in: Circle())
                }
                .accessibilityLabel(previewPlaying ? words("Pause preview", "หยุดตัวอย่าง")
                                                   : words("Play preview", "เล่นตัวอย่าง"))
                .accessibilityIdentifier("sign.previewPlayback")

                if !compact {
                    Text(design.effect.title(words))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                Button {
                    editingText = false
                    showingPlayer = true
                } label: {
                    Group {
                        let expand = Image(systemName: "arrow.up.left.and.arrow.down.right")
                        if compact {
                            expand
                        } else {
                            ViewThatFits(in: .horizontal) {
                                Label(words("Full screen", "เต็มจอ"), systemImage: "arrow.up.left.and.arrow.down.right")
                                    .fixedSize()
                                expand
                            }
                        }
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, compact ? 8 : 16)
                    .frame(minWidth: 44, minHeight: 44)
                    .foregroundStyle(.black)
                    .background(TB.network, in: Capsule())
                }
                .accessibilityLabel(words("Show full screen", "แสดงเต็มจอ"))
                .accessibilityIdentifier("sign.fullscreen")
            }
            .buttonStyle(.plain)
            .disabled(design.isEmpty)
        }
    }

    private func editor(height: CGFloat) -> some View {
        // In phone landscape the software keyboard can leave less than two
        // control rows visible. Keep the field and its Done key reachable.
        let typingInShortWindow = editingText && height < 150
        let compact = height < 240
        return VStack(spacing: typingInShortWindow ? 0 : (compact ? 6 : 10)) {
            HStack(spacing: 3) {
                ForEach(SignTool.allCases, id: \.rawValue) { item in
                    Button {
                        editingText = false
                        tool = item
                    } label: {
                        VStack(spacing: 4) {
                            if !compact { Image(systemName: item.icon).font(.body.weight(.medium)) }
                            Text(item.title(words))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: compact ? 44 : 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(tool == item ? TB.network : .white.opacity(0.72))
                    .background(tool == item ? TB.network.opacity(0.15) : .clear, in: .rect(cornerRadius: 12))
                    .accessibilityAddTraits(tool == item ? .isSelected : [])
                    .accessibilityIdentifier("sign.edit." + item.rawValue)
                }
            }
            .padding(3)
            .background(TB.panel, in: .rect(cornerRadius: 15))
            .frame(height: typingInShortWindow ? 0 : nil)
            .clipped()
            .accessibilityHidden(typingInShortWindow)

            if tool == .draw {
                SignBoard(strokes: $design.strokes, redo: $redo, hue: inkHue, width: inkWidth,
                          effect: design.effect, trailLength: design.resolvedTrailLength, words: words)
                    .aspectRatio(2, contentMode: .fit)
                    .frame(maxHeight: min(260, max(44, (height - (compact ? 62 : 76)) / 2)))
            }

            ScrollViewReader { scroll in
                ScrollView {
                    controls
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                        .padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: design.effect) { _, effect in
                    // Reveal the new sliders, but keep the text field first when restoring a draft.
                    guard effect.isTrail, design != saved else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        scroll.scrollTo("trailSettings")
                    }
                }
            }
            .id(tool)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch tool {
            case .text:
                textControls
                trailShortcuts
            case .draw:
                drawingControls
            case .effects:
                effects
                trailSettings
            case .motion:
                SignMotionControls(motion: $design.motion, speed: $design.speed, words: words)
            }
            if tool == .text || tool == .draw { paletteNote }
            if let draftError {
                Label(draftError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var paletteNote: some View {
        if let note = design.effect.paletteNote(words) {
            Text(note).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var textControls: some View {
        Group {
            HStack(spacing: 6) {
                TextField(words("Your message", "พิมพ์ข้อความ"), text: $design.message)
                    .focused($editingText)
                    .font(.title3.weight(.semibold))
                    .submitLabel(.done)
                    .onSubmit { editingText = false }
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("sign.text")

                if design.text.count >= SignDesign.characterLimit - 20 {
                    Text("\(design.text.count)/\(SignDesign.characterLimit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(design.text.count >= SignDesign.characterLimit ? Color.orange : .secondary)
                }
                if !design.text.isEmpty {
                    Button {
                        design.text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(words("Clear text", "ลบข้อความ"))
                    .accessibilityIdentifier("sign.clearText")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .frame(minHeight: 54)
            .background(TB.panel, in: .rect(cornerRadius: 14))

            SignTypefaces(selection: $design.fontName, words: words)
            SignSlider(title: words("Size", "ขนาด"), value: $design.size, range: SignDesign.sizes,
                       display: design.size.formatted(.percent.precision(.fractionLength(0))), id: "size")
            SignColors(hue: $design.hue, title: words("Text color", "สีข้อความ"), words: words)
        }
    }

    private var drawingControls: some View {
        Group {
            HStack(spacing: 4) {
                Button {
                    if let stroke = design.strokes.popLast() { redo.append(stroke) }
                } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                }
                .disabled(design.strokes.isEmpty)
                .accessibilityLabel(words("Undo", "เลิกทำ"))
                .accessibilityIdentifier("sign.undo")
                Button {
                    if let stroke = redo.popLast() { design.strokes.append(stroke) }
                } label: {
                    Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44)
                }
                .disabled(redo.isEmpty)
                .accessibilityLabel(words("Redo", "ทำซ้ำ"))
                .accessibilityIdentifier("sign.redo")
                Spacer()
                Button(role: .destructive) {
                    redo.append(contentsOf: design.strokes.reversed())
                    design.strokes.removeAll()
                } label: {
                    Label(words("Clear", "ล้าง"), systemImage: "trash")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                .disabled(design.strokes.isEmpty)
                .accessibilityIdentifier("sign.clearDrawing")
            }
            trailShortcuts
            SignColors(hue: $inkHue, title: words("Brush color", "สีปากกา"), words: words)
            SignSlider(title: words("Brush", "ปากกา"), value: $inkWidth, range: SignDesign.widths,
                       display: inkWidth.formatted(.percent.precision(.fractionLength(1))), id: "brush")
            if !design.text.isEmpty {
                Button(words("Remove text for a drawing only", "ลบข้อความเพื่อแสดงเฉพาะภาพวาด")) {
                    design.text = ""
                }
                .font(.footnote)
                .frame(minHeight: 44)
            }
        }
    }

    private var effects: some View {
        ForEach(SignEffectGroup.allCases, id: \.self) { group in
            VStack(alignment: .leading, spacing: 8) {
                Text(group.title(words))
                    .font(.subheadline.bold())
                    .accessibilityAddTraits(.isHeader)
                CardRows(minimum: effectWidth, spacing: 8, maximumColumns: 4) {
                    ForEach(SignEffect.allCases.filter { $0.group == group }, id: \.self) { effect in
                        effectButton(effect)
                    }
                }
                if group == design.effect.group { paletteNote }
            }
        }
    }

    private func effectButton(_ effect: SignEffect, shortcut: Bool = false) -> some View {
        let badge = effect.badge
        let layout = shortcut ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
        return Button {
            editingText = false
            design.effect = effect
        } label: {
            layout {
                Image(systemName: badge.icon)
                    .font(shortcut ? .body : .title2)
                    .foregroundStyle(badge.tint.gradient)
                    .shadow(color: badge.tint.opacity(0.65), radius: 6)
                Text(effect.title(words))
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, shortcut ? 16 : 4)
            .frame(maxWidth: .infinity, minHeight: shortcut ? 46 : 72)
            .signSelection(design.effect == effect, tint: badge.tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(effect.title(words))
        .accessibilityIdentifier((shortcut ? "sign.trail." : "sign.effect.") + effect.rawValue)
    }

    @ViewBuilder private var trailShortcuts: some View {
        CardRows(minimum: effectWidth * 1.5, spacing: 8, maximumColumns: 2) {
            effectButton(.neonTrail, shortcut: true)
            effectButton(.starTrail, shortcut: true)
        }
        trailSettings
    }

    @ViewBuilder private var trailSettings: some View {
        if design.effect.isTrail {
            VStack(alignment: .leading, spacing: 4) {
                Text(words("Light follows your strokes and letter outlines.",
                           "แสงจะวิ่งตามเส้นที่วาดและขอบตัวอักษร"))
                    .font(.footnote).foregroundStyle(.secondary)
                SignSlider(title: words("Trail length", "ความยาวหางแสง"),
                           value: $design.resolvedTrailLength, range: SignDesign.trailLengths,
                           display: design.resolvedTrailLength.formatted(.percent.precision(.fractionLength(0))),
                           id: "trailLength")
                SignSlider(title: words("Trail speed", "ความเร็วเส้นแสง"),
                           value: $design.resolvedTrailSpeed, range: SignDesign.trailSpeeds,
                           display: design.resolvedTrailSpeed.formatted(.number.precision(.fractionLength(2))) + "×",
                           id: "trailSpeed")
            }
            .id("trailSettings")
        }
    }

    private func restore() async {
        guard !restored else { return }
        previewPlaying = !reduceMotion
        do {
            let draft = try await draftStore.load()
            saved = draft ?? SignDesign(text: words("HELLO", "สวัสดี"))
            design = saved
            inkHue = design.strokes.last?.hue ?? inkHue
            inkWidth = design.strokes.last?.width ?? inkWidth
        } catch {
            draftError = words("Couldn’t open the previous draft.", "เปิดฉบับร่างเดิมไม่ได้")
        }
        restored = true
    }

    // Coalesce keystrokes and slider changes. Leaving the editor also saves
    // a last edit made during the debounce interval.
    private func scheduleSave() {
        pendingSave?.cancel()
        guard restored, saved != design else { return }
        pendingSave = Task {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            await save(design)
        }
    }

    private func flushSave() {
        pendingSave?.cancel()
        guard restored, saved != design else { return }
        Task { await save(design) }
    }

    private func save(_ draft: SignDesign) async {
        do {
            try await draftStore.save(draft)
            saved = draft
            draftError = nil
        } catch {
            draftError = words("Couldn’t save this draft on the device.", "บันทึกฉบับร่างบนอุปกรณ์ไม่ได้")
        }
    }
}

// MARK: - Controls

private extension View {
    func signSelection(_ selected: Bool, tint: Color = TB.network) -> some View {
        background(selected ? tint.opacity(0.14) : TB.panel, in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? tint : TB.stroke, lineWidth: 1.5)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(tint)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SignTypefaces: View {
    @Binding var selection: String
    let words: SignWords

    private struct Face: Identifiable {
        let id: String
        let sample: String
        let title: String
    }

    private static let faces = [
        Face(id: "", sample: "Aa", title: "System"),
        Face(id: "AvenirNext-Heavy", sample: "Aa", title: "Avenir"),
        Face(id: "Thonburi-Bold", sample: "กข", title: "ธนบุรี"),
        Face(id: "SukhumvitSet-Bold", sample: "กข", title: "สุขุมวิท"),
        Face(id: "Menlo-Bold", sample: "Aa", title: "Menlo"),
        Face(id: "Georgia-BoldItalic", sample: "Aa", title: "Georgia"),
        Face(id: "Futura-CondensedExtraBold", sample: "Aa", title: "Futura"),
        Face(id: "ChalkboardSE-Bold", sample: "Aa", title: "Chalk")
    ].filter { $0.id.isEmpty || UIFont(name: $0.id, size: 22) != nil }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Self.faces) { face in
                    let title = face.id.isEmpty ? words("System", "ระบบ") : face.title
                    Button {
                        selection = face.id
                    } label: {
                        VStack(spacing: 4) {
                            Text(face.sample)
                                .font(face.id.isEmpty ? .system(size: 24, weight: .heavy) : .custom(face.id, size: 24))
                                .frame(minHeight: 34)
                            Text(title).font(.caption)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 82)
                        .signSelection(selection == face.id)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("sign.font." + (face.id.isEmpty ? "system" : face.id))
                }
            }
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(.leading)
    }
}

private struct SignSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: String
    let id: String

    var body: some View {
        let label = Text(title).font(.subheadline.weight(.medium))
        let readout = Text(display).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                label.fixedSize()
                slider.frame(minWidth: 108)
                readout.fixedSize()
            }
            VStack(spacing: 0) {
                HStack {
                    label
                    Spacer(minLength: 6)
                    readout
                }
                slider
            }
        }
    }

    private var slider: some View {
        Slider(value: $value, in: range)
            .frame(minHeight: 44)
            .accessibilityLabel(title)
            .accessibilityValue(display)
            .accessibilityIdentifier("sign." + id)
    }
}

private struct SignColors: View {
    @Binding var hue: Double
    let title: String
    let words: SignWords

    private struct Swatch {
        let hue: Double
        let name: String
        let thai: String
    }

    private static let colors: [Swatch] = [
        .init(hue: 0.00, name: "Red", thai: "แดง"),
        .init(hue: 0.07, name: "Orange", thai: "ส้ม"),
        .init(hue: 0.15, name: "Yellow", thai: "เหลือง"),
        .init(hue: 0.34, name: "Green", thai: "เขียว"),
        .init(hue: 0.51, name: "Cyan", thai: "ฟ้า"),
        .init(hue: 0.62, name: "Blue", thai: "น้ำเงิน"),
        .init(hue: 0.76, name: "Violet", thai: "ม่วง"),
        .init(hue: 0.93, name: "Pink", thai: "ชมพู")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.medium))
            HStack(spacing: 0) {
                ForEach(Self.colors, id: \.hue) { color in
                    Button {
                        hue = color.hue
                    } label: {
                        Circle()
                            .fill(Color(hue: color.hue, saturation: 0.92, brightness: 1))
                            .frame(maxWidth: 30, maxHeight: 30)
                            .overlay {
                                if hue == color.hue {
                                    Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.black)
                                    Circle().strokeBorder(.white, lineWidth: 2).padding(-4)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(hue == color.hue ? .isSelected : [])
                    .accessibilityLabel(words(color.name, color.thai))
                    .accessibilityIdentifier("sign.color." + color.name.lowercased())
                }
            }
        }
    }
}

private struct SignMotionControls: View {
    @Binding var motion: SignMotion
    @Binding var speed: Double
    let words: SignWords

    private func direction(_ motion: SignMotion) -> (String, String) {
        switch motion {
        case .left: ("arrow.left", words("Left", "ซ้าย"))
        case .right: ("arrow.right", words("Right", "ขวา"))
        case .up: ("arrow.up", words("Up", "ขึ้น"))
        case .down: ("arrow.down", words("Down", "ลง"))
        case .still: ("stop.fill", words("Still", "นิ่ง"))
        }
    }

    var body: some View {
        Text(words("Scroll direction", "ทิศทางการเลื่อน")).font(.subheadline.weight(.medium))
        HStack(spacing: 6) {
            ForEach(SignMotion.allCases, id: \.rawValue) { item in
                let (icon, label) = direction(item)
                Button {
                    motion = item
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: icon).font(.body.weight(.medium))
                        Text(label).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 70)
                    .signSelection(motion == item)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sign.motion." + item.rawValue)
            }
        }
        if motion != .still {
            SignSlider(title: words("Speed", "ความเร็ว"), value: $speed, range: SignDesign.speeds,
                       display: "\(Int(speed.rounded())) " + words("pt/s", "จุด/วิ"), id: "speed")
        } else {
            Text(words("The whole sign fits on screen. Effects keep playing.",
                       "แสดงป้ายทั้งหมดในจอโดยไม่เลื่อน เอฟเฟกต์ยังคงเล่นอยู่"))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Touch drawing

/// The board sits outside the scrolling controls. A vertical stroke never
/// competes with scrolling, and the stage only rebuilds when the finger lifts.
private struct SignBoard: View {
    @Binding var strokes: [SignStroke]
    @Binding var redo: [SignStroke]
    let hue: Double
    let width: Double
    let effect: SignEffect
    let trailLength: Double
    let words: SignWords
    @State private var pending: [CGPoint] = []
    @GestureState private var drawing = false

    private var remaining: Int {
        SignDesign.pointLimit - strokes.reduce(0) { $0 + $1.points.count }
    }

    private var full: Bool { strokes.count >= SignDesign.strokeLimit || remaining <= 0 }

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let step = size.width / 24
                for y in 1..<12 {
                    for x in 1..<24 {
                        let dot = CGRect(x: CGFloat(x) * step - 1, y: CGFloat(y) * step - 1, width: 2, height: 2)
                        context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.16)))
                    }
                }
                for stroke in strokes { paint(stroke, size: size, in: &context) }
                if !pending.isEmpty {
                    paint(SignStroke(points: pending, hue: hue, width: width), size: size,
                          in: &context, liveTrail: effect.isTrail)
                }
            }
            .background(.black)
            .overlay {
                if (strokes.isEmpty && pending.isEmpty) || full {
                    Text(full ? words("Board full. Undo to keep drawing.", "พื้นที่เต็ม เลิกทำเพื่อวาดต่อ")
                         : words("Draw here", "วาดที่นี่"))
                        .foregroundStyle(.secondary)
                        .font(.footnote.weight(.semibold))
                        .padding(8)
                        .background(.black.opacity(0.75), in: Capsule())
                }
            }
            .clipShape(.rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(TB.network.opacity(0.55)) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($drawing) { _, state, _ in state = true }
                .onChanged { drag in
                    let size = geometry.size
                    guard !full, pending.count < remaining, size.width > 0, size.height > 0 else { return }
                    let point = CGPoint(x: min(1, max(0, drag.location.x / size.width)),
                                        y: min(1, max(0, drag.location.y / size.height)))
                    if let last = pending.last, hypot(2 * (last.x - point.x), last.y - point.y) < 0.003 { return }
                    pending.append(point)
                }
                .onEnded { _ in
                    guard !pending.isEmpty else { return }
                    strokes.append(SignStroke(points: pending, hue: hue, width: width))
                    pending.removeAll()
                    redo.removeAll()
                })
            .onChange(of: drawing) { _, active in if !active { pending.removeAll() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words("Drawing board", "พื้นที่วาดรูป"))
            .accessibilityValue("\(strokes.count)")
            .accessibilityAddTraits(.allowsDirectInteraction)
            .accessibilityIdentifier("sign.canvas")
        }
    }

    private func paint(_ stroke: SignStroke, size: CGSize, in context: inout GraphicsContext, liveTrail: Bool = false) {
        guard let start = stroke.points.first else { return }
        let point = CGPoint(x: start.x * size.width, y: start.y * size.height)
        let ink = Color(hue: stroke.hue, saturation: 0.92, brightness: 1)
        let thickness = size.height * stroke.width
        if stroke.points.count == 1 {
            let dot = CGRect(x: point.x - thickness / 2, y: point.y - thickness / 2,
                             width: thickness, height: thickness)
            context.fill(Path(ellipseIn: dot), with: .color(ink))
        } else {
            var path = Path()
            path.move(to: point)
            for p in stroke.points.dropFirst() {
                path.addLine(to: CGPoint(x: p.x * size.width, y: p.y * size.height))
            }
            let brush = StrokeStyle(lineWidth: thickness, lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color(ink), style: brush)
            if liveTrail {
                let tail = path.trimmedPath(from: 1 - trailLength, to: 1)
                context.addFilter(.shadow(color: ink, radius: max(4, thickness)))
                context.stroke(tail, with: .color(ink), style: brush)
                context.stroke(tail, with: .color(.white.opacity(0.9)),
                               style: StrokeStyle(lineWidth: max(1, thickness * 0.4), lineCap: .round, lineJoin: .round))
                if effect == .starTrail {
                    for fraction in [0.3, 0.7, 1.0] {
                        guard let center = tail.trimmedPath(from: 0, to: fraction).currentPoint else { continue }
                        let radius = max(10, thickness) * fraction
                        context.draw(Image(systemName: "sparkle"),
                                     in: CGRect(x: center.x - radius, y: center.y - radius,
                                                width: 2 * radius, height: 2 * radius))
                    }
                }
            }
        }
    }
}

// MARK: - Full-screen display

private struct SignPlayer: View {
    @Environment(SignRotation.self) private var rotation
    let design: SignDesign
    let words: SignWords
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playing: Bool
    @State private var controls: Bool
    @State private var hint = true
    @State private var idleTimerWasDisabled: Bool?

    init(design: SignDesign, words: SignWords, playing: Bool) {
        self.design = design
        self.words = words
        _playing = State(initialValue: playing)
        _controls = State(initialValue: !playing)
    }

    var body: some View {
        playerSurface
            .signWindow(rotation)
            .background(Color.black.ignoresSafeArea())
            .statusBarHidden()
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .persistentSystemOverlays(.hidden)
            .accessibilityAction(.escape) { dismiss() }
            .onChange(of: reduceMotion) { _, reduce in
                if reduce {
                    playing = false
                    controls = true
                }
            }
            .onChange(of: playing && phase == .active, initial: true) { _, active in
                keepAwake(active)
            }
            .onDisappear { keepAwake(false) }
            .task {
                try? await Task.sleep(for: .seconds(2))
                hint = false
            }
    }

    private var playerControls: some View {
        HStack {
            Button {
                playing.toggle()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .frame(width: 48, height: 48)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel(playing ? words("Pause", "หยุดชั่วคราว") : words("Play", "เล่น"))
            .accessibilityIdentifier("sign.playerPlayback")
            SignOrientationButton()
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial, in: Circle())
            Spacer()
            Button {
                dismiss()
            } label: {
                Text(words("Done", "เสร็จสิ้น"))
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 48)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .accessibilityIdentifier("sign.done")
        }
        .padding(12)
        .buttonStyle(.plain)
    }

    private var scrollingEdges: Edge.Set {
        guard !voiceOver, design.motion != .still else { return [] }
        let alongText = design.motion == .left || design.motion == .right
        return alongText == rotation.turns.isMultiple(of: 2) ? .horizontal : .vertical
    }

    private var playerSurface: some View {
        VStack(spacing: 0) {
            // VoiceOver keeps the buttons available. Give them their own row.
            if voiceOver { playerControls }
            ZStack {
                OrientedSignStage(design: design, playing: playing && phase == .active)
                    .ignoresSafeArea(edges: scrollingEdges)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if voiceOver {
                    Color.clear
                        .accessibilityElement()
                        .accessibilityLabel(design.text.isEmpty ? words("Drawing", "ภาพวาด") : design.text)
                        .accessibilityValue(design.effect.title(words))
                        .accessibilityIdentifier("sign.player")
                } else {
                    Button {
                        hint = false
                        controls.toggle()
                    } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(controls ? words("Hide controls", "ซ่อนปุ่มควบคุม")
                                                 : words("Show controls", "แสดงปุ่มควบคุม"))
                    .accessibilityValue(design.text)
                    .accessibilityIdentifier("sign.player")
                }
            }
        }
        .overlay(alignment: .top) {
            if controls && !voiceOver { playerControls }
        }
        .overlay(alignment: .bottom) {
            if hint && !controls && !voiceOver {
                Text(words("Tap for controls", "แตะเพื่อแสดงปุ่มควบคุม"))
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
    }

    private func keepAwake(_ active: Bool) {
        let app = UIApplication.shared
        if active && idleTimerWasDisabled == nil {
            idleTimerWasDisabled = app.isIdleTimerDisabled
            app.isIdleTimerDisabled = true
        } else if !active, let previous = idleTimerWasDisabled {
            app.isIdleTimerDisabled = previous
            idleTimerWasDisabled = nil
        }
    }
}
