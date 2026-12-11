# AI Profiler — design (sub-project B)

Part of the Toolbox overhaul (order: B → C → D → A). Sibling sub-projects, each with its own spec:
C = On-Device AI model/voice organization + Vision Lab "Run all" results;
D = Sound Classification history/timeline + audio-file input;
A = Toolbox hub/Network reorganization + new network tools.

## Goal
Every on-device AI function shows how long it took and how resource-intensive it was.

## What is measurable on iOS
| Metric | Source | Status |
|---|---|---|
| Wall time | monotonic clock | measured |
| CPU time, avg cores | `task_info` / `thread_info` | measured |
| RAM before / peak / after | `phys_footprint`, 100 ms sampler | measured |
| Thermal before / after | `ProcessInfo.thermalState` | measured |
| GPU / Neural Engine load | not exposed to apps | **estimated only** |

GPU/NPU: show the compute units the task is configured for (CPU/GPU/ANE) and, for Core ML-backed
tasks, an `MLComputePlan` (iOS 17.4+) per-op breakdown where the model is reachable. Always labeled
"estimated"; unknown shows "n/a". Never show an invented percentage (see CLAUDE.md, no fabricated data).

## Components
1. `Services/AIProfiler.swift` (new)
   - `AIProfiler.measure(task:computeHint:_:)` async wrapper → returns work result, appends an `AIProfileRecord`.
   - `measureStream` variant for long sessions (STT, sound, LLM turns): profiled start→stop.
   - Sampler (100 ms) runs only while work runs; stops on completion/cancel.
2. `AIProfileRecord` — task, tool, wall time, CPU time, avg cores, RAM before/peak/after/delta,
   thermal before/after, compute estimate, intensity (light / moderate / heavy; fixed documented
   thresholds on CPU load, RAM peak, wall time).
3. `Views/Toolbox/AIProfileViews.swift` (new)
   - `AIProfileBadge`: compact capsule under a result (`⏱ 0.84 s · CPU 62% · RAM +48 MB · Moderate`);
     tap expands all fields + estimated compute row.
   - Profiler page (new row on the AI hub): this session's runs + per-tool min/avg/max/count.
4. Wiring: STT, TTS, OCR, each Vision task, NL, Translation, LLM, Sound go through `measure`;
   each tool view shows the badge. Vision "Run all" yields one record per task (consumed by sub-project C).

## Non-goals
Persistence/export of profiles (in-memory, session only), Logger integration, real GPU/NPU counters.

## Testing
Unit tests: intensity thresholds, record math, ComputeHint mapping. Smoke test Mach readings for sane
values. Simulator UI check that the badge appears after a run. Real-device numbers flagged unverified in
`docs/handoff.md`.
