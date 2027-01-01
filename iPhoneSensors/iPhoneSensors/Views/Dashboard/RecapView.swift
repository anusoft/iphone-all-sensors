import Photos
import SwiftUI

/// Yearly Recap: asks for Health, then plays the year and lets the person
/// change its look before making the video. Everything happens on the device.
struct RecapView: View {
    @EnvironmentObject private var locManager: LocalizationManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = RecapModel()
    @State private var showsGuide = false

    private func t(_ key: String, _ values: [String: String] = [:]) -> String { RecapText.t(key, locManager.currentLanguage, values) }

    var body: some View {
        Group {
            switch model.phase {
            case .checking: Color.clear
            case .loading: ProgressView(t("ui.loading")).controlSize(.large)
            case .ask:
                // Leads only to Apple's Health sheet: no skip and no "Not Now".
                RecapMessage(symbol: "heart.fill", title: t("ui.askTitle"), text: t("ui.askNote")) {
                    RecapMainButton(title: t("ui.continue"), symbol: nil) { Task { await model.askForAccess() } }
                        .accessibilityIdentifier("recap.continue")
                }
            case .ready:
                if let story = model.story { RecapStudio(model: model, story: story) }
            case .empty:
                RecapMessage(symbol: "calendar.badge.exclamationmark", title: t("ui.empty", ["year": String(model.year)]), text: model.limitedNote(locManager.currentLanguage) ?? t("ui.emptyNote")) {
                    if model.years.count > 1 { RecapYearMenu(model: model, title: t("ui.year")) }
                    RecapMainButton(title: t("ui.retry"), symbol: "arrow.clockwise") { Task { await model.reload() } }
                    Button(t("ui.sample")) { model.showSample() }
                    Button(t("ui.guide")) { showsGuide = true }.accessibilityIdentifier("recap.guide")
                }
            case .unavailable:
                RecapMessage(symbol: "heart.slash", title: t("ui.unavailable"), text: nil) {
                    RecapMainButton(title: t("ui.sample"), symbol: "play.fill") { model.showSample() }
                }
            case .failed(let reason):
                RecapMessage(symbol: "exclamationmark.triangle", title: reason, text: nil) {
                    RecapMainButton(title: t("ui.retry"), symbol: "arrow.clockwise") { Task { await model.reload() } }
                    Button(t("ui.sample")) { model.showSample() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appBackground()
        .navigationTitle(t("ui.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { await model.start() }
        .onChange(of: scenePhase) { _, new in
            if new == .active, model.phase == .empty { Task { await model.refresh(asked: false) } }
        }
        .onDisappear { RecapVideo.clean() }
        .sheet(isPresented: $showsGuide) { RecapGuide(year: model.year, language: locManager.currentLanguage) }
    }
}

/// The way in, at the top of the Health tab.
struct RecapEntryCard: View {
    let language: AppLanguage

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "sparkles.rectangle.stack.fill").font(.title).foregroundStyle(.pink).frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(RecapText.t("ui.title", language)).font(.headline)
                Text(RecapText.t("ui.lead", language)).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .foregroundStyle(Color.primary)
        .contentShape(.rect)
        .glassCard()
    }
}

private struct RecapMessage<Actions: View>: View {
    let symbol: String
    let title: String
    let text: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: symbol).font(.system(size: 54, weight: .semibold)).foregroundStyle(.pink).accessibilityHidden(true)
                Text(title).font(.title2.bold()).multilineTextAlignment(.center)
                if let text { Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary) }
                actions
            }
            .frame(maxWidth: 460)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
    }
}

private struct RecapMainButton: View {
    let title: String
    let symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { RecapMainLabel(title: title, symbol: symbol) }
            .buttonStyle(.borderedProminent)
    }
}

/// Not a `Label`: inside a list row its icon takes the tint and disappears on
/// the filled button.
private struct RecapMainLabel: View {
    let title: String
    let symbol: String?

    var body: some View {
        HStack {
            if let symbol { Image(systemName: symbol) }
            Text(title)
        }
        .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 32)
    }
}

private struct RecapYearMenu: View {
    let model: RecapModel
    let title: String

