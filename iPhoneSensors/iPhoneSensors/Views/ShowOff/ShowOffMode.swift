import SwiftUI

// MARK: - Sensor registry: ID + display name + accent + ordered variants.
// Mirrors the SENSORS array in design/Show-Off Mode.html.

struct SOSensorEntry: Identifiable, Hashable {
    let id: String          // "01","02"…
    let title: String       // "GPS · LOCATION"
    let short: String       // "GPS"
    let accent: Color
    let variants: [String]  // pill labels, e.g. ["HUD","MIN/MAX",…]

    static func == (lhs: SOSensorEntry, rhs: SOSensorEntry) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var titleLocalizationKey: String { "showoff.sensor.\(id).title" }
    var shortLocalizationKey: String { "showoff.sensor.\(id).short" }

    func variantLocalizationKey(at index: Int) -> String {
        "showoff.sensor.\(id).variant.\(index)"
    }

    func localizedTitle(language: AppLanguage) -> String {
        Translations.get(titleLocalizationKey, language: language)
    }

    func localizedShort(language: AppLanguage) -> String {
        Translations.get(shortLocalizationKey, language: language)
    }

    func localizedVariantName(at index: Int, language: AppLanguage) -> String {
        guard variants.indices.contains(index) else { return "" }
        return Translations.get(variantLocalizationKey(at: index), language: language)
    }

    func localizedVariants(language: AppLanguage) -> [String] {
        variants.indices.map { localizedVariantName(at: $0, language: language) }
    }
}

enum SOSensors {
    static let all: [SOSensorEntry] = [
        .init(id: "01", title: "GPS · LOCATION",   short: "GPS",       accent: SO.gpsAccent,
              variants: ["HUD","MIN/MAX","ALTIMAP","COORDS","ORBIT","TRACK","MAP"]),
        .init(id: "02", title: "HEADING · COMPASS",short: "COMPASS",   accent: SO.headingAccent,
              variants: ["ROSE","RADAR","BEARING","DUAL"]),
        .init(id: "03", title: "ACCELEROMETER",    short: "ACCEL",     accent: SO.accelAccent,
              variants: ["G-FORCE","LEVEL","SCOPE","SHAKE"]),
        .init(id: "04", title: "GYROSCOPE",        short: "GYRO",      accent: SO.gyroAccent,
              variants: ["COCKPIT","GIMBAL","SPIN","INTEG"]),
        .init(id: "05", title: "MAGNETOMETER",     short: "MAG",       accent: SO.magAccent,
              variants: ["STRENGTH","FIELD AR","METAL","VECTOR","3D MAP"]),
        .init(id: "06", title: "DEVICE MOTION",    short: "MOTION",    accent: SO.motionAccent,
              variants: ["FLIGHT","3D MODELS","GRAVITY","QUAT"]),
        .init(id: "07", title: "ALTIMETER",        short: "ALT",       accent: SO.altAccent,
              variants: ["TAPE","ELEVATOR","PRESSURE","STAIRS","GEO ALT"]),
        .init(id: "08", title: "BAROMETER",        short: "BARO",      accent: SO.baroAccent,
              variants: ["STATION","STORM","ELEV"]),
        .init(id: "09", title: "PEDOMETER",        short: "STEPS",     accent: SO.pedAccent,
              variants: ["BIG","PACE","STREAK","STAIRS"]),
        .init(id: "10", title: "ACTIVITY",         short: "ACTIVITY",  accent: SO.activityAccent,
              variants: ["BADGE","LIFE LOG","TIME SHARE"]),
        .init(id: "11", title: "BATTERY",          short: "BATT",      accent: SO.battAccent,
              variants: ["LIQUID","RUNTIME","CHARGING"]),
        .init(id: "12", title: "THERMAL",          short: "THERMAL",   accent: SO.thermAccent,
              variants: ["THERMO","RADIATOR","COOLING"]),
        .init(id: "13", title: "DISK",             short: "DISK",      accent: SO.diskAccent,
              variants: ["WHEEL","TICKER","BLUEPRINT"]),
        .init(id: "14", title: "MEMORY",           short: "MEM",       accent: SO.memAccent,
              variants: ["BARS","MAP","PRESSURE"]),
        .init(id: "15", title: "PROCESSOR",        short: "CPU",       accent: SO.cpuAccent,
              variants: ["CORE GRID","SPIKE","THREAD"]),
        .init(id: "16", title: "BLUETOOTH",        short: "BT",        accent: SO.btAccent,
              variants: ["RADAR","LIST","BEACON"]),
        .init(id: "17", title: "NETWORK",          short: "NET",       accent: SO.netAccent,
              variants: ["CITY","TRAFFIC","TREE"]),
        .init(id: "18", title: "CAMERA",           short: "CAM",       accent: SO.camAccent,
              variants: ["LENSES","VIEWFINDER","AUDIO"]),
        .init(id: "19", title: "LIGHT",            short: "LIGHT",     accent: SO.lightAccent,
              variants: ["LUX","LAMP","CAM LUX"]),
        .init(id: "20", title: "PROXIMITY",        short: "PROX",      accent: SO.proxAccent,
              variants: ["RIPPLE","TOGGLE","EARPIECE"]),
        .init(id: "21", title: "TORCH",            short: "TORCH",     accent: SO.torchAccent,
              variants: ["SWITCH","LIGHTHOUSE","TEMP"]),
    ]

