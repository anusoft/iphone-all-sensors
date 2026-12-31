import SwiftUI

// MARK: - Visual primitives shared by every Show-Off variant.
// Mirrors the design's `show-off-styles.css` and `show-off-primitives.jsx`.

enum SO {
    // Per-sensor accents from the design canvas.
    static let gpsAccent      = Color(red: 0xef/255.0, green: 0x44/255.0, blue: 0x44/255.0)
    static let headingAccent  = Color(red: 0xec/255.0, green: 0x48/255.0, blue: 0x99/255.0)
    static let accelAccent    = Color(red: 0x3b/255.0, green: 0x82/255.0, blue: 0xf6/255.0)
    static let gyroAccent     = Color(red: 0x63/255.0, green: 0x66/255.0, blue: 0xf1/255.0)
    static let magAccent      = Color(red: 0xa8/255.0, green: 0x55/255.0, blue: 0xf7/255.0)
    static let motionAccent   = Color(red: 0x08/255.0, green: 0x91/255.0, blue: 0xb2/255.0)
    static let altAccent      = Color(red: 0x14/255.0, green: 0xb8/255.0, blue: 0xa6/255.0)
    static let baroAccent     = Color(red: 0x0e/255.0, green: 0xa5/255.0, blue: 0xe9/255.0)
    static let pedAccent      = Color(red: 0xf5/255.0, green: 0x9e/255.0, blue: 0x0b/255.0)
    static let activityAccent = Color(red: 0x84/255.0, green: 0xcc/255.0, blue: 0x16/255.0)
    static let battAccent     = Color(red: 0x22/255.0, green: 0xc5/255.0, blue: 0x5e/255.0)
    static let thermAccent    = Color(red: 0xef/255.0, green: 0x44/255.0, blue: 0x44/255.0)
    static let diskAccent     = Color(red: 0xa1/255.0, green: 0x6d/255.0, blue: 0x4a/255.0)
    static let memAccent      = Color(red: 0xa8/255.0, green: 0x55/255.0, blue: 0xf7/255.0)
    static let cpuAccent      = Color(red: 0x3b/255.0, green: 0x82/255.0, blue: 0xf6/255.0)
    static let btAccent       = Color(red: 0x3b/255.0, green: 0x82/255.0, blue: 0xf6/255.0)
    static let netAccent      = Color(red: 0x06/255.0, green: 0xb6/255.0, blue: 0xd4/255.0)
    static let camAccent      = Color(red: 0x9c/255.0, green: 0xa3/255.0, blue: 0xaf/255.0)
    static let lightAccent    = Color(red: 0xfa/255.0, green: 0xcc/255.0, blue: 0x15/255.0)
    static let proxAccent     = Color(red: 0xd4/255.0, green: 0xd4/255.0, blue: 0xd8/255.0)
    static let torchAccent    = Color(red: 0xf9/255.0, green: 0x73/255.0, blue: 0x16/255.0)

    static let display = Font.system(size: 60, weight: .semibold, design: .rounded)
    static let mono    = Font.system(.body, design: .monospaced).weight(.semibold)
}

enum SOText {
    /// The Show-Off table first, then Screens.xcstrings. The table's keys leave out case and
    /// symbols ("EST" and "%@ est · %@" share one), so its English text must be this one.
    static func localized(_ text: String, language: AppLanguage) -> String {
        guard language != .english else { return text }
        let key = Translations.showOffVariantKey(for: text)
        let localized = Translations.get(key, language: language)
        let isThisText = Translations.get(key, language: .english).caseInsensitiveCompare(text) == .orderedSame
        let isTranslated = localized.caseInsensitiveCompare(text) != .orderedSame
        return isThisText && isTranslated ? localized : ScreenText.string(verbatim: text, language: language)
    }

    /// A text that isn't written where it is shown, such as a state or a fixed note.
    static func shown(_ text: String) -> String { localized(text, language: .current) }

