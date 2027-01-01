import SwiftUI

// MARK: - Adaptive Layout Primitives
//
// One small set of size-class-aware containers used across every page so layout
// reflows fluidly from iPhone SE portrait up to iPad Pro landscape without any
// per-view hardcoded widths. See docs / CLAUDE.md adaptive-design rules.

/// Size-class-derived metrics shared by the adaptive/responsive layer.
/// Centralizing these keeps the iPhone constants and iPad scale factors in sync.
private enum AdaptiveLayoutMetrics {
    static let compactWidthPagePadding: CGFloat = 16
    static let regularWidthPagePadding: CGFloat = 24
    static let compactWidthSensorIconBox: CGFloat = 40
    static let regularWidthSensorIconBox: CGFloat = 44
    static let regularWidthGaugeScale: CGFloat = 1.2
    static let compactWidthChartHeight: CGFloat = 200
    static let regularWidthChartHeight: CGFloat = 244

    static func isRegularWidth(_ horizontalSizeClass: UserInterfaceSizeClass?) -> Bool {
        horizontalSizeClass == .regular
    }

    static func pagePadding(for horizontalSizeClass: UserInterfaceSizeClass?) -> CGFloat {
        isRegularWidth(horizontalSizeClass) ? regularWidthPagePadding : compactWidthPagePadding
    }

    static func sensorIconBoxSize(for horizontalSizeClass: UserInterfaceSizeClass?) -> CGFloat {
        isRegularWidth(horizontalSizeClass) ? regularWidthSensorIconBox : compactWidthSensorIconBox
    }

    static func gaugeSize(_ size: CGFloat, for horizontalSizeClass: UserInterfaceSizeClass?) -> CGFloat {
        size * (isRegularWidth(horizontalSizeClass) ? regularWidthGaugeScale : 1)
    }

    static func chartHeight(for horizontalSizeClass: UserInterfaceSizeClass?) -> CGFloat {
        isRegularWidth(horizontalSizeClass) ? regularWidthChartHeight : compactWidthChartHeight
    }
}

@MainActor
enum LocalizedDisplayValue {
    static func number(_ format: String, _ value: Double, unitKey: String, localization: LocalizationManager) -> String {
        "\(ScreenText.value(String(format: format, value))) \(localization.t(unitKey))"
    }

    static func numberNoSpace(_ format: String, _ value: Double, unitKey: String, localization: LocalizationManager) -> String {
        ScreenText.value("\(String(format: format, value))\(localization.t(unitKey))")
    }

    static func ratio(_ format: String, _ first: Double, _ second: Double, unitKey: String, localization: LocalizationManager) -> String {
        "\(ScreenText.value(String(format: format, first, second))) \(localization.t(unitKey))"
    }
}

/// Small groups of cards use the width proposed by their parent, including
/// nested panels and split windows. A partial final row shares the full width.
struct CardRows: Layout {
    let minimum: CGFloat
    let spacing: CGFloat
    var independentColumns = false
    var maximumColumns = Int.max

    func columns(width: CGFloat, count: Int) -> Int {
        guard width.isFinite, width > 0, minimum.isFinite, minimum > 0, count > 1 else { return 1 }
        let capacity = (width + spacing) / (minimum + spacing)
        return max(1, Int(min(CGFloat(min(count, maximumColumns)), capacity)))
    }

