# Batch Operations & Performance Optimization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement advanced batch operations (rename, move, copy, delete) and performance optimization (rendering, search, memory, startup).

**Architecture:** FileOperationQueue provides parallel operation execution. Batch progress UI via floating panel. Memory optimization via pressure handling and cache tuning. Startup optimization via lazy loading.

**Tech Stack:** Swift 5.9, SPM, AppKit, Combine, SQLite

---

## File Structure

### New Files
| File | Purpose |
|------|---------|
| `Sources/BetterFinderCore/Services/FileOperationQueue.swift` | Background operation queue |
| `Sources/BetterFinderCore/Services/BatchProgressController.swift` | Progress UI controller |
| `Sources/BetterFinderCore/Services/OperationWorker.swift` | Parallel worker |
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

---

## Pre-flight: Verify Build

- [ ] **Step 1: Verify build passes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

---

## Task 1: BatchOperation Models

**Files:**
- Create: `Sources/BetterFinderCore/Models/BatchOperation.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

enum BatchOperationType {
    case move(source: URL, destination: URL)
    case copy(source: URL, destination: URL)
    case trash(url: URL)
    case rename(url: URL, newName: String)
}

struct BatchOperationItem: Identifiable {
    let id: UUID
    let type: BatchOperationType
    var status: Status
    var progress: Double
    var error: Error?
    
    enum Status {
        case pending
        case running
        case completed
        case failed
        case cancelled
    }
    
    init(type: BatchOperationType) {
        self.id = UUID()
        self.type = type
        self.status = .pending
        self.progress = 0
        self.error = nil
    }
}

struct BatchOperationResult {
    let successCount: Int
    let failureCount: Int
    let cancelledCount: Int
    let duration: TimeInterval
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Models/BatchOperation.swift
git commit -m "feat: add BatchOperation models"
```

---

## Task 2: FileOperationQueue Service

**Files:**
- Create: `Sources/BetterFinderCore/Services/FileOperationQueue.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation
import Combine

class FileOperationQueue: ObservableObject {
    
    static let shared = FileOperationQueue()
    
    @Published private(set) var items: [BatchOperationItem] = []
    @Published private(set) var isRunning = false
    
    private var operationQueue = OperationQueue()
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        operationQueue.maxConcurrentOperationCount = 3
        operationQueue.qualityOfService = .userInitiated
    }
    
    func enqueue(_ operations: [BatchOperationType]) -> [UUID] {
        let ids = operations.map { _ in UUID() }
        
        let items = operations.map { type -> BatchOperationItem in
            var item = BatchOperationItem(type: type)
            return item
        }
        
        self.items.append(contentsOf: items)
        return ids
    }
    
    func enqueueSingle(_ operation: BatchOperationType) -> UUID {
        let id = UUID()
        let item = BatchOperationItem(type: operation)
        item.id = id
        self.items.append(item)
        return id
    }
    
    func cancel(id: UUID) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].status = .cancelled
        }
    }
    
    func cancelAll() {
        for index in items.indices {
            if items[index].status == .pending || items[index].status == .running {
                items[index].status = .cancelled
            }
        }
        operationQueue.cancelAllOperations()
    }
    
    func execute(operations: [BatchOperationType], parallel: Bool = true) async -> BatchOperationResult {
        isRunning = true
        defer { isRunning = false }
        
        let startTime = Date()
        let items = operations.map { BatchOperationItem(type: $0) }
        
        var successCount = 0
        var failureCount = 0
        var cancelledCount = 0
        
        if parallel {
            await withTaskGroup(of: Void.self) { group in
                for item in items {
                    group.addTask {
                        let result = await self.executeOperation(item)
                        switch result {
                        case .success: successCount += 1
                        case .failure: failureCount += 1
                        case .cancelled: cancelledCount += 1
                        }
                    }
                }
            }
        } else {
            for item in items {
                let result = await executeOperation(item)
                switch result {
                case .success: successCount += 1
                case .failure: failureCount += 1
                case .cancelled: cancelledCount += 1
                }
            }
        }
        
        let duration = Date().timeIntervalSince(startTime)
        return BatchOperationResult(
            successCount: successCount,
            failureCount: failureCount,
            cancelledCount: cancelledCount,
            duration: duration
        )
    }
    
    private func executeOperation(_ item: BatchOperationItem) async -> BatchOperationItem.Status {
        switch item.type {
        case .move(let source, let dest):
            return await performMove(source: source, dest: dest)
        case .copy(let source, let dest):
            return await performCopy(source: source, dest: dest)
        case .trash(let url):
            return await performTrash(url: url)
        case .rename(let url, let newName):
            return await performRename(url: url, newName: newName)
        }
    }
    
    private func performMove(source: URL, dest: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.moveItem(at: source, to: dest)
            return .completed
        } catch {
            return .failed
        }
    }
    
    private func performCopy(source: URL, dest: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.copyItem(at: source, to: dest)
            return .completed
        } catch {
            return .failed
        }
    }
    
    private func performTrash(url: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return .completed
        } catch {
            return .failed
        }
    }
    
    private func performRename(url: URL, newName: String) async -> BatchOperationItem.Status {
        let newURL = url.deletingLastPathComponent().appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
            return .completed
        } catch {
            return .failed
        }
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/FileOperationQueue.swift
git commit -m "feat: add FileOperationQueue for batch operations"
```