    static func index(of id: String) -> Int {
        all.firstIndex(where: { $0.id == id }) ?? 0
    }
}

// MARK: - Show-Off Mode container

struct ShowOffMode: View {
    let showsTutorial: Bool
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var locManager: LocalizationManager

    @State private var sensorIdx: Int
    @State private var variantIdx: [String: Int]
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playing = false
    @State private var showIndex = false
    @State private var showTutorial = false
    @State private var dragOffset: CGSize = .zero
    @State private var dragBlocked = false
    @State private var isNavigating = false
    /// True while a finger is down. Resets by itself even when the system cancels
    /// the touch (home-indicator swipe, second finger, alert), where `onEnded`
    /// never runs — used to clear the per-drag flags so a screen can't stay disabled.
    @GestureState private var dragActive = false
    @State private var lastMove: SOSwipeAction = .none
    @State private var regions = SORegionBox()
    @AppStorage("hasSeenShowOffTutorial") private var hasSeenShowOffTutorial = false

    init(initialSensorID: String, initialVariant: Int = 0, showsTutorial: Bool = true) {
        let index = SOSensors.index(of: initialSensorID)
        let sensor = SOSensors.all[index]
        let variant = min(max(0, initialVariant), sensor.variants.count - 1)
        _sensorIdx = State(initialValue: index)
        _variantIdx = State(initialValue: [sensor.id: variant])
        self.showsTutorial = showsTutorial
    }