    private func arrange(width: CGFloat, subviews: Subviews, origin: CGPoint?) -> CGFloat {
        let count = columns(width: width, count: subviews.count)
        // Panels often mix a tall chart or history with a short control. Keep a
        // fixed column for each child so live text updates cannot move a button
        // across the screen. Each column starts its next card independently.
        if independentColumns, count > 1 {
            let cell = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let proposal = ProposedViewSize(width: cell, height: nil)
            var bottom = Array(repeating: CGFloat.zero, count: count)
            for index in subviews.indices {
                let column = index % count
                let y = bottom[column] + (index >= count ? spacing : 0)
                let view = subviews[index]
                bottom[column] = y + view.sizeThatFits(proposal).height
                if let origin {
                    let x = CGFloat(column) * (cell + spacing) + cell / 2
                    view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .top, proposal: proposal)
                }
            }
            return bottom.max() ?? 0
        }
        var y: CGFloat = 0
        for start in stride(from: 0, to: subviews.count, by: count) {
            let end = min(start + count, subviews.count)
            let n = CGFloat(end - start)
            let cell = max(0, (width - spacing * (n - 1)) / n)
            let proposal = ProposedViewSize(width: cell, height: nil)
            if start > 0 { y += spacing }
            var height: CGFloat = 0
            for index in start..<end {
                let view = subviews[index]
                height = max(height, view.sizeThatFits(proposal).height)
                if let origin {
                    let x = CGFloat(index - start) * (cell + spacing) + cell / 2
                    view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .top, proposal: proposal)
                }
            }
            y += height
        }
        return y
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? (minimum.isFinite ? minimum : 320)
        return CGSize(width: width, height: arrange(width: width, subviews: subviews, origin: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(width: bounds.width, subviews: subviews, origin: bounds.origin)
    }
}

/// Small status badges keep their intrinsic width and wrap as a group.
struct BadgeRows: Layout {
    var spacing: CGFloat = 6

    private func arrange(width: CGFloat, subviews: Subviews, origin: CGPoint?) -> CGSize {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        var used: CGFloat = 0
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let proposal = ProposedViewSize(width: min(ideal.width, width), height: nil)
            let size = ideal.width <= width ? ideal : view.sizeThatFits(proposal)
            if x > 0, x + size.width > width {
                y += height + spacing
                x = 0
                height = 0
            }
            if let origin {
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .topLeading, proposal: proposal)
            }
            height = max(height, size.height)
            used = max(used, x + size.width)
            x += size.width + spacing
        }
        return CGSize(width: used, height: y + height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews, origin: nil)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(width: bounds.width, subviews: subviews, origin: bounds.origin)
    }
}

struct AdaptiveCardGrid<Content: View>: View {
    var minWidth: CGFloat = 312
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CardRows(minimum: typeSize.isAccessibilitySize ? .infinity : minWidth, spacing: spacing) {
            content
        }
    }
}

/// Uneven panels share a single scroll view. The same views stay mounted when
/// the window changes width, including narrow panes on a regular-width device.
struct AdaptivePanelGrid<Content: View>: View {
    var minWidth: CGFloat = 276
    var maximumColumns = 3
    var spacing: CGFloat = 14
    @ViewBuilder var content: Content
    @ScaledMetric(relativeTo: .body) private var typeScale: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CardRows(minimum: minWidth * max(1, typeScale), spacing: spacing,
                 independentColumns: true, maximumColumns: typeSize.isAccessibilitySize ? 1 : maximumColumns) {
            content
        }
    }
}

/// Standard page wrapper for a `ScrollView`'s content: lets the content expand to fill
/// the container (`maxWidth: .infinity`) and applies consistent, size-class-aware padding.
/// Replaces the bespoke trailing `.padding()` on each page.
struct ResponsivePageModifier: ViewModifier {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity)
            .padding(.horizontal, verticalSizeClass == .compact ? 12 : AdaptiveLayoutMetrics.pagePadding(for: horizontalSizeClass))
            .padding(.vertical, verticalSizeClass == .compact ? 8 : 16)
    }
}

extension View {
    /// Expands content to fill its container and applies adaptive page padding.
    func responsivePage() -> some View { modifier(ResponsivePageModifier()) }

    /// Forces a card to fill the width of its grid cell / column instead of sizing to
    /// its intrinsic content. Use on cards that don't already stretch (no inner `Spacer`).
    func adaptiveCardWidth() -> some View { frame(maxWidth: .infinity) }
}

