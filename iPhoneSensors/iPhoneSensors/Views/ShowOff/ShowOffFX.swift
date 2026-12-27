import SwiftUI
import QuartzCore

// MARK: - Screen-wide reactions
//
// Touches send a pulse to the hand-drawn background and nearby components.
// Readouts remain visible throughout. Tap comparisons are snapshots in
// ShowOffFeedback.swift, independent of subsequent live sensor samples.

struct SOPulse: Equatable {
    let id: Int
    /// Tap point in the stage's coordinate space.
    let origin: CGPoint
    let size: CGSize
    /// 1 for a single tap, rising with quick repeated taps.
    let combo: Int
    /// The tap changes the unit system.
    let flips: Bool
    /// The tap landed on an element that owns its touches (map, slider): ring only.
    let light: Bool
}

private struct SOPulseKey: EnvironmentKey {
    static let defaultValue: SOPulse? = nil
}

extension EnvironmentValues {
    var soPulse: SOPulse? {
        get { self[SOPulseKey.self] }
        set { self[SOPulseKey.self] = newValue }
    }
}

/// How one component answers a pulse: when the wave arrives and which way it leans.
struct SOWave: Equatable {
    /// Points per second.
    static let speed: CGFloat = 1500
    static let maxDelay = 0.6

    var delay = 0.0
    var axisX: CGFloat = 1
    var axisY: CGFloat = 0
    var power = 0.0

    init() {}

    init(pulse: SOPulse?, frame: CGRect) {
        guard let pulse, !frame.isEmpty else { return }
        let dx = frame.midX - pulse.origin.x, dy = frame.midY - pulse.origin.y
        let distance = hypot(dx, dy)
        delay = Self.delay(distance: distance)
        if distance > 1 {
            // Lean away from the tap: the far edge dips.
            axisX = -dy / distance
            axisY = dx / distance
        }
        let touched = frame.insetBy(dx: -6, dy: -6).contains(pulse.origin)
        power = touched ? 1.5 : max(0.45, 1 - Double(distance) / 900)
    }

    static func delay(distance: CGFloat) -> Double {
        min(maxDelay, Double(max(0, distance) / speed))
    }
}

private final class SOFrameBox {
    var frame = CGRect.zero
}

private struct SOKick {
    var scale = 1.0
    var tilt = 0.0
    var glow = 0.0
}

/// Highlight text on unit changes without flipping, fading or moving the page.
struct SOReactive: ViewModifier {
    var strength = 1.0
    var readout = false
    @Environment(\.soPulse) private var pulse
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var box = SOFrameBox()

    func body(content: Content) -> some View {
        let wave = SOWave(pulse: pulse, frame: box.frame)
        let isConversion = pulse?.flips == true
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(SOStage.space))
            } action: { frame in
                box.frame = frame
            }
            .keyframeAnimator(initialValue: SOKick(), trigger: pulse?.id) { view, kick in
                view
                    .brightness(kick.glow)
                    .scaleEffect(kick.scale)
                    .rotation3DEffect(.degrees(kick.tilt), axis: (wave.axisX, wave.axisY, 0), perspective: 0.6)
            } keyframes: { _ in
                let wait = max(0.001, wave.delay)
                let power = reduceMotion || pulse?.light == true || isConversion ? 0 : wave.power * strength * 0.42
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1, duration: wait)
                    SpringKeyframe(1 + (isConversion && readout && !reduceMotion ? 0.045 : 0.09 * power),
                                   duration: 0.12, spring: .snappy)
                    SpringKeyframe(1, duration: 0.55, spring: .bouncy(duration: 0.4, extraBounce: 0.2))
                }
                KeyframeTrack(\.tilt) {
                    LinearKeyframe(0, duration: wait)
                    SpringKeyframe(16 * power, duration: 0.14, spring: .snappy)
                    SpringKeyframe(0, duration: 0.7, spring: .bouncy(duration: 0.5, extraBounce: 0.25))
                }
                KeyframeTrack(\.glow) {
                    LinearKeyframe(0, duration: wait)
                    LinearKeyframe(0.3 * min(1, wave.power) * strength, duration: 0.08)
                    CubicKeyframe(0, duration: 0.45)
                }
            }
    }
}