    var body: some View {
        Picker(title, selection: Binding(get: { model.year }, set: { year in Task { await model.select(year) } })) {
            ForEach(model.years, id: \.self) { Text(String($0)).tag($0) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("recap.year")
    }
}

// MARK: - Studio

private extension RecapModel {
    func limitedNote(_ language: AppLanguage) -> String? {
        guard let limitedFrom else { return nil }
        let day = Date.FormatStyle(date: .long, time: .omitted, locale: RecapText.locale(language), calendar: RecapCalendar.make())
        return RecapText.t("ui.limited", language, ["date": limitedFrom.formatted(day)])
    }
}

private struct RecapStudio: View {
    let model: RecapModel
    let story: RecapStory
    @EnvironmentObject private var locManager: LocalizationManager
    @State private var settings = RecapSettings.saved()
    @State private var player = RecapPlayer()
    @State private var maker = RecapMaker()
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { box in
            let sideBySide = width == .regular && box.size.width > 700
            if let film = RecapFilm(story, settings, isSample: model.isSample) {
                let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    RecapStageView(film: film, player: player, language: locManager.currentLanguage)
                        .padding(sideBySide ? 24 : 12)
                        .frame(maxWidth: .infinity, maxHeight: sideBySide ? .infinity : box.size.height * 0.56)
                    RecapControls(settings: $settings, model: model, story: story, film: film, maker: maker, player: player)
                        .frame(width: sideBySide ? min(400, box.size.width * 0.46) : nil)
                }
                .onAppear {
                    player.play(from: 0)
                    #if DEBUG
                    // `--recap-at <seconds>` holds one moment, so store captures in every language show the same scene.
                    if let at = CommandLine.arguments.firstIndex(of: "--recap-at"), at + 1 < CommandLine.arguments.count,
                       let second = Double(CommandLine.arguments[at + 1]) { player.seek(second); player.pause() }
                    // Makes the video at once, to check a device from the Mac. Only counts and timings are logged.
                    if CommandLine.arguments.contains("--recap-make") { maker.make(film, name: model.isSample ? "Recap-sample" : "Recap-\(story.year)") }
                    #endif
                }
                .onChange(of: settings) { _, new in
                    new.save()
                    maker.forget()
                    player.duration = film.timeline.duration
                }
            }
        }
        .onChange(of: story) { maker.forget(); player.play(from: 0) }
        .onChange(of: scenePhase) { _, new in
            // Back from the watch's app: show what it sent, but never throw away a video.
            if new == .active { Task { await model.refresh(asked: false) { maker.state == .idle } } }
        }
        .onDisappear { player.pause(); maker.cancel() }
    }
}

/// The clock of the preview. A frame depends on nothing but its time.
@MainActor @Observable
private final class RecapPlayer {
    private(set) var isPlaying = false
    private var startedAt = Date.now
    private var base = 0.0
    @ObservationIgnored var duration = 1.0

    func time(at now: Date) -> Double {
        let time = base + (isPlaying ? max(0, now.timeIntervalSince(startedAt)) : 0)
        return duration > 0 ? time.truncatingRemainder(dividingBy: duration) : 0
    }
    func play(from time: Double? = nil) { base = time ?? self.time(at: .now); startedAt = .now; isPlaying = true }
    func pause() { base = time(at: .now); isPlaying = false }
    func seek(_ time: Double) { base = min(max(time, 0), max(duration - 0.02, 0)); startedAt = .now }
}

private struct RecapStageView: View {
    let film: RecapFilm
    let player: RecapPlayer
    let language: AppLanguage

