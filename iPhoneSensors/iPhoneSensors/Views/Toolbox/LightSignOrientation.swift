import SwiftUI
import UIKit

/// Each sign editor shares a rotation choice with its player, scoped to their window.
@MainActor @Observable
final class SignRotation {
    enum Mode: String, CaseIterable {
        case auto, lock, portrait, landscape

        func title(_ words: SignWords) -> String {
            switch self {
            case .auto: words("Auto rotate", "หมุนอัตโนมัติ")
            case .lock: words("Lock current orientation", "ล็อกแนวปัจจุบัน")
            case .portrait: words("Portrait", "แนวตั้ง")
            case .landscape: words("Landscape", "แนวนอน")
            }
        }

        var icon: String {
            switch self {
            case .auto: "arrow.triangle.2.circlepath"
            case .lock: "lock.rotation"
            case .portrait: "rectangle.portrait"
            case .landscape: "rectangle"
            }
        }
    }

    private(set) var mode = Mode.auto
    private(set) var windowSize = CGSize.zero
    private var orientation = UIInterfaceOrientation.unknown
    private var locked = UIInterfaceOrientation.portrait
    private var lockedWide = false

    var turns: Int {
        Self.fallbackTurns(mode: mode, locked: locked, size: windowSize, orientation: orientation)
    }

    // Fit an upright representation of the selected output in the editor.
    var previewAspect: CGFloat? {
        guard mode != .auto, windowSize.width > 0, windowSize.height > 0 else { return nil }
        let size = canvasSize(in: windowSize)
        return size.width / size.height
    }

    func canvasSize(in viewport: CGSize) -> CGSize {
        let wide: Bool? = switch mode {
        case .auto: nil
        case .lock: lockedWide
        case .portrait: false
        case .landscape: true
        }
        return Self.fittedSize(in: viewport, turns: turns, wide: wide)
    }

    /// In Split View the display can already face the requested direction
    /// while the tile is a different shape. Fit the sign without turning twice.
    static func fittedSize(in viewport: CGSize, turns: Int, wide: Bool?) -> CGSize {
        let available = turns.isMultiple(of: 2) ? viewport : CGSize(width: viewport.height, height: viewport.width)
        guard let wide else { return available }
        if wide && available.width <= available.height {
            return CGSize(width: available.width, height: available.width * 0.75)
        }
        if !wide && available.height <= available.width {
            return CGSize(width: available.height * 0.75, height: available.height)
        }
        return available
    }

    @ObservationIgnored private static let owners = NSMapTable<UIWindow, SignRotation>.weakToWeakObjects()
    @ObservationIgnored private let hosts = NSHashTable<UIView>.weakObjects()
    @ObservationIgnored private weak var window: UIWindow?
    @ObservationIgnored private var measurementPending = false

    static func supportedOrientations(for window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let window else { return .all }
        // iPadOS owns the window and keyboard orientation. A sign choice
        // applies to its canvas only, including in resizable windows.
        guard window.traitCollection.userInterfaceIdiom != .pad else { return .all }
        return owners.object(forKey: window)?.mask ?? .allButUpsideDown
    }

    private var mask: UIInterfaceOrientationMask? {
        switch mode {
        case .auto: nil
        case .portrait: .portrait
        case .landscape: .landscape
        case .lock: UIInterfaceOrientationMask(rawValue: 1 << locked.rawValue)
        }
    }

    func choose(_ choice: Mode) {
        guard let window else { return }
        window.endEditing(true)
        measure()
        if choice == .lock {
            let output = canvasSize(in: windowSize)
            lockedWide = output.width > output.height
            locked = Self.direction(orientation, size: windowSize, adding: turns)
        }
        mode = choice
        Self.update(window)
        scheduleLayout()
    }