extension View {
    /// The view answers screen taps: it kicks when the pulse reaches it.
    func soReactive(_ strength: Double = 1) -> some View {
        modifier(SOReactive(strength: strength))
    }

    /// Keep the old and new digits legible during a unit change.
    func soReadout(_ strength: Double = 1) -> some View {
        modifier(SOReactive(strength: strength, readout: true))
    }

    /// For a readout that used to be its own "change units" button: keeps that
    /// action for VoiceOver and Switch Control. Sighted taps go through the stage.
    func soUnitsAction() -> some View {
        modifier(SOUnitsAction())
    }

    /// Marks a control that has its own action, so tapping it sends a pulse without
    /// changing units. `SOPressStyle` buttons carry it already; add it to system
    /// buttons, pickers, switches and tap gestures. It goes by the control's frame,
    /// not by timing, so a slow press and a control UIKit draws are both covered.
    func soControl() -> some View {
        anchorPreference(key: SOControlRegionsKey.self, value: .bounds) { [$0] }
    }
}

struct SOControlRegionsKey: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

/// A `VStack` whose children each answer the pulse on their own, so the wave is
/// seen moving through a screen's layout. Every Show-Off variant lays out its
/// main column with this.
struct SOStack<Content: View>: View {
    var alignment: HorizontalAlignment = .center
    var spacing: CGFloat?
    private let content: Content

    init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        GeometryReader { geo in
            let available = geo.size
            let fit = InstrumentCanvas(size: available)
            _VariadicView.Tree(SOStackRoot(alignment: alignment, spacing: spacing)) { content }
                .environment(\.soSmallInstrument, fit.scale < 0.96)
                // Some compositions have a fixed minimum (e.g. a 340-point
                // gauge plus its label). Fit the measured overflow as well.
                .visualEffect { stack, proxy in
                    stack.scaleEffect(max(0.01, min(fit.scale,
                                                   available.width / max(1, proxy.size.width),
                                                   available.height / max(1, proxy.size.height))))
                }
                .frame(width: fit.width, height: fit.height)
                .position(x: available.width / 2, y: available.height / 2)
        }
    }
}

private struct SOStackRoot: _VariadicView_UnaryViewRoot {
    let alignment: HorizontalAlignment
    let spacing: CGFloat?

    func body(children: _VariadicView.Children) -> some View {
        InstrumentColumns(stack: VStackLayout(alignment: alignment, spacing: spacing), spacing: spacing ?? 0) {
            ForEach(children) { child in
                child.soReactive(0.7)
            }
        }
    }
}

/// Preserve the reading order and child identities when the window changes.
/// Split at the item boundary nearest half the stack's natural height.
private struct InstrumentColumns<Stack: Layout>: Layout {
    let stack: Stack
    let spacing: CGFloat

    private func split(_ items: Subviews, width: CGFloat) -> Int? {
        guard width >= 660, items.count > 1 else { return nil }
        let proposal = ProposedViewSize(width: (width - 24) / 2, height: nil)
        let heights = items.map { $0.sizeThatFits(proposal).height + spacing }
        let total = heights.reduce(0, +)
        var sum: CGFloat = 0
        var difference = CGFloat.infinity
        var split = 1
        for i in 1..<heights.count {
            sum += heights[i - 1]
            let delta = abs(total - 2 * sum)
            if delta < difference {
                difference = delta
                split = i
            }
        }
        return split
    }

