import XCTest
@testable import iPhoneSensors

@MainActor
final class AIModelCatalogTests: XCTestCase {
    private func v(_ name: String, _ lang: String, _ q: String = "Default", personal: Bool = false) -> TextToSpeechEngine.Voice {
        .init(id: "\(name).\(lang)", name: name, language: lang, quality: q, isPersonal: personal, isNovelty: false)
    }

    func testGroupByLanguagePreferredFirstAndQualitySorted() {
        let voices = [v("Anna", "de-DE"), v("Zoe", "en-US", "Premium"), v("Fred", "en-US"), v("Daniel", "en-GB", "Enhanced"), v("Mei", "zh-CN")]
        let g = AIVoiceCatalog.groupByLanguage(voices, preferred: ["zh", "en"])
        XCTAssertEqual(g.map(\.languageCode), ["zh", "en", "de"])
        XCTAssertEqual(g[1].voices.map(\.name), ["Zoe", "Daniel", "Fred"])   // premium, enhanced, default
        XCTAssertEqual(g[1].regions, ["en-GB", "en-US"])
    }

    func testMultiLanguageVoices() {
        let voices = [v("Ava", "en-US"), v("Ava", "fr-FR"), v("Solo", "en-US"), v("Twin", "en-US"), v("Twin", "en-GB")]
        let m = AIVoiceCatalog.multiLanguageVoices(voices)
        XCTAssertEqual(m.map(\.name), ["Ava"])            // Twin is the same base language → not multi-language
        XCTAssertEqual(m[0].languages, ["en-US", "fr-FR"])
    }

    func testFilter() {
        let voices = [v("Zoe", "en-US", "Premium"), v("Fred", "en-US"), v("Me", "en-US", "Enhanced", personal: true)]
        XCTAssertEqual(AIVoiceCatalog.filter(voices, query: "", minQuality: 1, personalOnly: false).count, 2)
        XCTAssertEqual(AIVoiceCatalog.filter(voices, query: "", minQuality: 0, personalOnly: true).map(\.name), ["Me"])
        XCTAssertEqual(AIVoiceCatalog.filter(voices, query: "fre", minQuality: 0, personalOnly: false).map(\.name), ["Fred"])
        XCTAssertEqual(AIVoiceCatalog.baseLanguage("pt_BR"), "pt")
    }

    func testPartitionAndKindOrder() {
        let items = [
            AIModelItem(id: "1", kind: .voice, title: "a", detail: "", state: .ready),
            AIModelItem(id: "2", kind: .speech, title: "b", detail: "", state: .needsDownload),
            AIModelItem(id: "3", kind: .speech, title: "c", detail: "", state: .ready),
        ]
        let p = AIModelCatalog.partition(items)
        XCTAssertEqual(p[.ready]?.count, 2)
        XCTAssertEqual(p[.needsDownload]?.count, 1)
        XCTAssertEqual(AIModelCatalog.byKind(p[.ready] ?? []).map(\.0), [.speech, .voice])
    }

    func testVoiceItemsAggregatePerLanguageAndFlagPersonal() throws {
        let items = AIModelCatalog.voiceItems([v("A", "en-US", "Premium"), v("B", "en-GB"), v("Me", "en-US", personal: true)])
        XCTAssertEqual(items.filter { $0.state == .ready }.count, 1)
        XCTAssertTrue(try XCTUnwrap(items.first { $0.state == .ready }).detail.contains("3 voices"))
        XCTAssertEqual(items.filter { $0.state == .custom }.count, 1)
    }
}
