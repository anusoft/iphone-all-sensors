import SwiftUI

/// One frame of the recap: a function of the page list and the time, with no
/// state and nothing from the environment. The preview and the video both draw
/// this view, so they cannot differ.
struct RecapFrame: View {
    let pages: [RecapPage]
    let timeline: RecapTimeline
    let look: RecapStyle
    let palette: RecapStyle.Palette
    let font: RecapFont
    let language: AppLanguage
    let size: CGSize
    let time: Double

    var body: some View {
        let index = timeline.index(at: time)
        let local = time - (timeline.starts.indices.contains(index) ? timeline.starts[index] : 0)
        let wipe = index == 0 ? 1 : RecapEase.inOut(RecapEase.progress(local, from: 0, over: timeline.overlap))
        ZStack {
            if wipe < 1, index > 0 {
                page(index - 1, local: time - timeline.starts[index - 1])
            }
            if pages.indices.contains(index) {
                page(index, local: local)
                    .opacity(look.transition == .fade ? wipe : 1)
                    .clipShape(RecapWipe(kind: look.transition, progress: wipe))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .environment(\.layoutDirection, RecapText.isRightToLeft(language) ? .rightToLeft : .leftToRight)
        .environment(\.locale, RecapText.locale(language))
        .environment(\.dynamicTypeSize, .large)
    }

    private func page(_ index: Int, local: Double) -> some View {
        RecapPageView(page: pages[index], paint: RecapPaint(palette, scene: index), look: look, font: font,
                      locale: RecapText.locale(language), size: size, seed: index, clock: time, local: local * look.tempo)
    }
}

private struct RecapWipe: Shape {
    let kind: RecapStyle.Transition
    let progress: Double

    func path(in rect: CGRect) -> Path {
        guard progress < 1 else { return Path(rect) }
        var path = Path()
        switch kind {
        case .fade: path.addRect(rect)
        case .iris:
            let radius = hypot(rect.width, rect.height) / 2 * progress
            path.addEllipse(in: CGRect(x: rect.midX - radius, y: rect.midY - radius, width: radius * 2, height: radius * 2))
        case .columns:
            let count = rect.width > rect.height ? 8 : 5, width = rect.width / CGFloat(count)
            for column in 0..<count {
                let height = rect.height * RecapEase.progress(progress, from: Double(column) / Double(count) * 0.5, over: 0.5)
                path.addRect(CGRect(x: rect.minX + CGFloat(column) * width - 0.5, y: column.isMultiple(of: 2) ? rect.minY : rect.maxY - height, width: width + 1, height: height))
            }
        case .pixels:
            let cell: CGFloat = 120
            for row in 0..<Int(ceil(rect.height / cell)) {
                for column in 0..<Int(ceil(rect.width / cell)) where RecapEase.noise(row * 97 + column) < progress {
                    path.addRect(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell + 0.5, height: cell + 0.5))
                }
            }
        case .sweep:
            let slant = rect.height * 0.35, edge = rect.minX - slant + (rect.width + slant * 2) * progress
            path.move(to: CGPoint(x: rect.minX - slant * 2, y: rect.minY))
            path.addLine(to: CGPoint(x: edge + slant, y: rect.minY))
            path.addLine(to: CGPoint(x: edge - slant, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX - slant * 2, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - One page

private struct RecapPageView: View {
    let page: RecapPage
    let paint: RecapPaint
    let look: RecapStyle
    let font: RecapFont
    let locale: Locale
    let size: CGSize
    let seed: Int
    let clock: Double
    let local: Double

    private var isWide: Bool { size.width > size.height * 1.2 }
    private var isShort: Bool { size.height < size.width * 1.2 }
    private var tileCount: Int { if case .tiles(let tiles) = page.art { tiles.count } else { 0 } }
    private var isCover: Bool { page.scene == .open || page.scene == .end }
    private var alignment: HorizontalAlignment { look.centered && !isWide ? .center : .leading }

    var body: some View {
        ZStack {
            paint.background.color
            RecapBackdrop(kind: look.backdrop, paint: paint, seed: seed, clock: clock)
            if isWide, page.art != .none {
                HStack(spacing: 90) {
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    art.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(100)
            } else {
                VStack(alignment: alignment, spacing: isShort ? 36 : 70) {
                    words
                    if page.art != .none { art.frame(maxWidth: .infinity, maxHeight: isShort ? .infinity : tileCount > 6 ? 1_280 : tileCount > 0 ? 1_060 : 860) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: look.centered ? .center : .leading)
                .padding(.horizontal, 90)
                .padding(.vertical, isShort ? 80 : 190)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private var words: some View {
        VStack(alignment: alignment, spacing: isShort ? 14 : 26) {
            RecapWords(text: cased(page.title), font: font.font(size: titleSize, weight: titleWeight), color: isBigTitle ? paint.ink : paint.accent,
                       lines: isCover ? 2 : 3, centered: alignment == .center, look: look, local: local - 0.25)
            if let value = page.value {
                RecapWords(text: value.text(RecapEase.out(RecapEase.progress(local, from: 0.45, over: 1.5)), locale),
                           font: numberFont(1), color: paint.ink, lines: 1, centered: alignment == .center, look: look, local: local - 0.45,
                           number: .init(final: value.text(1, locale), fonts: stride(from: 1, through: 0.3, by: -0.05).map(numberFont)))
            }
            if let note = page.note {
                RecapWords(text: note, font: font.font(size: isCover ? 64 : isShort ? 40 : 48, weight: min(look.weight, 600)), color: paint.muted,
                           lines: 3, centered: alignment == .center, look: look, local: local - 0.85)
            }
        }
    }

    private func numberFont(_ scale: Double) -> Font { font.font(size: (isShort ? 190 : 250) * scale, weight: look.weight).monospacedDigit() }
    private var isBigTitle: Bool { isCover || page.value == nil }
    private var titleSize: CGFloat {
        if page.scene == .open { return isShort ? 320 : 380 }
        if page.scene == .end { return isShort ? 120 : 150 }
        return page.value == nil ? (isShort ? 84 : 108) : (isShort ? 54 : 66)
    }
    private var titleWeight: Int { isBigTitle ? look.weight : max(500, look.weight - 100) }
    private func cased(_ text: String) -> String { look.uppercase ? text.uppercased(with: locale) : text }

    @ViewBuilder private var art: some View {
        let shown = local - 0.7
        switch page.art {
        case .none: EmptyView()
        case .year(let days, let highlight): RecapYearArt(days: days, highlight: highlight, paint: paint, round: look.chart == .dots || look.chart == .line, columns: isWide ? 21 : isShort ? 37 : 19, local: shown)
        case .months(let values, let names, let floor): RecapMonthArt(values: values, names: names, floor: floor, paint: paint, chart: floor ? .line : look.chart, font: font, local: shown)
        case .rings(let rings): RecapRingArt(rings: rings, paint: paint, font: font, look: look, sideBySide: isShort && !isWide, local: shown)
        case .rows(let rows): RecapRowArt(rows: rows, paint: paint, font: font, look: look, compact: isShort, local: shown)
        case .pairs(let pairs): RecapPairArt(pairs: pairs, paint: paint, font: font, look: look, compact: isShort, local: shown)
        case .dial(let values, let names): RecapDialArt(values: values, names: names, paint: paint, font: font, local: shown)
        case .tiles(let tiles): RecapTileArt(tiles: tiles, columns: isShort && (!isWide || tiles.count > 6) ? 3 : 2, paint: paint, font: font, look: look, compact: isShort, local: shown)
        case .mountain(let share): RecapMountainArt(share: share, paint: paint, local: shown)
        }
    }
}

/// A line of words with the style's entrance.
private struct RecapWords: View {
    let text: String
    let font: Font
    let color: RecapColor
    let lines: Int
    let centered: Bool
    let look: RecapStyle
    let local: Double
    var number: Number?

    /// A figure that counts up. Its size comes from the final text, so it is never
    /// cut off and does not change size while it counts.
    struct Number { let final: String, fonts: [Font] }

    @ViewBuilder private var label: some View {
        if let number {
            ViewThatFits(in: .horizontal) {
                ForEach(number.fonts.indices, id: \.self) { index in
                    Text(number.final).hidden().overlay(alignment: centered ? .center : .leading) { Text(text).fixedSize() }
                        .font(number.fonts[index]).lineLimit(1).fixedSize()
                }
            }
            .foregroundStyle(color.color)
        } else {
            Text(shownText).font(font).foregroundStyle(color.color)
                .lineLimit(lines).minimumScaleFactor(0.25).multilineTextAlignment(centered ? .center : .leading)
        }
    }

    var body: some View {
        let x = RecapEase.progress(local, from: 0, over: 0.7), eased = RecapEase.out(x)
        switch look.entrance {
        case .rise: label.offset(y: 90 * (1 - RecapEase.back(x))).opacity(min(1, x * 2.5))
        case .slam: label.scaleEffect(1 + 0.7 * (1 - eased), anchor: centered ? .center : .leading).opacity(x > 0 ? min(1, x * 5) : 0)
        case .reveal: label.offset(y: 24 * (1 - eased)).mask { RecapReveal(progress: eased) }
        case .type: label.opacity(x > 0 ? 1 : 0)
        case .blur: label.blur(radius: 26 * (1 - eased)).opacity(eased)
        case .slide: label.offset(x: -160 * (1 - eased)).opacity(min(1, x * 3))
        }
    }

    /// Typing keeps the full text's layout: letters still to come are clear.
    private var shownText: AttributedString {
        var result = AttributedString(text)
        guard look.entrance == .type else { return result }
        let count = Int(Double(text.count) * RecapEase.progress(local, from: 0, over: 0.9))
        guard count < text.count else { return result }
        let start = result.characters.index(result.startIndex, offsetBy: count)
        result[start...].foregroundColor = .clear
        return result
    }
}

private struct RecapReveal: View {
    let progress: Double
    var body: some View {
        LinearGradient(stops: [.init(color: .black, location: max(0, progress * 1.25 - 0.25)), .init(color: .clear, location: min(1, progress * 1.25 + (progress >= 1 ? 1 : 0)))],
                       startPoint: .leading, endPoint: .trailing)
            .padding(-30)
            .overlay { if progress >= 1 { Color.black.padding(-30) } }
    }
}

// MARK: - Backgrounds

private struct RecapBackdrop: View {
    let kind: RecapStyle.Backdrop
    let paint: RecapPaint
    let seed: Int
    let clock: Double

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let accent = paint.accent.color, second = paint.second.color, unit = min(size.width, size.height)
            switch kind {
            case .rings:
                let center = CGPoint(x: size.width * (0.2 + 0.6 * RecapEase.noise(seed)), y: size.height * (0.15 + 0.7 * RecapEase.noise(seed + 50)))
                for ring in 0..<9 {
                    let phase = (Double(ring) + clock * 0.55).truncatingRemainder(dividingBy: 9) / 9
                    let radius = unit * 1.5 * phase
                    context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                                   with: .color((ring.isMultiple(of: 2) ? accent : second).opacity(0.30 * sin(phase * .pi))), lineWidth: 5 + 22 * phase)
                }
            case .blocks:
                let drift = sin(clock * 0.7 + Double(seed)) * unit * 0.04
                let side = unit * 0.62, right = !seed.isMultiple(of: 2)
                let corner = CGRect(x: right ? size.width - side * 0.62 + drift : -side * 0.38 - drift, y: size.height - side * 0.66, width: side, height: side)
                context.fill(seed.isMultiple(of: 3) ? Path(ellipseIn: corner) : Path(corner), with: .color(accent.opacity(0.14)))
                var stripe = Path()
                for line in 0..<7 {
                    stripe.addRect(CGRect(x: size.width - unit * 0.30 + CGFloat(line) * unit * 0.045 + drift, y: 0, width: unit * 0.016, height: unit * 0.24))
                }
                context.fill(stripe, with: .color(paint.ink.color.opacity(0.16)))
            case .paper:
                var lines = Path()
                for y in stride(from: 120.0, to: size.height, by: 74) { lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y)) }
                context.stroke(lines, with: .color(paint.ink.color.opacity(0.06)), lineWidth: 2)
                for speck in 0..<14 {
                    let x = RecapEase.noise(speck + seed * 31) * size.width, sway = sin(clock * 0.5 + Double(speck)) * 24
                    let y = (RecapEase.noise(speck * 7 + seed) * size.height + clock * 26).truncatingRemainder(dividingBy: size.height + 80) - 40
                    var leaf = context
                    leaf.translateBy(x: x + sway, y: y)
                    leaf.rotate(by: .radians(clock * 0.4 + Double(speck)))
                    let length = 22 + 26 * RecapEase.noise(speck + 900)
                    var shape = Path()
                    shape.move(to: CGPoint(x: -length, y: 0))
                    shape.addQuadCurve(to: CGPoint(x: length, y: 0), control: CGPoint(x: 0, y: -length))
                    shape.addQuadCurve(to: CGPoint(x: -length, y: 0), control: CGPoint(x: 0, y: length))
                    leaf.fill(shape, with: .color((speck.isMultiple(of: 2) ? accent : second).opacity(0.20)))
                }
            case .pixels:
                let cell: CGFloat = 60, step = Int(clock * 6)
                for row in 0..<Int(ceil(size.height / cell)) {
                    for column in 0..<Int(ceil(size.width / cell)) {
                        let id = row * 131 + column
                        guard RecapEase.noise(id + seed * 7) > 0.90 else { continue }
                        let glow = RecapEase.noise(id + (step + id) / 5 * 977)
                        context.fill(Path(CGRect(x: CGFloat(column) * cell + 4, y: CGFloat(row) * cell + 4, width: cell - 8, height: cell - 8)),
                                     with: .color((id.isMultiple(of: 3) ? second : accent).opacity(0.05 + 0.17 * glow)))
                    }
                }
            case .aurora:
                for blob in 0..<4 {
                    let angle = clock * (0.22 + 0.06 * Double(blob)) + Double(blob) * 1.7 + Double(seed)
                    let center = CGPoint(x: size.width * (0.5 + 0.42 * cos(angle)), y: size.height * (0.5 + 0.38 * sin(angle * 0.8)))
                    let radius = unit * (0.75 + 0.12 * sin(clock * 0.6 + Double(blob)))
                    context.fill(Path(CGRect(origin: .zero, size: size)),
                                 with: .radialGradient(Gradient(colors: [(blob.isMultiple(of: 2) ? accent : second).opacity(0.30), .clear]), center: center, startRadius: 0, endRadius: radius))
                }
            case .lanes:
                for lane in 0..<7 {
                    let radius = unit * (0.55 + 0.17 * Double(lane))
                    let circle = Path(ellipseIn: CGRect(x: size.width - radius * 0.55, y: size.height - radius * 0.9, width: radius * 2, height: radius * 2))
                    context.stroke(circle, with: .color(paint.ink.color.opacity(0.13)), lineWidth: 5)
                    context.stroke(circle, with: .color((lane.isMultiple(of: 2) ? accent : second).opacity(0.45)),
                                   style: StrokeStyle(lineWidth: 9, lineCap: .round, dash: [70, 900], dashPhase: -clock * (330 + 60 * Double(lane))))
                }
            }
        }
    }
}

// MARK: - Charts

private struct RecapYearArt: View {
    let days: [Double?]
    let highlight: Range<Int>
    let paint: RecapPaint
    let round: Bool
    let columns: Int
    let local: Double

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            guard !days.isEmpty else { return }
            let rows = Int(ceil(Double(days.count) / Double(columns)))
            let cell = min(size.width / CGFloat(columns), size.height / CGFloat(rows))
            let origin = CGPoint(x: (size.width - cell * CGFloat(columns)) / 2, y: (size.height - cell * CGFloat(rows)) / 2)
            for (index, share) in days.enumerated() {
                let pop = RecapEase.back(RecapEase.progress(local, from: Double(index) / Double(days.count) * 1.1, over: 0.35))
                guard pop > 0 else { continue }
                let isBest = highlight.contains(index)
                // One day pulses; a run lights up day by day.
                let lit = RecapEase.back(RecapEase.progress(local, from: 1.3 + Double(index - highlight.lowerBound) * 0.05, over: 0.4))
                let pulse = !isBest ? 1 : highlight.count == 1 ? 1.35 + 0.25 * sin(local * 5) : 1 + 0.22 * lit
                let side = cell * 0.76 * pop * pulse
                let center = CGPoint(x: origin.x + (CGFloat(index % columns) + 0.5) * cell, y: origin.y + (CGFloat(index / columns) + 0.5) * cell)
                let box = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
                let color = isBest && (lit > 0 || highlight.count == 1) ? paint.second.color : share.map { paint.accent.color.opacity(0.16 + 0.84 * $0) } ?? paint.ink.color.opacity(0.07)
                context.fill(round ? Path(ellipseIn: box) : Path(roundedRect: box, cornerRadius: side * 0.16), with: .color(color))
            }
        }
        .flipsForRightToLeftLayoutDirection(true)
    }
}

private struct RecapMonthArt: View {
    let values: [Double?]
    let names: [String]
    let floor: Bool
    let paint: RecapPaint
    let chart: RecapStyle.Chart
    let font: RecapFont
    let local: Double

    var body: some View {
        VStack(spacing: 22) {
            Canvas(rendersAsynchronously: false) { context, size in draw(context, size) }
                .flipsForRightToLeftLayoutDirection(true)
            HStack(spacing: 0) {
                ForEach(names.indices, id: \.self) { index in
                    Text(names[index]).font(font.font(size: 40, weight: 600)).foregroundStyle(paint.muted.color)
                        .lineLimit(1).minimumScaleFactor(0.4).frame(maxWidth: .infinity)
                }
            }
            .opacity(RecapEase.progress(local, from: 0, over: 0.5))
        }
    }

    private func share(_ value: Double) -> Double {
        let known = values.compactMap { $0 }
        guard let top = known.max(), top > 0 else { return 0 }
        guard floor, let low = known.min(), top > low else { return value / top }
        return 0.25 + 0.75 * (value - low) / (top - low)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let slot = size.width / CGFloat(max(values.count, 1))
        let best = values.indices.max { (values[$0] ?? -1) < (values[$1] ?? -1) }
        func grown(_ index: Int) -> Double { RecapEase.back(RecapEase.progress(local, from: Double(index) * 0.07, over: 0.6)) }
        func color(_ index: Int) -> Color { index == best ? paint.second.color : paint.accent.color }
        if chart == .line {
            let known = values.enumerated().compactMap { index, value in
                value.map { (month: index, point: CGPoint(x: (CGFloat(index) + 0.5) * slot, y: size.height - 24 - (size.height - 60) * share($0))) }
            }
            guard let first = known.first else { return }
            let points = known.map(\.point)
            var line = Path()
            line.move(to: first.point)
            for (a, b) in zip(known, known.dropFirst()) {
                // A month without data breaks the line: nothing was measured there.
                guard b.month == a.month + 1 else { line.move(to: b.point); continue }
                let middle = (a.point.x + b.point.x) / 2
                line.addCurve(to: b.point, control1: CGPoint(x: middle, y: a.point.y), control2: CGPoint(x: middle, y: b.point.y))
            }
            let drawn = RecapEase.inOut(RecapEase.progress(local, from: 0, over: 1.5))
            context.stroke(line.trimmedPath(from: 0, to: drawn), with: .color(paint.accent.color), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
            for (index, point) in points.enumerated() {
                let radius = 15 * RecapEase.back(RecapEase.progress(local, from: 1.5 * Double(index) / Double(points.count), over: 0.4))
                guard radius > 0 else { continue }
                let dot = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                context.fill(dot, with: .color(paint.background.color))
                context.stroke(dot, with: .color(paint.second.color), lineWidth: 8)
            }
            return
        }
        for (index, value) in values.enumerated() {
            let x = CGFloat(index) * slot
            guard let value else {
                context.fill(Path(CGRect(x: x + slot * 0.3, y: size.height - 6, width: slot * 0.4, height: 6)), with: .color(paint.ink.color.opacity(0.25)))
                continue
            }
            let height = max(10, size.height * 0.94 * share(value) * grown(index))
            switch chart {
            case .bars:
                let bar = CGRect(x: x + slot * 0.16, y: size.height - height, width: slot * 0.68, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: slot * 0.34), with: .color(color(index)))
            case .blocks:
                context.fill(Path(CGRect(x: x + slot * 0.05, y: size.height - height, width: slot * 0.9, height: height)), with: .color(color(index)))
            case .dots, .line:
                let cell = slot * 0.8, count = max(1, Int(height / cell))
                for dot in 0..<count {
                    context.fill(Path(CGRect(x: x + slot * 0.14, y: size.height - CGFloat(dot + 1) * cell, width: cell * 0.86, height: cell * 0.86)), with: .color(color(index)))
                }
            }
        }
    }
}

private struct RecapRingArt: View {
    let rings: [RecapArt.Ring]
    let paint: RecapPaint
    let font: RecapFont
    let look: RecapStyle
    let sideBySide: Bool
    let local: Double

    private var colors: [RecapColor] { paint.trio }

    var body: some View {
        let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 60)) : AnyLayout(VStackLayout(spacing: 44))
        layout {
            Canvas(rendersAsynchronously: false) { context, size in
                let side = min(size.width, size.height), width = side * 0.105
                for (index, ring) in rings.enumerated() {
                    let radius = side / 2 - width * (0.6 + 1.22 * CGFloat(index))
                    let circle = Path(ellipseIn: CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius, width: radius * 2, height: radius * 2))
                    let color = colors[index % colors.count].color
                    context.stroke(circle, with: .color(color.opacity(0.18)), lineWidth: width)
                    let grown = ring.share * RecapEase.inOut(RecapEase.progress(local, from: Double(index) * 0.18, over: 1.4))
                    guard grown > 0 else { continue }
                    var turned = context
                    turned.translateBy(x: size.width / 2, y: size.height / 2)
                    turned.rotate(by: .degrees(-90))
                    turned.translateBy(x: -size.width / 2, y: -size.height / 2)
                    turned.stroke(circle.trimmedPath(from: 0, to: grown), with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
                }
            }
            VStack(alignment: .leading, spacing: 18) {
                ForEach(rings.indices, id: \.self) { index in
                    HStack(spacing: 20) {
                        Circle().fill(colors[index % colors.count].color).frame(width: 30, height: 30)
                        Text(rings[index].name).frame(maxWidth: .infinity, alignment: .leading)
                        if let value = rings[index].value { Text(value).monospacedDigit() }
                    }
                    .font(font.font(size: 46, weight: min(look.weight, 700))).foregroundStyle(paint.ink.color)
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .opacity(RecapEase.progress(local, from: 0.4 + Double(index) * 0.15, over: 0.4))
                }
            }
            .frame(maxWidth: 620)
        }
    }
}

private struct RecapRowArt: View {
    let rows: [RecapArt.Row]
    let paint: RecapPaint
    let font: RecapFont
    let look: RecapStyle
    let compact: Bool
    let local: Double

    var body: some View {
        VStack(spacing: compact ? 26 : rows.count > 4 ? 36 : 54) {
            ForEach(rows.indices, id: \.self) { index in
                let grown = RecapEase.out(RecapEase.progress(local, from: Double(index) * 0.18, over: 0.9))
                HStack(spacing: 34) {
                    Image(systemName: rows[index].symbol).font(.system(size: compact ? 56 : 80, weight: .bold))
                        .foregroundStyle(paint.accent.color).frame(width: compact ? 90 : 120)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(rows[index].name).frame(maxWidth: .infinity, alignment: .leading)
                            if let value = rows[index].value { Text(value).monospacedDigit() }
                        }
                        .font(font.font(size: compact ? 44 : 56, weight: look.weight)).foregroundStyle(paint.ink.color).lineLimit(1).minimumScaleFactor(0.4)
                        GeometryReader { box in
                            RoundedRectangle(cornerRadius: look.chart == .blocks || look.chart == .dots ? 0 : 12)
                                .fill((index == 0 ? paint.second : paint.accent).color).frame(width: max(24, box.size.width * rows[index].share * grown))
                        }
                        .frame(height: compact ? 20 : 26)
                    }
                }
                .opacity(min(1, grown * 2))
            }
        }
    }
}

