# Bundle Configuration & System Integration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Better Finder shippable with proper macOS integration by fixing all critical gaps: Info.plist, Entitlements, URL scheme, Services, inline rename, cut operation, and drag & drop copy.

**Architecture:** Create proper macOS app bundle with Info.plist and entitlements. Add URL scheme handler for `betterfinder://` URLs. Implement NSServicesProvider for Services menu integration. Complete file operations (rename, cut, drag copy).

**Tech Stack:** Swift 5.9, SPM, AppKit, NSAppleEventManager, NSServices

---

## Pre-flight: Verify Build

- [ ] **Step 1: Verify build passes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

---

## Task 1: Create Info.plist

**Files:**
- Create: `Sources/BetterFinder/Info.plist`

- [ ] **Step 1: Create Info.plist**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Better Finder</string>
    <key>CFBundleDisplayName</key>
    <string>Better Finder</string>
    <key>CFBundleIdentifier</key>
    <string>com.betterfinder.BetterFinder</string>
    <key>CFBundleVersion</key>
    <string>1.0.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>BetterFinder</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>$(MACOSX_DEPLOYMENT_TARGET)</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Better Finder. All rights reserved.</string>
    
    <!-- Bundle Document Types -->
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Folder</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.folder</string>
            </array>
        </dict>
    </array>
    
    <!-- URL Scheme -->
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.betterfinder.BetterFinder</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>betterfinder</string>
            </array>
        </dict>
    </array>
    
    <!-- Services -->
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict>
                <key>default</key>
                <string>Open in Better Finder</string>
            </dict>
            <key>NSMessage</key>
            <string>openInBetterFinder</string>
            <key>NSPortName</key>
            <string>BetterFinder</string>
            <key>NSSendTypes</key>
            <array>
                <string>public.file-url</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
```

- [ ] **Step 2: Verify file created**

```bash
ls -la Sources/BetterFinder/Info.plist
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinder/Info.plist
git commit -m "feat: add Info.plist with bundle config, URL scheme, and services"
```

---

## Task 2: Create Entitlements

**Files:**
- Create: `Sources/BetterFinder/BetterFinder.entitlements`

- [ ] **Step 1: Create entitlements file**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <false/>
    <key>com.apple.security.files.user-selected.read-write</key>
    <true/>
    <key>com.apple.security.files.downloads.read-write</key>
    <true/>
</dict>
</plist>
```

- [ ] **Step 2: Verify file created**

```bash
ls -la Sources/BetterFinder/BetterFinder.entitlements
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinder/BetterFinder.entitlements
git commit -m "feat: add entitlements for sandbox and file access"
```

---

## Task 3: Update Package.swift

**Files:**
- Modify: `Package.swift`

- [ ] **Step 1: Read current Package.swift**

```bash
cat Package.swift
```

- [ ] **Step 2: Update BetterFinder target to include Info.plist and entitlements**

Change:
```swift
.executableTarget(
    name: "BetterFinder",
    dependencies: ["BetterFinderCore"],
    path: "Sources/BetterFinder",
    sources: ["main.swift"]
),
```

To:
```swift
.executableTarget(
    name: "BetterFinder",
    dependencies: ["BetterFinderCore"],
    path: "Sources/BetterFinder",
    sources: ["main.swift"],
    info: "Info.plist",
    entitlements: "BetterFinder.entitlements"
),
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | tail -10
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Package.swift
git commit -m "feat: configure Package.swift with Info.plist and entitlements"
```

---

## Task 4: Add URL Scheme Handler

**Files:**
- Modify: `Sources/BetterFinderCore/App/AppDelegate.swift`
- Modify: `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift`

- [ ] **Step 1: Read AppDelegate.swift to find applicationDidFinishLaunching**

```bash
sed -n '27,35p' Sources/BetterFinderCore/App/AppDelegate.swift
```

- [ ] **Step 2: Add notification names to BenchmarkConfiguration**

Add to `Notification.Name` extension:
```swift
static let navigateToURL = Notification.Name("BetterFinder.navigateToURL")
static let openURLsInBetterFinder = Notification.Name("BetterFinder.openURLsInBetterFinder")
```