struct SensorCard: View {
    let title: String
    let icon: String
    let value: String
    let unit: String
    let color: Color
    let isAvailable: Bool
    var isLoading: Bool = false
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject var locManager: LocalizationManager

    private var iconBoxSize: CGFloat {
        AdaptiveLayoutMetrics.sensorIconBoxSize(for: horizontalSizeClass)
    }

    var body: some View {
        HStack(spacing: 10) {
            sensorIcon

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                    .fixedSize(horizontal: false, vertical: true)

                valueLine
                if !isAvailable {
                    StatusBadge(text: locManager.t("status.unavailable"), color: .gray)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.forward")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        // A link tints its label. Readings need the normal text colours.
        .foregroundStyle(Color.primary)
        .frame(minHeight: 68)
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .appMaterialSurface(cornerRadius: 14, material: .thinMaterial)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var sensorIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: iconBoxSize * 0.28, style: .continuous)
                .fill(color.opacity(colorScheme == .dark ? 0.22 : 0.14))

            Image(systemName: icon)
                .font(.system(size: iconBoxSize * 0.43, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(color)
        }
        .frame(width: iconBoxSize, height: iconBoxSize)
        .overlay {
            RoundedRectangle(cornerRadius: iconBoxSize * 0.28, style: .continuous)
                .stroke(color.opacity(colorScheme == .dark ? 0.26 : 0.18), lineWidth: 1)
        }
    }


    private var valueLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if isLoading {
                ProgressView()
                    .scaleEffect(0.7)
                Text(locManager.t("status.loading"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if value.isEmpty || value == "0" || value == "0.00" {
                Text(locManager.t("status.waiting"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(value)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A zero range or a transient non-finite reading must not reach Shape.trim.
func gaugeFraction(_ value: Double, maximum: Double) -> Double {
    guard value.isFinite, maximum.isFinite, maximum > 0 else { return 0 }
    return min(max(value / maximum, 0), 1)
}

struct GaugeView: View {
    let value: Double
    let maxValue: Double
    let title: String
    let unit: String
    let color: Color

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.2), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: gaugeFraction(value, maximum: maxValue))
                    .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.3), value: value)
                VStack(spacing: 2) {
                    Text(String(format: "%.1f", value))
                        .font(.title2)
                        .fontWeight(.bold)
                        .monospacedDigit()
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 10)
            }
            .frame(width: 100, height: 100)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct ThreeAxisView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let x: Double
    let y: Double
    let z: Double
    let title: String
    let unit: String
    let color: Color
    @Environment(\.colorScheme) var colorScheme
    @EnvironmentObject var locManager: LocalizationManager

    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.headline)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 14))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                AxisValue(label: locManager.t("label.x"), value: x, unit: unit, color: .red)
                AxisValue(label: locManager.t("label.y"), value: y, unit: unit, color: .green)
                AxisValue(label: locManager.t("label.z"), value: z, unit: unit, color: .blue)
            }
        }
        .glassCard()
    }
}

struct AxisValue: View {
    let label: String
    let value: Double
    let unit: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(color)
            Text(String(format: "%.3f", value))
                .lineLimit(1).minimumScaleFactor(0.72)
                .font(.system(.body, design: .monospaced))
                .fontWeight(.semibold)
            Text(unit)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Prefer a single baseline. Long identifiers and accessibility text get the full
/// width on a second row, retaining selection and the complete value for copying.
struct ReadingPair<Key: View, Reading: View>: View {
    @ViewBuilder let key: Key
    @ViewBuilder let reading: Reading

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                key.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 12)
                reading.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                key
                reading
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        // A list gives labels its own style, which has no width of its own: the title vanished and the row grew.
        .labelStyle(.titleAndIcon)
    }
}

/// Sensor screens redraw many times a second. A menu rebuilt that often while it is
/// open dims its items and ignores taps, so this rebuilds one only when `key` changes.
struct Steady<Key: Equatable, Content: View>: View {
    let key: Key
    @ViewBuilder let content: () -> Content

