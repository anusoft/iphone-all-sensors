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
    private(set) var turns = 0
    @ObservationIgnored private static let owners = NSMapTable<UIWindow, SignRotation>.weakToWeakObjects()
    @ObservationIgnored private let hosts = NSHashTable<UIView>.weakObjects()
    @ObservationIgnored private weak var window: UIWindow?
    @ObservationIgnored private var locked: UIInterfaceOrientation = .portrait
    @ObservationIgnored private var adjustment: Task<Void, Never>?

    static func supportedOrientations(for window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let window else { return .all }
        if let mask = owners.object(forKey: window)?.mask { return mask }
        return window.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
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
        guard let window, let scene = window.windowScene else { return }
        window.endEditing(true)
        if choice == .lock {
            let actual = scene.effectiveGeometry.interfaceOrientation
            let wide = window.bounds.width > window.bounds.height
            let landscape = turns.isMultiple(of: 2) ? wide : !wide
            locked = actual.isLandscape == landscape && actual != .unknown
                ? actual : (landscape ? .landscapeRight : .portrait)
        }
        mode = choice
        if choice == .auto { turns = 0 }
        Self.update(window)
        scheduleLayout()
    }

    private static func update(_ window: UIWindow) {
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
            adjustment?.cancel()
            if mode != .auto { Self.update(window) }
            self.window = nil
        }
    }

    fileprivate func scheduleLayout() {
        guard mode != .auto else { return }
        adjustment?.cancel()
        adjustment = Task { @MainActor [weak self] in
            // Give a system rotation priority over rotating the surface ourselves.
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled, let self, let window, let scene = window.windowScene else { return }
            turns = Self.fallbackTurns(mode: mode, locked: locked, size: window.bounds.size,
                                       orientation: scene.effectiveGeometry.interfaceOrientation)
        }
    }

    /// Choose against the whole window so bringing up the keyboard can't rotate a sign.
    static func fallbackTurns(mode: Mode, locked: UIInterfaceOrientation, size: CGSize,
                              orientation: UIInterfaceOrientation) -> Int {
        guard mode != .auto, size.width > 0, size.height > 0 else { return 0 }
        let wantsWide = mode == .lock ? locked.isLandscape : mode == .landscape
        if size.width != size.height, (size.width > size.height) != wantsWide {
            // A tiled scene can report a landscape direction in a tall window.
            // Forcing that axis and then locking it must use the same rotation.
            if wantsWide {
                let target = mode == .lock ? locked : orientation
                return target == .landscapeLeft ? -1 : 1
            }
            return orientation == .landscapeRight ? -1 : 1
        }
        if mode == .lock, orientation != .unknown, orientation != locked,
           orientation.isLandscape == locked.isLandscape { return 2 }
        return 0
    }
}

private struct SignWindowProbe: UIViewRepresentable {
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

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.rotation = rotation
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {}
}

struct SignOrientationContainer<Content: View>: View {
    @Environment(SignRotation.self) private var rotation
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let swap = !rotation.turns.isMultiple(of: 2)
            content()
                .frame(width: swap ? geo.size.height : geo.size.width,
                       height: swap ? geo.size.width : geo.size.height)
                .rotationEffect(.degrees(90 * Double(rotation.turns)))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .background(SignWindowProbe(rotation: rotation))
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