- [ ] **Step 3: Register URL handler in AppDelegate**

Add to `applicationDidFinishLaunching`:
```swift
// Register for URL events
NSAppleEventManager.shared().setEventHandler(
    self,
    andSelector: #selector(handleURLEvent(_:withReplyEvent:)),
    forEventClass: AEEventClass(kInternetEventClass),
    andEventID: AEEventID(kAEGetURL)
)
```

Add URL handler method:
```swift
@objc private func handleURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
    guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
          let url = URL(string: urlString) else {
        return
    }
    
    switch url.host {
    case "open":
        if let path = url.queryParameters["path"] {
            let fileURL = URL(fileURLWithPath: path)
            NotificationCenter.default.post(name: .navigateToURL, object: fileURL)
        }
    case "search":
        if let query = url.queryParameters["query"] {
            NotificationCenter.default.post(name: .performGlobalSearch, object: query)
        }
    default:
        break
    }
}
```

Add extension for URL query parameters:
```swift
extension URL {
    var queryParameters: [String: String] {
        guard let components = URLComponents(url: self, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: queryItems.compactMap { item in
            guard let value = item.value else { return nil }
            return (item.name, value)
        })
    }
}
```

- [ ] **Step 4: Also register for open URLs notification**

Add to `applicationDidFinishLaunching`:
```swift
// Listen for openURLs from Services
NotificationCenter.default.addObserver(
    self,
    selector: #selector(handleOpenURLs(_:)),
    name: .openURLsInBetterFinder,
    object: nil
)
```

Add handler:
```swift
@objc private func handleOpenURLs(_ notification: Notification) {
    guard let urls = notification.object as? [URL], let firstURL = urls.first else { return }
    NotificationCenter.default.post(name: .navigateToURL, object: firstURL)
}
```

- [ ] **Step 5: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 6: Commit**

```bash
git add Sources/BetterFinderCore/App/AppDelegate.swift Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift
git commit -m "feat: add URL scheme handler for betterfinder:// URLs"
```

---

## Task 5: Implement Inline Rename

**Files:**
- Modify: `Sources/BetterFinderCore/ViewControllers/FileListController.swift`

- [ ] **Step 1: Find contextRename method**

```bash
grep -n "func contextRename" Sources/BetterFinderCore/ViewControllers/FileListController.swift
```

- [ ] **Step 2: Add inline rename implementation**

Add property to store original URL during rename:
```swift
private var originalRenameURL: URL?
private var currentInlineRenameTextField: NSTextField?
```

Replace the empty `contextRename()` method with:
```swift
func contextRename() {
    guard let selectedURL = selectedFileURL else { return }
    
    // Create inline text field
    guard let cellView = selectedFileView as? NSTableCellView,
          let textField = cellView.textField else { return }
    
    let frame = textField.frame
    let renameField = NSTextField(frame: frame)
    renameField.stringValue = selectedURL.lastPathComponent
    renameField.delegate = self
    renameField.tag = 999
    
    // Store original for cancellation
    originalRenameURL = selectedURL
    
    // Replace text field temporarily
    textField.isHidden = true
    cellView.addSubview(renameField)
    renameField.selectText(nil)
    
    currentInlineRenameTextField = renameField
}
```

- [ ] **Step 3: Implement NSTextFieldDelegate**

Add extension:
```swift
extension FileListController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField.tag == 999 else { return }
        
        let newName = textField.stringValue
        textField.removeFromSuperview()
        currentInlineRenameTextField?.isHidden = false
        currentInlineRenameTextField = nil
        
        guard let originalURL = originalRenameURL else { return }
        
        // Check if name changed
        if newName != originalURL.lastPathComponent && !newName.isEmpty && newName.isValidFilename {
            let newURL = originalURL.deletingLastPathComponent().appendingPathComponent(newName)
            
            do {
                try FileManager.default.moveItem(at: originalURL, to: newURL)
                refreshCurrentDirectory()
            } catch {
                AppLogger.shared.error("Rename failed: \(error)", category: .fileOps)
            }
        }
        
        originalRenameURL = nil
    }
}
```