    /// Upper-cased label. With `unit`, the last " · " part of the translated text is
    /// the unit; it is replaced by the symbol in use, which keeps its own case
    /// ("μT" must not become "ΜT").
    static func label(_ text: String, unit: SOQuantity?, part: Int? = nil, language: AppLanguage,
                      arguments: [CVarArg] = []) -> String {
        func formatted(_ format: String) -> String {
            arguments.isEmpty ? format
                : String(format: format, locale: Locale(identifier: language.rawValue), arguments: arguments)
        }
        let localized = localized(text, language: language)
        guard let unit else { return formatted(localized).uppercased() }
        let separator = " · "
        let source = text.components(separatedBy: separator)
        var parts = localized.components(separatedBy: separator)
        // A translation that dropped or added a part can't be trusted to hold the
        // unit in the same place; fall back to the source text.
        if parts.count != source.count { parts = source }
        let index = min(max(0, part ?? parts.count - 1), parts.count - 1)
        // Anything after the unit's first word stays ("m (MSL)" → "ft (MSL)").
        let marker = "\u{FFFC}"
        let rest = parts[index].split(separator: " ", maxSplits: 1).dropFirst().first.map { " " + $0 } ?? ""
        parts[index] = marker + rest
        return formatted(parts.joined(separator: separator)).uppercased()
            .replacingOccurrences(of: marker, with: SOU.symbol(unit))
    }

    static func localizedFormat(_ format: String, language: AppLanguage, _ values: CVarArg...) -> String {
        localizedFormat(format, language: language, arguments: values)
    }

    static func localizedFormat(_ format: String, language: AppLanguage, arguments: [CVarArg]) -> String {
        let localized = localized(format, language: language)
        return String(format: localized, locale: Locale(identifier: language.rawValue), arguments: arguments)
    }
}

struct SOTextLabel: View {
    let text: String
    @EnvironmentObject private var locManager: LocalizationManager

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(SOText.localized(text, language: locManager.currentLanguage))
    }
}

struct SOFormattedTextLabel: View {
    let format: String
    let value: CVarArg
    @EnvironmentObject private var locManager: LocalizationManager

    var body: some View {
        Text(SOText.localizedFormat(format, language: locManager.currentLanguage, arguments: [value]))
    }
}

struct SOFormattedText: View {
    let format: String
    let arguments: [CVarArg]
    @EnvironmentObject private var locManager: LocalizationManager

    init(_ format: String, _ arguments: CVarArg...) {
        self.format = format
        self.arguments = arguments
    }

    var body: some View {
        Text(SOText.localizedFormat(format, language: locManager.currentLanguage, arguments: arguments))
    }
}

// MARK: - Hero label (uppercase compact tracking)

struct SOLabel: View {
    let text: String
    var size: CGFloat = 10
    var opacity: Double = 0.55
    /// The quantity named by the label's last " · " part. That part is replaced by
    /// the unit in use ("Ground Speed · km/h" reads "GROUND SPEED · mph").
    var unit: SOQuantity? = nil
    /// Index of the " · " part that names the unit, when it is not the last one.
    var unitPart: Int? = nil
    /// A value with its unit inside the text ("100 m"), shown in the unit in use.
    /// Every translation must contain the source value unchanged.
    var replacing: (source: String, shown: String)? = nil
    @EnvironmentObject private var locManager: LocalizationManager
    @Environment(\.soSmallInstrument) private var compact

    var body: some View {
        let label = SOText.label(text, unit: unit, part: unitPart, language: locManager.currentLanguage)
        Text(replacing.map { label.replacingOccurrences(of: $0.source.uppercased(), with: $0.shown) } ?? label)
            .font(.system(size: max(size, compact ? 14 : 11.5), weight: .semibold).width(.condensed))
            .tracking(ScreenText.spacing(size * 0.065))
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(.white.opacity(max(0.68, opacity)))
            .soReactive(0.6)
    }
}

struct SOFormattedLabel: View {
    let format: String
    let arguments: [CVarArg]
    var size: CGFloat = 10
    var opacity: Double = 0.55
    /// See `SOLabel.unit`. `unitPart` is the index of the " · " part that names the unit.
    var unit: SOQuantity? = nil
    var unitPart: Int? = nil
    @EnvironmentObject private var locManager: LocalizationManager
    @Environment(\.soSmallInstrument) private var compact

    init(format: String, value: CVarArg, size: CGFloat = 10, opacity: Double = 0.55,
         unit: SOQuantity? = nil, unitPart: Int? = nil) {
        self.init(format: format, values: [value], size: size, opacity: opacity, unit: unit, unitPart: unitPart)
    }

    init(format: String, values: [CVarArg], size: CGFloat = 10, opacity: Double = 0.55,
         unit: SOQuantity? = nil, unitPart: Int? = nil) {
        self.format = format
        self.arguments = values
        self.size = size
        self.opacity = opacity
        self.unit = unit
        self.unitPart = unitPart
    }