    var body: some View { Fixed(key: key, content: content).equatable() }

    private struct Fixed: View, Equatable {
        let key: Key
        let content: () -> Content
        static func == (a: Self, b: Self) -> Bool { a.key == b.key }
        var body: some View { content() }
    }
}

/// A segmented picker for the flight, ride and map screens, which move all the time. SwiftUI's
/// own lost 3 of 8 taps in a flight on an iPad: the touch arrived, but the control had been put
/// back on its old value before it reported the choice. Keeping the panel around it from
/// redrawing did not help. This one changes the control only when the value was changed
/// somewhere else.
struct LiveSegments<Value: Hashable>: UIViewRepresentable {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    var identifier: String?
    let label: (Value) -> String

    init(_ title: String, selection: Binding<Value>, options: [Value], identifier: String? = nil,
         label: @escaping (Value) -> String) {
        self.title = title
        _selection = selection
        self.options = options
        self.identifier = identifier
        self.label = label
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl()
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        let state = context.coordinator, titles = options.map(label)
        state.selection = $selection
        if state.options != options || state.titles != titles {
            control.removeAllSegments()
            for (i, name) in titles.enumerated() { control.insertSegment(withTitle: name, at: i, animated: false) }
            (state.options, state.titles, state.shown) = (options, titles, nil)
        }
        if state.shown != selection {
            control.selectedSegmentIndex = options.firstIndex(of: selection) ?? UISegmentedControl.noSegment
            state.shown = selection
        }
        if control.isEnabled != context.environment.isEnabled { control.isEnabled = context.environment.isEnabled }
        control.accessibilityLabel = title
        control.accessibilityIdentifier = identifier
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        let ideal = uiView.intrinsicContentSize
        guard let width = proposal.width, width.isFinite else { return ideal }
        return CGSize(width: width, height: ideal.height)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<Value>
        var options: [Value] = []
        var titles: [String] = []
        var shown: Value?

        init(selection: Binding<Value>) { self.selection = selection }

        @objc func changed(_ control: UISegmentedControl) {
            guard options.indices.contains(control.selectedSegmentIndex) else { return }
            let value = options[control.selectedSegmentIndex]
            shown = value
            selection.wrappedValue = value
        }
    }
}

struct DataRow: View {
    let label: String
    let value: String
    let icon: String?
    @Environment(\.colorScheme) var colorScheme

    init(label: String, value: String, icon: String? = nil) {
        self.label = label
        self.value = value
        self.icon = icon
    }

