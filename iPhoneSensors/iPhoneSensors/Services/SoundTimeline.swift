// Pure data model for sound-classification history: one chunk per analysis window,
// merged into timeline segments, summarised per label, exportable as CSV.

import Foundation

struct SoundChunk: Identifiable, Equatable {
    struct Score: Equatable { let label: String; let confidence: Double }
    let id = UUID()
    /// Seconds from the start of the session / file.
    let start: Double
    let duration: Double
    /// Highest-confidence first (top 5).
    let scores: [Score]
    var end: Double { start + duration }
    var top: Score? { scores.first }
}

struct SoundSegment: Identifiable, Equatable {
    var id: String { "\(label)@\(start)" }
    let label: String
    let start: Double
    let end: Double
    let meanConfidence: Double
    let peakConfidence: Double
    let chunkCount: Int
    var length: Double { end - start }
}

struct SoundLabelSummary: Identifiable, Equatable {
    var id: String { label }
    let label: String
    /// Seconds during which this label was the top result above the threshold.
    let seconds: Double
    let peak: Double
    let firstSeen: Double
    let lastSeen: Double
    let chunkCount: Int
}

enum SoundTimeline {
    static func pretty(_ id: String) -> String { id.replacingOccurrences(of: "_", with: " ").capitalized }

    /// Consecutive chunks with the same top label (≥ threshold) merge into one segment.
    /// Gaps (below threshold, or a time jump bigger than one window) end the segment.
    static func segments(_ chunks: [SoundChunk], threshold: Double) -> [SoundSegment] {
        var out: [SoundSegment] = []
        var cur: (label: String, start: Double, end: Double, sum: Double, peak: Double, n: Int)?
        func flush() {
            if let c = cur {
                out.append(SoundSegment(label: c.label, start: c.start, end: c.end, meanConfidence: c.sum / Double(c.n),
                                        peakConfidence: c.peak, chunkCount: c.n))
            }
            cur = nil
        }
        for ch in chunks.sorted(by: { $0.start < $1.start }) {
            guard let top = ch.top, top.confidence >= threshold else { flush(); continue }
            if var c = cur, c.label == top.label, ch.start <= c.end + ch.duration {
                c.end = max(c.end, ch.end); c.sum += top.confidence; c.peak = max(c.peak, top.confidence); c.n += 1
                cur = c
            } else {
                flush()
                cur = (top.label, ch.start, ch.end, top.confidence, top.confidence, 1)
            }
        }
        flush()
        return out
    }

    /// Per-label time share. Windows overlap (50 %), so time is counted per *hop*, not per window:
    /// each chunk contributes `hop` seconds where hop = median distance between chunk starts (or duration).
    static func summary(_ chunks: [SoundChunk], threshold: Double) -> [SoundLabelSummary] {
        let hop = hopSeconds(chunks)
        var acc: [String: (sec: Double, peak: Double, first: Double, last: Double, n: Int)] = [:]
        for ch in chunks {
            guard let t = ch.top, t.confidence >= threshold else { continue }
            var a = acc[t.label] ?? (0, 0, ch.start, ch.start, 0)
            a.sec += hop; a.peak = max(a.peak, t.confidence); a.first = min(a.first, ch.start)
            a.last = max(a.last, ch.end); a.n += 1
            acc[t.label] = a
        }
        return acc.map { SoundLabelSummary(label: $0.key, seconds: $0.value.sec, peak: $0.value.peak,
                                           firstSeen: $0.value.first, lastSeen: $0.value.last, chunkCount: $0.value.n) }
            .sorted { ($0.seconds, $0.peak) > ($1.seconds, $1.peak) }
    }

    static func hopSeconds(_ chunks: [SoundChunk]) -> Double {
        let starts = chunks.map(\.start).sorted()
        guard starts.count > 1 else { return chunks.first?.duration ?? 0 }
        let diffs = zip(starts.dropFirst(), starts).map { $0 - $1 }.filter { $0 > 0.0001 }.sorted()
        guard !diffs.isEmpty else { return chunks.first?.duration ?? 0 }
        return diffs[diffs.count / 2]
    }

    static func clock(_ s: Double) -> String {
        let t = max(0, Int(s.rounded(.down)))
        let tenth = Int((s - Double(t)) * 10)
        return String(format: "%d:%02d.%d", t / 60, t % 60, max(0, min(9, tenth)))
    }

    /// One row per chunk × top-5 label.
    static func csv(_ chunks: [SoundChunk], source: String) -> String {
        var rows = ["source,start_s,end_s,rank,label,confidence"]
        let src = source.contains(",") ? "\"\(source)\"" : source
        for ch in chunks {
            for (i, s) in ch.scores.enumerated() {
                rows.append("\(src),\(String(format: "%.3f", ch.start)),\(String(format: "%.3f", ch.end)),\(i + 1),\(s.label),\(String(format: "%.4f", s.confidence))")
            }
        }
        return rows.joined(separator: "\n")
    }
}
