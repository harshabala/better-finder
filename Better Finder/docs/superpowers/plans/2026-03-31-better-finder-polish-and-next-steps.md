# Better Finder: Polish Plan & Next Steps Implementation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix build errors, complete the polish plan (chunks 1-4), then execute next-steps priorities for scroll KPI, memory/CPU KPI, and reliability telemetry.

**Architecture:** Fix build-blocking errors first, then implement incremental polish improvements following the existing plan structure. Next-steps items add new KPI telemetry infrastructure.

**Tech Stack:** Swift 5.9, SPM, AppKit, Metal, Xcode MetricKit

---

## Pre-flight: Verify Build Baseline

- [ ] **Step 1: Capture current build errors**

Run from project root:
```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | grep -E "error:" | head -20
```

Expected output (3 errors in MainWindowController.swift):
```
Sources/BetterFinderCore/Views/MainWindowController.swift:843:59: error: cannot use optional chaining on non-optional value
Sources/BetterFinderCore/Views/MainWindowController.swift:860:42: error: reference to member 'width' cannot be resolved
Sources/BetterFinderCore/Views/MainWindowController.swift:860:50: error: reference to member 'height' cannot be resolved
```

---

## Phase 1: Build Fixes

### Task 1: Fix MainWindowController.swift Build Errors

**Files:**
- Modify: `Sources/BetterFinderCore/Views/MainWindowController.swift:843`
- Modify: `Sources/BetterFinderCore/Views/MainWindowController.swift:860`

