# Better Finder: Build Fixes, Layout Polish & Performance

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix build errors, improve layout proportions and resize behavior, and make content loading feel instant.

**Architecture:** Fix two compile errors blocking the build, then tune NSSplitView proportions and PaneController padding so the window feels spacious on launch. Defer the loading overlay so fast directories never flash a spinner. All changes are in `Sources/BetterFinderCore/`.

**Tech Stack:** Swift 5.9, SPM, AppKit, Metal

**Project root:** `/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder`

**Build command:** `swift build --disable-sandbox` (from project root)

**Test command:** `./scripts/quality_gate.sh` (from project root)

---

## Chunk 1: Build Fixes

### Task 1: Fix AsyncFileManager compile error

The debug log at line 140 references `allFiles` which is in scope (it's defined at line 99 inside the same `do` block). However the `build_error.txt` shows it failing at line 121 — this is a stale error from an older version of the file. The current code at line 140 looks correct. We need to verify the build and fix if it still fails.

**Files:**
- Modify: `Sources/BetterFinderCore/Managers/AsyncFileManager.swift:140`

- [ ] **Step 1: Attempt build to identify current errors**

Run from project root:
```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | head -60
```

If `AsyncFileManager.swift` error persists, the `allFiles` variable may be out of scope in the actual on-disk file (the error log showed line 121, not line 140). Check the actual file content at the error line and fix the scope issue.

- [ ] **Step 2: Fix the error (if present)**

The fix depends on what the build reports. If `allFiles` is referenced outside its defining scope, move the debug log inside the `do` block where `allFiles` is defined, or capture the count before the scope ends:

```swift
// Before the scope ends, capture what we need for logging
let totalCount = allFiles.count

// ... after scope ...
DebugLogger.shared.log("AsyncFileManager: Finished loading \(directoryPath). Items: \(totalCount)")
```

- [ ] **Step 3: Rebuild to verify fix**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | head -60
```

Expected: No error from `AsyncFileManager.swift`.

### Task 2: Fix MetalListRenderer Bundle.module error

`Bundle.module` is only synthesized by SPM when the target has `resources:` declared. `MetalListRenderer.swift` is in `BetterFinderCore` which does have resources, but the error suggests `Bundle.module` isn't being found. This happens when the target is a `.target` (library) — SPM generates `Bundle.module` as an internal accessor, but `MetalListRenderer.swift` may be using it from a context where it's not visible, or the build cache is stale.

**Files:**
- Modify: `Sources/BetterFinderCore/Views/Modern/Metal/MetalListRenderer.swift:785`

- [ ] **Step 1: Fix Bundle.module usage**

Replace the `Bundle.module` call with a more robust approach that falls back to the main bundle:

```swift
static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState? {
    // Try module bundle first (SPM), then main bundle (Xcode), then default library
    let library: MTLLibrary? = {
        // SPM resource bundle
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
        // Fallback: default library (works when .metal files are in the app target)
        return device.makeDefaultLibrary()
    }()

    guard let library else {
        DebugLogger.shared.log("MetalListRenderer: Failed to load Metal library from any bundle.")
        print("MetalListRenderer: Failed to load Metal library.")
        return nil
    }
```

- [ ] **Step 2: Rebuild to verify fix**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | head -60
```

Expected: No error from `MetalListRenderer.swift`.

- [ ] **Step 3: Commit build fixes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Managers/AsyncFileManager.swift Sources/BetterFinderCore/Views/Modern/Metal/MetalListRenderer.swift
git commit -m "fix: resolve AsyncFileManager scope error and MetalListRenderer Bundle.module fallback"
```

---

## Chunk 2: Layout Proportions & Resize Behavior

### Task 3: Collapse inspector by default

The inspector panel eats 250px+ on launch, cramping the content area. Most users don't need it open immediately.

**Files:**
- Modify: `Sources/BetterFinderCore/Views/MainWindowController.swift:112`

- [ ] **Step 1: Change inspector default to collapsed**

In `setupSplitView()`, change:
```swift
inspectorItem.isCollapsed = false
```
to:
```swift
inspectorItem.isCollapsed = true
```

- [ ] **Step 2: Build to verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

### Task 4: Reduce PaneController border padding

The 6px padding on all sides of PaneController wastes 12px horizontally and 12px vertically. Reduce to 2px for a tighter, more professional feel — or 0px when in single-pane mode (no border needed).

**Files:**
- Modify: `Sources/BetterFinderCore/Views/PaneController.swift:52-56`

- [ ] **Step 1: Reduce padding constants**

Change the borderView constraints from:
```swift
NSLayoutConstraint.activate([
    borderView.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
    borderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
    borderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
    borderView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
```
to:
```swift
NSLayoutConstraint.activate([
    borderView.topAnchor.constraint(equalTo: view.topAnchor, constant: 0),
    borderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 0),
    borderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: 0),
    borderView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: 0),
```

Also remove the corner radius since it's no longer a bordered card:
```swift
borderView.layer?.cornerRadius = 0
```

- [ ] **Step 2: Build to verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

### Task 5: Improve initial split positions

The sidebar starts at exactly `sidebarMinWidth` (200px), which looks cramped. Give it a comfortable default. Also handle the case where the inspector is collapsed so content gets the full remaining width.

**Files:**
- Modify: `Sources/BetterFinderCore/Views/MainWindowController.swift:183-207`

- [ ] **Step 1: Improve applyInitialSplitPositions**

Replace the `applyInitialSplitPositions()` method:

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

    // Sidebar gets a comfortable 220px (between min 200 and max 300)
    let sidebarWidth: CGFloat = 220
    splitView.setPosition(sidebarWidth, ofDividerAt: 0)

    // If inspector is collapsed, only one divider matters
    if inspectorItem.isCollapsed {
        // Content takes all remaining space — no second divider to set
    } else {
        let inspectorWidth: CGFloat = 280
        let rightDivider = max(sidebarWidth + 400, totalWidth - inspectorWidth)
        splitView.setPosition(rightDivider, ofDividerAt: 1)
    }
}
```

- [ ] **Step 2: Build to verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

### Task 6: Fix resize reflow — debounce layout invalidation

`ModernFileListView.layout()` calls `requestLayoutInvalidation()` on every resize if item size changes. This can cause chained relayouts. Add debouncing.

**Files:**
- Modify: `Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift`

- [ ] **Step 1: Find and read the requestLayoutInvalidation method**

Read the file to find the current `requestLayoutInvalidation()` implementation.

- [ ] **Step 2: Add debouncing to layout invalidation**

Add a debounce work item property and modify `requestLayoutInvalidation()`:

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

This coalesces multiple resize events into a single layout pass (one frame at 60fps).

- [ ] **Step 3: Build to verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

- [ ] **Step 4: Commit layout changes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/Views/MainWindowController.swift Sources/BetterFinderCore/Views/PaneController.swift Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift
git commit -m "fix: improve layout proportions, collapse inspector by default, debounce resize"
```

---

## Chunk 3: Loading Speed & Sidebar Reliability

### Task 7: Defer loading overlay to avoid flash on fast loads

Currently `LoadingOverlay.show()` is called immediately when navigating. For local directories that load in <200ms, this creates a distracting flash. Defer the overlay so it only appears if loading takes more than 200ms.

**Files:**
- Modify: `Sources/BetterFinderCore/ViewControllers/FileListController.swift:298-323`

- [ ] **Step 1: Add a delayed show mechanism**

Add a property for the delayed overlay work item near the other state properties (around line 27):

```swift
private var overlayShowWorkItem: DispatchWorkItem?
```

- [ ] **Step 2: Modify loadDirectory to defer overlay**

In the `loadDirectory` method, replace the immediate overlay show:

Change:
```swift
// Show loading
if animated {
    loadingOverlay.show()
    scheduleLoadSafetyTimeout(for: url, generation: generation)
}
```

To:
```swift
// Defer loading overlay — only show if loading takes > 200ms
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

In the `loadDirectory` Task block, where the first batch hides the overlay (around line 359), also cancel the deferred show:

Change:
```swift
// Hide loading after first batch
if animated && !self.loadingOverlay.isHidden {
    self.loadingOverlay.hide()
}
```

To:
```swift
// Hide loading after first batch
self.overlayShowWorkItem?.cancel()
if animated && !self.loadingOverlay.isHidden {
    self.loadingOverlay.hide()
}
```

Also add `self.overlayShowWorkItem?.cancel()` before every other `self.loadingOverlay.hide()` call in the method (the completion block around line 377 and the error block around line 386).

- [ ] **Step 4: Also cancel at the top of loadDirectory**

At the top of `loadDirectory`, where `loadTask?.cancel()` is called, also add:
```swift
overlayShowWorkItem?.cancel()
```

- [ ] **Step 5: Build to verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

### Task 8: Verify and fix sidebar section loading

The sidebar loads favorites/recents from UserDefaults. If the app hasn't been run before or the keys are empty, the FAVORITES and RECENTS sections show up empty (which looks broken). Add a default set of favorites if none exist.

**Files:**
- Modify: `Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift:155-163`

- [ ] **Step 1: Add default favorites on first launch**

Modify `loadFavorites()` to populate defaults if UserDefaults has no saved favorites:

```swift
private func loadFavorites() {
    if let data = UserDefaults.standard.array(forKey: "Favorites") as? [String] {
        for path in data {
            let url = URL(fileURLWithPath: path)
            let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
            favoritesSection.addItem(item)
        }
    } else {
        // First launch — seed with common directories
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

- [ ] **Step 2: Build to verify**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

- [ ] **Step 3: Commit speed & sidebar changes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add Sources/BetterFinderCore/ViewControllers/FileListController.swift Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift
git commit -m "fix: defer loading overlay for fast dirs, seed default favorites on first launch"
```

---

## Chunk 4: Final Verification

### Task 9: Run full quality gate

- [ ] **Step 1: Run quality gate**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh
```

Expected: All steps pass.

- [ ] **Step 2: Run smoke launch test**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
./scripts/quality_gate.sh --smoke-launch
```

Expected: App launches cleanly and exits after 5 seconds. Check `/tmp/betterfinder-smoke.log` for errors.

- [ ] **Step 3: Clean up duplicate files (optional)**

Remove the duplicate `*2.swift` files that are excluded in Package.swift but clutter the repo:

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
rm "Sources/BetterFinderCore/Managers/SharedIndexMap 2.swift"
rm "Sources/BetterFinderCore/Views/MetalShell/MetalShellRenderer 2.swift"
rm "Sources/BetterFinderCore/Views/MetalShell/MetalShellView 2.swift"
```

Then remove the `exclude:` entries from `Package.swift` since the files no longer exist.

- [ ] **Step 4: Final commit**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
git add -A
git commit -m "chore: remove duplicate files, clean up Package.swift excludes"
```