    private func measure(_ items: Subviews, proposal: ProposedViewSize) -> CGSize {
        var state = stack.makeCache(subviews: items)
        return stack.sizeThatFits(proposal: proposal, subviews: items, cache: &state)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let width = proposal.width, width.isFinite, let height = proposal.height, height.isFinite,
              let boundary = split(subviews, width: width) else {
            return measure(subviews, proposal: proposal)
        }
        let column = ProposedViewSize(width: (width - 24) / 2, height: height)
        let left = measure(subviews[0..<boundary], proposal: column)
        let right = measure(subviews[boundary..<subviews.count], proposal: column)
        return CGSize(width: max(width, 2 * max(left.width, right.width) + 24),
                      height: max(height, left.height, right.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        func place(_ items: Subviews, in rect: CGRect, paired: Bool) {
            var state = stack.makeCache(subviews: items)
            var offer = ProposedViewSize(rect.size)
            if paired {
                // A trailing flexible spacer normally pins a caption to the top
                // of a mostly empty second column. Centre the group as a whole.
                let natural = measure(items, proposal: .init(width: rect.width, height: nil)).height
                offer.height = min(rect.height, max(rect.height * 0.58, natural + 24))
            }
            let size = stack.sizeThatFits(proposal: offer, subviews: items, cache: &state)
            let frame = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                               width: size.width, height: size.height)
            stack.placeSubviews(in: frame, proposal: offer, subviews: items, cache: &state)
        }
        guard let boundary = split(subviews, width: bounds.width) else {
            place(subviews, in: bounds, paired: false)
            return
        }
        let width = (bounds.width - 24) / 2
        place(subviews[0..<boundary], in: CGRect(origin: bounds.origin, size: CGSize(width: width, height: bounds.height)), paired: true)
        place(subviews[boundary..<subviews.count], in: CGRect(x: bounds.maxX - width, y: bounds.minY,
                                               width: width, height: bounds.height), paired: true)
    }
}

private struct SOUnitsAction: ViewModifier {
    @EnvironmentObject private var locManager: LocalizationManager

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(locManager.t("showoff.units.hint"))
            .accessibilityAction { SOUnits.shared.cycle() }
    }
}

// MARK: - Ripple

private struct SORippleClock {
    /// Seconds since the tap.
    var time = 0.0
}

/// Bends and lights the background art as a pulse passes through it.
///
/// Only the background gets the shader, never a screen's content. SwiftUI draws
/// whatever a layer effect covers into one offscreen layer, also while the effect
/// is switched off, and in that layer a map, a 3D view, a slider or a progress bar
/// becomes a yellow placeholder and a scroll view's content disappears without a
/// warning. The background is drawn by hand, so none of that can happen to it.
struct SORippleFloor: ViewModifier {
    @Environment(\.soPulse) private var pulse
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var box = SOFrameBox()

    func body(content: Content) -> some View {
        let amplitude = self.amplitude
        // The pulse is in stage coordinates; the shader works in the view's own.
        let origin = CGPoint(x: (pulse?.origin.x ?? 0) - box.frame.minX,
                             y: (pulse?.origin.y ?? 0) - box.frame.minY)
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(SOStage.space))
            } action: { frame in
                box.frame = frame
            }
            .keyframeAnimator(initialValue: SORippleClock(), trigger: pulse?.id) { view, clock in
                view.layerEffect(
                    ShaderLibrary.SORipple(.float2(origin), .float(clock.time), .float(amplitude),
                                           .float(16), .float(7), .float(SOWave.speed)),
                    maxSampleOffset: CGSize(width: amplitude, height: amplitude),
                    isEnabled: amplitude > 0 && clock.time > 0 && clock.time < SOStage.rippleTime)
            } keyframes: { _ in
                KeyframeTrack(\.time) {
                    MoveKeyframe(0)
                    LinearKeyframe(SOStage.rippleTime, duration: SOStage.rippleTime)
                }
            }
    }

    private var amplitude: CGFloat {
        guard let pulse, !pulse.light, !pulse.flips, !reduceMotion else { return 0 }
        return 14 + 2 * CGFloat(pulse.combo - 1)
    }
}

extension View {
    /// Lets a tap's wave bend this view. For hand-drawn background art only: see
    /// `SORippleFloor` for why a screen's content must not carry it.
    func soRippleFloor() -> some View {
        modifier(SORippleFloor())
    }
}

// MARK: - Stage

private struct SOPunch {
    var scale = 1.0
    var tilt = 0.0
}

/// Wraps one screen: turns taps into pulses, tilts the page toward the tap and
/// draws the burst over it.
struct SOStage: ViewModifier {
    static let space = "so.stage"
    static let comboWindow: TimeInterval = 0.65
    static let maxCombo = 9

    /// How long the ripple bends the background art.
    nonisolated static let rippleTime = 1.1

