import XCTest
@testable import iPhoneSensors

final class SoundTimelineTests: XCTestCase {
    private func chunk(_ start: Double, _ label: String, _ conf: Double, dur: Double = 1.5) -> SoundChunk {
        SoundChunk(start: start, duration: dur, scores: [.init(label: label, confidence: conf), .init(label: "other", confidence: 0.1)])
    }

    // 1.5 s windows, 50 % overlap → hop 0.75 s
    private var sample: [SoundChunk] {
        [chunk(0, "speech", 0.9), chunk(0.75, "speech", 0.8), chunk(1.5, "dog_bark", 0.7),
         chunk(2.25, "dog_bark", 0.3), chunk(3.0, "speech", 0.6), chunk(3.75, "speech", 0.95)]
    }

    func testSegmentsMergeConsecutiveSameLabel() {
        let s = SoundTimeline.segments(sample, threshold: 0.5)
        XCTAssertEqual(s.map(\.label), ["speech", "dog_bark", "speech"])
        XCTAssertEqual(s[0].start, 0); XCTAssertEqual(s[0].end, 2.25, accuracy: 1e-9)
        XCTAssertEqual(s[0].chunkCount, 2)
        XCTAssertEqual(s[0].meanConfidence, 0.85, accuracy: 1e-9)
        XCTAssertEqual(s[2].peakConfidence, 0.95, accuracy: 1e-9)
    }

    func testThresholdSplitsAndDropsWeakChunks() {
        let s = SoundTimeline.segments(sample, threshold: 0.85)
        XCTAssertEqual(s.map(\.label), ["speech", "speech"])   // 0.9 then 0.95, separated by weak windows
        XCTAssertTrue(SoundTimeline.segments(sample, threshold: 0.99).isEmpty)
    }

    func testSummaryCountsHopTimeNotOverlappingWindows() {
        XCTAssertEqual(SoundTimeline.hopSeconds(sample), 0.75, accuracy: 1e-9)
        let sum = SoundTimeline.summary(sample, threshold: 0.5)
        XCTAssertEqual(sum.first?.label, "speech")
        XCTAssertEqual(sum.first?.seconds ?? 0, 4 * 0.75, accuracy: 1e-9)
        XCTAssertEqual(sum.first?.peak ?? 0, 0.95, accuracy: 1e-9)
        XCTAssertEqual(sum.last?.label, "dog_bark")
        XCTAssertEqual(sum.last?.chunkCount, 1)
    }

    func testEmptyAndSingle() {
        XCTAssertTrue(SoundTimeline.segments([], threshold: 0.5).isEmpty)
        XCTAssertEqual(SoundTimeline.hopSeconds([chunk(0, "a", 1)]), 1.5)
        XCTAssertEqual(SoundTimeline.hopSeconds([]), 0)
    }

    func testClockAndCSV() {
        XCTAssertEqual(SoundTimeline.clock(75.34), "1:15.3")
        XCTAssertEqual(SoundTimeline.clock(-1), "0:00.0")
        XCTAssertEqual(SoundTimeline.pretty("dog_bark"), "Dog Bark")
        let csv = SoundTimeline.csv([chunk(0, "speech", 0.9)], source: "a,b.wav")
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], "source,start_s,end_s,rank,label,confidence")
        XCTAssertEqual(lines[1], "\"a,b.wav\",0.000,1.500,1,speech,0.9000")
    }
}
