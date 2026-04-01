# Better Finder: Bundle Configuration & System Integration Spec

## Overview

**Goal:** Make Better Finder shippable with proper macOS integration by fixing all critical gaps.

**Scope:**
1. Bundle configuration (Info.plist, Entitlements)
2. URL scheme (`betterfinder://`)
3. Services provider
4. Inline rename
5. Cut operation (Cmd+X)
6. Drag & drop copy

---

## 1. Bundle Configuration

### 1.1 Info.plist

Create `Sources/BetterFinder/Info.plist`:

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
    <key>NSMainNibFile</key>
    <string></string>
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

### 1.2 Entitlements

Create `Sources/BetterFinder/BetterFinder.entitlements`:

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

### 1.3 Package.swift Update

Update `Package.swift` to include Info.plist and entitlements:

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

---

## 2. URL Scheme

### 2.1 Handler Registration

App should handle URLs matching:
- `betterfinder://open?path=/Users/you/Documents`
- `betterfinder://search?query=report`

### 2.2 NSAppleEventManager Handler

In `AppDelegate.applicationDidFinishLaunching`:

```swift
// Register for URL events
NSAppleEventManager.shared().setEventHandler(
    self,
    andSelector: #selector(handleURLEvent(_:withReplyEvent:)),
    forEventClass: AEEventClass(kInternetEventClass),
    andEventID: AEEventID(kAEGetURL)
)
```

### 2.3 URL Handler Method

```swift
@objc func handleURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
    guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
          let url = URL(string: urlString) else {
        return
    }
    
    switch url.host {
    case "open":
        if let path = url.queryParameters["path"] {
            openPath(path)
        }
    case "search":
        if let query = url.queryParameters["query"] {
            performSearch(query)
        }
    default:
        break
    }
}

private func openPath(_ path: String) {
    let url = URL(fileURLWithPath: path)
    // Navigate to folder in active window or new window
    NotificationCenter.default.post(name: .navigateToURL, object: url)
}
```

### 2.4 Query Parameter Extraction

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

---

## 3. Services Provider

### 3.1 NSServicesProvider Protocol

Better Finder should implement `NSServicesProvider` to receive files from other apps via the Services menu.

### 3.2 Service Handler

In `AppDelegate`:

```swift
@objc func openInBetterFinder(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSPasteboard.PasteboardType?>) {
    guard let items = pboard.pasteboardItems else {
        error.pointee = NSPasteboard.PasteboardType("com.betterfinder.error")
        return
    }
    
    var urls: [URL] = []
    for item in items {
        if let urlString = item.string(forType: .fileURL),
           let url = URL(string: urlString) {
            urls.append(url)
        }
    }
    
    if !urls.isEmpty {
        NotificationCenter.default.post(
            name: .openURLsInBetterFinder,
            object: urls
        )
    }
}
```

### 3.3 Register Services

```swift
func applicationDidFinishLaunching(_ notification: Notification) {
    // Register services
    NSApp.servicesProvider = self
    NSUpdateDynamicServices()
}
```

---

## 4. Inline Rename

### 4.1 Current State

`FileListController.contextRename()` exists but is empty.

### 4.2 Implementation

```swift
func contextRename() {
    guard let selectedURL = selectedFileURL else { return }
    
    // Create inline text field
    let rect = selectedFileView.frame
    let textField = NSTextField(frame: rect)
    textField.stringValue = selectedURL.lastPathComponent
    textField.delegate = self
    textField.tag = 999
    
    // Add to view
    selectedFileView.addSubview(textField)
    textField.selectText(nil)
    
    // Store original for cancellation
    originalRenameURL = selectedURL
}
```

### 4.3 Text Field Delegate

```swift
extension FileListController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField.tag == 999 else { return }
        
        let newName = textField.stringValue
        textField.removeFromSuperview()
        
        guard let originalURL = originalRenameURL else { return }
        
        if newName != originalURL.lastPathComponent && !newName.isEmpty {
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

---

## 5. Cut Operation (Cmd+X)

### 5.1 Clipboard Support

Add to `FileListController`:

```swift
private var cutURLs: Set<URL> = []

func cutSelection() {
    guard let selectedURLs = selectedFileURLs, !selectedURLs.isEmpty else { return }
    
    cutURLs = Set(selectedURLs)
    
    // Copy to general pasteboard as file promise
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    
    // Write cut flag
    pasteboard.setString("cut", forType: .string)
    
    // Write URLs
    pasteboard.writeObjects(selectedURLs as [NSURL])
    
    // Visual feedback - dim cut items
    updateCutVisualState()
}

func updateCutVisualState() {
    for url in cutURLs {
        if let view = fileViewForURL(url) {
            view.alphaValue = 0.5
        }
    }
}