    var body: some View {
        Text(SOText.label(format, unit: unit, part: unitPart, language: locManager.currentLanguage, arguments: arguments))
            .font(.system(size: max(size, compact ? 14 : 11.5), weight: .semibold).width(.condensed))
            .tracking(ScreenText.spacing(size * 0.065))
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(.white.opacity(max(0.68, opacity)))
            .soReactive(0.6)
    }
}

// MARK: - Hero number — big rounded tabular display digit

struct SOHero: View {
    let text: String
    var size: CGFloat = 140
    var color: Color = .white
    var glow: Color? = nil
    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .kerning(-size * 0.04)
            .lineLimit(1).minimumScaleFactor(0.5)
            .foregroundStyle(color)
            .shadow(color: glow ?? .clear, radius: glow != nil ? 24 : 0)
            .soReadout()
    }
}

// MARK: - Mono value (tabular)

struct SOMono: View {
    let text: String
    var size: CGFloat = 13
    var color: Color = .white
    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(color)
            .soReadout(0.7)
    }
}

// MARK: - Background gradient w/ accent tint + grid + noise

struct SOBackground: View {
    let accent: Color
    var style: Style = .gradient
    enum Style { case gradient, none, custom(LinearGradient) }

    var body: some View {
        ZStack {
            switch style {
            case .gradient:
                RadialGradient(
                    colors: [accent.opacity(0.22), Color(white: 0.02)],
                    center: .init(x: 0.5, y: 0.30),
                    startRadius: 0,
                    endRadius: 600
                )
                .ignoresSafeArea()
                .background(Color(white: 0.02).ignoresSafeArea())
                grid
            case .none:
                Color.black.ignoresSafeArea()
            case .custom(let g):
                g.ignoresSafeArea()
                grid
            }
            // subtle noise
            Rectangle()
                .fill(.white.opacity(0.02))
                .blendMode(.overlay)
                .allowsHitTesting(false)
        }
    }

    private var grid: some View {
        Canvas { ctx, size in
            let step: CGFloat = 24
            ctx.opacity = 0.04
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width { path.move(to: .init(x: x, y: 0)); path.addLine(to: .init(x: x, y: size.height)); x += step }
            var y: CGFloat = 0
            while y <= size.height { path.move(to: .init(x: 0, y: y)); path.addLine(to: .init(x: size.width, y: y)); y += step }
            ctx.stroke(path, with: .color(.white), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Floating chrome (top: close + sensor name + menu, bottom: variant pills)

struct SOChrome<Top: View, Bottom: View>: View {
    let onClose: () -> Void
    let onIndex: () -> Void
    let sensorName: String
    let bottom: Bottom
    let top: Top

    init(
        sensorName: String,
        onClose: @escaping () -> Void,
        onIndex: @escaping () -> Void,
        @ViewBuilder bottom: () -> Bottom = { EmptyView() },
        @ViewBuilder top: () -> Top = { EmptyView() }
    ) {
        self.sensorName = sensorName
        self.onClose = onClose
        self.onIndex = onIndex
        self.bottom = bottom()
        self.top = top()
    }

    var body: some View {
        VStack {
            HStack {
                Button(action: onClose) {
                    chip(icon: "xmark")
                }
                .buttonStyle(.plain)

                Spacer()

                Text(sensorName.uppercased())
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .font(.system(size: 11, weight: .semibold).width(.condensed))
                    .tracking(ScreenText.spacing(2.2))
                    .foregroundStyle(.white.opacity(0.85))

                Spacer()

                Button(action: onIndex) {
                    chip(icon: "square.grid.3x3.fill")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            top

            Spacer()

            bottom
                .padding(.bottom, 10)
        }
    }

    private func chip(icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 32, height: 32)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
    }
}

// MARK: - Variant pill stack — bottom of every screen

struct SOPills: View {
    let variants: [String]
    let active: Int
    let accent: Color
    let onSelect: (Int) -> Void

    var body: some View {
        // Never wrap a label onto two lines: try the regular size, then a compact
        // size, and finally fall back to a horizontally scrolling strip that keeps
        // the active pill in view as the available window width changes.
        ViewThatFits(in: .horizontal) {
            strip(fontSize: 12, hPad: 14, tracking: 0.35)
            strip(fontSize: 11, hPad: 9, tracking: 0.1)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    strip(fontSize: 12, hPad: 12, tracking: 0.25)
                }
                .scrollIndicators(.hidden)
                .frame(height: 48)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                    proxy.scrollTo(active, anchor: .center)
                }
                .onChange(of: active) { _, i in
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(i, anchor: .center) }
                }
            }
            .clipShape(Capsule())
        }
    }

    private func strip(fontSize: CGFloat, hPad: CGFloat, tracking: CGFloat) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(variants.enumerated()), id: \.offset) { i, v in
                Button {
                    onSelect(i)
                } label: {
                    Text(v.uppercased())
                        .font(.system(size: fontSize, weight: .heavy).width(.condensed))
                        .tracking(ScreenText.spacing(tracking))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, hPad)
                        .padding(.vertical, 10)
                        .frame(minWidth: 44, minHeight: 40)
                        .background(
                            Capsule().fill(i == active ? accent : Color.clear)
                                .overlay(Capsule().fill(.white.opacity(i == active ? 0.23 : 0)))
                        )
                        .foregroundStyle(i == active ? .black : .white.opacity(0.82))
                        .shadow(color: i == active ? accent.opacity(0.6) : .clear, radius: 12)
                        .contentShape(Capsule())
                }
                .buttonStyle(SOPressStyle())
                .id(i)
                .accessibilityIdentifier("showoff.pill.\(i)")
                .accessibilityAddTraits(i == active ? .isSelected : [])
            }
        }
        .padding(4)
        .background(
            Capsule()
                .fill(.black.opacity(0.35))
                .background(.ultraThinMaterial, in: Capsule())
        )
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .fixedSize()
    }
}

