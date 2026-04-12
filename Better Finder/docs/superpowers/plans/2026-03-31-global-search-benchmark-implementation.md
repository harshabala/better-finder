# Global Search Benchmark Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `global-search` benchmark scenario to BetterFinderBench harness to measure end-to-end search latency (FTS + Spotlight combined).

**Architecture:** Extend existing benchmark harness with new scenario, add telemetry events to GlobalSearchManager, integrate with quality gate.

**Tech Stack:** Swift 5.9, SPM, AppKit, SQLite FTS, Spotlight

---

## Pre-flight: Verify Existing Build

- [ ] **Step 1: Verify build passes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

- [ ] **Step 2: Verify existing benchmark runs**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift run BetterFinderBench --help 2>&1 || swift build --disable-sandbox -Xswiftc -Xlinker -path 2>&1 | head -20
```

Expected: Help output or build progress

---

## Task 1: Update BenchmarkConfiguration with New Notifications

**Files:**
- Modify: `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift`

- [ ] **Step 1: Read existing file**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
cat Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift
```

- [ ] **Step 2: Add new notification names**

Add to the `Notification.Name` extension:

```swift
static let benchmarkGlobalSearchStart = Notification.Name("BenchmarkGlobalSearchStart")
static let benchmarkGlobalSearchResultsVisible = Notification.Name("BenchmarkGlobalSearchResultsVisible")
```

Full modified extension:

```swift
extension Notification.Name {
    static let benchmarkLaunchInteractive = Notification.Name("BenchmarkLaunchInteractive")
    static let benchmarkDirectoryLoadFirstPaint = Notification.Name("BenchmarkDirectoryLoadFirstPaint")
    static let benchmarkDirectoryLoadComplete = Notification.Name("BenchmarkDirectoryLoadComplete")
    static let benchmarkSearchResultsVisible = Notification.Name("BenchmarkSearchResultsVisible")
    static let benchmarkGlobalSearchStart = Notification.Name("BenchmarkGlobalSearchStart")
    static let benchmarkGlobalSearchResultsVisible = Notification.Name("BenchmarkGlobalSearchResultsVisible")
}
```

- [ ] **Step 3: Verify build**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift
git commit -m "feat: add global search benchmark notification names"
```

---

## Task 2: Update BetterFinderBench with global-search Scenario

**Files:**
- Modify: `Sources/BetterFinderBench/main.swift`

- [ ] **Step 1: Read the BenchmarkScenario enum section**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
sed -n '14,30p' Sources/BetterFinderBench/main.swift
```

- [ ] **Step 2: Add globalSearch case to enum**

Change:
```swift
private enum BenchmarkScenario: String {
    case launch
    case directoryLoad = "dir-load"
    case search

    var requiredEventName: String {
        switch self {
        case .launch:
            return "app.launch.window_interactive"
        case .directoryLoad:
            return "directory.load.complete"
        case .search:
            return "search.local.results_visible"
        }
    }
}
```

To:
```swift
private enum BenchmarkScenario: String {
    case launch
    case directoryLoad = "dir-load"
    case search
    case globalSearch = "global-search"

    var requiredEventName: String {
        switch self {
        case .launch:
            return "app.launch.window_interactive"
        case .directoryLoad:
            return "directory.load.complete"
        case .search:
            return "search.local.results_visible"
        case .globalSearch:
            return "search.global.results_visible"
        }
    }
}
```

- [ ] **Step 3: Verify build**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderBench/main.swift
git commit -m "feat: add global-search scenario to benchmark harness"
```

---

## Task 3: Instrument GlobalSearchManager with Telemetry

**Files:**
- Modify: `Sources/BetterFinderCore/Managers/GlobalSearchManager.swift`

- [ ] **Step 1: Read existing GlobalSearchManager**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
cat Sources/BetterFinderCore/Managers/GlobalSearchManager.swift
```

- [ ] **Step 2: Add telemetry emissions**

Change the `search` method to:

```swift
func search(query: String, limit: Int = 50, completion: @escaping ([FileMetadata]) -> Void) {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 2 else {
        completion([])
        return
    }

    // Emit search start event
    NotificationCenter.default.post(
        name: .benchmarkGlobalSearchStart,
        object: nil,
        userInfo: ["query": trimmed]
    )

    let startTime = Date()

    queue.async {
        // Use FTS for instant search
        let indexed = MetadataIndex.shared.ftsSearch(query: trimmed, limit: limit)
        let ftsDuration = Date().timeIntervalSince(startTime) * 1000

        DispatchQueue.main.async {
            // Emit FTS results event
            NotificationCenter.default.post(
                name: .benchmarkGlobalSearchResultsVisible,
                object: nil,
                userInfo: [
                    "query": trimmed,
                    "resultCount": indexed.count,
                    "source": "fts",
                    "durationMs": ftsDuration
                ]
            )
            completion(indexed)
        }

        if indexed.count >= limit { return }

        SpotlightSearchManager.shared.search(query: trimmed) { urls in
            let existingPaths = Set(indexed.map { $0.url.path })
            let additional = urls
                .filter { !existingPaths.contains($0.path) }
                .prefix(limit - indexed.count)
                .compactMap { MetadataHotCache.shared.metadata(for: $0) }

            if !additional.isEmpty {
                let totalDuration = Date().timeIntervalSince(startTime) * 1000
                DispatchQueue.main.async {
                    // Emit combined results event
                    NotificationCenter.default.post(
                        name: .benchmarkGlobalSearchResultsVisible,
                        object: nil,
                        userInfo: [
                            "query": trimmed,
                            "resultCount": indexed.count + additional.count,
                            "source": "fts+spotlight",
                            "durationMs": totalDuration
                        ]
                    )
                    completion(indexed + additional)
                }
            }
        }
    }
}
```