func paste() {
    guard !cutURLs.isEmpty else { return }
    
    let destinationURL = currentDirectoryURL
    
    for sourceURL in cutURLs {
        let destURL = destinationURL.appendingPathComponent(sourceURL.lastPathComponent)
        do {
            try FileManager.default.moveItem(at: sourceURL, to: destURL)
        } catch {
            AppLogger.shared.error("Move failed: \(error)", category: .fileOps)
        }
    }
    
    cutURLs.removeAll()
    refreshCurrentDirectory()
}

func clearCutState() {
    cutURLs.removeAll()
    for view in visibleFileViews {
        view.alphaValue = 1.0
    }
}
```

### 5.2 Menu Integration

```swift
@objc func editCut(_ sender: Any?) {
    cutSelection()
}

@objc func editPaste(_ sender: Any?) {
    paste()
}
```

---

## 6. Drag & Drop Copy

### 6.1 Current State

Drag & drop only supports move operations.

### 6.2 Implementation

Update `FileListController`:

```swift
func fileListView(_ view: NSView, pasteboardWriterForItemAt index: Int) -> NSPasteboardWriting? {
    guard let url = fileURL(at: index) else { return nil }
    
    // Check if source is on same volume (can move) or different (must copy)
    let sourceVolume = try url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
    let destVolume = try currentDirectoryURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
    
    if sourceVolume == destVolume {
        // Same volume - move operation
        return url as NSURL
    } else {
        // Different volume - copy operation
        return url as NSURL
    }
}

func fileListView(_ view: NSView, validateDrop info: NSDraggingInfo, proposedIndex index: Int) -> NSDragOperation {
    // Determine if copy or move based on option key
    if info.modifierFlags.contains(.option) {
        return .copy
    }
    return .copy // Always copy for safety
}
```

### 6.3 Handle Promised Files

```swift
func fileListView(_ view: NSView, acceptDrop info: NSDraggingInfo, at index: Int, dropOperation: NSView.DropOperation) -> Bool {
    guard let items = info.draggingPasteboard.pasteboardItems else { return false }
    
    let destinationURL = currentDirectoryURL
    
    for item in items {
        guard let urlString = item.string(forType: .fileURL),
              let sourceURL = URL(string: urlString) else { continue }
        
        let destURL = destinationURL.appendingPathComponent(sourceURL.lastPathComponent)
        
        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                // Handle conflict
                destURL = generateUniqueURL(destURL)
            }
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

---

## 7. Notifications

Add to `BenchmarkConfiguration.swift`:

```swift
extension Notification.Name {
    // Navigation
    static let navigateToURL = Notification.Name("BetterFinder.navigateToURL")
    static let openURLsInBetterFinder = Notification.Name("BetterFinder.openURLsInBetterFinder")
}
```

---

## 8. Menu Commands

### 8.1 Edit Menu Items

Add to `setupMenu()` in AppDelegate:

```swift
// Cut
let cutItem = NSMenuItem(title: "Cut", action: #selector(AppDelegate.editCut(_:)), keyEquivalent: "x")
cutItem.keyEquivalentModifierMask = .command
menu.addItem(cutItem)

// Copy (keep for files, Cmd+C already used)
// Paste
let pasteItem = NSMenuItem(title: "Paste", action: #selector(AppDelegate.editPaste(_:)), keyEquivalent: "v")
pasteItem.keyEquivalentModifierMask = .command
menu.addItem(pasteItem)

// Rename
let renameItem = NSMenuItem(title: "Rename", action: #selector(AppDelegate.editRename(_:)), keyEquivalent: "enter")
renameItem.keyEquivalentModifierMask = .command
menu.addItem(renameItem)
```

---

## 9. Build Configuration

### 9.1 Update Package.swift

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

---

## Acceptance Criteria

1. ✅ App builds with Info.plist embedded
2. ✅ App responds to `betterfinder://open?path=/tmp` URLs
3. ✅ Right-click → Services → "Open in Better Finder" works
4. ✅ Inline rename works (select file, press Enter)
5. ✅ Cmd+X cuts files, Cmd+V pastes
6. ✅ Drag & drop between volumes copies (not moves)

---

## Files to Create/Modify

| File | Change |
|------|--------|
| `Sources/BetterFinder/Info.plist` | Create |
| `Sources/BetterFinder/BetterFinder.entitlements` | Create |
| `Package.swift` | Modify |
| `Sources/BetterFinderCore/App/AppDelegate.swift` | Modify |
| `Sources/BetterFinderCore/ViewControllers/FileListController.swift` | Modify |
| `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift` | Add notifications |
