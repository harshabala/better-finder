# Global Search Benchmark - Design Spec

## Overview

Add `global-search` benchmark scenario to existing `BetterFinderBench` harness to measure end-to-end search latency (FTS + Spotlight combined) and prove Better Finder's search speed advantage over FilePilot.

**Goal:** Benchmark global/indexed search latency with combined FTS + Spotlight pipeline.

**Target KPI:** P95 latency <= 250ms for 10k file dataset.

---

## Background

### Existing Infrastructure

- `BetterFinderBench` (Sources/BetterFinderBench/main.swift) - benchmark harness with scenarios: launch, dir-load, search
- `GlobalSearchManager` - combines FTS via MetadataIndex + Spotlight fallback
- `BenchmarkConfiguration` - environment-driven scenario config
- Telemetry events via `PerformanceTelemetry` manager

### FilePilot Comparison

FilePilot claims "blink of an eye" search speed using flattened folder hierarchies. Better Finder uses SQLite FTS which should be faster for large datasets. We need to **measure and prove** this advantage.

---

## Design

### 1. Benchmark Scenario

Add `global-search` to `BenchmarkScenario` enum:

```swift
private enum BenchmarkScenario: String {
    case launch
    case directoryLoad = "dir-load"
    case search  // local fuzzy search
    case globalSearch = "global-search"  // NEW
}
```

Required event for global-search:
```swift
var requiredEventName: String {
    switch self {
    case .launch:
        return "app.launch.window_interactive"
    case .directoryLoad:
        return "directory.load.complete"
    case .search:
        return "search.local.results_visible"
    case .globalSearch:  // NEW
        return "search.global.results_visible"
    }
}
```

### 2. Telemetry Events

Add new notification names to `BenchmarkConfiguration`:

```swift
extension Notification.Name {
    static let benchmarkLaunchInteractive = Notification.Name("BenchmarkLaunchInteractive")
    static let benchmarkDirectoryLoadFirstPaint = Notification.Name("BenchmarkDirectoryLoadFirstPaint")
    static let benchmarkDirectoryLoadComplete = Notification.Name("BenchmarkDirectoryLoadComplete")
    static let benchmarkSearchResultsVisible = Notification.Name("BenchmarkSearchResultsVisible")
    // NEW:
    static let benchmarkGlobalSearchStart = Notification.Name("BenchmarkGlobalSearchStart")
    static let benchmarkGlobalSearchResultsVisible = Notification.Name("BenchmarkGlobalSearchResultsVisible")
}
```

Events to emit in `GlobalSearchManager`:

```swift
// Before search starts
NotificationCenter.default.post(name: .benchmarkGlobalSearchStart, object: nil)

// After results returned to UI
NotificationCenter.default.post(
    name: .benchmarkGlobalSearchResultsVisible,
    object: nil,
    userInfo: ["resultCount": indexed.count + additional.count, "query": trimmed]
)
```

### 3. Environment Variables

New environment variable for indexing paths before benchmark:

| Variable | Purpose | Example |
|----------|---------|---------|
| `BF_INDEXED_PATHS` | Colon-separated paths to pre-index | `/tmp/dataset:/tmp/dataset2` |
| `BF_BENCHCHMARK_SEARCH_QUERY` | Query string for global-search scenario | `report` |

### 4. Benchmark Flow

```
1. User runs:
   BetterFinderBench run --scenario global-search --query "report" --dataset /tmp/dataset --runs 10 --output /tmp/results

2. Harness sets environment:
   BF_INDEXED_PATHS=/tmp/dataset
   BF_BENCHMARK_SCENARIO=global-search
   BF_BENCHMARK_SEARCH_QUERY=report

3. App starts:
   - IndexingManager indexes paths in BF_INDEXED_PATHS
   - Window opens to initial directory (optional)

4. For each run:
   - Trigger GlobalSearchManager.search(query: "report")
   - Measure: search.start → search.results_visible
   - Emit: search.global.results_visible event

5. Results written to:
   /tmp/results/runs/run-001/metrics/performance-events.jsonl
```

### 5. Telemetry Format

Events in JSONL format:

```json
{"event_name":"search.global.start","timestamp":"2026-03-31T10:00:00.000Z","session_id":"...","build_sha":"...","duration_ms":null,"context":{"query":"report","indexed_paths":"/tmp/dataset"}}
{"event_name":"search.global.results_visible","timestamp":"2026-03-31T10:00:00.085Z","session_id":"...","build_sha":"...","duration_ms":85,"context":{"query":"report","result_count":42}}
```

### 6. Dataset Generation

Reuse existing `generate-dataset` command. Global-search uses same datasets (small/medium/large).

Dataset specs:
- small: 1k files, 100 dirs
- medium: 10k files, 1k dirs  
- large: 50k files, 5k dirs

**Pre-indexing step:** Before running global-search benchmark, index the dataset:

```bash
# Generate dataset
BetterFinderBench generate-dataset --dataset medium --output /tmp/dataset

# Pre-index (run once before benchmark)
# App will index paths in BF_INDEXED_PATHS on startup
```

### 7. Quality Gate Integration

Add to `scripts/quality_gate.sh`:

```bash
# Global search benchmark check (optional, runs if dataset exists)
if [ -d "/tmp/betterfinder-dataset-medium" ]; then
    echo "Running global search benchmark..."
    ./BetterFinderBench run \
        --scenario global-search \
        --query "report" \
        --dataset /tmp/betterfinder-dataset-medium \
        --runs 10 \
        --output /tmp/betterfinder-search-bench || exit 1
    
    # Evaluate P95 latency
    python3 -c "
import json, sys
# Parse metrics and check P95 <= 250ms
..."
fi
```

---

## File Changes

### Modify: Sources/BetterFinderBench/main.swift

1. Add `globalSearch` case to `BenchmarkScenario` enum
2. Add `search.global.results_visible` to `requiredEventName`
3. Pass `--query` through environment as `BF_BENCHMARK_SEARCH_QUERY`

### Modify: Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift

1. Add `static let benchmarkGlobalSearchStart` notification
2. Add `static let benchmarkGlobalSearchResultsVisible` notification

### Modify: Sources/BetterFinderCore/Managers/GlobalSearchManager.swift

1. Emit `benchmarkGlobalSearchStart` before search begins
2. Emit `benchmarkGlobalSearchResultsVisible` after results delivered to UI
3. Include `resultCount` in userInfo

### Modify: Sources/BetterFinderCore/Managers/IndexingManager.swift (optional)

1. Check for `BF_INDEXED_PATHS` environment on startup
2. Pre-index those paths before emitting `app.launch.window_interactive`

### Modify: scripts/quality_gate.sh

1. Add `--search-bench` flag to run global search benchmark
2. Add P95 latency evaluation

---

## Acceptance Criteria

1. `BetterFinderBench run --scenario global-search --query "report" --dataset /tmp/dataset --runs 10 --output /tmp/results` completes successfully
2. Each run emits `search.global.start` and `search.global.results_visible` events
3. Latency P95 <= 250ms for medium dataset (10k files)
4. Quality gate includes optional global-search check
5. Results reproducible across runs

---

## Non-Goals

- Modifying FTS or Spotlight implementation (benchmark only)
- Adding new search features (parity work)
- Changing UI or UX

---

## Test Scenarios

| Scenario | Dataset | Query | Expected P95 |
|----------|---------|-------|-------------|
| global-search small | 1k files | `report` | < 50ms |
| global-search medium | 10k files | `report` | < 250ms |
| global-search large | 50k files | `report` | < 500ms |
| global-search empty results | any | `zzz_NOT_FOUND_zzz` | < 100ms |