    var body: some View {
        ReadingPair {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .foregroundStyle(.blue)
                        .frame(width: 24)
                }
                Text(label).foregroundStyle(.secondary)
            }
        } reading: {
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(colorScheme == .dark ? .white.opacity(0.9) : .primary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .copyable(label: label, value: value)
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption)
            .fontWeight(.semibold)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

struct CircularGauge: View {
    let value: Double
    let maxValue: Double
    let title: String
    let unit: String
    let color: Color
    let size: CGFloat
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(value: Double, maxValue: Double, title: String, unit: String, color: Color, size: CGFloat = 120) {
        self.value = value
        self.maxValue = maxValue
        self.title = title
        self.unit = unit
        self.color = color
        self.size = size
    }

    // Enlarge the gauge on iPad (regular width) so it fills the bigger panels.
    private var scaledSize: CGFloat {
        AdaptiveLayoutMetrics.gaugeSize(size, for: horizontalSizeClass)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.15), lineWidth: scaledSize * 0.08)
                Circle()
                    .trim(from: 0, to: gaugeFraction(abs(value), maximum: maxValue))
                    .stroke(color, style: StrokeStyle(lineWidth: scaledSize * 0.08, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: value)
                VStack(spacing: 2) {
                    Text(formatValue(value))
                        .font(.system(size: scaledSize * 0.2, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(unit)
                        .font(.system(size: scaledSize * 0.1))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 10)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: scaledSize)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func formatValue(_ v: Double) -> String {
        if v >= 1000 { return String(format: "%.0f", v) }
        if v >= 100 { return String(format: "%.0f", v) }
        if v >= 10 { return String(format: "%.1f", v) }
        return String(format: "%.2f", v)
    }
}

struct ProgressCard: View {
    let title: String
    let value: Double
    let maxValue: Double
    let unit: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReadingPair {
                Label(title, systemImage: icon)
                    .tint(color)
                    .font(.subheadline.weight(.medium))
            } reading: {
                Text("\(formatValue(value)) \(unit)")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            ProgressView(value: gaugeFraction(value, maximum: maxValue))
                .tint(color)
        }
        .glassCard(cornerRadius: 12)
    }

    private func formatValue(_ v: Double) -> String {
        if v >= 1000 { return String(format: "%.0f", v) }
        if v >= 100 { return String(format: "%.0f", v) }
        return String(format: "%.1f", v)
    }
}

// MARK: - Theme Backgrounds & Modifiers

struct AppBackground: ViewModifier {
    @Environment(\.colorScheme) var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                Group {
                    if colorScheme == .dark {
                        GeometryReader { geo in
                            RadialGradient(
                                gradient: Gradient(stops: [
                                    .init(color: Color(red: 0.114, green: 0.227, blue: 0.369), location: 0.0),
                                    .init(color: Color(red: 0.039, green: 0.039, blue: 0.094), location: 0.55),
                                    .init(color: .black, location: 1.0)
                                ]),
                                center: .init(x: 0.3, y: 0.2),
                                startRadius: 0,
                                endRadius: geo.size.width * 1.2
                            )
                            .ignoresSafeArea()
                        }
                    } else {
                        Color(red: 0.941, green: 0.933, blue: 0.914)
                            .ignoresSafeArea()
                    }
                }
            }
    }
}

extension View {
    func appBackground() -> some View {
        modifier(AppBackground())
    }
}

struct GlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) var colorScheme
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding()
            .frame(maxWidth: .infinity)
            .appMaterialSurface(cornerRadius: cornerRadius, material: .ultraThinMaterial)
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }
}

struct GlowIcon: View {
    let icon: String
    let color: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.35, style: .continuous)
                .fill(color.opacity(0.25))
                .frame(width: size, height: size)
                .blur(radius: size * 0.25)

            RoundedRectangle(cornerRadius: size * 0.35, style: .continuous)
                .fill(color.opacity(0.15))
                .frame(width: size, height: size)

            RoundedRectangle(cornerRadius: size * 0.35, style: .continuous)
                .stroke(color.opacity(0.4), lineWidth: 1)
                .frame(width: size, height: size)

            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}

struct AppPrimaryButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct DashboardRowBackground: ViewModifier {
    @Environment(\.colorScheme) var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .appMaterialSurface(cornerRadius: 12, material: .thinMaterial)
    }
}

extension View {
    func dashboardRow() -> some View {
        modifier(DashboardRowBackground())
    }

    func appMaterialSurface(cornerRadius: CGFloat = 16, material: Material = .ultraThinMaterial) -> some View {
        modifier(AppMaterialSurfaceModifier(cornerRadius: cornerRadius, material: material))
    }
}

struct AppMaterialSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let material: Material

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(material)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.035) : Color.white.opacity(0.32))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07),
                        lineWidth: 0.75
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Settings Toolbar Button