    var body: some View {
        VStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !player.isPlaying)) { moment in
                let time = player.time(at: moment.date)
                VStack(spacing: 12) {
                    GeometryReader { box in
                        let scale = min(box.size.width / film.size.width, box.size.height / film.size.height)
                        film.frame(at: time)
                            .scaleEffect(scale, anchor: .topLeading)
                            .frame(width: film.size.width * scale, height: film.size.height * scale, alignment: .topLeading)
                            .clipShape(.rect(cornerRadius: 18))
                            .frame(width: box.size.width, height: box.size.height)
                    }
                    .aspectRatio(film.size.width / film.size.height, contentMode: .fit)
                    // Frames are always laid out left to right; the scenes set their own direction.
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(time))
                    .accessibilityIdentifier("recap.stage")
                    .onTapGesture { player.isPlaying ? player.pause() : player.play() }
                    HStack(spacing: 14) {
                        Button { player.isPlaying ? player.pause() : player.play() } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(RecapText.t(player.isPlaying ? "ui.pause" : "ui.play", language))
                        Slider(value: Binding(get: { time }, set: { player.seek($0) }), in: 0...max(film.timeline.duration, 0.1))
                    }
                    .frame(maxWidth: 420)
                }
            }
        }
        .onAppear { player.duration = film.timeline.duration }
        .onChange(of: film.timeline) { player.duration = film.timeline.duration }
    }

    private func spoken(_ time: Double) -> String {
        guard !film.pages.isEmpty else { return "" }
        let page = film.pages[film.timeline.index(at: time)]
        return [page.title, page.value?.text(1, RecapText.locale(film.language)), page.note].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Choices

private struct RecapControls: View {
    @Binding var settings: RecapSettings
    let model: RecapModel
    let story: RecapStory
    let film: RecapFilm
    let maker: RecapMaker
    let player: RecapPlayer
    @EnvironmentObject private var locManager: LocalizationManager
    @State private var isReading = false
    @State private var showsGuide = false

    private func t(_ key: String) -> String { RecapText.t(key, locManager.currentLanguage) }

    var body: some View {
        List {
            if let note = model.limitedNote(locManager.currentLanguage) {
                Section {
                    Label(note, systemImage: "calendar.badge.exclamationmark").font(.subheadline)
                    Button(t("ui.retry")) { Task { await model.reload() } }
                }
                .accessibilityIdentifier("recap.limited")
            }

            Section {
                RecapOutput(maker: maker, film: film, name: "Recap-\(story.year)", player: player)
            } footer: { Text(t("ui.private")) }

            Section(t("ui.style")) {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(RecapStyle.all) { style in
                            RecapStyleCard(style: style, isSelected: style.id == film.look.id) {
                                settings.style = style.id
                                settings.palette = style.palettes[0].id
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                LabeledContent(t("ui.colours")) {
                    HStack(spacing: 14) {
                        ForEach(film.look.palettes) { palette in
                            Button { settings.palette = palette.id } label: { RecapSwatch(palette: palette, isSelected: palette.id == film.palette.id) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(palette.id.capitalized)
                                .accessibilityAddTraits(palette.id == film.palette.id ? .isSelected : [])
                        }
                    }
                }
                Picker(t("ui.font"), selection: Binding(get: { film.font.id }, set: { settings.font = $0 == film.look.font ? nil : $0 })) {
                    ForEach(RecapFont.available(for: settings.appLanguage)) { Text($0.title).tag($0.id) }
                }
                .accessibilityIdentifier("recap.font")
                Picker(t("ui.language"), selection: $settings.language) {
                    ForEach(RecapText.languages) { Text($0.displayName).tag($0.rawValue) }
                }
                .accessibilityIdentifier("recap.language")
            }

            Section {
                if model.years.count > 1 { RecapYearMenu(model: model, title: t("ui.year")) }
                Picker(t("ui.shape"), selection: $settings.shape) {
                    ForEach(RecapShape.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("recap.shape")
                Toggle(t("ui.hide"), isOn: $settings.hidesNumbers)
                    .accessibilityIdentifier("recap.hide")
                let canCompare = story.availableScenes.contains(.change)
                Toggle(isOn: canCompare ? shows(.change) : .constant(false)) {
                    Text(RecapText.t("ui.compare", locManager.currentLanguage, ["year": String(story.year - 1)]))
                    if !canCompare { Text(RecapText.t("ui.compareNone", locManager.currentLanguage, ["year": String(story.year - 1)])) }
                }
                .disabled(!canCompare)
                .accessibilityIdentifier("recap.compare")
            }

            Section(t("ui.scenes")) {
                let available = story.availableScenes
                ForEach(settings.scenes.filter(available.contains)) { scene in
                    Toggle(name(scene), isOn: shows(scene))
                    // An empty clip cannot be made.
                    .disabled(film.pages.count == 1 && !settings.hidden.contains(scene))
                }
                .onMove { from, to in
                    var shown = settings.scenes.filter(available.contains)
                    shown.move(fromOffsets: from, toOffset: to)
                    settings.scenes = shown + settings.scenes.filter { !available.contains($0) }
                }
            }

            if !model.isSample {
                Section {
                    ForEach(story.coverage, id: \.key) { item in
                        LabeledContent(t(item.key), value: item.isDays ? RecapText.t("ui.days", locManager.currentLanguage, ["n": item.count.formatted()]) : item.count.formatted())
                    }
                    Button {
                        isReading = true
                        Task { await model.refresh(asked: true) { !maker.isBusy }; isReading = false }
                    } label: {
                        HStack {
                            Text(t("ui.readAgain")).frame(maxWidth: .infinity, alignment: .leading)
                            if isReading { ProgressView() }
                        }
                    }
                    .disabled(isReading || maker.isBusy)
                    .accessibilityIdentifier("recap.readAgain")
                    // A sheet, because leaving the screen would drop a finished video.
                    Button(t("ui.guide")) { showsGuide = true }
                        .accessibilityIdentifier("recap.guide")
                } header: { Text(t("ui.found")) } footer: { Text(t("ui.foundNote")) }
            }
        }
        .scrollContentBackground(.hidden)
        .sheet(isPresented: $showsGuide) { RecapGuide(year: story.year, language: locManager.currentLanguage) }
    }

    private func shows(_ scene: RecapScene) -> Binding<Bool> {
        Binding(get: { !settings.hidden.contains(scene) },
                set: { shown in if shown { settings.hidden.remove(scene) } else { settings.hidden.insert(scene) } })
    }

    private func name(_ scene: RecapScene) -> String {
        switch scene {
        case .open: return RecapText.t("open", locManager.currentLanguage)
        case .change: return RecapText.t("change", locManager.currentLanguage, ["year": String(story.year - 1)])
        case .end: return RecapText.t("end", locManager.currentLanguage, ["year": String(story.year)])
        case .rings where story.hasOnlyMoveRing: return t("moveRing")
        default: return t(scene.rawValue)
        }
    }
}

private struct RecapStyleCard: View {
    let style: RecapStyle
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let paint = RecapPaint(style.palettes[0], scene: 0)
        Button(action: action) {
            VStack(spacing: 6) {
                Text("26").font(RecapFont.with(style.font).font(size: 34, weight: style.weight)).foregroundStyle(paint.ink.color)
                    .frame(width: 78, height: 96)
                    .background(paint.background.color, in: .rect(cornerRadius: 14))
                    .overlay(alignment: .bottom) { Capsule().fill(paint.accent.color).frame(width: 34, height: 6).padding(.bottom, 12) }
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(isSelected ? Color.accentColor : .primary.opacity(0.12), lineWidth: isSelected ? 3 : 1) }
                Text(style.name).font(.caption.weight(isSelected ? .bold : .regular)).foregroundStyle(Color.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("recap.style.\(style.id)")
    }
}

private struct RecapSwatch: View {
    let palette: RecapStyle.Palette
    let isSelected: Bool

    var body: some View {
        let paint = RecapPaint(palette, scene: 0)
        Circle().fill(paint.background.color)
            .overlay { Circle().fill(paint.accent.color).padding(9) }
            .overlay { Circle().strokeBorder(isSelected ? Color.accentColor : .primary.opacity(0.2), lineWidth: isSelected ? 3 : 1) }
            .frame(width: 36, height: 36).frame(minWidth: 44, minHeight: 44).contentShape(.circle)
    }
}

// MARK: - Making the video

@MainActor @Observable
private final class RecapMaker {
    enum State: Equatable { case idle, working(Double), done(URL), failed }
    private(set) var state = State.idle
    private(set) var saved: Bool?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isBusy: Bool { if case .working = state { return true } else { return false } }

    func make(_ film: RecapFilm, name: String) {
        guard !isBusy else { return }
        saved = nil
        state = .working(0)
        let began = Date.now
        task = Task {
            // The screen must stay on: iOS stops the work once the app is in the background.
            ScreenAwake.set(true, for: "recap video")
            defer { ScreenAwake.set(false, for: "recap video") }
            do {
                let url = try await RecapVideo.write(size: film.size, duration: film.timeline.duration, name: name, frame: { film.frame(at: $0) },
                                                     progress: { [weak self] in self?.state = .working($0) })
                state = .done(url)
                recapLog("Video made: \(film.pages.count) scenes, \(Int(film.timeline.duration)) s long, in \(Int(Date.now.timeIntervalSince(began))) s")
            } catch is CancellationError {
                state = .idle
            } catch {
                recapLog("Video failed: \(error)")
                state = .failed
            }
        }
    }

    func cancel() { task?.cancel() }

    /// A finished video no longer matches once a choice changes.
    func forget() {
        cancel()
        if !isBusy { state = .idle }
        saved = nil
    }

    func save(_ url: URL) async {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { saved = false; return }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            saved = true
        } catch { saved = false }
    }
}

private struct RecapOutput: View {
    let maker: RecapMaker
    let film: RecapFilm
    let name: String
    let player: RecapPlayer
    @EnvironmentObject private var locManager: LocalizationManager

    private func t(_ key: String) -> String { RecapText.t(key, locManager.currentLanguage) }

    var body: some View {
        switch maker.state {
        case .idle, .failed:
            if maker.state == .failed { Label(t("ui.failed"), systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            RecapMainButton(title: t("ui.make"), symbol: "film") { player.pause(); maker.make(film, name: name) }
                .accessibilityIdentifier("recap.make")
        case .working(let progress):
            ProgressView(value: progress) { Text(t("ui.making")) }
            Button(t("ui.cancel"), role: .cancel) { maker.cancel() }
        case .done(let url):
            ShareLink(item: url) { RecapMainLabel(title: t("ui.share"), symbol: "square.and.arrow.up") }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("recap.share")
            Button { Task { await maker.save(url) } } label: {
                Label(t(maker.saved == true ? "ui.saved" : "ui.save"), systemImage: maker.saved == true ? "checkmark" : "square.and.arrow.down")
            }
            .disabled(maker.saved == true)
            .accessibilityIdentifier(maker.saved == true ? "recap.saved" : "recap.save")
            if maker.saved == false { Text(t("ui.saveFailed")).font(.footnote).foregroundStyle(.red) }
        }
    }
}