    let accent: Color
    /// Space to keep clear above the unit toast. It sits under the top bar, away
    /// from the ticker bars and figures lower on the page. Defaults to the chrome.
    var toastInset: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.soChromeInsets) private var chrome
    @State private var pulse: SOPulse?
    @State private var count = 0
    @State private var combo = 0
    @State private var lastTap = Date.distantPast
    @State private var size = CGSize.zero
    @State private var regions = SORegionBox()
    @State private var feedback = SOFeedback()
    @State private var conversionPoint: CGPoint?
    @EnvironmentObject private var loc: LocalizationManager

    func body(content: Content) -> some View {
        let tiltAxis = axis
        content
            .environment(\.soPulse, pulse)
            .environment(feedback)
            .coordinateSpace(.named(Self.space))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .backgroundPreferenceValue(SOInteractiveRegionsKey.self) { anchors in
                GeometryReader { geo in
                    let rects = anchors.map { geo[$0] }
                    Color.clear
                        .onAppear { regions.rects = rects }
                        .onChange(of: rects) { _, new in regions.rects = new }
                }
            }
            .backgroundPreferenceValue(SOControlRegionsKey.self) { anchors in
                GeometryReader { geo in
                    let rects = anchors.map { geo[$0] }
                    Color.clear
                        .onAppear { regions.controls = rects }
                        .onChange(of: rects) { _, new in regions.controls = new }
                }
            }
            .simultaneousGesture(
                SpatialTapGesture(coordinateSpace: .named(Self.space)).onEnded { tap(at: $0.location) }
            )
            .keyframeAnimator(initialValue: SOPunch(), trigger: pulse?.id) { view, punch in
                view
                    .scaleEffect(punch.scale)
                    .rotation3DEffect(.degrees(punch.tilt), axis: tiltAxis, perspective: 0.55)
            } keyframes: { _ in
                let amount = punchAmount
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1 - 0.006 * amount, duration: 0.09)
                    SpringKeyframe(1, duration: 0.6, spring: .bouncy(duration: 0.45, extraBounce: 0.15))
                }
                KeyframeTrack(\.tilt) {
                    CubicKeyframe(amount, duration: 0.09)
                    SpringKeyframe(0, duration: 0.8, spring: .bouncy(duration: 0.55, extraBounce: 0.22))
                }
            }
            .overlay {
                SOBurstLayer(pulse: pulse, accent: accent)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlayPreferenceValue(SOReadingKey.self) { readings in
                GeometryReader { geo in
                    SOChangeOverlay(feedback: feedback, accent: accent,
                                    top: toastInset ?? chrome.top, bottom: chrome.bottom)
                        .onChange(of: SOU.system) { old, new in
                            let point = conversionPoint
                            conversionPoint = nil
                            // Resolve anchors only at conversion time. A high-rate
                            // reading must not drive the transient text animation.
                            let visible = readings.filter { geo[$0.0].intersects(CGRect(origin: .zero, size: geo.size)) }
                            let reading = point.flatMap { tap in
                                visible.first { geo[$0.0].contains(tap) }?.1
                            } ?? visible.first { $0.1.value != nil }?.1 ?? visible.first?.1
                            let from = reading?.text(in: old)
                            let to = reading?.text(in: new)
                            let name = loc.t(new.titleKey)
                            if let from, let to, from != to {
                                feedback.show(before: from, after: to, system: name, point: point)
                            } else {
                                // A compass heading, a percentage or an unavailable
                                // sensor cannot truthfully show a changed number.
                                feedback.show(before: loc.t(old.titleKey), after: name,
                                              system: loc.t("showoff.units.hint"), point: point)
                            }
                        }
                }
            }
            .background {
                SOShakeListener { shake() }
            }
    }

    /// Offset of the tap from the centre, −1…1 on each axis.
    private var lean: CGPoint {
        guard let pulse, size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: max(-1, min(1, (pulse.origin.x - size.width / 2) / (size.width / 2))),
                       y: max(-1, min(1, (pulse.origin.y - size.height / 2) / (size.height / 2))))
    }

    /// The side under the finger dips away.
    private var axis: (x: CGFloat, y: CGFloat, z: CGFloat) {
        let lean = lean
        return hypot(lean.x, lean.y) < 0.05 ? (1, 0, 0) : (-lean.y, lean.x, 0)
    }

    private var punchAmount: Double {
        guard let pulse, !pulse.light, !pulse.flips, !reduceMotion else { return 0 }
        let reach = min(1, Double(hypot(lean.x, lean.y)))
        return (0.6 + 1.1 * reach) * (1 + 0.12 * Double(pulse.combo - 1))
    }

    private func tap(at point: CGPoint) {
        // Resolve hit regions before the button's action removes a control
        // (for example, clearing a map pin also removes its distance row).
        let onControl = regions.controls.contains { $0.contains(point) }
        let light = regions.rects.contains { $0.contains(point) }
        DispatchQueue.main.async {
            fire(at: point, flips: !onControl && !light, light: light, haptic: !onControl)
        }
    }

    /// Shaking the device rattles the screen from its centre. Units stay as they are.
    private func shake() {
        guard size.width > 0, Date().timeIntervalSince(lastTap) > 0.9 else { return }
        fire(at: CGPoint(x: size.width / 2, y: size.height / 2), flips: false, light: false, haptic: true)
    }

    private func fire(at point: CGPoint, flips: Bool, light: Bool, haptic: Bool) {
        let now = Date()
        combo = now.timeIntervalSince(lastTap) < Self.comboWindow ? min(combo + 1, Self.maxCombo) : 1
        lastTap = now
        count += 1
        pulse = SOPulse(id: count, origin: point, size: size, combo: combo, flips: flips, light: light)
        if haptic { SOHaptics.pulse(combo: combo) }
        guard flips else { return }
        conversionPoint = point
        SOUnits.shared.cycle()
    }
}

