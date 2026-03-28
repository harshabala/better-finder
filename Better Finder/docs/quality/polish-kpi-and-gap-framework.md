# Better Finder KPI Framework, Gap Visibility, and Execution Plan

## Purpose
This document defines the hard KPI system for polishing Better Finder into a production-grade file explorer. It includes:
- KPI definitions and target thresholds
- Comparison framework across FilePilot (Windows), Finder (macOS), and Better Finder
- How to measure each KPI reliably
- What features we must implement to record these metrics
- How to detect KPI breaches automatically
- How to use coding agents (Codex/Claude/etc.) to diagnose and close gaps quickly

---

## 1) Hard KPI Metrics (Point 1 Detailed)

These are the non-negotiable metrics that define “polished and optimized.”

### 1.1 Performance KPIs

| KPI | Definition | Better Finder Target (v1) | Stretch Target |
|---|---|---:|---:|
| Cold Launch Time (P50/P95) | Process start to first fully interactive window | <= 1.2s / <= 1.8s | <= 0.9s / <= 1.4s |
| First Directory Paint (P50/P95) | Open folder to first visible list/grid content | <= 180ms / <= 350ms | <= 120ms / <= 250ms |
| Time to Complete Directory Load (P50/P95) | Open folder to final batch loaded | <= 700ms / <= 1.8s | <= 500ms / <= 1.2s |
| Scroll Smoothness (List/Grid) | FPS while continuous scrolling in large folders | >= 55 FPS | >= 58 FPS |
| Search Latency (Local, 10k files) | Keystroke to updated results visible | <= 120ms P95 | <= 80ms P95 |
| Global Search Latency (Indexed) | Query submit to top 20 results | <= 250ms P95 | <= 180ms P95 |
| Indexing Throughput | Files/sec during full index | >= 40k files/min | >= 70k files/min |
| Memory Footprint (Idle / Heavy) | RSS after stabilization | <= 350MB / <= 900MB | <= 250MB / <= 700MB |
| CPU at Idle | CPU usage with no active indexing | <= 3% | <= 1.5% |

### 1.2 Reliability KPIs

| KPI | Definition | Better Finder Target (v1) |
|---|---|---:|
| Crash-Free Sessions | Sessions without crash | >= 99.7% |
| Hang/Unresponsive Incidents | Force-kill or watchdog-triggered stalls | <= 0.2% sessions |
| File Operation Success Rate | Copy/move/rename/trash operations completed | >= 99.9% |
| Undo/Redo Correctness | Correct state restoration after operations | >= 99.5% |
| Watcher Correctness | FSEvents changes reflected in UI/index | >= 99% |

### 1.3 UX/Polish KPIs

| KPI | Definition | Better Finder Target (v1) |
|---|---|---:|
| UI State Consistency | View mode/layout/panes persist correctly across relaunch | >= 99% scenario pass |
| Visual Stability | No spinner flash, no layout jitter, no blank-window launch | Zero in smoke suite |
| Input Responsiveness | Key actions (open, up, toggle) acknowledged quickly | <= 100ms P95 |
| Quick Look/Get Info Latency | Action to panel visible | <= 250ms P95 |

### 1.4 Engineering Quality KPIs

| KPI | Definition | Better Finder Target (v1) |
|---|---|---:|
| Build Stability | `swift build` success on CI main branch | 100% |
| Gate Stability | `./scripts/quality_gate.sh` pass rate | >= 98% over last 50 runs |
| Test Pass Rate | Deterministic tests pass | >= 98% |
| Regression Escape Rate | Perf/reliability regressions reaching main | <= 1 major/month |

---

## 2) Comparison Framework: FilePilot vs Finder vs Better Finder

Important: direct competitor internals are not available, so comparison must be outcome-based and benchmark-harness-driven.

### 2.1 Benchmark Matrix (What to Compare)

| Area | Finder (macOS) | FilePilot (Windows) | Better Finder |
|---|---|---|---|
| Launch responsiveness | Measure on same hardware class (Mac only for Finder/BF) | Measure on equivalent Windows hardware class | Measure on your primary target Macs |
| Folder open latency | Large folders with mixed file types | Equivalent corpus on Windows | Same corpus on macOS |
| Search interaction latency | Native Finder search + scoped folder search | FilePilot search | Better Finder local/indexed search |
| Scroll performance | Long list/grid browsing | Equivalent dataset | Better Finder list/grid/columns |
| Stability under stress | Repeated open/close/search cycles | Equivalent stress suite | Better Finder stress suite |

### 2.2 Fair Comparison Rules
- Use identical dataset size profiles: 1k, 10k, 50k entries.
- Warm vs cold runs recorded separately.
- Compare percentile metrics (P50/P95), not averages only.
- Compare on stable hardware and fixed OS power profile.

### 2.3 Competitive Scoring (0-100)
Use weighted score:
- Performance: 40%
- Reliability: 30%
- UX polish: 20%
- Feature depth: 10%

This gives a comparable product-level score even across different OS baselines.

---

## 3) Current Gap Proposal (Initial, to Validate with Baseline Data)

These are current estimated gaps until instrumentation baseline is captured.

| Domain | Current Estimate | Target | Gap |
|---|---:|---:|---:|
| Performance | 45 | 85 | 40 |
| Reliability | 60 | 90 | 30 |
| UX/Polish | 55 | 88 | 33 |
| Engineering Quality | 50 | 90 | 40 |
| Overall Weighted | 58 | 88 | 30 |

---

## 4) Measurement Plan (How to Measure)