private struct RecapPairArt: View {
    let pairs: [RecapArt.Pair]
    let paint: RecapPaint
    let font: RecapFont
    let look: RecapStyle
    let compact: Bool
    let local: Double

    var body: some View {
        VStack(spacing: compact ? 30 : pairs.count > 3 ? 44 : 64) {
            ForEach(pairs.indices, id: \.self) { index in
                let pair = pairs[index], top = max(pair.now, pair.before, 0.001)
                let grown = RecapEase.out(RecapEase.progress(local, from: Double(index) * 0.25, over: 1))
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(pair.name).font(font.font(size: compact ? 44 : 54, weight: min(look.weight, 700))).foregroundStyle(paint.ink.color).frame(maxWidth: .infinity, alignment: .leading)
                        if let change = pair.change {
                            Text(change).font(font.font(size: compact ? 60 : 84, weight: look.weight).monospacedDigit()).foregroundStyle(paint.second.color)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.4)
                    GeometryReader { box in
                        VStack(alignment: .leading, spacing: 8) {
                            Rectangle().fill(paint.accent.color).frame(width: box.size.width * pair.now / top * grown, height: compact ? 26 : 38)
                            Rectangle().fill(paint.ink.color.opacity(0.3)).frame(width: box.size.width * pair.before / top * grown, height: compact ? 12 : 18)
                        }
                    }
                    .frame(height: compact ? 46 : 64)
                }
                .opacity(min(1, grown * 2))
            }
        }
    }
}

