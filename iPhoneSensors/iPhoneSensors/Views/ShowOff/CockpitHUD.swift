import SwiftUI

/// One surface for every instrument: dark glass, a hairline edge, and an
/// optional accent that tints the edge while something is happening.
struct HUDGlass: ViewModifier {
    var radius: CGFloat = 18
    var accent: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color(red: 0.02, green: 0.04, blue: 0.09).opacity(0.62))
            }
            .overlay(shape.strokeBorder(LinearGradient(colors: [(accent ?? .white).opacity(accent == nil ? 0.28 : 0.75),
                                                                 (accent ?? .white).opacity(0.08)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    func hudGlass(radius: CGFloat = 18, accent: Color? = nil) -> some View {
        modifier(HUDGlass(radius: radius, accent: accent))
    }
}

/// Darkens the top and bottom of the scene so instruments stay legible over a bright sky.
struct HUDScrim: View {
    var body: some View {
        GeometryReader { area in
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom).frame(height: min(150, area.size.height * 0.27))
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.56)], startPoint: .top, endPoint: .bottom).frame(height: min(204, area.size.height * 0.30))
            }
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }
}

struct HUDIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44).hudGlass(radius: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Shows the active input scale and opens the controller panel.
struct ScaleChip: View {
    let scale: ControlScale
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 0) {
                Text(ControlScale.label(scale.push)).font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                Text(scale.automatic ? "AUTO" : "SCALE").font(.system(size: 8, weight: .bold)).tracking(1).opacity(0.7)
            }
            .foregroundStyle(.cyan).padding(.horizontal, 10).frame(minWidth: 50, minHeight: 44)
            .hudGlass(radius: 21, accent: .cyan)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Input scale, " + scale.summary)
        .accessibilityIdentifier("controller.scale")
        .accessibilityHint("Change how far your movement reaches")
    }
}

/// The scale section of the controller panel, shared by rides and Solar Flight.
struct ScaleOptions: View {
    @Binding var choice: ScaleChoice
    let scale: ControlScale
    let unit: String
    let subject: String

    var body: some View {
        Section("Scale") {
            Picker("Scale", selection: $choice) {
                ForEach(ScaleChoice.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("controller.scalePicker")
            LabeledContent("Push 1 m/s²", value: String(format: "%.0f %@/s²", scale.push, unit))
            LabeledContent("Drag 1 cm · approx.", value: String(format: "%.2f %@", scale.touch * 0.01, unit))
            if scale.lag > 0.001 {
                LabeledContent("Response lag from mass", value: String(format: "%.0f ms", scale.lag * 1000))
            }
            Text(scale.push == 1
                 ? "At ×1 the \(subject) gains exactly the speed your hand gives the device."
                 : "The \(subject) gains \(ControlScale.label(scale.push)) the speed your hand gives the device. Auto picks the scale from its top speed and the width of its path.")
            Text("Mass sets how quickly a heavy object answers. It never shrinks your push, so the smallest and largest things stay controllable.")
                .foregroundStyle(.secondary)
        }
    }
}