extension View {
    /// Makes a full screen answer taps with a pulse. See `SOStage`.
    func soStage(accent: Color, toastInset: CGFloat? = nil) -> some View {
        modifier(SOStage(accent: accent, toastInset: toastInset))
    }
}

/// Watches the accelerometer for a hard shake. A view of its own, so sensor
/// updates re-render only this and not the screen it sits behind.
private struct SOShakeListener: View {
    /// Total acceleration, in g, that counts as a shake (1 g is the device at rest).
    static let threshold = 2.6
    let action: () -> Void
    @EnvironmentObject private var motion: MotionSensorManager

    var body: some View {
        Color.clear
            .onReceive(motion.samplePublisher) { sample in
                guard sample.sensorID == .accelerometer,
                      case let .acceleration(x, y, z) = sample.payload,
                      (x * x + y * y + z * z).squareRoot() > Self.threshold else { return }
                action()
            }
    }
}

// MARK: - Burst (ring, flash, sparks) drawn over the stage

private struct SOBurstLayer: View {
    let pulse: SOPulse?
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bursts: [SOBurst] = []

    var body: some View {
        ZStack {
            if !bursts.isEmpty {
                TimelineView(.animation) { timeline in
                    Canvas { context, _ in
                        for burst in bursts {
                            burst.draw(&context, age: timeline.date.timeIntervalSince(burst.start),
                                       accent: accent, reduced: reduceMotion)
                        }
                    }
                }
            }
        }
        .task(id: pulse?.id) {
            guard let pulse else { return }
            let now = Date()
            bursts.removeAll { now.timeIntervalSince($0.start) > SOBurst.life }
            bursts.append(SOBurst(pulse: pulse, start: now))
            if bursts.count > 4 { bursts.removeFirst(bursts.count - 4) }
            try? await Task.sleep(for: .seconds(SOBurst.life))
            guard !Task.isCancelled else { return }
            bursts.removeAll()
        }
    }
}

struct SOBurst {
    static let life = 1.3
    let pulse: SOPulse
    let start: Date

    /// Deterministic 0…1 value for spark `index`, so a burst looks the same on every frame.
    static func noise(_ seed: Int, _ index: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: seed &* 73_856_093 ^ index &* 19_349_663 ^ salt &* 83_492_791)
        x ^= x >> 33; x = x &* 0xff51_afd7_ed55_8ccd
        x ^= x >> 33; x = x &* 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    static func sparkCount(combo: Int, light: Bool) -> Int {
        light ? 6 : min(64, 14 + 7 * max(0, combo - 1))
    }

