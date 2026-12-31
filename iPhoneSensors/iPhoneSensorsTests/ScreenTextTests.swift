import XCTest
@testable import iPhoneSensors

/// `L`, `LF` and `LS` with the catalog the app ships (`Resources/Screens.xcstrings`).
/// `Scripts/validate_localization.rb` checks the catalog against the source.
final class ScreenTextTests: XCTestCase {
    private let translated = AppLanguage.allCases.filter { $0 != .english }

    private func table(_ language: AppLanguage) throws -> [String: String] {
        let folder = try XCTUnwrap(Bundle.main.path(forResource: language.rawValue, ofType: "lproj"), "\(language) isn't in the app")
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(ScreenText.table).strings")
        let content = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        return try XCTUnwrap(content as? [String: String])
    }

    func testEveryLanguageInTheAppHasEveryText() throws {
        let german = try Set(table(.german).keys)
        XCTAssertGreaterThan(german.count, 3_300)
        for language in translated {
            let texts = try table(language)
            XCTAssertEqual(Set(texts.keys), german, "\(language)")
            XCTAssertFalse(texts.values.contains { $0.isEmpty }, "\(language)")
        }
    }

    func testFollowsTheAppLanguage() {
        for language in translated {
            XCTAssertNotEqual(ScreenText.string("Couldn't detect source language", language: language), "Couldn't detect source language")
        }
        XCTAssertEqual(ScreenText.string("Couldn't detect source language", language: .english), "Couldn't detect source language")
        XCTAssertEqual(ScreenText.string("Local Network access denied — enable it in Settings › Privacy & Security › Local Network.", language: .thai),
                       ScreenText.string(verbatim: "Local Network access denied — enable it in Settings › Privacy & Security › Local Network.", language: .thai))
    }

    /// Ports, identifiers and readings: no "8.080", and no Arabic digits next to a chart that has Latin ones.
    func testNumbersStayPlain() {
        let port = 8080
        for language in AppLanguage.allCases {
            let text = ScreenText.string("\(port) bytes", language: language)
            XCTAssertTrue(text.contains("8080"), "\(language): \(text)")
        }
    }