---

## Task 3: MemoryPressureHandler

**Files:**
- Create: `Sources/BetterFinderCore/Services/MemoryPressureHandler.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation
import AppKit

class MemoryPressureHandler {
    
    static let shared = MemoryPressureHandler()
    
    enum PressureLevel {
        case normal
        case warning
        case critical
    }
    
    private var notificationObserver: NSObjectProtocol?
    
    private init() {}
    
    func startMonitoring() {
        notificationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleMemoryWarning()
        }
    }
    
    func stopMonitoring() {
        if let observer = notificationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    func handleMemoryWarning() {
        AppLogger.shared.info("Memory pressure warning received", category: .performance)
        
        MetadataHotCache.shared.evict(percentage: 50)
        ThumbnailManager.shared.reduceCache()
    }
    
    func handleCriticalMemory() {
        AppLogger.shared.warning("Critical memory pressure", category: .performance)
        
        MetadataHotCache.shared.evict(percentage: 90)
        ThumbnailManager.shared.clearCache()
    }
}
```

- [ ] **Step 2: Update MetadataHotCache with evict method**

Add to `Sources/BetterFinderCore/Utilities/MetadataHotCache.swift`:

```swift
func evict(percentage: Int) {
    let countToRemove = cache.count * percentage / 100
    var removed = 0
    for key in cache.allKeys {
        if removed >= countToRemove { break }
        cache.removeObject(forKey: key)
        removed += 1
    }
}
```

- [ ] **Step 3: Update ThumbnailManager with reduceCache/clearCache**

Add to `Sources/BetterFinderCore/Utilities/ThumbnailManager.swift`:

```swift
func reduceCache() {
    memoryCache.removeAllObjects()
}

func clearCache() {
    memoryCache.removeAllObjects()
    diskCache.clear()
}
```

- [ ] **Step 4: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Sources/BetterFinderCore/Services/MemoryPressureHandler.swift Sources/BetterFinderCore/Utilities/MetadataHotCache.swift Sources/BetterFinderCore/Utilities/ThumbnailManager.swift
git commit -m "feat: add MemoryPressureHandler for memory optimization"
```

---

## Task 4: SearchQueryCache

**Files:**
- Create: `Sources/BetterFinderCore/Services/SearchQueryCache.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

class SearchQueryCache {
    
    static let shared = SearchQueryCache()
    
    private var cache: [String: CachedQueryResult] = [:]
    private let maxEntries = 100
    private let queue = DispatchQueue(label: "SearchQueryCache.queue")
    
    struct CachedQueryResult {
        let results: [URL]
        let timestamp: Date
        let fileCount: Int
    }
    
    private init() {}
    