Add validation extension:
```swift
extension String {
    var isValidFilename: Bool {
        !isEmpty &&
        range(of: "[\\\\/:*?\"<>|]", options: .regularExpression) == nil &&
        count <= 255
    }
}
```

- [ ] **Step 4: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 5: Commit**

```bash
git add Sources/BetterFinderCore/ViewControllers/FileListController.swift
git commit -m "feat: implement inline rename with text field"
```

---

## Task 6: Implement Cut Operation

**Files:**
- Modify: `Sources/BetterFinderCore/ViewControllers/FileListController.swift`
- Modify: `Sources/BetterFinderCore/App/AppDelegate.swift`

- [ ] **Step 1: Add cut URLs property**

Add to FileListController:
```swift
private var cutURLs: Set<URL> = []
```

- [ ] **Step 2: Add cutSelection method**

```swift
func cutSelection() {
    guard let selectedURLs = selectedFileURLs, !selectedURLs.isEmpty else { return }
    
    cutURLs = Set(selectedURLs)
    
    // Copy to general pasteboard
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    
    // Write cut flag
    pasteboard.setString("cut", forType: .string)
    
    // Write URLs
    pasteboard.writeObjects(selectedURLs as [NSURL])
    
    // Visual feedback - dim cut items
    updateCutVisualState()
}
```

- [ ] **Step 3: Add updateCutVisualState method**

```swift
func updateCutVisualState() {
    for url in cutURLs {
        if let row = fileURLRow(url) {
            if let cellView = fileListView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView {
                cellView.alphaValue = 0.5
            }
        }
    }
}
```

- [ ] **Step 4: Add clearCutState method**

```swift
func clearCutState() {
    cutURLs.removeAll()
    // Reset all alpha values
    for row in 0..<fileListView.numberOfRows {
        if let cellView = fileListView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView {
            cellView.alphaValue = 1.0
        }
    }
}
```

- [ ] **Step 5: Add paste method for cut**

```swift
func pasteCutFiles() {
    guard !cutURLs.isEmpty else { return }
    
    let destinationURL = currentDirectoryURL
    
    for sourceURL in cutURLs {
        let destURL = destinationURL.appendingPathComponent(sourceURL.lastPathComponent)
        
        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                // Handle conflict - generate unique name
                let uniqueURL = generateUniqueURL(destURL)
                try FileManager.default.moveItem(at: sourceURL, to: uniqueURL)
            } else {
                try FileManager.default.moveItem(at: sourceURL, to: destURL)
            }
        } catch {
            AppLogger.shared.error("Cut/Paste failed: \(error)", category: .fileOps)
        }
    }
    
    clearCutState()
    refreshCurrentDirectory()
}
```

- [ ] **Step 6: Add menu items in AppDelegate**

Add to `setupMenu()` in AppDelegate:
```swift
// Cut
if let cutItem = menu.item(withTitle: "Cut") {
    cutItem.target = self
    cutItem.action = #selector(editCut(_:))
}

// Paste  
if let pasteItem = menu.item(withTitle: "Paste") {
    pasteItem.target = self
    pasteItem.action = #selector(editPaste(_:))
}
```

Add menu actions:
```swift
@objc func editCut(_ sender: Any?) {
    NotificationCenter.default.post(name: .cutSelection, object: nil)
}

@objc func editPaste(_ sender: Any?) {
    NotificationCenter.default.post(name: .pasteCutFiles, object: nil)
}
```

Add notification names to BenchmarkConfiguration:
```swift
static let cutSelection = Notification.Name("BetterFinder.cutSelection")
static let pasteCutFiles = Notification.Name("BetterFinder.pasteCutFiles")
```

Add observers in AppDelegate:
```swift
NotificationCenter.default.addObserver(
    self,
    selector: #selector(handleCutSelection),
    name: .cutSelection,
    object: nil
)

NotificationCenter.default.addObserver(
    self,
    selector: #selector(handlePasteCutFiles),
    name: .pasteCutFiles,
    object: nil
)
```

Add handlers:
```swift
@objc private func handleCutSelection() {
    activeFileListController?.cutSelection()
}

@objc private func handlePasteCutFiles() {
    activeFileListController?.pasteCutFiles()
}
```

- [ ] **Step 7: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 8: Commit**

