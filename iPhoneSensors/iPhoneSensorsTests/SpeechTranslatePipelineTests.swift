import XCTest
@testable import iPhoneSensors

@MainActor
final class SpeechTranslatePipelineTests: XCTestCase {
    func testTimeoutFiresEvenWhenWorkIgnoresCancellation() async {
        let t0 = Date()
        do {
            _ = try await AITimeout.run(seconds: 0.3) { () -> Int in
                // Deliberately ignores cancellation (blocking sleep) — like a hung framework call.
                Thread.sleep(forTimeInterval: 2)
                return 1
            }
            XCTFail("should have timed out")
        } catch is AITimeout.TimedOut {
            XCTAssertLessThan(Date().timeIntervalSince(t0), 1.0)
        } catch { XCTFail("wrong error \(error)") }
    }

    func testTimeoutPassesResultAndErrors() async throws {
        let v = try await AITimeout.run(seconds: 2) { 42 }
        XCTAssertEqual(v, 42)
        struct E: Error {}
        do { _ = try await AITimeout.run(seconds: 2) { () -> Int in throw E() }; XCTFail() } catch is E {} catch { XCTFail("\(error)") }
    }

    func testTimeoutCallbackRuns() async {
        let hit = NetOnce()
        _ = try? await AITimeout.run(seconds: 0.1, onTimeout: { _ = hit.claim() }) { () -> Int in Thread.sleep(forTimeInterval: 0.6); return 0 }
        XCTAssertFalse(hit.claim(), "onTimeout should have claimed the latch")
    }

    func testWER() {
        XCTAssertEqual(PipelineScore.wer(reference: "Where is the station?", hypothesis: "where is the station"), 0, accuracy: 1e-9)
        XCTAssertEqual(PipelineScore.wer(reference: "a b c d", hypothesis: "a x c d"), 0.25, accuracy: 1e-9)
        XCTAssertEqual(PipelineScore.wer(reference: "a b", hypothesis: ""), 1, accuracy: 1e-9)
        XCTAssertEqual(PipelineScore.wer(reference: "", hypothesis: ""), 0)
        XCTAssertEqual(PipelineScore.wer(reference: "Café, s'il vous plaît", hypothesis: "cafe s il vous plait"), 0, accuracy: 1e-9)
        // unspaced scripts compare per character
        XCTAssertEqual(PipelineScore.wer(reference: "最寄りの駅", hypothesis: "最寄りの駅"), 0, accuracy: 1e-9)
        XCTAssertGreaterThan(PipelineScore.wer(reference: "最寄りの駅", hypothesis: "最寄りの町"), 0)
        XCTAssertEqual(PipelineScore.grade(0.05), "excellent"); XCTAssertEqual(PipelineScore.grade(0.6), "poor")
        XCTAssertTrue(PipelineScore.sample(for: "th").contains("สถานี"))
        XCTAssertTrue(PipelineScore.sample(for: "xx").hasPrefix("Where is"))
    }

    func testStats() {
        var a = PipelineSegment(index: 1, source: "x", asrAt: Date()); a.state = .done; a.translateMs = 100; a.endToEndMs = 150
        var b = PipelineSegment(index: 2, source: "y", asrAt: Date()); b.state = .failed("t"); b.timedOut = true
        var c = PipelineSegment(index: 3, source: "z", asrAt: Date()); c.state = .done; c.translateMs = 300; c.endToEndMs = 450
        let s = PipelineStats.compute([a, b, c])
        XCTAssertEqual(s.segments, 3); XCTAssertEqual(s.done, 2); XCTAssertEqual(s.failed, 1); XCTAssertEqual(s.timeouts, 1)
        XCTAssertEqual(s.avgTranslateMs, 200); XCTAssertEqual(s.maxTranslateMs, 300); XCTAssertEqual(s.avgEndToEndMs, 300)
    }

    func testEnqueueIgnoresBlankAndNumbersSegments() {
        let e = SpeechTranslateEngine()
        e.enqueue("   "); XCTAssertTrue(e.segments.isEmpty)
        e.enqueue("hello"); e.enqueue("world")
        XCTAssertEqual(e.segments.map(\.index), [1, 2])
        e.reset()
        XCTAssertTrue(e.segments.isEmpty)
    }
}