    func draw(_ context: inout GraphicsContext, age: Double, accent: Color, reduced: Bool) {
        guard age >= 0, age < Self.life else { return }
        let origin = pulse.origin
        let reach = max(240, hypot(pulse.size.width, pulse.size.height))
        let combo = Double(pulse.combo)
        var glow = context
        glow.blendMode = .plusLighter

        // Flash under the finger.
        let flash = max(0, 1 - age / 0.28)
        if flash > 0 {
            let radius = (pulse.light ? 60 : 130) * (1 + 0.1 * combo)
            let rect = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)
            glow.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [.white.opacity(0.55 * flash), accent.opacity(0.35 * flash), .clear]),
                center: origin, startRadius: 0, endRadius: radius))
        }

        guard !reduced else { return }
        if pulse.flips {
            let t = age / 0.42
            guard t < 1 else { return }
            let radius = 10 + 36 * t
            let ring = CGRect(x: origin.x - radius, y: origin.y - radius, width: 2 * radius, height: 2 * radius)
            glow.stroke(Path(ellipseIn: ring), with: .color(accent.opacity(1 - t)), lineWidth: 2.5)
            return
        }
        // Rings travel at the same speed as the wave the components answer.
        let ringLife = pulse.light ? 0.5 : 0.95
        for ring in 0..<(pulse.light ? 1 : 2) {
            let t = age - Double(ring) * 0.11
            guard t > 0, t < ringLife else { continue }
            let radius = pulse.light ? 30 + 240 * t : min(reach, SOWave.speed * t)
            let alpha = pow(1 - t / ringLife, 1.6)
            let rect = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)
            glow.stroke(Path(ellipseIn: rect),
                        with: .color((ring == 0 ? accent : .white).opacity((ring == 0 ? 0.85 : 0.4) * alpha)),
                        lineWidth: (ring == 0 ? 2 + 5 * alpha : 1) * (1 + 0.08 * combo))
        }
        // Sparks: fast out, slowed by drag, pulled down by gravity.
        let count = Self.sparkCount(combo: pulse.combo, light: pulse.light)
        for index in 0..<count {
            let life = 0.55 + 0.7 * Self.noise(pulse.id, index, 1)
            guard age < life else { continue }
            let angle = 2 * Double.pi * (Double(index) + Self.noise(pulse.id, index, 2)) / Double(count)
            let speed = (260 + 480 * Self.noise(pulse.id, index, 3)) * (1 + 0.07 * combo) * (pulse.light ? 0.5 : 1)
            let travel = speed * (1 - exp(-3.2 * age)) / 3.2
            let drop = 260 * age * age
            let head = CGPoint(x: origin.x + cos(angle) * travel, y: origin.y + sin(angle) * travel + drop)
            let back = max(0, age - 0.035)
            let tailTravel = speed * (1 - exp(-3.2 * back)) / 3.2
            let tail = CGPoint(x: origin.x + cos(angle) * tailTravel, y: origin.y + sin(angle) * tailTravel + 260 * back * back)
            let alpha = pow(1 - age / life, 1.4)
            let width = 1.4 + 2.2 * Self.noise(pulse.id, index, 4)
            let tint: Color = pulse.combo >= 4
                ? Color(hue: Self.noise(pulse.id, index, 5), saturation: 0.75, brightness: 1)
                : (index % 3 == 0 ? .white : accent)
            var streak = Path()
            streak.move(to: tail)
            streak.addLine(to: head)
            glow.stroke(streak, with: .color(tint.opacity(alpha)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round))
        }

        // Combo counter drifts up from the finger.
        if pulse.combo >= 2 {
            let alpha = min(1, age / 0.08) * max(0, 1 - age / 0.9)
            guard alpha > 0 else { return }
            let label = context.resolve(
                Text(verbatim: "×\(pulse.combo)")
                    .font(.system(size: 22 + 3 * combo, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(alpha)))
            var point = CGPoint(x: origin.x, y: origin.y - 46 - 60 * age)
            point.x = min(max(point.x, 40), max(40, pulse.size.width - 40))
            point.y = max(point.y, 30)
            var shadowed = context
            shadowed.addFilter(.shadow(color: accent.opacity(alpha), radius: 10))
            shadowed.draw(label, at: point)
        }
    }
}

extension SOHaptics {
    /// Tap feedback that grows with the combo.
    static func pulse(combo: Int) {
        switch combo {
        case ...1: UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case 2...3: UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
        case 4: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        default: UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}