```bash
git add Sources/BetterFinderCore/ViewControllers/FileListController.swift Sources/BetterFinderCore/App/AppDelegate.swift Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift
git commit -m "feat: implement cut operation with Cmd+X and visual feedback"
```

---

## Task 7: Implement Drag & Drop Copy

**Files:**
- Modify: `Sources/BetterFinderCore/ViewControllers/FileListController.swift`

- [ ] **Step 1: Find drag and drop methods**

```bash
grep -n "NSDraggingDestination\|func drag\|func drop" Sources/BetterFinderCore/ViewControllers/FileListController.swift | head -20
```

- [ ] **Step 2: Implement pasteboardWriterForItemAt**

Add or update:
```swift
func fileListView(_ view: NSView, pasteboardWriterForItemAt index: Int) -> NSPasteboardWriting? {
    guard let url = fileURL(at: index) else { return nil }
    return url as NSURL
}
```

- [ ] **Step 3: Implement validateDrop**

Add or update:
```swift
func fileListView(_ view: NSView, validateDrop info: NSDraggingInfo, proposedIndex index: Int) -> NSDragOperation {
    return .copy
}
```

- [ ] **Step 4: Implement acceptDrop for copy**

Add or update:
```swift
func fileListView(_ view: NSView, acceptDrop info: NSDraggingInfo, at index: Int, dropOperation: NSView.DropOperation) -> Bool {
    guard let items = info.draggingPasteboard.pasteboardItems else { return false }
    
    let destinationURL = currentDirectoryURL
    
    for item in items {
        guard let urlString = item.string(forType: .fileURL),
              let sourceURL = URL(string: urlString) else { continue }
        
        var destURL = destinationURL.appendingPathComponent(sourceURL.lastPathComponent)
        
        // Handle conflicts
        if FileManager.default.fileExists(atPath: destURL.path) {
            destURL = generateUniqueURL(destURL)
        }
        
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
        } catch {
            AppLogger.shared.error("Drop copy failed: \(error)", category: .fileOps)
            return false
        }
    }
    
    refreshCurrentDirectory()
    return true
}
```

- [ ] **Step 5: Add generateUniqueURL helper**

```swift
private func generateUniqueURL(_ url: URL) -> URL {
    let directory = url.deletingLastPathComponent()
    let baseName = url.deletingPathExtension().lastPathComponent
    let ext = url.pathExtension
    
    var counter = 1
    var newURL = url
    
    while FileManager.default.fileExists(atPath: newURL.path) {
        let newName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
        newURL = directory.appendingPathComponent(newName)
        counter += 1
    }
    
    return newURL
}
```

- [ ] **Step 6: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Sources/BetterFinderCore/ViewControllers/FileListController.swift
git commit -m "feat: implement drag & drop copy between volumes"
```

---

## Task 8: Final Verification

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

Expected: All tests pass

- [ ] **Step 3: Verify files created**

```bash
ls -la Sources/BetterFinder/Info.plist Sources/BetterFinder/BetterFinder.entitlements
```

Expected: Both files exist

- [ ] **Step 4: Summarize changes**

```bash
git log --oneline HEAD~8..HEAD
```

---

## Summary Checklist

| Task | Description | Status |
|------|-------------|--------|
| 1 | Create Info.plist | ⬜ |
| 2 | Create Entitlements | ⬜ |
| 3 | Update Package.swift | ⬜ |
| 4 | URL Scheme Handler | ⬜ |
| 5 | Inline Rename | ⬜ |
| 6 | Cut Operation | ⬜ |
| 7 | Drag & Drop Copy | ⬜ |
| 8 | Final Verification | ⬜ |

---

## File Summary

| File | Change |
|------|--------|
| `Sources/BetterFinder/Info.plist` | Create - bundle config, URL scheme, services |
| `Sources/BetterFinder/BetterFinder.entitlements` | Create - sandbox and file access |
| `Package.swift` | Update - include Info.plist and entitlements |
| `AppDelegate.swift` | Add URL handler, cut/paste menu, services |
| `FileListController.swift` | Add inline rename, cut, drag copy |
| `BenchmarkConfiguration.swift` | Add notification names |
