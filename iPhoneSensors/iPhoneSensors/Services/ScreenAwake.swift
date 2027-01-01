import UIKit

/// Keeps the screen on while at least one part of the app needs it.
/// There is a single switch for the whole app, so a finished video must not turn it off under a running recording.
@MainActor
enum ScreenAwake {
    private static var reasons = Set<AnyHashable>()

    static func set(_ on: Bool, for reason: AnyHashable) {
        if on { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}
