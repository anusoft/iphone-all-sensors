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
        let locale = Locale(identifier: "\(AppLanguage.current.rawValue)@numbers=latn")
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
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

    static func string(_ text: String.LocalizationValue, language: AppLanguage) -> String {
        String(localized: text, table: table, bundle: bundle(for: language), locale: plain)
    }

    static func string(verbatim text: String, language: AppLanguage = .current) -> String {
        guard !text.isEmpty else { return text }
        return bundle(for: language).localizedString(forKey: text, value: text, table: table)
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