- [ ] **Step 3: Verify build**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Managers/GlobalSearchManager.swift
git commit -m "feat: add telemetry events to GlobalSearchManager"
```

---

## Task 4: Generate Test Dataset

- [ ] **Step 1: Generate medium dataset for testing**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift run BetterFinderBench generate-dataset --dataset medium --output /tmp/betterfinder-dataset-medium 2>&1
```

Expected: "Generated dataset 'medium' at /tmp/betterfinder-dataset-medium"

- [ ] **Step 2: Verify dataset contents**

```bash
find /tmp/betterfinder-dataset-medium -type f | wc -l
ls /tmp/betterfinder-dataset-medium | head -10
```

Expected: ~10,000 files in dataset

---

## Task 5: Integration Test - Run Global Search Benchmark

- [ ] **Step 1: Run benchmark with generated dataset**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
rm -rf /tmp/betterfinder-search-results
swift run BetterFinderBench run \
    --scenario global-search \
    --query "report" \
    --dataset /tmp/betterfinder-dataset-medium \
    --runs 5 \
    --output /tmp/betterfinder-search-results 2>&1
```

Expected: Benchmark runs without errors

- [ ] **Step 2: Check output**

```bash
cat /tmp/betterfinder-search-results/benchmark-manifest.json
ls -la /tmp/betterfinder-search-results/runs/
```

- [ ] **Step 3: Check for required events**

```bash
cat /tmp/betterfinder-search-results/raw-events.jsonl 2>/dev/null | head -20
grep "search.global.results_visible" /tmp/betterfinder-search-results/raw-events.jsonl | head -5
```

Expected: Events with `search.global.results_visible` present

---

## Task 6: Update Quality Gate with Global Search Check

**Files:**
- Modify: `scripts/quality_gate.sh`

- [ ] **Step 1: Read existing quality gate**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
cat scripts/quality_gate.sh
```

- [ ] **Step 2: Add global search benchmark check**

Add before the final success message:

```bash
# Global search benchmark (if dataset exists and --kpi-check passed)
if [ "$HAS_KPI_CHECK" = "1" ] && [ -d "/tmp/betterfinder-dataset-medium" ]; then
    echo "Running global search benchmark..."
    rm -rf /tmp/betterfinder-search-results
    swift run BetterFinderBench run \
        --scenario global-search \
        --query "report" \
        --dataset /tmp/betterfinder-dataset-medium \
        --runs 10 \
        --output /tmp/betterfinder-search-results
    if [ $? -ne 0 ]; then
        echo "Global search benchmark failed"
        exit 1
    fi
    
    # Check for required events
    if ! grep -q "search.global.results_visible" /tmp/betterfinder-search-results/raw-events.jsonl 2>/dev/null; then
        echo "Global search benchmark did not emit required events"
        exit 1
    fi
    echo "Global search benchmark passed"
fi
```

- [ ] **Step 3: Verify script syntax**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
bash -n scripts/quality_gate.sh && echo "Syntax OK" || echo "Syntax error"
```

- [ ] **Step 4: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add scripts/quality_gate.sh
git commit -m "feat: add global search benchmark to quality gate"
```

---

## Task 7: Final Verification

- [ ] **Step 1: Full build**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run tests**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift test 2>&1 | tail -20
```

Expected: All tests pass

- [ ] **Step 3: Run quality gate**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh --kpi-check 2>&1
```

Expected: All checks pass

- [ ] **Step 4: Summarize changes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git log --oneline HEAD~6..HEAD
```

---

## Summary Checklist

| Task | Description | Status |
|------|-------------|--------|
| 1 | Update BenchmarkConfiguration with notifications | ⬜ |
| 2 | Add global-search to BetterFinderBench | ⬜ |
| 3 | Instrument GlobalSearchManager with telemetry | ⬜ |
| 4 | Generate test dataset | ⬜ |
| 5 | Integration test - run benchmark | ⬜ |
| 6 | Update quality gate | ⬜ |
| 7 | Final verification | ⬜ |

---

## File Summary

| File | Change |
|------|--------|
| `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift` | Add 2 notification names |
| `Sources/BetterFinderBench/main.swift` | Add globalSearch case to enum |
| `Sources/BetterFinderCore/Managers/GlobalSearchManager.swift` | Add telemetry emissions |
| `scripts/quality_gate.sh` | Add global search benchmark check |
