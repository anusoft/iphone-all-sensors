import XCTest
@testable import iPhoneSensors

@MainActor
final class AIPipelinesTests: XCTestCase {
    // MARK: Voice pick

    private typealias C = PipelineVoicePick.Candidate

    func testVoicePickPrefersExactRegionThenQuality() {
        let v = [C(id: "en-GB-hi", language: "en-GB", quality: 2),
                 C(id: "en-US-lo", language: "en-US", quality: 0),
                 C(id: "en-US-hi", language: "en-US", quality: 1)]
        XCTAssertEqual(PipelineVoicePick.pick(v, language: "en-US", userRegion: nil), "en-US-hi")
    }

    func testVoicePickBaseLanguageUsesQualityAndUserRegion() {
        let v = [C(id: "a", language: "en-AU", quality: 1),
                 C(id: "b", language: "en-GB", quality: 1),
                 C(id: "c", language: "en-US", quality: 0)]
        XCTAssertEqual(PipelineVoicePick.pick(v, language: "en", userRegion: "GB"), "b")
    }

    func testVoicePickSkipsNoveltyAndOtherLanguages() {
        let v = [C(id: "nov", language: "en-US", quality: 2, novelty: true),
                 C(id: "th", language: "th-TH", quality: 2),
                 C(id: "ok", language: "en-US", quality: 0)]
        XCTAssertEqual(PipelineVoicePick.pick(v, language: "en_US", userRegion: nil), "ok")
        XCTAssertNil(PipelineVoicePick.pick(v, language: "ja", userRegion: nil))
    }

    // MARK: OCR ordering / paragraphs

    private func line(_ t: String, x: CGFloat, y: CGFloat, h: CGFloat = 0.04) -> OCRLine {
        OCRLine(text: t, confidence: 1, box: CGRect(x: x, y: y, width: 0.3, height: h))
    }

    func testReadingOrderTopToBottomLeftToRight() {
        let lines = [line("bottom", x: 0.1, y: 0.1), line("right", x: 0.6, y: 0.8), line("left", x: 0.1, y: 0.805)]
        XCTAssertEqual(PipelineOCR.readingOrder(lines).map(\.text), ["left", "right", "bottom"])
    }

    func testParagraphsSplitOnLargeGap() {
        let lines = [line("Hello", x: 0.1, y: 0.90), line("world", x: 0.1, y: 0.85),
                     line("New para", x: 0.1, y: 0.50)]
        XCTAssertEqual(PipelineOCR.paragraphs(lines), ["Hello world", "New para"])
    }

    func testParagraphsEmpty() {
        XCTAssertEqual(PipelineOCR.paragraphs([]), [])
    }

    // MARK: Languages

    func testSameBase() {
        XCTAssertTrue(PipelineLang.sameBase(.init(identifier: "en-US"), .init(identifier: "en-GB")))
        XCTAssertFalse(PipelineLang.sameBase(.init(identifier: "en"), .init(identifier: "th")))
        XCTAssertFalse(PipelineLang.sameBase(.init(identifier: "zh-Hans"), .init(identifier: "zh-Hant")))
    }

    func testDetect() {
        XCTAssertEqual(PipelineLang.detect("The quick brown fox jumps over the lazy dog every morning.")?.languageCode?.identifier, "en")
        XCTAssertNil(PipelineLang.detect(""))
    }

    // MARK: Echo guard

    func testEchoGuard() {
        let now = Date()
        XCTAssertTrue(PipelineEcho.suppress(isSpeaking: true, lastEnded: nil, now: now, guardSeconds: 0.6))
        XCTAssertTrue(PipelineEcho.suppress(isSpeaking: false, lastEnded: now.addingTimeInterval(-0.3), now: now, guardSeconds: 0.6))
        XCTAssertFalse(PipelineEcho.suppress(isSpeaking: false, lastEnded: now.addingTimeInterval(-1), now: now, guardSeconds: 0.6))
        XCTAssertFalse(PipelineEcho.suppress(isSpeaking: false, lastEnded: nil, now: now, guardSeconds: 0.6))
    }

    // MARK: Stage runner

    func testRunRecordsStagesAndStopsOnError() async {
        let run = PipelineRun()
        await run.run {
            let n = try await run.step("one", icon: "1.circle", detail: { "\($0)" }) { 42 }
            XCTAssertEqual(n, 42)
            run.skip("two", icon: "2.circle", reason: "not needed")
            try await run.step("three", icon: "3.circle") { () async throws -> Int in throw PipelineError.sameLanguage }
            XCTFail("should not reach")
        }
        XCTAssertFalse(run.isRunning)
        XCTAssertEqual(run.stages.map(\.name), ["one", "two", "three"])
        XCTAssertEqual(run.stages[0].state, .done)
        XCTAssertEqual(run.stages[0].detail, "42")
        XCTAssertEqual(run.stages[1].state, .skipped("not needed"))
        if case .failed = run.stages[2].state {} else { XCTFail("stage three should fail") }
        XCTAssertEqual(run.error as? PipelineError, .sameLanguage)
        XCTAssertNil(run.packMissing)
    }

    func testPackMissingSurfaced() async {
        let run = PipelineRun()
        await run.run { throw PipelineError.packMissing(from: "English", to: "Thai") }
        XCTAssertEqual(run.packMissing?.to, "Thai")
    }

    // MARK: LLM helpers / templates

    func testClip() {
        XCTAssertEqual(PipelineLLM.clip("abc").1, false)
        let long = String(repeating: "x", count: PipelineLLM.maxInputChars + 10)
        let (c, clipped) = PipelineLLM.clip(long)
        XCTAssertTrue(clipped)
        XCTAssertEqual(c.count, PipelineLLM.maxInputChars)
        XCTAssertEqual(PipelineLLM.answerLanguageClause(nil), "")
        XCTAssertTrue(PipelineLLM.answerLanguageClause(.init(identifier: "th")).contains("Thai"))
    }

    func testCatalogHasUniqueIDs() {
        let ids = AIPipelineCase.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    @available(iOS 26, *)
    func testDescribeTemplate() {
        XCTAssertEqual(PhotoDescribeView.template(labels: [], text: ""), "I couldn't recognise the scene.")
        XCTAssertTrue(PhotoDescribeView.template(labels: ["cat", "sofa"], text: "Hi").contains("cat, sofa"))
    }
}