    var body: some View {
        let sensor = SOSensors.all[sensorIdx]
        let activeVariant = variantIdx[sensor.id] ?? 0
        let language = locManager.currentLanguage

        let insets = SOChromeInsets.standard
        ZStack {
            Color.black.ignoresSafeArea()

            // One screen at a time (neighbours are not kept alive, so their timers and
            // engines stop). A single container drag navigates: left/right = show-off
            // screen, up/down = sensor. Drags that start on an element marked
            // `.soInteractive()` (map, list, slider…) are left to that element.
            GeometryReader { geo in
                SOPage(sensor: sensor, variant: activeVariant)
                    .environment(\.stopShowOffPlayback, { playing = false })
                    .id("\(sensor.id)-\(activeVariant)")
                    .transition(pageTransition)
                    .offset(dragOffset)
                    .frame(width: geo.size.width, height: geo.size.height)
                    // Once a drag has become a navigation swipe, the screen's own
                    // controls stop receiving it, so lifting the finger over a
                    // tappable gauge doesn't also fire its tap.
                    .disabled(isNavigating)
                    .backgroundPreferenceValue(SOInteractiveRegionsKey.self) { anchors in
                        // Resolve once per layout pass into a plain box (no state
                        // write, so no re-render loop).
                        let rects = anchors.map { geo[$0] }
                        Color.clear.onAppear { regions.rects = rects }
                            .onChange(of: rects) { _, new in regions.rects = new }
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(navigationDrag(sensor: sensor, size: geo.size))
                    .onChange(of: dragActive) { _, active in
                        guard !active else { return }
                        // Runs for finished and cancelled drags alike.
                        DispatchQueue.main.async {
                            isNavigating = false
                            dragBlocked = false
                            if dragOffset != .zero {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragOffset = .zero }
                            }
                        }
                    }
            }
            // Laid out inside the safe area (chrome insets are measured from it);
            // only SOVariant's background bleeds to the screen edges.
            .environment(\.soChromeInsets, insets)

            // Floating chrome (close, sensor name, index button) + bottom pills.
            VStack(spacing: 0) {
                HStack {
                    Button { dismiss() } label: {
                        chip(icon: "xmark")
                    }
                    .accessibilityLabel(locManager.t("showoff.accessibility.close"))
                    .accessibilityIdentifier("showoff.close")

                    Spacer()

                    HStack(spacing: 6) {
                        // Up/down affordance — vertical swipe changes the sensor.
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.5))
                        Text(sensor.localizedTitle(language: language).uppercased())
                            .font(.system(size: 11, weight: .semibold).width(.condensed))
                            .tracking(1.2)
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    // Dark backing keeps the chrome legible over full-bleed maps.
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.38), in: Capsule())
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(String(format: locManager.t("showoff.accessibility.sensorSwipe"), sensor.localizedTitle(language: language)))
                    .accessibilityIdentifier("showoff.title")
                    .accessibilityValue(sensor.id)

                    Spacer()

                    if sensor.variants.count > 1 {
                        Button { playing.toggle() } label: {
                            chip(icon: playing ? "pause.fill" : "play.fill")
                        }
                        .accessibilityIdentifier("showoff.play")
                        .accessibilityLabel(locManager.t(playing ? "showoff.pause" : "showoff.play"))
                    }
                    Button { playing = false; showIndex = true } label: {
                        chip(icon: "square.grid.3x3.fill")
                    }
                    .accessibilityLabel(locManager.t("showoff.accessibility.showAllSensors"))
                    .accessibilityIdentifier("showoff.index")
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)

                Spacer()

                if sensor.variants.count > 1 {
                    // Left/right affordance — horizontal swipe changes the show-off screen,
                    // naming the previous and next screens flanking the current one.
                    HStack(spacing: 14) {
                        if activeVariant > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text(sensor.localizedVariantName(at: activeVariant - 1, language: language).uppercased())
                            }
                        } else {
                            Image(systemName: "chevron.left").opacity(0.15)
                        }