- [ ] **Step 1: Read the problematic code section**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
sed -n '840,875p' Sources/BetterFinderCore/Views/MainWindowController.swift
```

- [ ] **Step 2: Fix line 843 - remove optional chaining**

The `contentItem.viewController` is `NSViewController` (non-optional), so `?.` is invalid. Change:
```swift
guard let contentView = contentItem.viewController?.view else {
```
To:
```swift
guard let contentView = contentItem.viewController.view else {
```

- [ ] **Step 3: Fix line 860 - add contextual type for autoresizingMask**

Change:
```swift
overlayView.autoresizingMask = [.width, .height]
```
To:
```swift
overlayView.autoresizingMask = [.width, .height] as NSAutoresizingMaskOptions
```

- [ ] **Step 4: Rebuild to verify fix**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit build fix**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Views/MainWindowController.swift
git commit -m "fix: resolve optional chaining and autoresizingMask errors in MainWindowController"
```

---

### Task 2: Verify Quality Gate Passes

- [ ] **Step 1: Run quality gate**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh
```

Expected: All steps pass

- [ ] **Step 2: Run smoke launch**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh --smoke-launch
```

Expected: App launches cleanly, check `/tmp/betterfinder-smoke.log`

---

## Phase 2: Complete Existing Polish Plan (Chunks 1-4)

### Task 3: Chunk 1 - Build Fixes (AsyncFileManager, MetalListRenderer)

**Files:**
- Modify: `Sources/BetterFinderCore/Managers/AsyncFileManager.swift:140`
- Modify: `Sources/BetterFinderCore/Views/Modern/Metal/MetalListRenderer.swift:785`

- [ ] **Step 1: Attempt build to identify current errors**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | head -60
```

If no errors from AsyncFileManager or MetalListRenderer, skip to Task 4.

- [ ] **Step 2: If AsyncFileManager error - fix scope issue**

The debug log at line 140 references `allFiles` which may be out of scope. Move the logging inside the scope where `allFiles` is defined:

```swift
// Capture count before scope ends
let totalCount = allFiles.count
```

Change the debug log to use `totalCount`.

- [ ] **Step 3: If MetalListRenderer error - fix Bundle.module fallback**

Replace the `Bundle.module` call with robust fallback:

```swift
static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState? {
    let library: MTLLibrary? = {
        let bundleName = "BetterFinder_BetterFinderCore"
        let candidates = [
            Bundle.main.resourceURL,
            Bundle.main.bundleURL
        ]
        for candidate in candidates {
            if let bundleURL = candidate?.appendingPathComponent(bundleName + ".bundle"),
               let resourceBundle = Bundle(url: bundleURL),
               let lib = try? device.makeDefaultLibrary(bundle: resourceBundle) {
                return lib
            }
        }
        return device.makeDefaultLibrary()
    }()

    guard let library else {
        DebugLogger.shared.log("MetalListRenderer: Failed to load Metal library")
        return nil
    }
    // ... rest of function
}
```

- [ ] **Step 4: Rebuild to verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 5: Commit if changes made**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Managers/AsyncFileManager.swift Sources/BetterFinderCore/Views/Modern/Metal/MetalListRenderer.swift
git commit -m "fix: resolve AsyncFileManager scope error and MetalListRenderer Bundle.module fallback"
```

---

### Task 4: Chunk 2 - Layout Proportions & Resize Behavior

**Files:**
- Modify: `Sources/BetterFinderCore/Views/MainWindowController.swift:112` (inspector collapse)
- Modify: `Sources/BetterFinderCore/Views/MainWindowController.swift:183-207` (split positions)
- Modify: `Sources/BetterFinderCore/Views/PaneController.swift:52-56` (padding)
- Modify: `Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift` (debounce)

- [ ] **Step 1: Collapse inspector by default**

Find `setupSplitView()` and change:
```swift
inspectorItem.isCollapsed = false
```
To:
```swift
inspectorItem.isCollapsed = true
```

- [ ] **Step 2: Improve initial split positions**

Replace `applyInitialSplitPositions()` with:
```swift
private func applyInitialSplitPositions() {
    let splitView = splitViewController.splitView
    splitView.layoutSubtreeIfNeeded()

    var totalWidth = splitView.bounds.width
    if totalWidth <= 0 {
        totalWidth = window?.contentLayoutRect.width ?? window?.frame.width ?? 0
    }

    guard totalWidth > 0 else {
        DispatchQueue.main.async { [weak self] in
            self?.applyInitialSplitPositions()
        }
        return
    }

    let sidebarWidth: CGFloat = 220
    splitView.setPosition(sidebarWidth, ofDividerAt: 0)

    if inspectorItem.isCollapsed {
        // Content takes all remaining space
    } else {
        let inspectorWidth: CGFloat = 280
        let rightDivider = max(sidebarWidth + 400, totalWidth - inspectorWidth)
        splitView.setPosition(rightDivider, ofDividerAt: 1)
    }
}
```

- [ ] **Step 3: Reduce PaneController border padding to 0**

Change in PaneController:
```swift
borderView.topAnchor.constraint(equalTo: view.topAnchor, constant: 0),
borderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 0),
borderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: 0),
borderView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: 0),
borderView.layer?.cornerRadius = 0
```

- [ ] **Step 4: Add debouncing to ModernFileListView resize**

Add property and modify `requestLayoutInvalidation()`:
```swift
private var layoutDebounceItem: DispatchWorkItem?

private func requestLayoutInvalidation() {
    layoutDebounceItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
        guard let self, self.window != nil else { return }
        self.collectionView.collectionViewLayout?.invalidateLayout()
    }
    layoutDebounceItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: item)
}
```

- [ ] **Step 5: Build and verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

- [ ] **Step 6: Commit layout changes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Views/MainWindowController.swift Sources/BetterFinderCore/Views/PaneController.swift Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift
git commit -m "fix: improve layout proportions, collapse inspector by default, debounce resize"
```

---

### Task 5: Chunk 3 - Loading Speed & Sidebar Reliability

**Files:**
- Modify: `Sources/BetterFinderCore/ViewControllers/FileListController.swift:298-323` (defer overlay)
- Modify: `Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift:155-163` (default favorites)

- [ ] **Step 1: Add overlayShowWorkItem property**

Add near other state properties in FileListController:
```swift
private var overlayShowWorkItem: DispatchWorkItem?
```

- [ ] **Step 2: Modify loadDirectory to defer overlay**

Replace immediate `loadingOverlay.show()` with deferred show:
```swift
overlayShowWorkItem?.cancel()
if animated {
    let item = DispatchWorkItem { [weak self] in
        guard let self, self.isCurrentLoad(generation, url: url) else { return }
        self.loadingOverlay.show()
    }
    overlayShowWorkItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
    scheduleLoadSafetyTimeout(for: url, generation: generation)
}
```

- [ ] **Step 3: Cancel deferred overlay when data arrives**

Add `self.overlayShowWorkItem?.cancel()` before every `self.loadingOverlay.hide()` call.

- [ ] **Step 4: Also cancel at top of loadDirectory**

Add `overlayShowWorkItem?.cancel()` where `loadTask?.cancel()` is called.

- [ ] **Step 5: Add default favorites on first launch**

Modify `loadFavorites()` in ModernSidebarView:
```swift
private func loadFavorites() {
    if let data = UserDefaults.standard.array(forKey: "Favorites") as? [String] {
        for path in data {
            let url = URL(fileURLWithPath: path)
            let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
            favoritesSection.addItem(item)
        }
    } else {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaults: [(String, URL)] = [
            ("Desktop", home.appendingPathComponent("Desktop")),
            ("Documents", home.appendingPathComponent("Documents")),
            ("Downloads", home.appendingPathComponent("Downloads"))
        ]
        var paths: [String] = []
        for (name, url) in defaults {
            if FileManager.default.fileExists(atPath: url.path) {
                let item = SidebarItem(name: name, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
                favoritesSection.addItem(item)
                paths.append(url.path)
            }
        }
        UserDefaults.standard.set(paths, forKey: "Favorites")
    }
}
```

- [ ] **Step 6: Build and verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

- [ ] **Step 7: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/ViewControllers/FileListController.swift Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift
git commit -m "fix: defer loading overlay for fast dirs, seed default favorites on first launch"
```

---

### Task 6: Chunk 4 - Final Verification

- [ ] **Step 1: Run full quality gate**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh
```

- [ ] **Step 2: Run smoke launch test**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh --smoke-launch
cat /tmp/betterfinder-smoke.log
```

- [ ] **Step 3: Clean up duplicate files (optional)**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
rm -f "Sources/BetterFinderCore/Managers/SharedIndexMap 2.swift"
rm -f "Sources/BetterFinderCore/Views/MetalShell/MetalShellRenderer 2.swift"
rm -f "Sources/BetterFinderCore/Views/MetalShell/MetalShellView 2.swift"
```

Remove `exclude:` entries from `Package.swift` for these deleted files.

- [ ] **Step 4: Final commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add -A
git commit -m "chore: complete polish plan chunks 1-4"
```

---

## Phase 3: Next-Steps Priorities

### Task 7: Repo Hygiene (already done, verify)

- [ ] **Step 1: Verify git status is clean**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git status
```

Expected: No untracked build artifacts

- [ ] **Step 2: Check .gitignore is comprehensive**

Review `.gitignore` includes:
- `.build/`
- `*.build/`
- `*.o`
- `*.d`
- `*.dia`
- `*.dSYM/`
- `*.product/`
- `*.lock` (except Package.resolved)
- `*.generated.swift`
- `launchd/*.plist` (user-specific)
- `*.pem` / `*.key`
- macOS-specific: `.DS_Store`, `*.swp`

---

### Task 8: Scroll KPI - Frame Rate Sampling

**Files:**
- Create: `Sources/BetterFinderCore/Managers/PerformanceTelemetry.swift` (new)
- Modify: `Sources/BetterFinderCore/Views/Modern/MetalFileListView.swift` (add sampling)
- Modify: `Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift` (add sampling)

- [ ] **Step 1: Create PerformanceTelemetry manager**

```swift
import Foundation
import Combine

public class PerformanceTelemetry: ObservableObject {
    public static let shared = PerformanceTelemetry()
    
    @Published public var currentFPS: Double = 60.0
    @Published public var droppedFrames: Int = 0
    
    private var displayLink: CVDisplayLink?
    private var frameCount: Int = 0
    private var lastTimestamp: CFTimeInterval = 0
    private let telemetryQueue = DispatchQueue(label: "com.betterfinder.telemetry")
    
    private init() {}
    
    public func start() {
        // Wire up CVDisplayLink for frame sampling
        var link: CVDisplayLink?
        CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard let displayLink = link else { return }
        
        self.displayLink = displayLink
        
        let callback: CVDisplayLinkOutputCallback = { _, timestamp, _, _, _, userInfo -> CVReturn in
            let telemetry = Unmanaged<PerformanceTelemetry>.fromOpaque(userInfo!).takeUnretainedValue()
            telemetry.tick(timestamp: timestamp)
            return kCVReturnSuccess
        }
        
        CVDisplayLinkSetOutputCallback(displayLink, callback, Unmanaged.passUnretained(self).toOpaque())
        CVDisplayLinkStart(displayLink)
    }
    
    private func tick(timestamp: CVTimeStamp) {
        let currentTime = Double(timestamp.videoTime) / Double(timestamp.videoTimeScale)
        
        if lastTimestamp > 0 {
            let delta = currentTime - lastTimestamp
            let fps = 1.0 / delta
            telemetryQueue.async { [weak self] in
                DispatchQueue.main.async {
                    self?.currentFPS = fps
                    if fps < 55 { self?.droppedFrames += 1 }
                }
            }
        }
        
        lastTimestamp = currentTime
    }
    
    public func stop() {
        displayLink.map { CVDisplayLinkStop($0) }
        displayLink = nil
    }
}
```

- [ ] **Step 2: Add FPS reporting to MetalFileListView**

In scroll/delegate methods, emit:
```swift
PerformanceTelemetry.shared.currentFPS
```

- [ ] **Step 3: Add scroll KPI to quality gate**

Modify `scripts/quality_gate.sh` to include:
```bash
# Scroll FPS check
# Run scroll benchmark and verify FPS >= 55
```

- [ ] **Step 4: Build and verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Managers/PerformanceTelemetry.swift
git commit -m "feat: add PerformanceTelemetry with CVDisplayLink frame sampling"
```

---

### Task 9: Memory/CPU KPI

**Files:**
- Modify: `Sources/BetterFinderCore/Managers/SystemStatsManager.swift` (if exists)
- Create: `Sources/BetterFinderCore/Managers/ResourceMonitor.swift` (new)

- [ ] **Step 1: Create ResourceMonitor**

```swift
import Foundation
import Darwin

public class ResourceMonitor {
    public static let shared = ResourceMonitor()
    
    public struct Stats {
        public var memoryMB: Int = 0
        public var cpuPercent: Double = 0
        public var timestamp: Date = Date()
    }
    
    private var timer: Timer?
    private var previousCPU: UInt64 = 0
    private var previousSystem: UInt64 = 0
    
    private init() {}
    
    public func start(interval: TimeInterval = 1.0, callback: @escaping (Stats) -> Void) {
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let stats = self.collect()
            callback(stats)
        }
    }
    
    public func stop() {
        timer?.invalidate()
        timer = nil
    }
    
    private func collect() -> Stats {
        var stats = Stats()
        
        // Memory
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            stats.memoryMB = Int(info.resident_size / 1024 / 1024)
        }
        
        // CPU
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        var numCPUs: natural_t = 0
        let err = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCPUInfo)
        if err == KERN_SUCCESS, let info = cpuInfo {
            var total: UInt64 = 0
            for i in 0..<Int(numCPUs) {
                let offset = Int(CPU_STATE_MAX) * i
                let user = UInt64(info[offset + Int(CPU_STATE_USER)])
                let system = UInt64(info[offset + Int(CPU_STATE_SYSTEM)])
                let idle = UInt64(info[offset + Int(CPU_STATE_IDLE)])
                total += user + system + idle
            }
            
            if previousSystem > 0 {
                let deltaTotal = total - previousSystem
                let deltaIdle = info[Int(CPU_STATE_IDLE)] - UInt32(previousCPU)
                if deltaTotal > 0 {
                    stats.cpuPercent = Double(deltaTotal - UInt64(deltaIdle)) / Double(deltaTotal) * 100.0
                }
            }
            previousSystem = total
            previousCPU = UInt64(info[Int(CPU_STATE_IDLE)])
        }
        
        return stats
    }
}
```

- [ ] **Step 2: Wire into benchmark runs**

Modify benchmark harness to capture memory/CPU during runs.

- [ ] **Step 3: Build and verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

- [ ] **Step 4: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Managers/ResourceMonitor.swift
git commit -m "feat: add ResourceMonitor for memory/CPU KPI collection"
```

---

### Task 10: Reliability Telemetry - File Operations

**Files:**
- Modify: `Sources/BetterFinderCore/Managers/FileOperationHistory.swift` (add telemetry)
- Create: `Sources/BetterFinderCore/Managers/OperationTelemetry.swift` (new)

- [ ] **Step 1: Create OperationTelemetry**

```swift
import Foundation

public class OperationTelemetry {
    public static let shared = OperationTelemetry()
    
    public enum OperationType: String {
        case copy = "fileop.copy"
        case move = "fileop.move"
        case rename = "fileop.rename"
        case trash = "fileop.trash"
        case undo = "fileop.undo"
        case redo = "fileop.redo"
    }
    
    public struct Event: Codable {
        public let name: String
        public let timestamp: Date
        public let success: Bool
        public let durationMs: Double
        public let sourcePath: String?
        public let destPath: String?
        
        public init(type: OperationType, success: Bool, durationMs: Double, sourcePath: String? = nil, destPath: String? = nil) {
            self.name = type.rawValue
            self.timestamp = Date()
            self.success = success
            self.durationMs = durationMs
            self.sourcePath = sourcePath
            self.destPath = destPath
        }
    }
    
    private let queue = DispatchQueue(label: "com.betterfinder.oplog")
    private var events: [Event] = []
    
    private init() {}
    
    public func record(type: OperationType, success: Bool, durationMs: Double, sourcePath: String? = nil, destPath: String? = nil) {
        let event = Event(type: type, success: success, durationMs: durationMs, sourcePath: sourcePath, destPath: destPath)
        queue.async { [weak self] in
            self?.events.append(event)
        }
    }
    
    public func flush() -> [Event] {
        var result: [Event] = []
        queue.sync { 
            result = events
            events.removeAll()
        }
        return result
    }
    
    public func successRate() -> Double {
        let all = flush()
        guard !all.isEmpty else { return 1.0 }
        let successful = all.filter { $0.success }.count
        return Double(successful) / Double(all.count)
    }
}
```

- [ ] **Step 2: Instrument file operations**

In file operation methods (copy, move, rename, trash), wrap with:
```swift
let start = Date()
// ... perform operation ...
let duration = Date().timeIntervalSince(start) * 1000
OperationTelemetry.shared.record(type: .copy, success: success, durationMs: duration, sourcePath: src, destPath: dst)
```

- [ ] **Step 3: Add success rate to quality gate**

```bash
# File operation success rate check
# Verify >= 99.9% success rate
```

- [ ] **Step 4: Build and verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

- [ ] **Step 5: Commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Managers/OperationTelemetry.swift
git commit -m "feat: add OperationTelemetry for file operation reliability tracking"
```

---

## Phase 4: Final Verification

### Task 11: Complete Quality Gate Run

- [ ] **Step 1: Run full quality gate with all new KPIs**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh
```

Expected: All steps pass including new scroll/memory/CPU/reliability checks

- [ ] **Step 2: Update KPI documentation**

Update `docs/quality/polish-kpi-and-gap-framework.md` with achieved metrics.

- [ ] **Step 3: Final commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add -A
git commit -m "feat: complete all next-steps priorities with KPI telemetry"
```

---

## Summary Checklist

| Phase | Task | Status |
|-------|------|--------|
| 1 | Task 1: Fix MainWindowController.swift | ⬜ |
| 1 | Task 2: Verify Quality Gate | ⬜ |
| 2 | Task 3: Chunk 1 - Build Fixes | ⬜ |
| 2 | Task 4: Chunk 2 - Layout & Resize | ⬜ |
| 2 | Task 5: Chunk 3 - Loading Speed | ⬜ |
| 2 | Task 6: Chunk 4 - Final Verification | ⬜ |
| 3 | Task 7: Repo Hygiene | ⬜ |
| 3 | Task 8: Scroll KPI | ⬜ |
| 3 | Task 9: Memory/CPU KPI | ⬜ |
| 3 | Task 10: Reliability Telemetry | ⬜ |
| 4 | Task 11: Final Quality Gate | ⬜ |

---

## Project Stats

- **Total Tasks:** 11
- **Estimated Completion:** ~2-4 hours (build fixes are quick, KPI infrastructure takes longer)
- **Risk:** Low - build fixes are straightforward, KPI work is additive