/// Bars around a circle. Their length starts at zero, so twice as long means twice as much.
private struct RecapDialArt: View {
    let values: [Double?]
    let names: [String]
    let paint: RecapPaint
    let font: RecapFont
    let local: Double

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            guard !values.isEmpty else { return }
            let side = min(size.width, size.height), center = CGPoint(x: size.width / 2, y: size.height / 2)
            let inner = side * 0.13, reach = side * 0.27, step = 2 * Double.pi / Double(values.count)
            let top = max(values.compactMap { $0 }.max() ?? 1, 0.001), best = values.indices.max { (values[$0] ?? -1) < (values[$1] ?? -1) }
            func wedge(_ index: Int, _ length: Double) -> Path {
                let middle = Double(index) * step - .pi / 2, half = step * 0.41
                var path = Path()
                path.addArc(center: center, radius: inner, startAngle: .radians(middle - half), endAngle: .radians(middle + half), clockwise: false)
                path.addArc(center: center, radius: inner + length, startAngle: .radians(middle + half), endAngle: .radians(middle - half), clockwise: true)
                path.closeSubpath()
                return path
            }
            for index in values.indices {
                context.fill(wedge(index, reach), with: .color(paint.ink.color.opacity(0.07)))
                let grown = RecapEase.back(RecapEase.progress(local, from: Double(index) / Double(values.count) * 0.9, over: 0.6))
                if let value = values[index], grown > 0 {
                    context.fill(wedge(index, max(side * 0.008, reach * value / top * grown)), with: .color((index == best ? paint.second : paint.accent).color))
                }
                guard !names[index].isEmpty else { continue }
                let angle = Double(index) * step - .pi / 2, away = inner + reach + side * 0.055
                var faded = context
                faded.opacity = RecapEase.progress(local, from: 0.1, over: 0.5)
                faded.draw(Text(names[index]).font(font.font(size: side * 0.045, weight: 600)).foregroundStyle((index == best ? paint.ink : paint.muted).color),
                           at: CGPoint(x: center.x + cos(angle) * away * 1.03, y: center.y + sin(angle) * away))
            }
        }
    }
}

