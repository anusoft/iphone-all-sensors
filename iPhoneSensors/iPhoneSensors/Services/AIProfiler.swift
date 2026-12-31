// Lightweight run profiler for the on-device AI tools.
//
// MEASURED: wall time (monotonic), process CPU time (getrusage), RAM footprint
// (task_vm_info.phys_footprint, sampled while the work runs), thermal state.
// ESTIMATED: GPU / Neural Engine. iOS does not expose per-process GPU or ANE load
// to apps, so we only report which compute units the task is configured for.
// We never show an invented utilisation percentage.
//
// Records are kept in memory for this session only (no logging, no export).

import Foundation
import SwiftUI
import Darwin

// MARK: - Compute hint (estimated)

struct AIComputeHint: OptionSet, Hashable {
    let rawValue: Int
    static let cpu = AIComputeHint(rawValue: 1)
    static let gpu = AIComputeHint(rawValue: 2)
    static let ane = AIComputeHint(rawValue: 4)

    static let cpuOnly: AIComputeHint = [.cpu]
    /// Core ML / Vision / SoundAnalysis: the system scheduler picks CPU, GPU or ANE per op.
    static let neural: AIComputeHint = [.cpu, .gpu, .ane]

    var label: String {
        if isEmpty { return "n/a" }
        var parts: [String] = []
        if contains(.cpu) { parts.append("CPU") }
        if contains(.gpu) { parts.append("GPU") }
        if contains(.ane) { parts.append("Neural Engine") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Intensity

enum AIIntensity: String, Comparable {
    case light = "Light", moderate = "Moderate", heavy = "Heavy"

    private var order: Int { self == .light ? 0 : (self == .moderate ? 1 : 2) }
    static func < (a: AIIntensity, b: AIIntensity) -> Bool { a.order < b.order }

    var color: Color {
        switch self {
        case .light: return .green
        case .moderate: return .yellow
        case .heavy: return .orange
        }
    }

    /// Fixed, documented thresholds (see docs/superpowers/specs/2026-12-11-ai-profiler-design.md).
    ///   heavy    avg cores ≥ 1.5, or RAM growth ≥ 200 MB, or (≥ 5 s and ≥ 0.5 cores)
    ///   moderate avg cores ≥ 0.5, or RAM growth ≥ 50 MB, or wall ≥ 1.5 s
    static func rate(wallSeconds: Double, avgCores: Double, peakGrowthBytes: Int64) -> AIIntensity {
        let mb = Double(max(peakGrowthBytes, 0)) / 1_048_576
        if avgCores >= 1.5 || mb >= 200 || (wallSeconds >= 5 && avgCores >= 0.5) { return .heavy }
        if avgCores >= 0.5 || mb >= 50 || wallSeconds >= 1.5 { return .moderate }
        return .light
    }
}

// MARK: - Record

struct AIProfileRecord: Identifiable, Equatable {
    let id = UUID()
    let tool: String          // AITool raw value, e.g. "vision"
    let task: String          // human label, e.g. "Faces · landmarks · quality"
    let startedAt: Date
    let wallSeconds: Double
    let cpuSeconds: Double
    let ramBefore: Int64
    let ramPeak: Int64
    let ramAfter: Int64
    let thermalBefore: ProcessInfo.ThermalState
    let thermalAfter: ProcessInfo.ThermalState
    let compute: AIComputeHint
    let computeNote: String?
    let failed: Bool

    /// Average cores busy over the run (CPU time ÷ wall time). Can exceed 1 on multi-core work.
    var avgCores: Double { wallSeconds > 0 ? cpuSeconds / wallSeconds : 0 }
    var peakGrowth: Int64 { ramPeak - ramBefore }
    var ramDelta: Int64 { ramAfter - ramBefore }
    var intensity: AIIntensity {
        AIIntensity.rate(wallSeconds: wallSeconds, avgCores: avgCores, peakGrowthBytes: peakGrowth)
    }

    var summary: String {
        L("\(AIFormat.duration(wallSeconds)) · CPU \(AIFormat.percent(avgCores)) · RAM \(AIFormat.signedBytes(peakGrowth)) peak")
    }
}

enum AIFormat {
    static func duration(_ s: Double) -> String {
        if s < 1 { return String(format: "%.0f ms", s * 1000) }
        if s < 60 { return String(format: "%.2f s", s) }
        return String(format: "%dm %02ds", Int(s) / 60, Int(s) % 60)
    }
    /// `avgCores` 0.62 → "62%" (per-core, so 1.8 cores → "180%").
    static func percent(_ cores: Double) -> String { String(format: "%.0f%%", cores * 100) }
    static func bytes(_ b: Int64) -> String {
        abs(b) < 1000 ? "\(b) B" : b.formatted(.byteCount(style: .memory))
    }
    static func signedBytes(_ b: Int64) -> String {
        (b >= 0 ? "+" : "−") + bytes(abs(b))
    }
    static func thermal(_ t: ProcessInfo.ThermalState) -> String {
        switch t {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

// MARK: - Mach readings

enum AIMachProbe {
    /// Resident footprint the OS charges to this app (what jetsam uses).
    static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    /// User + system CPU seconds for the whole process, including exited threads.
    static func cpuSeconds() -> Double {
        var u = rusage()
        guard getrusage(RUSAGE_SELF, &u) == 0 else { return 0 }
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(u.ru_utime) + s(u.ru_stime)
    }
}

// MARK: - Running measurement

/// One in-flight measurement. `finish()` stops the sampler and builds the record.
final class AIProfileRun: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: Int64
    private let ramBefore: Int64
    private let cpuBefore: Double
    private let t0: UInt64
    private let thermalBefore = ProcessInfo.processInfo.thermalState
    private let startedAt = Date()
    /// On its own high-priority queue: heavy work can keep every core busy, and a
    /// background task then misses the samples taken while memory is at its peak.
    private let sampler = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "ai.profiler.memory", qos: .userInteractive))
    let tool: String, task: String, compute: AIComputeHint, note: String?

    init(tool: String, task: String, compute: AIComputeHint, note: String?) {
        self.tool = tool; self.task = task; self.compute = compute; self.note = note
        ramBefore = AIMachProbe.footprint()
        peak = ramBefore
        cpuBefore = AIMachProbe.cpuSeconds()
        t0 = DispatchTime.now().uptimeNanoseconds
        sampler.schedule(deadline: .now() + 0.05, repeating: 0.1, leeway: .milliseconds(10))
        sampler.setEventHandler { [weak self] in self?.sample() }
        sampler.resume()
    }

    deinit { sampler.cancel() }

    private func sample() {
        let f = AIMachProbe.footprint()
        lock.lock(); if f > peak { peak = f }; lock.unlock()
    }

    func finish(failed: Bool = false) -> AIProfileRecord {
        sampler.cancel()
        sample()
        let wall = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
        let cpu = max(AIMachProbe.cpuSeconds() - cpuBefore, 0)
        let after = AIMachProbe.footprint()
        lock.lock(); let p = max(peak, after); lock.unlock()
        return AIProfileRecord(tool: tool, task: task, startedAt: startedAt, wallSeconds: wall, cpuSeconds: cpu,
                               ramBefore: ramBefore, ramPeak: p, ramAfter: after,
                               thermalBefore: thermalBefore, thermalAfter: ProcessInfo.processInfo.thermalState,
                               compute: compute, computeNote: note, failed: failed)
    }
}

// MARK: - Profiler (session history)

@MainActor
final class AIProfiler: ObservableObject {
    static let shared = AIProfiler()
    static let maxRecords = 300

    @Published private(set) var records: [AIProfileRecord] = []

    /// Profile an async unit of work. Errors are rethrown; the run is still recorded (failed).
    func measure<T>(tool: String, task: String, compute: AIComputeHint = .neural, note: String? = nil,
                    _ work: () async throws -> T) async rethrows -> T {
        let run = AIProfileRun(tool: tool, task: task, compute: compute, note: note)
        do {
            let value = try await work()
            add(run.finish())
            return value
        } catch {
            add(run.finish(failed: true))
            throw error
        }
    }

    /// For sessions that start and stop (live STT, sound listening, LLM turns, TTS playback).
    func begin(tool: String, task: String, compute: AIComputeHint = .neural, note: String? = nil) -> AIProfileRun {
        AIProfileRun(tool: tool, task: task, compute: compute, note: note)
    }

    func end(_ run: AIProfileRun, failed: Bool = false) {
        add(run.finish(failed: failed))
    }

    func clear() { records.removeAll() }

    func latest(tool: String, task: String? = nil) -> AIProfileRecord? {
        records.last { $0.tool == tool && (task == nil || $0.task == task) }
    }

    private func add(_ r: AIProfileRecord) {
        records.append(r)
        if records.count > Self.maxRecords { records.removeFirst(records.count - Self.maxRecords) }
    }

    // MARK: Summary

    struct ToolSummary: Identifiable {
        let id: String
        let runs: Int
        let minSeconds: Double, avgSeconds: Double, maxSeconds: Double
        let worstIntensity: AIIntensity
    }

    static func summarize(_ records: [AIProfileRecord]) -> [ToolSummary] {
        Dictionary(grouping: records, by: { $0.tool }).map { key, rs in
            let w = rs.map(\.wallSeconds)
            return ToolSummary(id: key, runs: rs.count, minSeconds: w.min() ?? 0,
                               avgSeconds: w.reduce(0, +) / Double(w.count), maxSeconds: w.max() ?? 0,
                               worstIntensity: rs.map(\.intensity).max() ?? .light)
        }.sorted { $0.id < $1.id }
    }
}