                        if activeVariant < sensor.variants.count - 1 {
                            HStack(spacing: 4) {
                                Text(sensor.localizedVariantName(at: activeVariant + 1, language: language).uppercased())
                                Image(systemName: "chevron.right")
                            }
                        } else {
                            Image(systemName: "chevron.right").opacity(0.15)
                        }
                    }
                    .font(.system(size: 9, weight: .heavy).width(.condensed))
                    .tracking(1.0)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(.black.opacity(0.38), in: Capsule())
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                }

                SOPills(
                    variants: sensor.localizedVariants(language: language),
                    active: activeVariant,
                    accent: sensor.accent
                ) { newIdx in
                    selectVariant(newIdx, sensor: sensor)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }

            // Mid-right sensor rail: previous / next sensor (mirrors vertical swipe).
            HStack {
                Spacer()
                SOSensorRail(
                    previous: sensorIdx > 0 ? SOSensors.all[sensorIdx - 1].localizedShort(language: language) : nil,
                    next: sensorIdx < SOSensors.all.count - 1 ? SOSensors.all[sensorIdx + 1].localizedShort(language: language) : nil,
                    position: "\(sensorIdx + 1)/\(SOSensors.all.count)",
                    accent: sensor.accent,
                    onPrevious: { step(-1) },
                    onNext: { step(1) }
                )
                .padding(.trailing, 4)
            }

            // First-run gesture coach. Shown once (tracked via AppStorage),
            // dismissed by tap; suppressed entirely in screenshot mode.
            if showTutorial {
                ShowOffTutorialOverlay(accent: sensor.accent) {
                    hasSeenShowOffTutorial = true
                    withAnimation(.easeOut(duration: 0.25)) { showTutorial = false }
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        // Cycle only this sensor's views. Manual navigation takes over and
        // backgrounding or holding a drag cancels the pending advance.
        .task(id: playing && phase == .active && !dragActive && !showIndex && !showTutorial) {
            guard playing, phase == .active, !dragActive, !showIndex, !showTutorial else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                guard !Task.isCancelled, playing, sensor.id == SOSensors.all[sensorIdx].id else { return }
                let next = ((variantIdx[sensor.id] ?? 0) + 1) % sensor.variants.count
                lastMove = .none
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    variantIdx[sensor.id] = next
                }
            }
        }
        .sheet(isPresented: $showIndex) {
            SOSensorIndex(currentID: sensor.id) { newID, variant in
                showIndex = false
                if let i = SOSensors.all.firstIndex(where: { $0.id == newID }) {
                    lastMove = .none
                    sensorIdx = i
                    if let variant { variantIdx[newID] = variant }
                }
            }
            .presentationDetents([.large, .medium])
        }
        .onAppear {
            if showsTutorial && !hasSeenShowOffTutorial {
                showTutorial = true
            }
        }
    }

    private func chip(icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 36, height: 36)
            .background(.black.opacity(0.38), in: Circle())
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            .frame(width: 44, height: 44)   // full-size tap target
            .contentShape(Rectangle())
    }

    // MARK: Navigation drag

    /// Slide direction matches the last move so the page follows the finger.
    private var pageTransition: AnyTransition {
        switch lastMove {
        case .variant(let d):
            return .asymmetric(insertion: .move(edge: d > 0 ? .trailing : .leading),
                               removal: .move(edge: d > 0 ? .leading : .trailing))
        case .sensor(let d):
            return .asymmetric(insertion: .move(edge: d > 0 ? .bottom : .top),
                               removal: .move(edge: d > 0 ? .top : .bottom))
        case .none:
            return .opacity
        }
    }

    private func navigationDrag(sensor: SOSensorEntry, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($dragActive) { _, active, _ in active = true }
            .onChanged { value in
                if value.translation == .zero || (dragOffset == .zero && !dragBlocked) {
                    dragBlocked = SOSwipeResolver.isBlocked(start: value.startLocation, regions: regions.rects)
                }
                guard !dragBlocked, let axis = SOSwipeResolver.axis(for: value.translation) else { return }
                if !isNavigating { isNavigating = true }
                // Follow the finger on the locked axis, with resistance at the ends.
                switch axis {
                case .horizontal:
                    let v = variantIdx[sensor.id] ?? 0
                    let atEnd = (value.translation.width > 0 && v == 0) ||
                                (value.translation.width < 0 && v == sensor.variants.count - 1)
                    dragOffset = CGSize(width: value.translation.width * (atEnd ? 0.25 : 1), height: 0)
                case .vertical:
                    let atEnd = (value.translation.height > 0 && sensorIdx == 0) ||
                                (value.translation.height < 0 && sensorIdx == SOSensors.all.count - 1)
                    dragOffset = CGSize(width: 0, height: value.translation.height * (atEnd ? 0.25 : 0.6))
                }
            }
            .onEnded { value in
                let action = dragBlocked ? SOSwipeAction.none : SOSwipeResolver.resolve(
                    start: value.startLocation, translation: value.translation,
                    predicted: value.predictedEndTranslation, regions: regions.rects)
                dragBlocked = false
                // Re-enable content on the next runloop turn, after the lift has
                // been delivered.
                DispatchQueue.main.async { isNavigating = false }
                switch action {
                case .variant(let d): stepVariant(d, sensor: sensor)
                case .sensor(let d): step(d)
                case .none: break
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragOffset = .zero }
            }
    }

    /// Move to the previous (-1) or next (+1) show-off screen of `sensor`, clamped.
    private func stepVariant(_ delta: Int, sensor: SOSensorEntry) {
        let current = variantIdx[sensor.id] ?? 0
        let next = min(max(current + delta, 0), sensor.variants.count - 1)
        guard next != current else { return }
        selectVariant(next, sensor: sensor)
    }

    private func selectVariant(_ index: Int, sensor: SOSensorEntry) {
        playing = false
        let current = variantIdx[sensor.id] ?? 0
        guard index != current else { return }
        SOHaptics.tick()
        lastMove = .variant(index > current ? 1 : -1)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
            variantIdx[sensor.id] = index
        }
    }

    /// Move to the previous (-1) or next (+1) sensor, clamped.
    private func step(_ delta: Int) {
        playing = false
        let next = min(max(sensorIdx + delta, 0), SOSensors.all.count - 1)
        guard next != sensorIdx else { return }

        SOHaptics.tap()
        lastMove = .sensor(delta)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            sensorIdx = next
        }
    }
}