// MARK: - Live ticker bar — fixed-width mono columns at bottom

struct SOTickerBar: View {
    struct Item { let label: String; let value: String; var accent: Bool = false }
    let accent: Color
    let items: [Item]
    @Environment(\.soSmallInstrument) private var compact

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(spacing: 4) {
                    SOLabel(text: item.label, size: 10, opacity: 0.8)
                    Text(SOText.shown(item.value))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .font(.system(size: compact ? 17 : 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(item.accent ? accent : .white)
                        .soReadout(0.8)
                }
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.4))
            }
        }
        .background(.white.opacity(0.06))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - HUD bracket overlay

struct SOHUDFrame<Content: View>: View {
    let accent: Color
    @ViewBuilder let content: Content
    var body: some View {
        ZStack {
            content
            BracketOverlay(accent: accent)
        }
    }
    struct BracketOverlay: View {
        let accent: Color
        var body: some View {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    bracket(at: .init(x: 0, y: 0), corner: .tl)
                    bracket(at: .init(x: w - 18, y: 0), corner: .tr)
                    bracket(at: .init(x: 0, y: h - 18), corner: .bl)
                    bracket(at: .init(x: w - 18, y: h - 18), corner: .br)
                }
            }
            .allowsHitTesting(false)
        }
        enum Corner { case tl, tr, bl, br }
        @ViewBuilder
        private func bracket(at p: CGPoint, corner: Corner) -> some View {
            Path { path in
                switch corner {
                case .tl:
                    path.move(to: .init(x: 0, y: 18)); path.addLine(to: .init(x: 0, y: 0)); path.addLine(to: .init(x: 18, y: 0))
                case .tr:
                    path.move(to: .init(x: 0, y: 0)); path.addLine(to: .init(x: 18, y: 0)); path.addLine(to: .init(x: 18, y: 18))
                case .bl:
                    path.move(to: .init(x: 0, y: 0)); path.addLine(to: .init(x: 0, y: 18)); path.addLine(to: .init(x: 18, y: 18))
                case .br:
                    path.move(to: .init(x: 0, y: 18)); path.addLine(to: .init(x: 18, y: 18)); path.addLine(to: .init(x: 18, y: 0))
                }
            }
            .stroke(accent.opacity(0.7), lineWidth: 1.5)
            .frame(width: 18, height: 18)
            .position(x: p.x + 9, y: p.y + 9)
        }
    }
}

// MARK: - Live spark line (sin-wave fake liveness)

struct SOSpark: View {
    let accent: Color
    var amp: Double = 0.5
    var freq: Double = 1
    var phase: Double = 0

