# Batch Operations & Performance Optimization - Design Specification

> **Status:** Approved
> **Date:** 2026-04-01

## Overview

Implement two major enhancements to Better Finder:
1. **Advanced Batch Operations** - Parallel file operations with progress tracking and cancellation
2. **Performance Optimization** - Faster rendering, improved caching, optimized startup

---

## Architecture Overview

### New Components

```
BetterFinderCore/
├── Services/
│   ├── FileOperationQueue.swift      // NEW - Background operation queue
│   ├── BatchProgressController.swift  // NEW - Unified progress UI
│   └── OperationWorker.swift         // NEW - Worker for parallel ops
├── ViewControllers/
│   └── BatchOperationPanelController.swift  // NEW - Batch ops panel
├── Models/
│   └── BatchOperation.swift          // NEW - Operation definitions
```

### Modified Components
- `TrashManager.swift` - Add batch trash with queue
- `FileListController.swift` - Add batch selection operations
- `AsyncFileManager.swift` - Add parallel operation support
- `MetadataHotCache.swift` - Add memory pressure handling
- `ThumbnailManager.swift` - Add memory limits
- `AppDelegate.swift` - Lazy loading, deferred init

---

## Part 1: Advanced Batch Operations

### 1.1 FileOperationQueue

**Purpose:** Background queue for file operations with parallel execution support.

```swift
class FileOperationQueue {
    static let shared = FileOperationQueue()
    
    enum OperationType {
        case move(source: URL, dest: URL)
        case copy(source: URL, dest: URL)
        case trash(url: URL)
        case rename(url: URL, newName: String)
    }
    
    struct QueueItem {
        let id: UUID
        let operation: OperationType
        let progress: Double
        let status: Status
        let error: Error?
        
        enum Status { case pending, running, completed, failed, cancelled }
    }
    
    func enqueue(_ operations: [OperationType], parallel: Bool = true) -> [UUID]
    func cancel(id: UUID)
    func cancelAll()
    
    var progressPublisher: AnyPublisher<[QueueItem], Never>
}
```

**Behavior:**
- Operations execute in parallel when `parallel: true`
- Progress updates via Combine publisher
- Cancellation support via `cancel(id:)`
- Automatic retry for transient failures (1 retry)
- Operation coalescing for rapid sequential ops

### 1.2 Batch Progress Controller

**Purpose:** Unified UI for all batch operations.

**UI Elements:**
- Floating panel showing:
  - Operation type icon
  - Current file being processed
  - Progress bar (determinate when count known)
  - Files processed / Total count
  - Estimated time remaining
  - Cancel button

**Behavior:**
- Auto-shows when batch ops start
- Can be dismissed (operations continue in background)
- Re-shows on cancel/error
- Shows completion summary on finish

### 1.3 Batch Rename Extensions

**Current:** Find/replace, prefix/suffix, numbering

**New Features:**