/// Mutable box for the interactive-region frames: read by the navigation drag,
/// written during layout, never observed (so updating it costs no re-render).
final class SORegionBox {
    var rects: [CGRect] = []
    /// Frames of controls that have their own action (`.soControl()`).
    var controls: [CGRect] = []
}

// MARK: - One sensor's page (resolves to a specific variant view)

struct SOPage: View {
    let sensor: SOSensorEntry
    let variant: Int

    /// Screens built on a map, a SceneKit or RealityKit view, or the camera.
    static func hostsUIKit(_ sensorID: String, _ variant: Int) -> Bool {
        switch (sensorID, variant) {
        case ("01", 5), ("01", 6), ("05", 4), ("06", 1): true
        default: false
        }
    }
    @Environment(\.soChromeInsets) private var chrome
    var body: some View {
        let content = SOVariantRouter(sensor: sensor, variant: variant)
            .soStage(accent: sensor.accent, ripple: !Self.hostsUIKit(sensor.id, variant))
            .id("\(sensor.id)-\(variant)")

        if UIDevice.current.userInterfaceIdiom == .pad,
           !(sensor.id == "05" && variant == 4 || sensor.id == "06" && variant == 1) {
            // Scale the phone-proportioned canvas up to fill the available space
            // while preserving the design aspect ratio — adaptive across every
            // iPad size and both orientations (was a hardcoded 430×932 preview).
            GeometryReader { geo in
                let baseW: CGFloat = 430
                let baseH: CGFloat = 932
                let scale = min(geo.size.width / baseW, geo.size.height / baseH)
                // Chrome insets arrive in screen points; the canvas is centred and
                // scaled, so only the part of the chrome that overlaps the canvas
                // counts, expressed in canvas points.
                let padX = (geo.size.width - baseW * scale) / 2
                let padY = (geo.size.height - baseH * scale) / 2
                let canvasInsets = SOChromeInsets(
                    top: max(0, chrome.top - padY) / scale + 8,
                    bottom: max(0, chrome.bottom - padY) / scale + 8,
                    side: max(0, chrome.side - padX) / scale)
                ZStack {
                    Color.black.ignoresSafeArea()
                    content
                        .environment(\.soChromeInsets, canvasInsets)
                        .frame(width: baseW, height: baseH)
                        .clipShape(RoundedRectangle(cornerRadius: 36))
                        .overlay(
                            RoundedRectangle(cornerRadius: 36)
                                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.5), radius: 32)
                        .scaleEffect(scale)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        } else {
            content
        }
    }
}

// MARK: - Mid-right sensor rail

/// Slim vertical control on the right edge: ▲ previous sensor, position, ▼ next
/// sensor. Each half is a ≥44 pt tap target; names are drawn vertically so the
/// rail stays narrow (its width is reserved by `SOChromeInsets.rail`).
struct SOSensorRail: View {
    let previous: String?
    let next: String?
    let position: String
    let accent: Color
    let onPrevious: () -> Void
    let onNext: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            railButton(icon: "chevron.up", label: previous, action: onPrevious)
            Text(position)
                .font(.system(size: 8, weight: .heavy, design: .monospaced))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: SOChromeInsets.rail - 4)
            railButton(icon: "chevron.down", label: next, action: onNext, iconFirst: false)
        }
        .padding(.vertical, 8)
        .frame(width: SOChromeInsets.rail)
        .background(
            Capsule().fill(.black.opacity(0.35))
                .background(.ultraThinMaterial, in: Capsule())
        )
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }

    @ViewBuilder
    private func railButton(icon: String, label: String?, action: @escaping () -> Void, iconFirst: Bool = true) -> some View {
        let enabled = label != nil
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: 6) {
                if iconFirst { chevron(icon) }
                Text((label ?? "—").uppercased())
                    .font(.system(size: 8, weight: .heavy).width(.condensed))
                    .tracking(1)
                    .lineLimit(1)
                    .fixedSize()
                    .rotationEffect(.degrees(90))
                    .frame(width: 14, height: 58)
                    .foregroundStyle(.white.opacity(0.6))
                if !iconFirst { chevron(icon) }
            }
            .frame(width: SOChromeInsets.rail, height: 84)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityIdentifier(iconFirst ? "showoff.rail.previous" : "showoff.rail.next")
        .accessibilityLabel(label.map { String(format: iconFirst ? Translations.get("showoff.rail.previous", language: .current) : Translations.get("showoff.rail.next", language: .current), $0) } ?? "")
    }

    private func chevron(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(.white.opacity(0.9))
    }
}

