import CoreGraphics
import Foundation

/// Text for the Toolbox and the newer Show-Off screens. The English text is the key;
/// the translations are in `Resources/Screens.xcstrings`.
///
///     Text(L("Scan tag"))
///     L("\(devices.count) devices")
///
/// The app has its own language setting, so the lookup can't be left to the system,
/// which only knows the device language. Values are inserted as they are: numbers get
/// no grouping, because most of them are ports, identifiers and readings.
func L(_ text: String.LocalizationValue) -> String {
    ScreenText.string(text, language: .current)
}

/// One English word, two meanings: `L("Run", meaning: "start")` is looked up as
/// "Run [start]", so it can differ from the sport. English shows "Run" for both.
func L(_ text: String, meaning: String) -> String {
    let key = "\(text) [\(meaning)]"
    let translated = ScreenText.string(verbatim: key)
    return translated == key ? text : translated
}

/// The same for a format with `%` placeholders: `LF("%.1f km away", distance)`.
func LF(_ format: String, _ arguments: CVarArg...) -> String {
    String(format: ScreenText.string(verbatim: format), arguments: arguments)
}

/// For English text that isn't a literal where it is shown, such as the raw value of
/// an enum. Text without a translation comes back unchanged.
func LS(_ text: String) -> String {
    ScreenText.string(verbatim: text)
}

/// `LS` for a name used inside a sentence: small letters, except in German, where nouns keep the capital.
func LSInSentence(_ text: String) -> String {
    let shown = ScreenText.string(verbatim: text)
    return AppLanguage.current == .german ? shown : shown.lowercased()
}

enum ScreenText {
    static let table = "Screens"

    /// For names the system knows, such as languages and regions: "German" or "เยอรมัน".
    static var names: Locale { Locale(identifier: AppLanguage.current.rawValue) }

    /// "31 Dec 2026, 19:40" with the month in the app language and plain digits, like every other number.
    static func dateAndTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: dates))
    }

    /// Day and month names in the app language, with plain digits.
    static var dates: Locale { Locale(identifier: "\(AppLanguage.current.rawValue)@numbers=latn") }

    /// "14.82 GB". For a small number iOS writes a word ("Zero KB", "12 bytes") in the device language, so that is "0 B".
    static func bytes(_ count: Int64, style: ByteCountFormatter.CountStyle) -> String {
        abs(count) < 1000 ? "\(count) B" : ByteCountFormatter.string(fromByteCount: count, countStyle: style)
    }

    /// Letter spacing, or none in scripts whose letters are joined: it would pull the words apart.
    static func spacing(_ points: CGFloat) -> CGFloat {
        switch AppLanguage.current {
        case .arabic, .urdu, .hindi, .bengali: 0
        default: points
        }
    }

    /// Keeps a value such as "±5 m" in this order after an Arabic or Urdu word, where it would read "m 5±".
    /// Placeholders in the catalog carry the same marks.
    static func value(_ text: String, language: AppLanguage = .current) -> String {
        switch language {
        case .arabic, .urdu: "\u{2066}\(text)\u{2069}"
        default: text
        }
    }

    /// An Arabic or Urdu text that starts with a Latin word, such as "DNS والوكيل", would be laid out from
    /// the left and read in the wrong order. A right-to-left mark in front sets the direction. A text that
    /// must run from the left starts with a left-to-right mark (U+200E) in the catalog.
    static func directed(_ text: String, language: AppLanguage) -> String {
        guard language == .arabic || language == .urdu else { return text }
        var startsLatin = false, depth = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x200E, 0x200F: return text
            case 0x2066...0x2068: depth += 1
            case 0x2069: depth -= 1
            case 0x0600...0x06FF, 0x0750...0x077F, 0xFB50...0xFEFC:
                if depth == 0 { return startsLatin ? "\u{200F}" + text : text }
            default: startsLatin = startsLatin || (depth == 0 && scalar.properties.isAlphabetic)
            }
        }
        return text
    }

    static func string(_ text: String.LocalizationValue, language: AppLanguage) -> String {
        directed(String(localized: text, table: table, bundle: bundle(for: language), locale: plain), language: language)
    }

    static func string(verbatim text: String, language: AppLanguage = .current) -> String {
        guard !text.isEmpty else { return text }
        return directed(bundle(for: language).localizedString(forKey: text, value: text, table: table), language: language)
    }

    private static let plain = Locale(identifier: "en_US_POSIX")

    private static let bundles: [AppLanguage: Bundle] = {
        var found: [AppLanguage: Bundle] = [:]
        for language in AppLanguage.allCases {
            guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj") else { continue }
            found[language] = Bundle(path: path)
        }
        return found
    }()

    private static func bundle(for language: AppLanguage) -> Bundle {
        bundles[language] ?? bundles[.english] ?? .main
    }
}