| Feature | Pattern | Example |
|---------|---------|---------|
| Regex replace | `/{regex}/{replace}/` | `/(\d+)/$1_/ ` → `file1` → `file1_` |
| Case change | `{upper}`, `{lower}`, `{title}` | `{upper}` → `FILE.TXT` |
| Date insert | `{date:format}` | `{date:yyyy-MM}` → `2026-04` |
| Numbering | `{n:padding}` | `{n:3}` → `001`, `002` |
| Parentheses | `{(`, `)}` | `{(} → `(file)` |

**Preview Panel:**
- Before/After column view
- Conflict highlighting (red)
- Warning for invalid characters

### 1.4 Batch Move/Copy/Delete

**Move:**
- Select destination folder via NSOpenPanel
- Progress panel with file names
- Conflict resolution: Skip, Replace, Rename

**Copy:**
- Same as move + "Duplicate" quick action
- Sequential numbering for conflicts

**Delete:**
- Confirmation dialog with count
- "Move to Trash" vs "Delete Immediately"
- Undo via FileOperationHistory

---

## Part 2: Performance Optimization

### 2.1 Rendering Optimization

**Virtualized List:**
```swift
// NSTableView with manual cell management
class VirtualizedFileListView: NSTableView {
    // Only render visible rows + buffer
    // Cell reuse for memory efficiency
    // Prefetch rows for smooth scrolling
}
```

**Improvements:**
- Row height caching
- Icon loading async with placeholder
- Selection background layer compositing
- Reduced layer count per cell

### 2.2 Search Optimization

**Index Warm-up:**
```swift
// On app launch, preload FTS index
class IndexWarmupManager {
    func warmup() async {
        // Load index in background thread
        // Pre-populate hot cache
        // Don't block UI
    }
}
```

**Background Indexing:**
- `IndexingManager` uses lower priority queue
- Chunked indexing to avoid UI stutter
- Incremental updates vs full rebuild

**Query Caching:**
```swift
class SearchQueryCache {
    // Cache recent query results
    // Invalidate on file system changes
    // Max 100 entries, LRU eviction
}
```

### 2.3 Memory Optimization

**Memory Pressure Handling:**
```swift
// Respond to memory warnings
class MemoryPressureHandler {
    func handleWarning(level: MemoryPressureLevel) {
        switch level {
        case .normal: break
        case .warning:
            MetadataHotCache.evict(50%)
            ThumbnailManager.reduceCache()
        case .critical:
            MetadataHotCache.evict(90%)
            ThumbnailManager.clearCache()
        }
    }
}
```

**Cache Tuning:**
```swift
struct CacheConfiguration {
    static let metadataHotCacheLimit = 20_000   // entries
    static let thumbnailCacheLimit = 400        // items
    static let thumbnailMemoryMB = 100          // max memory
    static let indexWALMaxMB = 128              // SQLite WAL
}
```

### 2.4 Startup Optimization

**Lazy Loading:**
```swift
// Modules loaded on demand
enum AppModule {
    case thumbnailManager      // Load when first image viewed
    case indexingManager        // Load after window appears
    case networkBrowser         // Load when sidebar network clicked
    case batchRenameController  // Load when menu opened
}
```

**Deferred Operations:**
- Network scan deferred 2 seconds
- Index warmup async after window shown
- Non-critical UI setup on background queue

**Startup Profiler:**
```swift
// Track startup phases
enum StartupPhase {
    case appInit
    case windowCreation
    case directoryLoading
    case indexWarmup
    case ready
}

struct StartupMetrics {
    phaseDurations: [StartupPhase: TimeInterval]
    memoryAtReady: UInt64
}
```

---

## Implementation Order

1. **Phase 1: FileOperationQueue** - Foundation for batch ops
2. **Phase 2: Batch Progress UI** - Shows operation progress
3. **Phase 3: Batch Rename Extensions** - Regex, case, date
4. **Phase 4: Batch Move/Copy/Delete** - Multi-select ops
5. **Phase 5: Memory Optimization** - Pressure handling, cache tuning
6. **Phase 6: Rendering Optimization** - Virtualization
7. **Phase 7: Startup Optimization** - Lazy loading, profiling

---

## Testing Strategy

### Unit Tests
- `FileOperationQueue` enqueue/cancel/coalescing
- Batch rename pattern parsing
- Memory pressure handler thresholds

### Integration Tests
- Progress panel appearance/dismissal
- Batch operation cancellation
- Memory pressure eviction

### Performance Tests
- Directory load with 10,000 files
- Search latency with warm/cold index
- Startup time with profiler

---

## Dependencies

- **No new external dependencies**
- Uses: Combine, Foundation, AppKit, SQLite

---

## Files to Create/Modify

### New Files
| File | Purpose |
|------|---------|
| `Sources/BetterFinderCore/Services/FileOperationQueue.swift` | Background operation queue |
| `Sources/BetterFinderCore/Services/BatchProgressController.swift` | Progress UI controller |
| `Sources/BetterFinderCore/Services/OperationWorker.swift` | Parallel worker |
| `Sources/BetterFinderCore/ViewControllers/BatchOperationPanelController.swift` | Batch ops panel |
| `Sources/BetterFinderCore/Models/BatchOperation.swift` | Operation models |
| `Sources/BetterFinderCore/Services/IndexWarmupManager.swift` | Index warmup |
| `Sources/BetterFinderCore/Services/MemoryPressureHandler.swift` | Memory handling |
| `Sources/BetterFinderCore/Services/SearchQueryCache.swift` | Query result cache |
| `Sources/BetterFinderCore/Services/StartupProfiler.swift` | Startup metrics |

### Modified Files
| File | Change |
|------|--------|
| `Sources/BetterFinderCore/Services/TrashManager.swift` | Batch trash with queue |
| `Sources/BetterFinderCore/ViewControllers/FileListController.swift` | Batch selection ops |
| `Sources/BetterFinderCore/Utilities/MetadataHotCache.swift` | Memory pressure response |
| `Sources/BetterFinderCore/Utilities/ThumbnailManager.swift` | Memory limits |
| `Sources/BetterFinderCore/App/AppDelegate.swift` | Lazy loading |
| `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift` | Startup metrics |