private struct RecapTileArt: View {
    let tiles: [RecapArt.Tile]
    let columns: Int
    let paint: RecapPaint
    let font: RecapFont
    let look: RecapStyle
    let compact: Bool
    let local: Double

    var body: some View {
        let gap: CGFloat = compact ? 22 : 30
        VStack(spacing: gap) {
            ForEach(Array(stride(from: 0, to: tiles.count, by: columns)), id: \.self) { first in
                HStack(spacing: gap) {
                    ForEach(first..<min(first + columns, tiles.count), id: \.self) { index in tile(index) }
                }
            }
        }
        .frame(maxHeight: compact ? .infinity : CGFloat((tiles.count + columns - 1) / columns) * 345)
    }

    private func tile(_ index: Int) -> some View {
        let shown = RecapEase.progress(local, from: Double(index) * 0.14, over: 0.55)
        return VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            Image(systemName: tiles[index].symbol).font(.system(size: compact ? 40 : 50, weight: .bold)).foregroundStyle((index == 0 ? paint.second : paint.accent).color)
            Spacer(minLength: 0)
            Text(tiles[index].value).font(font.font(size: compact ? 66 : 82, weight: look.weight).monospacedDigit()).foregroundStyle(paint.ink.color)
                .lineLimit(1).minimumScaleFactor(0.4)
            Text(tiles[index].name).font(font.font(size: compact ? 30 : 36, weight: min(look.weight, 600))).foregroundStyle(paint.muted.color)
                .lineLimit(2).minimumScaleFactor(0.6)
        }
        .padding(compact ? 24 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(paint.ink.color.opacity(0.08), in: .rect(cornerRadius: look.chart == .blocks || look.chart == .dots ? 0 : 36))
        .scaleEffect(0.7 + 0.3 * RecapEase.back(shown))
        .opacity(min(1, shown * 2.5))
    }
}