    /// A language may need the values in another order, so every sentence is filled in once.
    func testEveryPlaceholderIsFilledIn() throws {
        let placeholder = try NSRegularExpression(pattern: "%(?:(\\d+)\\$)?([-+0#]*\\d*(?:\\.\\d+)?l*[a-zA-Z@]|%)")
        func types(_ text: String) -> [Int: String] {
            var found: [Int: String] = [:], position = 0
            for match in placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let type = Range(match.range(at: 2), in: text).map({ String(text[$0]) }), type != "%" else { continue }
                position += 1
                found[Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) } ?? position] = type
            }
            return found
        }
        for language in translated {
            for (key, value) in try table(language) where key.contains("%") {
                XCTAssertEqual(types(key), types(value), "\(language): \(key) → \(value)")
            }
        }
    }

    func testTextWithoutATranslationComesBackUnchanged() {
        for text in ["", "192.168.1.1", "100%", "50% %@ off", "Nordic Semiconductor"] {
            XCTAssertEqual(ScreenText.string(verbatim: text, language: .thai), text)
        }
    }

    /// The first "English" in a list sorted by its Italian names is Saudi Arabia's.
    @MainActor func testDefaultSpeechLanguageDoesNotDependOnTheAppLanguage() {
        let locales = ["en_SA", "en_AU", "de_AT", "en_US", "de_DE"].map(Locale.init(identifier:))
        XCTAssertEqual(SpeechToTextEngine.preferred(in: locales, for: Locale(identifier: "en_TH"))?.identifier, "en_US")
        XCTAssertEqual(SpeechToTextEngine.preferred(in: locales, for: Locale(identifier: "en_AU"))?.identifier, "en_AU")
        XCTAssertEqual(SpeechToTextEngine.preferred(in: locales, for: Locale(identifier: "de_CH"))?.identifier, "de_DE")
        XCTAssertEqual(SpeechToTextEngine.preferred(in: locales, for: Locale(identifier: "th_TH"))?.identifier, "en_SA")
        XCTAssertNil(SpeechToTextEngine.preferred(in: []))
    }

    /// "Run" starts something on one page and is a sport on another.
    func testMeaningIsNeverShown() {
        XCTAssertEqual(L("Run", meaning: "start"), "Run")
        for language in translated {
            let start = ScreenText.string(verbatim: "Run [start]", language: language)
            XCTAssertFalse(start.contains("["), "\(language): \(start)")
        }
    }

    /// The older Show-Off screens look in their own table first, then in the catalog.
    func testOlderShowOffLabelsUseTheCatalog() {
        for language in translated {
            for text in ["This device (or the Simulator) has no barometric altimeter.", "WAITING FOR FIRST UPDATE", "Tap to ping 1.1.1.1"] {
                XCTAssertNotEqual(SOText.localized(text, language: language), text, "\(language)")
            }
        }
        XCTAssertEqual(SOText.localized("WAITING FOR FIRST UPDATE", language: .english), "WAITING FOR FIRST UPDATE")
    }

    /// `SOLabel(unit:)` swaps the last part for the unit in use, so a translation must keep the parts.
    func testLabelsWithAUnitKeepTheirParts() {
        for language in AppLanguage.allCases {
            for text in ["PRESSURE · 30 min", "SPEED · km/h · session", "ALTITUDE · m", "Spin Rate · rad/s"] {
                let parts = SOText.localized(text, language: language).components(separatedBy: " · ")
                XCTAssertEqual(parts.count, text.components(separatedBy: " · ").count, "\(language): \(parts)")
            }
        }
    }

    /// iOS writes "Zero KB" and "12 bytes" as words in the device language.
    func testSmallSizesHaveNoWords() {
        XCTAssertEqual(ScreenText.bytes(0, style: .file), "0 B")
        XCTAssertEqual(ScreenText.bytes(999, style: .memory), "999 B")
        XCTAssertEqual(ScreenText.bytes(5_000_000, style: .file), ByteCountFormatter.string(fromByteCount: 5_000_000, countStyle: .file))
    }

    /// A label is often looked up where it is written and again in the view that shows it.
    /// Portuguese "SIM" (yes) must not become the word for "simulated" on the way.
    func testTranslatingTwiceChangesNothing() throws {
        for language in translated {
            for (key, once) in try table(language) where once.count <= 16 && once != key {
                let shown = ScreenText.directed(once, language: language)
                XCTAssertEqual(SOText.localized(shown, language: language), shown, "\(language): \(key)")
            }
        }
    }

    /// Without the marks "±5 m" reads "m 5±" after an Arabic word. Every mark that is opened must be closed,
    /// or the rest of the line is turned around as well.
    func testValuesKeepTheirOrderInArabicAndUrdu() throws {
        for language in [AppLanguage.arabic, .urdu] {
            var marked = 0
            for (key, text) in try table(language) {
                let opened = text.unicodeScalars.filter { $0 == "\u{2066}" || $0 == "\u{2068}" }.count
                XCTAssertEqual(opened, text.unicodeScalars.filter { $0 == "\u{2069}" }.count, "\(language): \(key)")
                marked += opened == 0 ? 0 : 1
            }
            XCTAssertGreaterThan(marked, 300, "\(language)")
        }
        XCTAssertEqual(ScreenText.value("±5 m", language: .arabic), "\u{2066}±5 m\u{2069}")
        XCTAssertEqual(ScreenText.value("±5 m", language: .german), "±5 m")
    }

    /// The first letter decides on which side a text starts, so a Latin word there needs a mark in front.
    func testArabicAndUrduTextsStartOnTheRight() {
        XCTAssertEqual(ScreenText.string(verbatim: "DNS & proxy", language: .arabic), "\u{200F}DNS والوكيل")
        XCTAssertEqual(ScreenText.directed("Wi-Fi", language: .arabic), "Wi-Fi")
        XCTAssertEqual(ScreenText.directed("موقع GPS", language: .arabic), "موقع GPS")
        XCTAssertEqual(ScreenText.directed("\u{2066}iOS 26\u{2069} مطلوب", language: .arabic), "\u{2066}iOS 26\u{2069} مطلوب")
        XCTAssertEqual(ScreenText.directed("\u{200E}en0 = شبكة", language: .arabic), "\u{200E}en0 = شبكة")
        XCTAssertEqual(Translations.get("sensor.gps", language: .urdu), "\u{200F}GPS مقام")
        XCTAssertEqual(ScreenText.string(verbatim: "DNS & proxy", language: .german), "DNS & Proxy")
    }

    /// These lists were built once and then kept the language of the first look.
    func testListsAreNotFrozenInOneLanguage() {
        XCTAssertEqual(GPSActivity.run.name, "Run")
        XCTAssertEqual(SOSensors.all.first?.variants.last, GPSActivity.boat.name.uppercased())
        XCTAssertFalse(ToolboxItem.all.isEmpty || AIPipelineCase.all.isEmpty || ARDisplayRegistry.all.isEmpty)
    }
}