    private func makePath(in size: CGSize) -> Path {
        var path = Path()
        let n = 64
        let halfH = size.height / 2
        let span = halfH - 4
        for i in 0...n {
            let x = CGFloat(i) / CGFloat(n) * size.width
            let s1 = sin(Double(i) * 0.4 * freq + phase) * span * amp
            let s2 = sin(Double(i) * 0.13 * freq) * span * amp * 0.4
            let y = halfH + s1 + s2
            let pt = CGPoint(x: x, y: y)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        return path
    }

    var body: some View {
        Canvas { ctx, size in
            let path = makePath(in: size)
            var fill = path
            fill.addLine(to: .init(x: size.width, y: size.height))
            fill.addLine(to: .init(x: 0, y: size.height))
            fill.closeSubpath()
            let gradient = Gradient(colors: [accent.opacity(0.4), accent.opacity(0)])
            ctx.fill(fill, with: .linearGradient(gradient,
                                                 startPoint: .zero,
                                                 endPoint: .init(x: 0, y: size.height)))
            ctx.stroke(path, with: .color(accent), lineWidth: 1.5)
        }
        .soReactive(0.8)
    }
}

// MARK: - Radial gauge (270° arc)

struct SORadialGauge: View {
    let value: Double               // 0…1
    let label: String?
    let valueText: String?
    let accent: Color
    var ticks: Int = 12
    var size: CGFloat = 180
    @EnvironmentObject private var locManager: LocalizationManager

    var body: some View {
        ZStack {
            Canvas { ctx, sz in
                let r = (sz.width - 16) / 2
                let center = CGPoint(x: sz.width/2, y: sz.height/2)
                let startA = -210.0
                let endA   = 30.0
                let sweepEnd = startA + (endA - startA) * value
                func arc(_ a1: Double, _ a2: Double) -> Path {
                    var p = Path()
                    p.addArc(center: center, radius: r,
                             startAngle: .degrees(a1),
                             endAngle: .degrees(a2),
                             clockwise: false)
                    return p
                }
                ctx.stroke(arc(startA, endA), with: .color(.white.opacity(0.08)), lineWidth: 2)
                ctx.stroke(arc(startA, sweepEnd), with: .color(accent),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round))
                for i in 0..<ticks {
                    let a = startA + (endA - startA) * Double(i) / Double(ticks - 1)
                    let rad = a * .pi / 180
                    let p1 = CGPoint(x: center.x + r * cos(rad), y: center.y + r * sin(rad))
                    let p2 = CGPoint(x: center.x + (r-8) * cos(rad), y: center.y + (r-8) * sin(rad))
                    var line = Path(); line.move(to: p1); line.addLine(to: p2)
                    ctx.stroke(line, with: .color(.white.opacity(0.3)), lineWidth: 1)
                }
            }
            .frame(width: size, height: size)
            VStack(spacing: 4) {
                if let valueText {
                    Text(valueText)
                        .font(.system(size: size * 0.22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .soReadout()
                }
                if let label {
                    SOLabel(text: label, size: 9, opacity: 0.5)
                }
            }
        }
        .frame(width: size, height: size)
        .soReactive()
    }
}

// MARK: - Compass rose (rotating tick ring + cardinal labels)

struct SOCompassRose: View {
    let heading: Double
    let accent: Color
    var size: CGFloat = 220

