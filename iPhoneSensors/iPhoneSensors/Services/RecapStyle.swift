import CoreText
import SwiftUI

// A recap style is a small JSON file in `RecapStyles/`. It names colours, a font
// and one option per kind of motion. The engine draws every option, so a new
// style needs no code. `docs/yearly-recap.md` lists the fields.

struct RecapColor: Codable, Hashable, Sendable {
    let red, green, blue: Double

    init(red: Double, green: Double, blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        let text = try box.decode(String.self)
        guard let color = RecapColor(hex: text) else {
            throw DecodingError.dataCorruptedError(in: box, debugDescription: "Not a #RRGGBB colour: \(text)")
        }
        self = color
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded())))
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    var luminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, 1 to 21.
    func contrast(with other: RecapColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func mixed(with other: RecapColor, _ amount: Double) -> RecapColor {
        RecapColor(red: red + (other.red - red) * amount, green: green + (other.green - green) * amount, blue: blue + (other.blue - blue) * amount)
    }
}

struct RecapStyle: Codable, Identifiable, Hashable, Sendable {
    struct Palette: Codable, Identifiable, Hashable, Sendable {
        let id: String
        /// One per scene, in turn.
        let backgrounds: [RecapColor]
        /// Text colours. Each scene takes the one that reads best on its background.
        let inks: [RecapColor]
        let accents: [RecapColor]
    }
    enum Backdrop: String, Codable, CaseIterable, Sendable { case rings, blocks, paper, pixels, aurora, lanes }
    enum Entrance: String, Codable, CaseIterable, Sendable { case rise, slam, reveal, type, blur, slide }
    enum Transition: String, Codable, CaseIterable, Sendable { case iris, columns, fade, pixels, sweep }
    enum Chart: String, Codable, CaseIterable, Sendable { case bars, dots, line, blocks }

    let id: String
    let name: String
    let palettes: [Palette]
    let font: String
    let weight: Int
    let uppercase: Bool
    let centered: Bool
    let backdrop: Backdrop
    let entrance: Entrance
    let transition: Transition
    let chart: Chart
    /// Above 1 is quicker.
    let tempo: Double

    static let all: [RecapStyle] = load(Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "RecapStyles") ?? [])

    /// A file that cannot be used is left out, so one bad style never stops the recap.
    static func load(_ files: [URL]) -> [RecapStyle] {
        files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            do {
                let style = try JSONDecoder().decode(RecapStyle.self, from: Data(contentsOf: file))
                let isComplete = !style.palettes.isEmpty && style.palettes.allSatisfy { !$0.backgrounds.isEmpty && !$0.inks.isEmpty && !$0.accents.isEmpty }
                return isComplete ? style : nil
            } catch {
                appLog("[Recap] Style \(file.lastPathComponent) skipped: \(error)")
                return nil
            }
        }
    }
}

/// The colours of one scene, picked so that text always reads.
struct RecapPaint: Equatable, Sendable {
    let background, ink, accent, second: RecapColor
    /// Three colours that differ from each other, for the rings.
    let trio: [RecapColor]
    var muted: RecapColor { ink.mixed(with: background, 0.28) }
    var faint: RecapColor { ink.mixed(with: background, 0.82) }

    init(_ palette: RecapStyle.Palette, scene: Int) {
        let ground = palette.backgrounds[scene % palette.backgrounds.count]
        background = ground
        ink = palette.inks.max { $0.contrast(with: ground) < $1.contrast(with: ground) } ?? palette.inks[0]
        let readable = palette.accents.filter { $0.contrast(with: ground) >= 3 }
        let choices = readable.isEmpty ? [ink] : readable
        accent = choices[scene % choices.count]
        second = choices[(scene + 1) % choices.count]
        var distinct: [RecapColor] = []
        for color in [choices[scene % choices.count], choices[(scene + 1) % choices.count]] + choices + [ink] where !distinct.contains(color) { distinct.append(color) }
        while distinct.count < 3 { distinct.append(ink.mixed(with: ground, distinct.count == 1 ? 0.3 : 0.5)) }
        trio = Array(distinct.prefix(3))
    }
}

// MARK: - Fonts

struct RecapFont: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// Font names from light to heavy. Empty for Apple's system designs.
    var faces: [String] = []

    static let all: [RecapFont] = [
        RecapFont(id: "system", title: "San Francisco"),
        RecapFont(id: "rounded", title: "Rounded"),
        RecapFont(id: "serif", title: "New York"),
        RecapFont(id: "mono", title: "Mono"),
        RecapFont(id: "avenir", title: "Avenir Next", faces: ["AvenirNext-Medium", "AvenirNext-Bold", "AvenirNext-Heavy"]),
        RecapFont(id: "condensed", title: "Avenir Condensed", faces: ["AvenirNextCondensed-Medium", "AvenirNextCondensed-Bold", "AvenirNextCondensed-Heavy"]),
        RecapFont(id: "futura", title: "Futura", faces: ["Futura-Medium", "Futura-Bold"]),
        RecapFont(id: "din", title: "DIN", faces: ["DINAlternate-Bold"]),
        RecapFont(id: "didot", title: "Didot", faces: ["Didot", "Didot-Bold"]),
        RecapFont(id: "typewriter", title: "Typewriter", faces: ["AmericanTypewriter", "AmericanTypewriter-Bold"]),
        RecapFont(id: "marker", title: "Marker", faces: ["MarkerFelt-Thin", "MarkerFelt-Wide"]),
        RecapFont(id: "thonburi", title: "ธนบุรี", faces: ["Thonburi", "Thonburi-Bold"]),
        RecapFont(id: "sukhumvit", title: "สุขุมวิท", faces: ["SukhumvitSet-Medium", "SukhumvitSet-Bold"]),
        RecapFont(id: "maru", title: "丸ゴシック", faces: ["HiraMaruProN-W4"])
    ]

    static func with(_ id: String) -> RecapFont { all.first { $0.id == id } ?? all[0] }

    func font(size: CGFloat, weight: Int) -> Font {
        let heavy: Font.Weight = weight >= 900 ? .black : weight >= 800 ? .heavy : weight >= 700 ? .bold : weight >= 600 ? .semibold : weight >= 500 ? .medium : .regular
        switch id {
        case "rounded": return .system(size: size, weight: heavy, design: .rounded)
        case "serif": return .system(size: size, weight: heavy, design: .serif)
        case "mono": return .system(size: size, weight: heavy, design: .monospaced)
        default:
            guard !faces.isEmpty else { return .system(size: size, weight: heavy) }
            let index = min(faces.count - 1, weight >= 800 ? faces.count - 1 : weight >= 600 ? min(1, faces.count - 1) : 0)
            return .custom(faces[index], fixedSize: size)
        }
    }

    /// Whether this font itself has the letters. iOS would otherwise swap in
    /// another font without saying so.
    func covers(_ text: String) -> Bool {
        guard let name = faces.first else { return true }
        let font = CTFontCreateWithName(name as CFString, 20, nil)
        guard (CTFontCopyPostScriptName(font) as String) == name else { return false }
        let letters = Array(text.filter { !$0.isWhitespace && !$0.isPunctuation }.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: letters.count)
        return CTFontGetGlyphsForCharacters(font, letters, &glyphs, letters.count)
    }

    static func available(for language: AppLanguage) -> [RecapFont] {
        let sample = RecapText.sample(language)
        return all.filter { $0.covers(sample) }
    }
}
