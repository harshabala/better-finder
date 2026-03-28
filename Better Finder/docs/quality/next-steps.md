# Better Finder Next Steps

## Current Status
- `swift build --disable-sandbox` passes.
- `./scripts/quality_gate.sh --kpi-check` passes.
- Latest KPI baseline:
  - Cold launch p95: `826.30ms`
  - First directory paint p95: `110.06ms`
  - Directory load complete p95: `156.82ms`
  - Local search latency p95: `118.64ms`
- KPI artifacts from the latest run are written under `/tmp/betterfinder-kpi-BxRqun`.

## What Was Just Solved
- Added measurable performance telemetry and benchmark tooling.
- Fixed a launch-path sidebar view cycle that could stall window construction.
- Removed artificial search delay so local search meets the KPI target.
- Proved the local KPI gate works end to end.

## Next Priorities

### 1. Stabilize the Workspace and Build Surface
- Move the repo out of synced `~/Documents` or exclude it from iCloud/CloudDocs syncing.
- Remove tracked generated artifacts from git index, especially `.build/`, app bundles, and DMGs.
- Clean remaining build warnings in core UI code and tests.

### 2. Expand KPI Coverage
- Add scroll/render benchmarks using `ui.frame.sample` and fail the gate on low-FPS regressions.
- Add memory and idle CPU capture to the benchmark suite.
- Add benchmark scenarios for:
  - global/indexed search
  - indexing throughput
  - smoke-launch with visible-window verification

### 3. Instrument Reliability Paths
- Add `fileop.start` / `fileop.complete` events for copy, move, rename, trash, and undo/redo.
- Add watcher correctness metrics for live reload and indexing synchronization.
- Add crash/hang breadcrumbs so failures are attributable to a subsystem.

### 4. Push Product Polish Into Measurable Checks
- Add input-latency measurements for:
  - open selection
  - go up / back / forward
  - Quick Look
  - Get Info
- Add visual-stability smoke checks:
  - blank-window detection
  - loading-overlay flash regression
  - layout jitter during launch

### 5. Harden CI and Review Workflow
- Keep `.github/workflows/ci.yml` aligned with `scripts/quality_gate.sh`.
- Store KPI artifacts for every benchmarked run.
- Use one optimization PR per subsystem with before/after KPI numbers.

## Recommended Execution Order
1. Repo hygiene cleanup: stop tracking generated output and reduce workspace noise.
2. Scroll FPS + memory + idle CPU probes.
3. File operation and watcher telemetry.
4. Global search and indexing benchmarks.
5. Visual-stability and interaction-latency checks.

## Definition of Done for the Next Phase
- The repo builds and tests cleanly without generated-file noise.
- KPI gate covers launch, directory load, local search, scroll FPS, memory, and idle CPU.
- Reliability telemetry exists for file operations and watcher/indexing sync.
- Each regression can be tied to a metric, a report, and a subsystem.

## Agent-Friendly Task Queue
- `Repo hygiene`: remove tracked artifacts, tighten `.gitignore`, verify clean status.
- `Scroll KPI`: wire frame-rate sampling into a real benchmark and threshold check.
- `Memory/CPU KPI`: collect process stats during benchmark runs and add evaluator rules.
- `Reliability telemetry`: instrument file operations and watcher propagation.
- `Global search/indexing KPI`: benchmark indexed search and full-index throughput.