    private struct TickCanvas: View {
        var body: some View {
            Canvas { ctx, sz in
                let cx = sz.width / 2
                let cy = sz.height / 2
                let r = sz.width / 2 - 4
                var outer = Path()
                outer.addEllipse(in: .init(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
                ctx.stroke(outer, with: .color(.white.opacity(0.08)), lineWidth: 1)
                var inner = Path()
                inner.addEllipse(in: .init(x: cx - (r - 12), y: cy - (r - 12), width: 2 * (r - 12), height: 2 * (r - 12)))
                ctx.stroke(inner, with: .color(.white.opacity(0.05)), lineWidth: 1)
                for i in 0..<72 {
                    let a = Double(i * 5) * .pi / 180.0
                    let innerR: CGFloat
                    if i % 6 == 0 { innerR = r - 14 }
                    else if i % 2 == 0 { innerR = r - 8 }
                    else { innerR = r - 5 }
                    let p1 = CGPoint(x: cx + (r - 1) * sin(a), y: cy - (r - 1) * cos(a))
                    let p2 = CGPoint(x: cx + innerR * sin(a), y: cy - innerR * cos(a))
                    var line = Path()
                    line.move(to: p1)
                    line.addLine(to: p2)
                    let major = i % 6 == 0
                    ctx.stroke(line,
                               with: .color(major ? .white.opacity(0.7) : .white.opacity(0.25)),
                               lineWidth: major ? 1.2 : 0.7)
                }
            }
        }
    }

    private struct Cardinal: View {
        let letter: String
        let deg: Double
        let size: CGFloat
        let heading: Double
        let accent: Color
        var body: some View {
            let a = deg * .pi / 180.0
            let r = size / 2 - 26
            let x = size / 2 + r * sin(a)
            let y = size / 2 - r * cos(a)
            Text(letter)
                .font(.system(size: 16, weight: .heavy).width(.condensed))
                .foregroundStyle(letter == "N" ? accent : .white)
                .position(x: x, y: y)
                .rotationEffect(.degrees(heading), anchor: .center)
        }
    }

    var body: some View {
        ZStack {
            ZStack {
                TickCanvas()
                Cardinal(letter: "N", deg: 0,   size: size, heading: heading, accent: accent)
                Cardinal(letter: "E", deg: 90,  size: size, heading: heading, accent: accent)
                Cardinal(letter: "S", deg: 180, size: size, heading: heading, accent: accent)
                Cardinal(letter: "W", deg: 270, size: size, heading: heading, accent: accent)
            }
            .rotationEffect(.degrees(-heading))
            .frame(width: size, height: size)
            Triangle()
                .fill(accent)
                .frame(width: 12, height: 12)
                .position(x: size / 2, y: 12)
        }
        .frame(width: size, height: size)
        .soReactive()
    }
}

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: rect.midX, y: rect.minY))
        p.addLine(to: .init(x: rect.minX, y: rect.maxY))
        p.addLine(to: .init(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Continuous tick driver. ~30fps tween to drive idle motion.

struct SOTick<Content: View>: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var speed: Double = 1.0
    @ViewBuilder var content: (Double) -> Content
    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.1 : 1.0/30.0, paused: phase != .active)) { tl in
            let now = tl.date.timeIntervalSinceReferenceDate * speed
            content(now)
        }
    }
}

// MARK: - Annotation sticky (yellow pill)

struct SOAnno: View {
    let text: String
    @EnvironmentObject private var locManager: LocalizationManager

    var body: some View {
        Text(SOText.localized(text, language: locManager.currentLanguage))
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color(red: 1, green: 0.96, blue: 0.41))
            .foregroundStyle(Color(red: 0x2a/255.0, green: 0x24/255.0, blue: 0x10/255.0))
            .cornerRadius(3)
            .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
    }
}

// MARK: - Variant scaffold — every show-off variant returns one of these.

/// Logical size for hand-drawn instruments. Give each column enough
/// width for a dial. Only the instrument stack uses these coordinates.
struct InstrumentCanvas {
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat

    init(size: CGSize) {
        let w = max(1, size.width)
        let h = max(1, size.height)
        let paired = w >= 510 && w >= h * 1.03
        scale = min(1.8, w / (paired ? 720 : 352), h / (paired ? 342 : 560))
        width = min(paired ? 1_080 : 640, w / scale)
        height = h / scale
    }
}

struct SOVariant<Content: View>: View {
    let sensor: String
    let accent: Color
    var bg: SOBackground.Style = .gradient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.soChromeInsets) private var chrome
    @ViewBuilder let content: Content
    var body: some View {
        // Content lives in the safe-area canvas, cleared of the floating chrome;
        // the background art bleeds edge-to-edge (no black bands under the
        // Dynamic Island / home indicator).
        content
            .frame(maxWidth: 1250, maxHeight: .infinity)
            .padding(.top, chrome.top)
            .padding(.bottom, chrome.bottom)
            .padding(.horizontal, chrome.side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .background {
                // The reader takes the full-bleed area, so the art inside has that
                // as its own bounds and the ripple is not cut off at the safe area.
                GeometryReader { _ in
                    ZStack {
                        SOBackground(accent: accent, style: bg)
                        SensorBackdrop(sensorID: sensor, accent: accent, reduceMotion: reduceMotion)
                    }
                    .soRippleFloor()
                }
                .ignoresSafeArea()
            }
    }
}