    private static func update(_ window: UIWindow) {
        guard window.traitCollection.userInterfaceIdiom != .pad else { return }
        var controller = window.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        let mask = supportedOrientations(for: window)
        window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in
            // A tiled or fixed-size scene can refuse. The sign also adapts in place.
        }
    }

    fileprivate func attach(_ host: UIView, to window: UIWindow) {
        hosts.add(host)
        self.window = window
        Self.owners.setObject(self, forKey: window)
        scheduleLayout()
    }

    fileprivate func detach(_ host: UIView) {
        hosts.remove(host)
        // During a full-screen transition both hosts may leave the window briefly.
        Task { @MainActor [self] in
            await Task.yield()
            guard hosts.allObjects.isEmpty, let window, Self.owners.object(forKey: window) === self else { return }
            Self.owners.removeObject(forKey: window)
            if mode != .auto { Self.update(window) }
            self.window = nil
        }
    }

    fileprivate func scheduleLayout() {
        // Coalesce callbacks without delaying rotation or writing SwiftUI state
        // from inside UIKit's layout pass.
        guard !measurementPending else { return }
        measurementPending = true
        Task { @MainActor [weak self] in
            self?.measurementPending = false
            self?.measure()
        }
    }

    private func measure() {
        guard let window, let scene = window.windowScene else { return }
        let size = window.bounds.size
        let angle = scene.effectiveGeometry.interfaceOrientation
        if windowSize != size { windowSize = size }
        if orientation != angle { orientation = angle }
    }

    // Clockwise quarter turns in the display's native coordinate system.
    // A portrait-shaped iPad tile can be on a landscape display (and vice versa).
    private static let directions: [UIInterfaceOrientation] = [
        .portrait, .landscapeRight, .portraitUpsideDown, .landscapeLeft
    ]

    private static func index(_ orientation: UIInterfaceOrientation, size: CGSize) -> Int {
        directions.firstIndex(of: orientation) ?? (size.width > size.height ? 1 : 0)
    }

    static func direction(_ orientation: UIInterfaceOrientation, size: CGSize,
                          adding turns: Int) -> UIInterfaceOrientation {
        directions[(index(orientation, size: size) + turns % 4 + 4) % 4]
    }

    static func fallbackTurns(mode: Mode, locked: UIInterfaceOrientation, size: CGSize,
                              orientation: UIInterfaceOrientation) -> Int {
        guard size.width > 0, size.height > 0 else { return 0 }
        let current = index(orientation, size: size)
        switch mode {
        case .auto: return 0
        case .portrait:
            if current.isMultiple(of: 2) { return 0 }
            return current == 1 ? -1 : 1
        case .landscape:
            return current.isMultiple(of: 2) ? 1 : 0
        case .lock:
            let delta = (index(locked, size: size) - current + 4) % 4
            return delta == 3 ? -1 : delta
        }
    }
}

private struct SignWindowProbe: UIViewControllerRepresentable {
    let rotation: SignRotation

    final class Probe: UIView {
        weak var rotation: SignRotation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { rotation?.attach(self, to: window) }
            else { rotation?.detach(self) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            rotation?.scheduleLayout()
        }
    }

    final class Controller: UIViewController {
        let probe = Probe()

        override func loadView() {
            probe.isUserInteractionEnabled = false
            view = probe
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            // A half-turn can change the interface direction with identical bounds.
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.probe.rotation?.scheduleLayout()
            }
        }
    }

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.probe.rotation = rotation
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.probe.rotation?.scheduleLayout()
    }
}

extension View {
    func signWindow(_ rotation: SignRotation) -> some View {
        background(SignWindowProbe(rotation: rotation).allowsHitTesting(false))
    }
}

/// Only the message turns inside an iPad or other fixed window. The keyboard,
/// navigation, gestures and playback controls stay in system coordinates.
struct OrientedSignStage: View {
    let design: SignDesign
    let playing: Bool
    @Environment(SignRotation.self) private var rotation

    var body: some View {
        GeometryReader { geo in
            let size = rotation.canvasSize(in: geo.size)
            SignStage(design: design, playing: playing)
                .frame(width: size.width, height: size.height)
                .rotationEffect(.degrees(90 * Double(rotation.turns)))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

struct SignOrientationButton: View {
    @Environment(SignRotation.self) private var rotation
    @AppStorage("appLanguage") private var language: AppLanguage = .english

    var body: some View {
        let words = SignWords(language: language)
        Menu {
            ForEach(SignRotation.Mode.allCases, id: \.self) { mode in
                Button {
                    rotation.choose(mode)
                } label: {
                    Label(mode.title(words), systemImage: mode == rotation.mode ? "checkmark" : mode.icon)
                }
                .accessibilityIdentifier("sign.orientation." + mode.rawValue)
            }
        } label: {
            Image(systemName: rotation.mode.icon)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(words("Orientation", "การหมุนหน้าจอ"))
        .accessibilityValue(rotation.mode.title(words))
        .accessibilityIdentifier("sign.orientation")
    }
}