struct SettingsToolbarButton: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var themeManager: ThemeManager
    @State private var showSettings = false

    var body: some View {
        Button(action: { showSettings = true }) {
            Image(systemName: "gear")
                .font(.system(size: 18, weight: .semibold))
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
                .environmentObject(locManager)
                .environmentObject(themeManager)
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var themeManager: ThemeManager
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("consentGivenAt") private var consentTimestamp: Double = 0
    @State private var showDeleteConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(locManager.t("language.title"))) {
                    ForEach(AppLanguage.allCases) { lang in
                        Button(action: {
                            locManager.currentLanguage = lang
                        }) {
                            HStack {
                                Text(lang.flag)
                                    .font(.title3)
                                Text(lang.displayName)
                                    .foregroundStyle(colorScheme == .dark ? .white : .primary)
                                Spacer()
                                if locManager.currentLanguage == lang {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.blue)
                                }
                            }
                        }
                    }
                }

                Section(header: Text(locManager.t("theme.title"))) {
                    ForEach(AppTheme.allCases) { theme in
                        Button(action: {
                            themeManager.currentTheme = theme
                        }) {
                            HStack {
                                Image(systemName: theme.icon)
                                    .foregroundStyle(.blue)
                                    .frame(width: 28)
                                Text(locManager.t("theme.\(theme.rawValue)"))
                                    .foregroundStyle(colorScheme == .dark ? .white : .primary)
                                Spacer()
                                if themeManager.currentTheme == theme {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.blue)
                                }
                            }
                        }
                    }
                }

                Section(header: Text(locManager.t("privacy.dataPrivacy"))) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(.green)
                            Text(locManager.t("privacy.localProcessing"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(.green)
                            Text(locManager.t("privacy.noExternalServers"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(.green)
                            Text(locManager.t("privacy.noAnalytics"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(.green)
                            Text(locManager.t("privacy.noTracking"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    NavigationLink { SceneDownloadsView() } label: {
                        Label(locManager.t("settings.sceneDownloads"), systemImage: "arrow.down.circle")
                    }
                    NavigationLink {
                        SceneCreditsView()
                    } label: {
                        Label(locManager.t("settings.sceneCredits"), systemImage: "cube.transparent")
                    }
                }

                Section(header: Text(locManager.t("privacy.manageConsent"))) {
                    Button(action: deleteAllData) {
                        HStack {
                            Image(systemName: "trash.fill")
                                .foregroundStyle(.red)
                                .frame(width: 28)
                            Text(locManager.t("privacy.deleteMyData"))
                                .foregroundStyle(.red)
                            Spacer()
                        }
                    }
                    .alert(locManager.t("privacy.deleteMyData"), isPresented: $showDeleteConfirm) {
                        Button(locManager.t("button.clearAll"), role: .destructive, action: confirmDeleteAllData)
                        Button(RecapText.t("ui.cancel", locManager.currentLanguage), role: .cancel) {}
                    } message: {
                        Text(locManager.t("privacy.deleteMyDataConfirm"))
                    }

                    let consentDate = Date(timeIntervalSince1970: consentTimestamp)
                    if consentTimestamp > 0 {
                        HStack {
                            Image(systemName: "checkmark.shield")
                                .foregroundStyle(.green)
                                .frame(width: 28)
                            VStack(alignment: .leading) {
                                Text(locManager.t("privacy.consentHistory"))
                                    .foregroundStyle(colorScheme == .dark ? .white : .primary)
                                Text("\(locManager.t("privacy.consentGivenAt")): \(consentDate.formatted())")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }

                Section(header: Text(locManager.t("settings.privacy"))) {
                    Link(destination: URL(string: "https://anusoft.github.io/iphone-all-sensors/privacy.html", encodingInvalidCharacters: false) ?? URL(fileURLWithPath: "/")) {
                        HStack {
                            Image(systemName: "hand.raised.fill")
                                .foregroundStyle(.blue)
                                .frame(width: 28)
                            Text(locManager.t("settings.privacy"))
                                .foregroundStyle(colorScheme == .dark ? .white : .primary)
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(locManager.t("settings.title"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(locManager.t("button.done")) {
                        dismiss()
                    }
                }
            }
        }
    }

    private func deleteAllData() {
        showDeleteConfirm = true
    }
    private func confirmDeleteAllData() {
        SensorRecorder.shared.deleteAllRecordings()
        let result = LocalDataDeletionService().deleteLocalData()
        NavigationTargets.shared.reset()
        if result.didSucceed {
            appLog("[Privacy] Local generated data deleted")
        } else {
            appLog("[Privacy] Local data deletion completed with \(result.errors.count) errors")
        }
    }
}
import Foundation
import SwiftUI
import Charts

struct ChartDataPoint: Identifiable {
    let id = UUID()
    let timestamp: Date
    let x: Double
    let y: Double
    let z: Double
}

@MainActor
class SensorChartData: ObservableObject {
    @Published var dataPoints: [ChartDataPoint] = []
    @Published var isPaused = false
    private let maxPoints = 200

    func addPoint(x: Double, y: Double, z: Double) {
        guard !isPaused else { return }
        let point = ChartDataPoint(timestamp: Date(), x: x, y: y, z: z)
        dataPoints.append(point)
        if dataPoints.count > maxPoints {
            dataPoints.removeFirst(dataPoints.count - maxPoints)
        }
    }

    func clear() {
        dataPoints.removeAll()
    }
}

struct SensorChartView: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject var chartData: SensorChartData
    let title: String
    let unit: String
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject var locManager: LocalizationManager

    // Taller charts on iPad.
    private var chartHeight: CGFloat {
        verticalSizeClass == .compact ? 144 : AdaptiveLayoutMetrics.chartHeight(for: horizontalSizeClass)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(colorScheme == .dark ? .white : .primary)
                Spacer()
                Button(action: { chartData.isPaused.toggle() }) {
                    Image(systemName: chartData.isPaused ? "play.fill" : "pause.fill")
                        .foregroundStyle(.blue)
                }
            }

            if chartData.dataPoints.isEmpty {
                Text(locManager.t("status.waiting"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: chartHeight)
                    .frame(maxWidth: .infinity)
            } else {
                Chart {
                    ForEach(chartData.dataPoints) { point in
                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("X", point.x),
                            series: .value("Axis", "X")
                        )
                        .foregroundStyle(.red)
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Y", point.y),
                            series: .value("Axis", "Y")
                        )
                        .foregroundStyle(.green)
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Z", point.z),
                            series: .value("Axis", "Z")
                        )
                        .foregroundStyle(.blue)
                        .interpolationMethod(.catmullRom)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .second, count: 5)) { value in
                        if let date = value.as(Date.self) {
                            AxisValueLabel {
                                Text(date, style: .time)
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: chartHeight)
            }

            HStack(spacing: 12) {
                LegendItem(color: .red, label: "X")
                LegendItem(color: .green, label: "Y")
                LegendItem(color: .blue, label: "Z")
                Spacer()
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .glassCard()
    }
}

struct LegendItem: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct SingleValueChartView: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject var chartData: SensorChartData
    let title: String
    let unit: String
    let color: Color
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject var locManager: LocalizationManager

    // Taller charts on iPad.
    private var chartHeight: CGFloat {
        verticalSizeClass == .compact ? 144 : AdaptiveLayoutMetrics.chartHeight(for: horizontalSizeClass)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .foregroundStyle(colorScheme == .dark ? .white : .primary)

            if chartData.dataPoints.isEmpty {
                Text(locManager.t("status.waiting"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: chartHeight)
                    .frame(maxWidth: .infinity)
            } else {
                Chart {
                    ForEach(chartData.dataPoints) { point in
                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Value", point.x)
                        )
                        .foregroundStyle(color)
                        .interpolationMethod(.catmullRom)

                        AreaMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Value", point.x)
                        )
                        .foregroundStyle(color.opacity(0.1))
                        .interpolationMethod(.catmullRom)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(height: chartHeight)
            }

            HStack {
                Spacer()
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .glassCard()
    }
}