### 4.1 Instrumentation Events to Emit
Every critical path should log structured spans:
- `app.launch.start` / `app.launch.window_interactive`
- `directory.load.start` / `directory.load.first_paint` / `directory.load.complete`
- `search.local.start` / `search.local.results_visible`
- `search.global.start` / `search.global.results_visible`
- `indexing.run.start` / `indexing.run.complete`
- `ui.scroll.sample` (fps + dropped frames)
- `fileop.start` / `fileop.complete` (with success/failure)

Minimum fields per event:
- `timestamp`
- `session_id`
- `build_sha`
- `event_name`
- `duration_ms` (for complete events)
- `context` (view_mode, file_count bucket, flattened on/off)

### 4.2 Benchmark Datasets
Create reproducible local corpora:
- `small`: 1k files / 100 dirs
- `medium`: 10k files / 1k dirs
- `large`: 50k files / 5k dirs
- mixed extensions, hidden files, media, packages

### 4.3 Benchmark Modes
- Cold start: reboot app process and clear in-memory caches.
- Warm start: repeat within same session.
- Stress mode: 100 cycles of open/search/switch view/toggle panels.

### 4.4 Output Artifacts
Per run generate:
- `artifacts/metrics/raw-events.jsonl`
- `artifacts/metrics/summary.json` (P50/P95, pass/fail)
- `artifacts/metrics/regression-report.md`

---

## 5) Features Required to Record and Enforce Metrics

These are implementation features needed for KPI visibility.

### 5.1 Feature Set A: Performance Telemetry Core
Build:
- `PerformanceTelemetry` manager (lightweight, structured, async buffered writes)
- Span API: `startSpan(name, context)` / `finishSpan(id, status)`
- Build info tagging (version, commit SHA, branch)

### 5.2 Feature Set B: Frame and Interaction Probes
Build:
- Scroll FPS sampler in list/grid render paths
- Input response probe for key actions (open, back, search update)
- First-paint detector for directory load UI

### 5.3 Feature Set C: Benchmark Harness CLI
Build command examples:
- `swift run BetterFinderBench --scenario launch --runs 30`
- `swift run BetterFinderBench --scenario dir-load --dataset medium --runs 50`
- `swift run BetterFinderBench --scenario search --dataset large --runs 50`

### 5.4 Feature Set D: KPI Evaluator
Build:
- Rule engine that reads `summary.json` and checks thresholds
- Exit with non-zero when thresholds are breached
- Produce actionable markdown report listing failed KPI + probable module owner

### 5.5 Feature Set E: CI and Local Gate Integration
Integrate with:
- `.github/workflows/ci.yml` to run benchmark smoke suite on PRs
- `scripts/quality_gate.sh` to optionally run benchmark checks (`--kpi-check`)

---

## 6) Breach Detection and Alerting

When KPI breaches happen:
1. CI fails with explicit metric breach (example: `dir_load_p95=412ms > 350ms`).
2. Regression report includes:
   - failing KPI
   - previous baseline
   - changed files in PR
   - suspected subsystem mapping
3. Severity policy:
   - Sev-1: crash-free/session or hang breaches -> block merge
   - Sev-2: >=10% perf regression in P95 -> block merge
   - Sev-3: minor non-critical drift -> warning + debt ticket

---

## 7) How to Use Coding Agents to Close Gaps

Agent success depends on narrow, measurable tasks.

### 7.1 Task Template for Agents
Use this issue/PR prompt template:
- KPI failing: `<name>`
- Current: `<value>`
- Target: `<value>`
- Repro command: `<benchmark command>`
- Suspected files: `<paths>`
- Required output: code + before/after summary + risk notes

### 7.2 Suggested Agent Workflow
1. **Codex/Claude Agent A (Instrumentation):** add missing probes/events.
2. **Agent B (Optimization):** optimize critical path (e.g., directory streaming, rendering, caching).
3. **Agent C (Verification):** run harness + generate report + identify residual bottlenecks.
4. Human pass: architecture sanity, code readability, edge-case safety.

### 7.3 Rules for Agent Work
- No optimization PR without measured before/after numbers.
- One subsystem per PR (indexing, rendering, search, watchers, etc.).
- Keep rollback easy (feature flags for new performance paths).

---

## 8) Execution Plan for Point 1 (Immediate)

### Phase 1: Baseline (2-3 days)
- Implement telemetry core (Feature Set A).
- Add launch and directory-load spans.
- Produce first `summary.json` baselines for small/medium/large datasets.

### Phase 2: Visibility (2-3 days)
- Add frame/input probes (Feature Set B).
- Add benchmark harness CLI (Feature Set C).
- Generate weekly benchmark trend report.

### Phase 3: Enforcement (1-2 days)
- Implement KPI evaluator (Feature Set D).
- Wire CI + quality gate checks (Feature Set E).

### Phase 4: Optimization Loops (ongoing, weekly)
- Pick top 2 failing KPIs each week.
- Run focused agent-driven optimization sprints.
- Merge only with measurable KPI improvements.

---

## 9) Acceptance Criteria for “Polished” Milestone

You can call Better Finder “polished” when all are true for 2 consecutive weeks:
- All hard KPI thresholds met or exceeded
- No Sev-1/Sev-2 KPI breach on main
- Crash-free sessions >= 99.7%
- No visible launch/layout jitter in smoke checks
- Human polish pass signs off on UX consistency

---

## 10) First Implementation Tickets (Suggested)

1. Add `PerformanceTelemetry` manager and JSONL event writer.
2. Instrument launch and directory-load spans in app and file list controllers.
3. Add benchmark dataset generator command.
4. Add `BetterFinderBench` runner for launch + dir-load + search.
5. Add KPI evaluator and CI failure logic.
6. Add `--kpi-check` mode in `scripts/quality_gate.sh`.
