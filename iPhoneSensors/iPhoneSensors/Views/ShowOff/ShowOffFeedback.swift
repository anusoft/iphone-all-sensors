import SwiftUI

/// A single reading in the sensor's original units. Both sides of a tap
/// comparison use this copy, even if a new measurement arrives mid-animation.
struct SOUnitReading: Equatable {
    let quantity: SOQuantity
    let value: Double?
    let digits: Int
    let signed: Bool
    let delta: Bool
    let memory: Bool

    init(_ quantity: SOQuantity, value: Double?, digits: Int = 1, signed: Bool = false, delta: Bool = false,
         memory: Bool = false) {
        self.quantity = quantity
        self.value = value.flatMap { $0.isFinite ? $0 : nil }
        self.digits = digits
        self.signed = signed
        self.delta = delta
        self.memory = memory
    }

    func text(in system: SOUnitSystem) -> String {
        guard let value else { return SOU.symbol(quantity, in: system) }
        if memory { return SOU.bytes(value, binary: true, in: system) }
        return SOU.text(value, quantity, digits: digits, signed: signed, delta: delta, in: system)
    }
}

struct SOReadingKey: PreferenceKey {
    static var defaultValue: [(Anchor<CGRect>, SOUnitReading)] = []
    static func reduce(value: inout [(Anchor<CGRect>, SOUnitReading)], nextValue: () -> [(Anchor<CGRect>, SOUnitReading)]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func soUnitReading(_ quantity: SOQuantity, value: Double?, digits: Int = 1,
                       signed: Bool = false, delta: Bool = false) -> some View {
        let reading = SOUnitReading(quantity, value: value, digits: digits, signed: signed, delta: delta)
        return anchorPreference(key: SOReadingKey.self, value: .bounds) { [($0, reading)] }
    }

    /// Memory uses power-of-two byte counts in all systems, unlike disk capacity.
    func soMemoryReading(_ bytes: UInt64?) -> some View {
        let reading = SOUnitReading(.data, value: bytes.map(Double.init), memory: true)
        return anchorPreference(key: SOReadingKey.self, value: .bounds) { [($0, reading)] }
    }

    /// For switches between discrete metrics. Never observe every sensor sample.
    func soModeFeedback(_ label: String) -> some View {
        modifier(SOModeFeedback(label: label))
    }
}

private struct SOModeFeedback: ViewModifier {
    let label: String
    @Environment(SOFeedback.self) private var feedback
    @EnvironmentObject private var loc: LocalizationManager

    func body(content: Content) -> some View {
        content.onChange(of: label) { old, new in
            feedback.show(before: SOText.localized(old, language: loc.currentLanguage),
                          after: SOText.localized(new, language: loc.currentLanguage))
        }
    }
}

@MainActor @Observable
final class SOFeedback {
    struct Notice: Equatable {
        let before: String
        let after: String
        let system: String?
        let point: CGPoint?
    }
    private(set) var notice: Notice?
    private(set) var revision = 0

    func show(before: String, after: String, system: String? = nil, point: CGPoint? = nil) {
        revision &+= 1
        notice = Notice(before: before, after: after, system: system, point: point)
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: [system, after].compactMap { $0 }.joined(separator: ", "))
        }
    }

    func clear() { notice = nil }
}

/// Keep the comparison beside the finger, inside the safe area and out of the
/// way of the live value. Nothing here intercepts a second tap or a map drag.
struct SOChangeOverlay: View {
    let feedback: SOFeedback
    let accent: Color
    let top: CGFloat
    let bottom: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        GeometryReader { proxy in
            if let notice = feedback.notice {
                let size = proxy.size
                let width = min(352, max(1, size.width - 24))
                let low = top + 34
                let high = max(low, size.height - bottom - 34)
                let point = notice.point ?? CGPoint(x: size.width / 2, y: low - 80)
                let y = point.y - 78 >= low ? point.y - 78 : point.y + 78
                let x = min(size.width - width / 2 - 8, max(width / 2 + 8, point.x))
                SOChangeCard(notice: notice, accent: accent, reduced: reduced)
                    .id(feedback.revision)
                    .transition(reduced ? .opacity : .offset(y: 8).combined(with: .opacity))
                    .frame(width: width)
                    .position(x: x, y: max(low, min(high, y)))
            }
        }
        .allowsHitTesting(false)
        .animation(reduced ? nil : .easeOut(duration: 0.2), value: feedback.revision)
        .task(id: feedback.revision) {
            guard feedback.notice != nil else { return }
            do { try await Task.sleep(for: .seconds(2.4)) } catch { return }
            withAnimation(reduced ? nil : .easeOut(duration: 0.24)) { feedback.clear() }
        }
    }
}

private struct SOChangeCard: View {
    let notice: SOFeedback.Notice
    let accent: Color
    let reduced: Bool
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 3) {
            if let system = notice.system {
                Text(system)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
            }
            HStack(spacing: 9) {
                Text(notice.before)
                    .font(.system(size: 17, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                Image(systemName: "arrow.forward")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(accent)
                Text(notice.after)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .offset(y: appeared || reduced ? 0 : 7)
                    .opacity(appeared || reduced ? 1 : 0.3)
            }
            .monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(Color(white: 0.055).opacity(0.98), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(accent.opacity(0.85), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.24)) { appeared = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(notice.system == nil ? "showoff.modeChange" : "showoff.units")
        .accessibilityLabel(notice.system ?? notice.after)
        .accessibilityValue("\(notice.before) → \(notice.after)")
    }
}