// MARK: - First-run gesture coach overlay

/// One-time instructional overlay explaining the two Show-Off swipe axes.
/// Tap anywhere to dismiss. Fully localized.
struct ShowOffTutorialOverlay: View {
    let accent: Color
    let onDismiss: () -> Void
    @EnvironmentObject private var locManager: LocalizationManager

    var body: some View {
        ZStack {
            Color.black.opacity(0.82).ignoresSafeArea()
                .background(.ultraThinMaterial)

            ScrollView {
                VStack(spacing: 28) {
                    Spacer(minLength: 0)

                    VStack(spacing: 10) {
                        Image(systemName: "hand.draw.fill")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(locManager.t("showoff.tutorial.title"))
                            .font(.system(size: 26, weight: .heavy).width(.condensed))
                            .tracking(1)
                            .foregroundStyle(.white)
                        Text(locManager.t("showoff.tutorial.subtitle"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 18) {
                        gestureRow(icon: "arrow.up.arrow.down",
                                   title: locManager.t("showoff.tutorial.vertical.title"),
                                   detail: locManager.t("showoff.tutorial.vertical.detail"))
                        gestureRow(icon: "arrow.left.arrow.right",
                                   title: locManager.t("showoff.tutorial.horizontal.title"),
                                   detail: locManager.t("showoff.tutorial.horizontal.detail"))
                        gestureRow(icon: "hand.tap.fill",
                                   title: locManager.t("showoff.tutorial.tap.title"),
                                   detail: locManager.t("showoff.tutorial.tap.detail"))
                    }
                    .padding(.horizontal, 32)

                    Spacer(minLength: 0)

                    Button(action: onDismiss) {
                        Text(locManager.t("showoff.tutorial.gotIt"))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(accent, in: Capsule())
                    }
                    .padding(.horizontal, 40)
                    .padding(.bottom, 20)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center)
            .scrollBounceBehavior(.basedOnSize)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .accessibilityAddTraits(.isModal)
    }

    private func gestureRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Sensor index sheet — grid of all sensors w/ accent dots

struct SOSensorIndex: View {
    let currentID: String
    let onSelect: (String, Int?) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var locManager: LocalizationManager

    private let cols = [GridItem(.adaptive(minimum: 110), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                ShowOff3DShortcuts { shortcut in
                    onSelect(shortcut.sensorID, shortcut.variant)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(SOSensors.all) { s in
                        Button {
                            onSelect(s.id, nil)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Circle().fill(s.accent).frame(width: 10, height: 10)
                                        .shadow(color: s.accent.opacity(0.7), radius: 6)
                                    Text(s.id)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if s.id == currentID {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(s.accent)
                                    }
                                }
                                Text(s.localizedShort(language: locManager.currentLanguage))
                                    .lineLimit(1).minimumScaleFactor(0.75)
                                    .font(.system(size: 16, weight: .heavy).width(.condensed))
                                    .tracking(0.5)
                                Text("\(s.variants.count) \(locManager.t("showoff.variants"))")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(.ultraThinMaterial)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(
                                        s.id == currentID ? s.accent : Color.white.opacity(0.06),
                                        lineWidth: s.id == currentID ? 1.5 : 0.5
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle(locManager.t("showoff.allSensors"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(locManager.t("button.done")) { dismiss() }
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}

// MARK: - Tail label tag — small "Show-Off" entry button used on detail views

struct ShowOffEntryButton: View {
    let sensorID: String
    let accent: Color
    @State private var present = false
    @EnvironmentObject private var locManager: LocalizationManager
    var body: some View {
        Button {
            present = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.inset.filled.and.cursorarrow")
                    .font(.system(size: 14, weight: .semibold))
                Text(locManager.t("showoff.button.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .foregroundStyle(.white)
            .cornerRadius(14)
            .shadow(color: accent.opacity(0.45), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locManager.t("showoff.mode"))
        .fullScreenCover(isPresented: $present) {
            ShowOffMode(initialSensorID: sensorID)
        }
    }
}

// MARK: - Convenience modifier — drop a Show-Off banner above any sensor detail.
// Also hosts the "{ } SDK JSON" inspector button, so every sensor detail page
// (all use `.showOffEntry`) gets the raw-SDK view from this one place.

struct ShowOffEntryModifier: ViewModifier {
    let sensorID: String
    let accent: Color
    @State private var copyBox = CopyBox()

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ShowOffEntryButton(sensorID: sensorID, accent: accent)
                SDKInspectorButton(sensorID: sensorID, accent: accent)
                CopyMenu(box: copyBox,
                         title: SOSensors.all.first { $0.id == sensorID }?.title ?? "Sensor \(sensorID)",
                         sensorID: sensorID, accent: accent)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 1))
            }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
            if let shortcut = ShowOff3DShortcut.allCases.first(where: { $0.sensorID == sensorID }) {
                ShowOff3DShortcutButton(shortcut: shortcut)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }
            content
                .onPreferenceChange(CopySectionsKey.self) { copyBox.sections = $0 }
        }
        .copyToast()
    }
}

extension View {
    func showOffEntry(sensorID: String, accent: Color) -> some View {
        modifier(ShowOffEntryModifier(sensorID: sensorID, accent: accent))
    }
}

// MARK: - Dashboard launcher — prominent Show-Off button on the main screen.

/// Hero call-to-action on the Dashboard. Launches Show-Off Mode at the very
/// first sensor; first-ever launch surfaces the gesture coach overlay.
struct DashboardShowOffButton: View {
    @State private var present = false
    @EnvironmentObject private var locManager: LocalizationManager

    private var accent: Color { SOSensors.all.first?.accent ?? .blue }

    var body: some View {
        Button {
            present = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.white.opacity(0.18))
                    Image(systemName: "sparkles")
                        .font(.title3.weight(.bold))
                        .symbolRenderingMode(.hierarchical)
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 4) {
                    Text(locManager.t("showoff.button.title"))
                        .font(.headline.weight(.heavy))
                        .lineLimit(1)
                    Text(locManager.t("showoff.button.subtitle"))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                        .opacity(0.86)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.headline.weight(.bold))
                    .opacity(0.74)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 82)
            .background(
                LinearGradient(
                    colors: [accent, Color(red: 0.93, green: 0.27, blue: 0.60)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(alignment: .topTrailing) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 54, weight: .bold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white.opacity(0.16))
                    .padding(.trailing, 16)
                    .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: accent.opacity(0.28), radius: 14, x: 0, y: 7)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dashboard.showoff")
        .accessibilityLabel(locManager.t("showoff.button.title"))
        .accessibilityHint(locManager.t("showoff.button.subtitle"))
        .fullScreenCover(isPresented: $present) {
            ShowOffMode(initialSensorID: SOSensors.all.first?.id ?? "01")
        }
    }
}