private struct RecapMountainArt: View {
    let share: Double
    let paint: RecapPaint
    let local: Double

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let height = min(size.height, size.width * 0.95), top = (size.height - height) / 2
            func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: size.width * x, y: top + height * y) }
            func shape(_ points: [(Double, Double)]) -> Path {
                var path = Path()
                path.addLines(points.map { at($0.0, $0.1) })
                path.closeSubpath()
                return path
            }
            let rise = RecapEase.out(RecapEase.progress(local, from: -0.3, over: 0.9))
            var raised = context
            raised.translateBy(x: 0, y: height * 0.25 * (1 - rise))
            raised.opacity = rise
            raised.fill(shape([(0, 1), (0.16, 0.58), (0.27, 0.70), (0.40, 0.46), (0.62, 0.74), (0.80, 0.44), (1, 0.72), (1, 1)]), with: .color(paint.accent.color.opacity(0.28)))
            raised.fill(shape([(0.04, 1), (0.30, 0.55), (0.38, 0.50), (0.56, 0.12), (0.66, 0.30), (0.74, 0.40), (0.98, 1)]), with: .color(paint.accent.color.opacity(0.75)))
            raised.fill(shape([(0.56, 0.12), (0.66, 0.30), (0.60, 0.27), (0.57, 0.33), (0.53, 0.27), (0.483, 0.283)]), with: .color(paint.ink.color.opacity(0.9)))

            let steps: [(Double, Double)] = [(0.14, 0.97), (0.40, 0.86), (0.30, 0.74), (0.55, 0.64), (0.42, 0.53), (0.60, 0.42), (0.51, 0.30), (0.56, 0.12)]
            let points = steps.map { at($0.0, $0.1) }
            var route = Path()
            route.addLines(points)
            raised.stroke(route, with: .color(paint.background.color.opacity(0.55)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round, dash: [4, 18]))
            let done = share * RecapEase.inOut(RecapEase.progress(local, from: 0.3, over: 1.6))
            guard done > 0 else { return }
            let walked = route.trimmedPath(from: 0, to: done), tip = walked.currentPoint ?? points[0]
            raised.stroke(walked, with: .color(paint.second.color), style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
            let pole = height * 0.10
            var flag = Path()
            flag.addLines([CGPoint(x: tip.x, y: tip.y - pole), CGPoint(x: tip.x + pole * (0.72 + 0.06 * sin(local * 6)), y: tip.y - pole * 0.74), CGPoint(x: tip.x, y: tip.y - pole * 0.46)])
            flag.closeSubpath()
            raised.stroke(Path { $0.move(to: tip); $0.addLine(to: CGPoint(x: tip.x, y: tip.y - pole)) }, with: .color(paint.ink.color), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            raised.fill(flag, with: .color(paint.second.color))
        }
    }
}