// MARK: - Chrome clearance
//
// Single source of truth for how much of the full-bleed Show-Off canvas is
// covered by floating chrome (sensor selector and bottom controls).
// `ShowOffMode` measures the real safe area and publishes these insets in the
// window's safe-area coordinate space, and
// `SOVariant` pads every variant's content by them — so no variant can draw
// under the close / index buttons or the pills.

struct SOChromeInsets: Equatable {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var side: CGFloat = 0

    // Both controls have a native hit area. Heights include breathing room.
    static let standard = SOChromeInsets(top: 56, bottom: 62, side: 12)
    static let compact = SOChromeInsets(top: 46, bottom: 52, side: 8)
}

private struct SOChromeInsetsKey: EnvironmentKey {
    static let defaultValue = SOChromeInsets()
}

private struct SOSmallInstrumentKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Give captions a larger type size when their instrument canvas is scaled down.
    var soSmallInstrument: Bool {
        get { self[SOSmallInstrumentKey.self] }
        set { self[SOSmallInstrumentKey.self] = newValue }
    }

    var soChromeInsets: SOChromeInsets {
        get { self[SOChromeInsetsKey.self] }
        set { self[SOChromeInsetsKey.self] = newValue }
    }
}

// MARK: - Navigation swipes vs. interactive content
//
// Show-Off Mode navigates with one container-level drag (left/right = screen,
// up/down = sensor). Anything a variant lets the user drag, scroll or pinch itself
// (a map, a scrolling list, a slider, a scrub area) marks its frame with
// `.soInteractive()`; a drag that *starts* inside such a frame belongs to that
// element and never changes the screen or sensor.

enum SOSwipeAction: Equatable {
    case none
    /// ±1 show-off screen of the current sensor (swipe left = +1).
    case variant(Int)
    /// ±1 sensor (swipe up = +1).
    case sensor(Int)
}

enum SOSwipeAxis { case horizontal, vertical }

enum SOSwipeResolver {
    static let lockDistance: CGFloat = 14
    static let commitDistance: CGFloat = 64
    static let flickDistance: CGFloat = 160
    /// The dominant axis must beat the other by this factor to count.
    static let dominance: CGFloat = 1.25

    static func isBlocked(start: CGPoint, regions: [CGRect]) -> Bool {
        regions.contains { $0.contains(start) }
    }

    /// Axis the drag has committed to, or nil while it is still ambiguous.
    static func axis(for translation: CGSize) -> SOSwipeAxis? {
        let dx = abs(translation.width), dy = abs(translation.height)
        guard max(dx, dy) >= lockDistance else { return nil }
        if dx > dy * dominance { return .horizontal }
        if dy > dx * dominance { return .vertical }
        return nil
    }

    /// What a finished drag means. `predicted` is the gesture's predicted end
    /// translation, so a short fast flick counts as well as a long slow drag.
    static func resolve(start: CGPoint, translation: CGSize, predicted: CGSize, regions: [CGRect]) -> SOSwipeAction {
        guard !isBlocked(start: start, regions: regions), let axis = axis(for: translation) else { return .none }
        switch axis {
        case .horizontal:
            let d = translation.width, p = predicted.width
            guard abs(d) >= commitDistance || (abs(p) >= flickDistance && p * d > 0) else { return .none }
            return .variant(d < 0 ? 1 : -1)
        case .vertical:
            let d = translation.height, p = predicted.height
            guard abs(d) >= commitDistance || (abs(p) >= flickDistance && p * d > 0) else { return .none }
            return .sensor(d < 0 ? 1 : -1)
        }
    }
}

/// Frames (in the Show-Off container's space) of elements that own their touches.
struct SOInteractiveRegionsKey: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// Marks an element that handles its own drags / scrolls / pinches, so a touch
    /// starting on it is never treated as a Show-Off navigation swipe.
    func soInteractive() -> some View {
        anchorPreference(key: SOInteractiveRegionsKey.self, value: .bounds) { [$0] }
    }
}

// MARK: - Touch feedback

enum SOHaptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    static func thud() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
}

/// Press feedback for any tappable Show-Off element: dips and dims while held.
struct SOPressStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? 0.12 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
            // The screen still pulses, but a control's own action never changes units.
            .soControl()
    }
}

extension View {
    /// Makes a non-button element react to touch: press dip + haptic, then `action`.
    /// Use for dials, gauges and tiles that should acknowledge a tap.
    func soTappable(haptic: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            if haptic { SOHaptics.tap() }
            action()
        } label: { self }
        .buttonStyle(SOPressStyle())
    }
}