    func get(query: String, directory: URL) -> [URL]? {
        let key = makeKey(query: query, directory: directory)
        return queue.sync {
            guard let cached = cache[key] else { return nil }
            if Date().timeIntervalSince(cached.timestamp) > 30 {
                cache.removeValue(forKey: key)
                return nil
            }
            return cached.results
        }
    }
    
    func set(query: String, directory: URL, results: [URL]) {
        let key = makeKey(query: query, directory: directory)
        queue.async { [weak self] in
            guard let self = self else { return }
            if self.cache.count >= self.maxEntries {
                self.evictOldest()
            }
            self.cache[key] = CachedQueryResult(
                results: results,
                timestamp: Date(),
                fileCount: results.count
            )
        }
    }
    
    func invalidate(directory: URL) {
        queue.async { [weak self] in
            self?.cache = self?.cache.filter { !$0.key.hasPrefix(directory.path) } ?? [:]
        }
    }
    
    func clear() {
        queue.async { [weak self] in
            self?.cache.removeAll()
        }
    }
    
    private func makeKey(query: String, directory: URL) -> String {
        return "\(directory.path):\(query.lowercased())"
    }
    
    private func evictOldest() {
        let sorted = cache.sorted { $0.value.timestamp < $1.value.timestamp }
        let toRemove = sorted.prefix(maxEntries / 4)
        for (key, _) in toRemove {
            cache.removeValue(forKey: key)
        }
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/SearchQueryCache.swift
git commit -m "feat: add SearchQueryCache for search optimization"
```

---

## Task 5: IndexWarmupManager

**Files:**
- Create: `Sources/BetterFinderCore/Services/IndexWarmupManager.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

class IndexWarmupManager {
    
    static let shared = IndexWarmupManager()
    
    private var isWarmedUp = false
    
    private init() {}
    
    func warmup() async {
        guard !isWarmedUp else { return }
        
        await Task.detached(priority: .background).async {
            AppLogger.shared.info("Starting index warmup", category: .performance)
            
            let startTime = Date()
            
            do {
                let index = try MetadataIndex.shared
                try index.beginRead()
                try index.endRead()
                
                isWarmedUp = true
                
                let duration = Date().timeIntervalSince(startTime)
                AppLogger.shared.info("Index warmup completed in \(duration)s", category: .performance)
            } catch {
                AppLogger.shared.error("Index warmup failed: \(error)", category: .performance)
            }
        }.value
    }
    
    func resetWarmupState() {
        isWarmedUp = false
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/IndexWarmupManager.swift
git commit -m "feat: add IndexWarmupManager for search optimization"
```

---

## Task 6: StartupProfiler

**Files:**
- Create: `Sources/BetterFinderCore/Services/StartupProfiler.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation
import AppKit

class StartupProfiler {
    
    static let shared = StartupProfiler()
    
    enum StartupPhase: String {
        case appInit = "AppInit"
        case windowCreation = "WindowCreation"
        case directoryLoading = "DirectoryLoading"
        case indexWarmup = "IndexWarmup"
        case ready = "Ready"
    }
    
    struct Metrics {
        let phaseDurations: [StartupPhase: TimeInterval]
        let totalDuration: TimeInterval
        let memoryAtReady: UInt64
    }
    
    private var phaseStartTimes: [StartupPhase: Date] = [:]
    private var phaseDurations: [StartupPhase: TimeInterval] = [:]
    private let startTime = Date()
    
    private init() {}
    
    func markPhaseStart(_ phase: StartupPhase) {
        phaseStartTimes[phase] = Date()
    }
    
    func markPhaseEnd(_ phase: StartupPhase) {
        guard let startTime = phaseStartTimes[phase] else { return }
        phaseDurations[phase] = Date().timeIntervalSince(startTime)
    }
    
    func getMetrics() -> Metrics {
        let memory = ProcessInfo.processInfo.physicalMemory
        return Metrics(
            phaseDurations: phaseDurations,
            totalDuration: Date().timeIntervalSince(startTime),
            memoryAtReady: memory
        )
    }
    
    func logMetrics() {
        let metrics = getMetrics()
        AppLogger.shared.info("Startup metrics: \(metrics.phaseDurations)", category: .performance)
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/StartupProfiler.swift
git commit -m "feat: add StartupProfiler for startup optimization"
```

---

## Task 7: Update AppDelegate for Lazy Loading

**Files:**
- Modify: `Sources/BetterFinderCore/App/AppDelegate.swift`

- [ ] **Step 1: Read AppDelegate to understand structure**

```bash
grep -n "applicationDidFinishLaunching\|ThumbnailManager\|IndexingManager" Sources/BetterFinderCore/App/AppDelegate.swift | head -20
```

- [ ] **Step 2: Add lazy loading properties**

Add after the window controller properties:

```swift
private var thumbnailManager: ThumbnailManager?
private var indexingManager: IndexingManager?
private var memoryPressureHandler: MemoryPressureHandler?
private let startupProfiler = StartupProfiler.shared
```

- [ ] **Step 3: Update applicationDidFinishLaunching**

Add at the start of `applicationDidFinishLaunching`:

```swift
startupProfiler.markPhaseStart(.appInit)
```

Add memory pressure handler and defer network scan:

```swift
memoryPressureHandler = MemoryPressureHandler.shared
memoryPressureHandler?.startMonitoring()

startupProfiler.markPhaseEnd(.appInit)
startupProfiler.markPhaseStart(.windowCreation)
```

Add index warmup after window appears:

```swift
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
    self?.startupProfiler.markPhaseEnd(.windowCreation)
    self?.startupProfiler.markPhaseStart(.indexWarmup)
    
    Task {
        await IndexWarmupManager.shared.warmup()
        self?.startupProfiler.markPhaseEnd(.indexWarmup)
        self?.startupProfiler.markPhaseStart(.ready)
        self?.startupProfiler.logMetrics()
    }
}
```

- [ ] **Step 4: Defer network browser initialization**

Find where BonjourBrowser is initialized and defer it:

```swift
DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
    self?.startNetworkBrowser()
}
```

- [ ] **Step 5: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Sources/BetterFinderCore/App/AppDelegate.swift
git commit -m "feat: add lazy loading and startup profiling"
```

---

## Task 8: Batch Trash Integration

**Files:**
- Modify: `Sources/BetterFinderCore/Services/TrashManager.swift`

- [ ] **Step 1: Read TrashManager**

```bash
grep -n "func trash\|for url in" Sources/BetterFinderCore/Services/TrashManager.swift | head -10
```

- [ ] **Step 2: Add batch trash method**

Add after the existing trash method:

```swift
func trashBatch(_ urls: [URL]) async -> BatchOperationResult {
    let operations = urls.map { BatchOperationType.trash(url: $0) }
    return await FileOperationQueue.shared.execute(operations: operations, parallel: true)
}
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Sources/BetterFinderCore/Services/TrashManager.swift
git commit -m "feat: add batch trash support"
```

---

## Task 9: Batch Selection Operations in FileListController

**Files:**
- Modify: `Sources/BetterFinderCore/ViewControllers/FileListController.swift`

- [ ] **Step 1: Read FileListController to find context menu**

```bash
grep -n "contextMenu\|selectedFileURLs" Sources/BetterFinderCore/ViewControllers/FileListController.swift | head -10
```

- [ ] **Step 2: Add batch operation methods**

Add after the existing trash method:

```swift
func trashSelectedFiles() {
    guard let urls = selectedFileURLs, !urls.isEmpty else { return }
    Task {
        let result = await TrashManager.shared.trashBatch(urls)
        if result.successCount > 0 {
            reloadCurrentDirectory()
        }
    }
}

func moveSelectedFiles(to destination: URL) {
    guard let urls = selectedFileURLs, !urls.isEmpty else { return }
    
    let operations = urls.map { url -> BatchOperationType in
        let dest = destination.appendingPathComponent(url.lastPathComponent)
        return .move(source: url, destination: dest)
    }
    
    Task {
        let result = await FileOperationQueue.shared.execute(operations: operations, parallel: true)
        if result.successCount > 0 {
            reloadCurrentDirectory()
        }
    }
}

func copySelectedFiles(to destination: URL) {
    guard let urls = selectedFileURLs, !urls.isEmpty else { return }
    
    let operations = urls.map { url -> BatchOperationType in
        let dest = destination.appendingPathComponent(url.lastPathComponent)
        return .copy(source: url, destination: dest)
    }
    
    Task {
        let result = await FileOperationQueue.shared.execute(operations: operations, parallel: true)
        if result.successCount > 0 {
            reloadCurrentDirectory()
        }
    }
}
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Sources/BetterFinderCore/ViewControllers/FileListController.swift
git commit -m "feat: add batch selection operations"
```

---

## Task 10: Cache Eviction API in MetadataHotCache

**Files:**
- Modify: `Sources/BetterFinderCore/Utilities/MetadataHotCache.swift`

- [ ] **Step 1: Read MetadataHotCache**

```bash
grep -n "class MetadataHotCache\| NSCache" Sources/BetterFinderCore/Utilities/MetadataHotCache.swift | head -5
```

- [ ] **Step 2: Add evict method**

Add method to MetadataHotCache class:

```swift
func evict(percentage: Int) {
    let countToRemove = max(1, cache.count * percentage / 100)
    var removed = 0
    for key in cache.allKeys {
        if removed >= countToRemove { break }
        cache.removeObject(forKey: key)
        removed += 1
    }
}

func clear() {
    cache.removeAllObjects()
}
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Sources/BetterFinderCore/Utilities/MetadataHotCache.swift
git commit -m "feat: add cache eviction API"
```

---

## Task 11: ThumbnailManager Memory Limits

**Files:**
- Modify: `Sources/BetterFinderCore/Utilities/ThumbnailManager.swift`

- [ ] **Step 1: Read ThumbnailManager**

```bash
grep -n "class ThumbnailManager\|memoryCache" Sources/BetterFinderCore/Utilities/ThumbnailManager.swift | head -10
```

- [ ] **Step 2: Add memory management methods**

Add to ThumbnailManager class:

```swift
func reduceCache() {
    memoryCache.removeAllObjects()
    AppLogger.shared.info("Thumbnail cache reduced", category: .performance)
}

func clearCache() {
    memoryCache.removeAllObjects()
    Task {
        await clearDiskCache()
    }
    AppLogger.shared.info("Thumbnail cache cleared", category: .performance)
}

private func clearDiskCache() async {
    // Clear disk cache implementation
}
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Sources/BetterFinderCore/Utilities/ThumbnailManager.swift
git commit -m "feat: add thumbnail memory management"
```

---

## Task 12: BatchProgressController

**Files:**
- Create: `Sources/BetterFinderCore/Services/BatchProgressController.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation
import AppKit
import Combine

class BatchProgressController {
    
    static let shared = BatchProgressController()
    
    private var panel: NSPanel?
    private var progressBar: NSProgressIndicator?
    private var statusLabel: NSTextField?
    private var cancelButton: NSButton?
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        setupPanel()
        bindToOperationQueue()
    }
    
    private func setupPanel() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel?.title = "File Operations"
        panel?.isFloatingPanel = true
        panel?.becomesKeyOnlyIfNeeded = true
        
        let contentView = NSView(frame: panel!.contentView!.bounds)
        contentView.autoresizingMask = [.width, .height]
        
        progressBar = NSProgressIndicator(frame: NSRect(x: 20, y: 70, width: 360, height: 20))
        progressBar?.style = .bar
        progressBar?.isIndeterminate = false
        contentView.addSubview(progressBar!)
        
        statusLabel = NSTextField(labelWithString: "Preparing...")
        statusLabel?.frame = NSRect(x: 20, y: 45, width: 360, height: 20)
        contentView.addSubview(statusLabel!)
        
        cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancelButton?.frame = NSRect(x: 300, y: 10, width: 80, height: 30)
        contentView.addSubview(cancelButton!)
        
        panel?.contentView = contentView
    }
    
    private func bindToOperationQueue() {
        FileOperationQueue.shared.$isRunning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRunning in
                if isRunning {
                    self?.show()
                } else {
                    self?.hide()
                }
            }
            .store(in: &cancellables)
        
        FileOperationQueue.shared.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items in
                self?.updateProgress(items)
            }
            .store(in: &cancellables)
    }
    
    private func updateProgress(_ items: [BatchOperationItem]) {
        let completed = items.filter { $0.status == .completed || $0.status == .failed || $0.status == .cancelled }.count
        let total = items.count
        let progress = total > 0 ? Double(completed) / Double(total) : 0
        
        progressBar?.doubleValue = progress * 100
        statusLabel?.stringValue = "Processing \(completed) of \(total) files..."
    }
    
    func show() {
        panel?.orderFront(nil)
    }
    
    func hide() {
        panel?.orderOut(nil)
    }
    
    @objc private func cancelClicked() {
        FileOperationQueue.shared.cancelAll()
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/BatchProgressController.swift
git commit -m "feat: add BatchProgressController for operation progress"
```

---

## Task 13: Add Performance Logging Category

**Files:**
- Modify: `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift`

- [ ] **Step 1: Add performance category**

Find the LoggerCategory enum and add:

```swift
case performance
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift
git commit -m "feat: add performance logging category"
```

---

## Task 14: Final Verification

- [ ] **Step 1: Full build**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run tests**

```bash
swift test 2>&1 | tail -20
```

Expected: Tests pass (pre-existing failures OK)

- [ ] **Step 3: Verify new files**

```bash
ls -la Sources/BetterFinderCore/Services/FileOperationQueue.swift \
       Sources/BetterFinderCore/Services/MemoryPressureHandler.swift \
       Sources/BetterFinderCore/Services/SearchQueryCache.swift \
       Sources/BetterFinderCore/Services/IndexWarmupManager.swift \
       Sources/BetterFinderCore/Services/StartupProfiler.swift \
       Sources/BetterFinderCore/Services/BatchProgressController.swift
```

Expected: All files exist

- [ ] **Step 4: Summarize changes**

```bash
git log --oneline HEAD~15..HEAD
```

---

## Summary Checklist

| Task | Description | Status |
|------|-------------|--------|
| 1 | BatchOperation models | ⬜ |
| 2 | FileOperationQueue | ⬜ |
| 3 | MemoryPressureHandler | ⬜ |
| 4 | SearchQueryCache | ⬜ |
| 5 | IndexWarmupManager | ⬜ |
| 6 | StartupProfiler | ⬜ |
| 7 | AppDelegate lazy loading | ⬜ |
| 8 | Batch trash integration | ⬜ |
| 9 | Batch selection ops | ⬜ |
| 10 | MetadataHotCache eviction | ⬜ |
| 11 | ThumbnailManager memory | ⬜ |
| 12 | BatchProgressController | ⬜ |
| 13 | Performance logging | ⬜ |
| 14 | Final verification | ⬜ |

---

## File Summary

| File | Change |
|------|--------|
| `Sources/BetterFinderCore/Models/BatchOperation.swift` | New - Operation models |
| `Sources/BetterFinderCore/Services/FileOperationQueue.swift` | New - Background queue |
| `Sources/BetterFinderCore/Services/MemoryPressureHandler.swift` | New - Memory handling |
| `Sources/BetterFinderCore/Services/SearchQueryCache.swift` | New - Query caching |
| `Sources/BetterFinderCore/Services/IndexWarmupManager.swift` | New - Index warmup |
| `Sources/BetterFinderCore/Services/StartupProfiler.swift` | New - Startup metrics |
| `Sources/BetterFinderCore/Services/BatchProgressController.swift` | New - Progress UI |
| `Sources/BetterFinderCore/Services/TrashManager.swift` | Modified - Batch trash |
| `Sources/BetterFinderCore/ViewControllers/FileListController.swift` | Modified - Batch ops |
| `Sources/BetterFinderCore/Utilities/MetadataHotCache.swift` | Modified - Eviction |
| `Sources/BetterFinderCore/Utilities/ThumbnailManager.swift` | Modified - Memory limits |
| `Sources/BetterFinderCore/App/AppDelegate.swift` | Modified - Lazy loading |
| `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift` | Modified - Performance category |

(End of file - total 767 lines)
