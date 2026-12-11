import XCTest
@testable import iPhoneSensors

@MainActor
final class AIProfilerTests: XCTestCase {
    func testIntensityThresholds() {
        XCTAssertEqual(AIIntensity.rate(wallSeconds: 0.2, avgCores: 0.1, peakGrowthBytes: 1_000_000), .light)
        XCTAssertEqual(AIIntensity.rate(wallSeconds: 2, avgCores: 0.1, peakGrowthBytes: 0), .moderate)
        XCTAssertEqual(AIIntensity.rate(wallSeconds: 0.5, avgCores: 0.6, peakGrowthBytes: 0), .moderate)
        XCTAssertEqual(AIIntensity.rate(wallSeconds: 0.5, avgCores: 0.1, peakGrowthBytes: 60 << 20), .moderate)
        XCTAssertEqual(AIIntensity.rate(wallSeconds: 0.5, avgCores: 1.6, peakGrowthBytes: 0), .heavy)
        XCTAssertEqual(AIIntensity.rate(wallSeconds: 0.5, avgCores: 0.1, peakGrowthBytes: 250 << 20), .heavy)
        XCTAssertEqual(AIIntensity.rate(wallSeconds: 6, avgCores: 0.6, peakGrowthBytes: 0), .heavy)
    }

    func testComputeHintLabels() {
        XCTAssertEqual(AIComputeHint.cpuOnly.label, "CPU")
        XCTAssertEqual(AIComputeHint.neural.label, "CPU · GPU · Neural Engine")
        XCTAssertEqual(AIComputeHint([]).label, "n/a")
    }

    func testFormatting() {
        XCTAssertEqual(AIFormat.duration(0.25), "250 ms")
        XCTAssertEqual(AIFormat.duration(1.5), "1.50 s")
        XCTAssertEqual(AIFormat.duration(125), "2m 05s")
        XCTAssertEqual(AIFormat.percent(0.62), "62%")
    }

    func testMachProbeSane() {
        XCTAssertGreaterThan(AIMachProbe.footprint(), 1_000_000)
        XCTAssertGreaterThan(AIMachProbe.cpuSeconds(), 0)
    }

    func testMeasureRecordsWallCPUAndRAM() async throws {
        let p = AIProfiler()
        let out: Int = await p.measure(tool: "vision", task: "spin") {
            var x = 0
            let end = Date().addingTimeInterval(0.25)
            var ballast = [UInt8](repeating: 1, count: 40 << 20)
            while Date() < end { x &+= 1; ballast[x % ballast.count] &+= 1 }
            try? await Task.sleep(nanoseconds: 150_000_000)
            return Int(ballast[0]) + 1
        }
        XCTAssertGreaterThan(out, 0)
        let r = try XCTUnwrap(p.latest(tool: "vision"))
        XCTAssertGreaterThan(r.wallSeconds, 0.35)
        XCTAssertGreaterThan(r.cpuSeconds, 0.1)
        XCTAssertGreaterThan(r.peakGrowth, 10 << 20)
        XCTAssertFalse(r.failed)
    }

    func testMeasureRecordsFailureAndRethrows() async {
        struct Boom: Error {}
        let p = AIProfiler()
        do { try await p.measure(tool: "ocr", task: "x") { throw Boom() } ; XCTFail("should throw") } catch {}
        XCTAssertEqual(p.records.count, 1)
        XCTAssertTrue(p.records[0].failed)
    }

    func testSummaryAndCap() async {
        let p = AIProfiler()
        for _ in 0..<3 { _ = await p.measure(tool: "stt", task: "a") { 1 } }
        _ = await p.measure(tool: "tts", task: "b") { 1 }
        let s = AIProfiler.summarize(p.records)
        XCTAssertEqual(s.map(\.id), ["stt", "tts"])
        XCTAssertEqual(s[0].runs, 3)
        p.clear()
        XCTAssertTrue(p.records.isEmpty)
    }
}
