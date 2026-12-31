import SwiftUI

// MARK: - Inline badge

/// Compact capsule for one profiled run; tap to expand every measured field.
struct AIProfileBadge: View {
    let record: AIProfileRecord
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stopwatch")
                    Text(record.summary).fixedSize(horizontal: false, vertical: true)
                    Text(record.failed ? L("Failed") : LS(record.intensity.rawValue))
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((record.failed ? Color.red : record.intensity.color).opacity(0.25), in: Capsule())
                        .foregroundStyle(record.failed ? .red : record.intensity.color)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .font(TB.mono(11))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Profile: \(record.summary), \(LS(record.intensity.rawValue))"))
            if expanded { AIProfileDetail(record: record) }
        }
    }
}

struct AIProfileDetail: View {
    let record: AIProfileRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TBRow(label: L("Wall time"), value: AIFormat.duration(record.wallSeconds))
            TBRow(label: L("CPU time"), value: LF("%.3f s  (avg %.2f cores)", record.cpuSeconds, record.avgCores))
            TBRow(label: L("RAM before → after"), value: "\(AIFormat.bytes(record.ramBefore)) → \(AIFormat.bytes(record.ramAfter))")
            TBRow(label: L("RAM peak growth"), value: AIFormat.signedBytes(record.peakGrowth))
            TBRow(label: L("Thermal"), value: "\(AIFormat.thermal(record.thermalBefore)) → \(AIFormat.thermal(record.thermalAfter))")
            TBRow(label: L("Compute (estimated)"), value: record.compute.label)
            TBRow(label: L("GPU / Neural Engine load"), value: L("n/a — not exposed by iOS"))
            if let n = record.computeNote {
                Text(LS(n)).font(.caption2).foregroundStyle(TB.dim)
            }
            Text(L("CPU, RAM and time are measured for the whole app process during the run. Compute units are what the system may use, not a measured load."))
                .font(.caption2).foregroundStyle(TB.dim)
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Shows the most recent run for a tool (optionally a specific task) and updates live.
struct AILatestProfile: View {
    let tool: String
    var task: String? = nil
    @ObservedObject private var profiler = AIProfiler.shared

    var body: some View {
        if let r = profiler.latest(tool: tool, task: task) {
            AIProfileBadge(record: r).id(r.id)
        }
    }
}

// MARK: - Profiler page

struct AIProfilerView: View {
    @ObservedObject private var profiler = AIProfiler.shared

    var body: some View {
        TBPage(title: L("AI Profiler"), api: "getrusage · task_info(TASK_VM_INFO) · ProcessInfo.thermalState") {
            TBLimitNote(text: L("Time, CPU and RAM are measured for this app while each AI task runs. GPU / Neural Engine load is not available to apps, so those are shown as the units a task may use. Records live in memory for this session only."),
                        icon: "stopwatch")
            if profiler.records.isEmpty {
                TBPanel(title: L("No runs yet"), icon: "stopwatch", accent: TB.ai) {
                    Text(L("Run any AI tool and its profile appears here.")).font(.footnote).foregroundStyle(TB.dim)
                }
            } else {
                TBPanel(title: L("Per tool"), icon: "chart.bar", accent: TB.ai) {
                    ForEach(AIProfiler.summarize(profiler.records)) { s in
                        HStack {
                            Text(AIProfileNames.title(s.id)).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            Spacer()
                            Text("\(s.runs)× · \(AIFormat.duration(s.minSeconds))/\(AIFormat.duration(s.avgSeconds))/\(AIFormat.duration(s.maxSeconds))")
                                .font(TB.mono(10)).foregroundStyle(TB.dim)
                            Text(LS(s.worstIntensity.rawValue)).font(.caption2.weight(.bold)).foregroundStyle(s.worstIntensity.color)
                        }
                    }
                    Text(L("min / avg / max wall time")).font(.caption2).foregroundStyle(TB.dim)
                }
                TBPanel(title: L("Runs (newest first)"), icon: "list.bullet", accent: TB.ai,
                        trailing: "\(profiler.records.count)") {
                    ForEach(profiler.records.reversed()) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(AIProfileNames.title(r.tool)) · \(r.task)")
                                .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                            AIProfileBadge(record: r)
                        }
                    }
                }
                TBButton(title: L("Clear history"), icon: "trash", accent: .red) { profiler.clear() }
            }
        }
    }
}

enum AIProfileNames {
    static func title(_ tool: String) -> String {
        switch tool {
        case "stt": return L("Speech-to-Text")
        case "tts": return L("Text-to-Speech")
        case "ocr": return L("OCR")
        case "vision": return L("Vision Lab")
        case "language": return L("Natural Language")
        case "translation": return L("Translation")
        case "llm": return L("Apple Intelligence LLM")
        case "sound": return L("Sound Classification")
        case "pipeline": return L("AI Pipelines")
        default: return tool
        }
    }
}

// MARK: - Session modifier (start/stop style tools)

private struct AIProfileSessionModifier: ViewModifier {
    let tool: String
    let task: String
    let active: Bool
    var compute: AIComputeHint = .neural
    @State private var run: AIProfileRun?

    func body(content: Content) -> some View {
        content
            .onChange(of: active) { _, isActive in
                if isActive, run == nil {
                    run = AIProfiler.shared.begin(tool: tool, task: task, compute: compute)
                } else if !isActive, let r = run {
                    AIProfiler.shared.end(r)
                    run = nil
                }
            }
            .onDisappear {
                if let r = run { AIProfiler.shared.end(r); run = nil }
            }
    }
}

extension View {
    /// Profiles the span during which `active` is true (live STT, TTS playback, sound listening, LLM turns).
    func aiProfileSession(tool: String, task: String, active: Bool, compute: AIComputeHint = .neural) -> some View {
        modifier(AIProfileSessionModifier(tool: tool, task: task, active: active, compute: compute))
    }
}
