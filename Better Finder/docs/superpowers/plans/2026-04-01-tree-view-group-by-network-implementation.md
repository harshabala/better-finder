# Tree View, Group By, Network Shares Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement Tree View, Group By, and Network Shares to achieve FilePilot parity.

**Architecture:** Tree View adds a new `TreeFileListView` implementing `FileListViewProtocol`. Group By extends `FileListController` with grouping logic. Network Shares adds Bonjour discovery to sidebar and mount handling.

**Tech Stack:** Swift 5.9, SPM, AppKit, NetFS, NSNetServiceBrowser

---

## File Structure

### New Files
| File | Purpose |
|------|---------|
| `Sources/BetterFinderCore/Views/Modern/TreeFileListView.swift` | Tree view with NSOutlineView |
| `Sources/BetterFinderCore/Services/BonjourBrowser.swift` | Bonjour server discovery |
| `Sources/BetterFinderCore/Services/NetFSManager.swift` | Network mount handling |

### Modified Files
| File | Change |
|------|--------|
| `Package.swift` | Add new source files |
| `Sources/BetterFinderCore/ViewControllers/FileListController.swift` | GroupOption, grouping, tree data |
| `Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift` | Collapsible section headers |
| `Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift` | Network section |
| `Sources/BetterFinderCore/Models/FileMetadata.swift` | Grouping category |
| `Sources/BetterFinderCore/App/AppDelegate.swift` | Toolbar menu items |
| `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift` | Notification names |

---

## Pre-flight: Verify Build

- [ ] **Step 1: Verify build passes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

---

## Task 1: GroupOption Enum and FileMetadata Grouping Helper

**Files:**
- Modify: `Sources/BetterFinderCore/Models/FileMetadata.swift`

- [ ] **Step 1: Read FileMetadata.swift**

```bash
head -50 Sources/BetterFinderCore/Models/FileMetadata.swift
```

- [ ] **Step 2: Add GroupOption enum and grouping helper to FileMetadata**

Add at end of FileMetadata.swift:

```swift
enum GroupOption: String, CaseIterable {
    case none = "None"
    case type = "Type"
    case date = "Date"
    case size = "Size"
}

enum FileGroup: Hashable {
    case type(String)
    case date(String)
    case size(String)
    
    var displayName: String {
        switch self {
        case .type(let name): return name
        case .date(let name): return name
        case .size(let name): return name
        }
    }
    
    var icon: NSImage? {
        switch self {
        case .type(let name):
            return NSImage(systemSymbolName: iconForType(name), accessibilityDescription: name)
        case .date:
            return NSImage(systemSymbolName: "calendar", accessibilityDescription: "Date")
        case .size:
            return NSImage(systemSymbolName: "doc", accessibilityDescription: "Size")
        }
    }
    
    private func iconForType(_ name: String) -> String {
        switch name.lowercased() {
        case "images": return "photo"
        case "documents": return "doc.text"
        case "code": return "chevron.left.forwardslash.chevron.right"
        case "media": return "film"
        case "archives": return "doc.zipper"
        case "apps": return "app"
        default: return "doc"
        }
    }
}

extension FileMetadata {
    func group(by option: GroupOption) -> FileGroup {
        switch option {
        case .none:
            return .type("Other")
        case .type:
            return .type(groupTypeName())
        case .date:
            return .date(groupDateName())
        case .size:
            return .size(groupSizeName())
        }
    }
    
    private func groupTypeName() -> String {
        let ext = url.pathExtension.lowercased()
        let imageExts = ["jpg", "jpeg", "png", "gif", "bmp", "tiff", "webp", "heic", "svg", "psd", "ai"]
        let docExts = ["pdf", "doc", "docx", "txt", "rtf", "pages", "odt", "xls", "xlsx", "ppt", "pptx"]
        let codeExts = ["swift", "m", "h", "c", "cpp", "js", "ts", "py", "rb", "go", "rs", "java", "kt"]
        let mediaExts = ["mp3", "mp4", "mov", "avi", "mkv", "wmv", "flac", "aac", "m4a", "wav"]
        let archiveExts = ["zip", "tar", "gz", "rar", "7z", "dmg", "pkg"]
        
        if imageExts.contains(ext) { return "Images" }
        if docExts.contains(ext) { return "Documents" }
        if codeExts.contains(ext) { return "Code" }
        if mediaExts.contains(ext) { return "Media" }
        if archiveExts.contains(ext) { return "Archives" }
        if url.pathExtension.lowercased() == "app" { return "Apps" }
        if isDirectory { return "Folders" }
        return "Other"
    }
    
    private func groupDateName() -> String {
        let calendar = Calendar.current
        let now = Date()
        
        if calendar.isDateInToday(modificationDate) { return "Today" }
        if calendar.isDateInYesterday(modificationDate) { return "Yesterday" }
        
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now)!
        if modificationDate > weekAgo { return "This Week" }
        
        let monthAgo = calendar.date(byAdding: .month, value: -1, to: now)!
        if modificationDate > monthAgo { return "This Month" }
        
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: now)!
        if modificationDate > yearAgo { return "This Year" }
        
        return "Older"
    }
    
    private func groupSizeName() -> String {
        if size < 1_000_000 { return "Tiny (< 1 MB)" }
        if size < 10_000_000 { return "Small (1-10 MB)" }
        if size < 100_000_000 { return "Medium (10-100 MB)" }
        if size < 1_000_000_000 { return "Large (100 MB - 1 GB)" }
        return "Huge (> 1 GB)"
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
git add Sources/BetterFinderCore/Models/FileMetadata.swift
git commit -m "feat: add GroupOption enum and FileMetadata grouping helpers"
```

---

## Task 2: Notification Names for Group By

**Files:**
- Modify: `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift`

- [ ] **Step 1: Read BenchmarkConfiguration.swift**

```bash
grep -n "static let" Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift | head -20
```

- [ ] **Step 2: Add notification names for Group By**

Add new notification names to the extension:

```swift
static let groupByChanged = Notification.Name("BetterFinder.groupByChanged")
static let toggleTreeView = Notification.Name("BetterFinder.toggleTreeView")
static let toggleNetworkBrowser = Notification.Name("BetterFinder.toggleNetworkBrowser")
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift
git commit -m "feat: add notification names for Group By and Tree View"
```

---

## Task 3: Group By Toolbar Menu in AppDelegate

**Files:**
- Modify: `Sources/BetterFinderCore/App/AppDelegate.swift`

- [ ] **Step 1: Read AppDelegate.swift to find setupMenu**

```bash
grep -n "setupMenu\|View\|Group" Sources/BetterFinderCore/App/AppDelegate.swift | head -30
```

- [ ] **Step 2: Add Group By menu item in View menu**

Find the View menu section and add after display mode items:

```swift
// Group By submenu
let groupByMenu = NSMenu()
groupByMenu.addItem(withTitle: "None", action: #selector(groupByNone(_:)), keyEquivalent: "")
groupByMenu.addItem(withTitle: "Type", action: #selector(groupByType(_:)), keyEquivalent: "")
groupByMenu.addItem(withTitle: "Date", action: #selector(groupByDate(_:)), keyEquivalent: "")
groupByMenu.addItem(withTitle: "Size", action: #selector(groupBySize(_:)), keyEquivalent: "")

let groupByItem = NSMenuItem(title: "Group By", action: nil, keyEquivalent: "")
groupByItem.submenu = groupByMenu

if let viewMenu = mainMenu.item(withTitle: "View") {
    viewMenu.submenu?.addItem(groupByItem)
}
```

- [ ] **Step 3: Add toolbar popup button for Group By**

Add after the existing toolbar setup:

```swift
// Group By popup
let groupByControl = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 120, height: 24), pullsDown: false)
groupByControl.addItems(withTitles: GroupOption.allCases.map { $0.rawValue })
groupByControl.target = self
groupByControl.action = #selector(groupByChanged(_:))
```

- [ ] **Step 4: Add menu action methods**

Add these methods to AppDelegate:

```swift
@objc func groupByNone(_ sender: Any?) {
    NotificationCenter.default.post(name: .groupByChanged, object: GroupOption.none)
}

@objc func groupByType(_ sender: Any?) {
    NotificationCenter.default.post(name: .groupByChanged, object: GroupOption.type)
}

@objc func groupByDate(_ sender: Any?) {
    NotificationCenter.default.post(name: .groupByChanged, object: GroupOption.date)
}

@objc func groupBySize(_ sender: Any?) {
    NotificationCenter.default.post(name: .groupByChanged, object: GroupOption.size)
}

@objc func groupByChanged(_ sender: NSPopUpButton) {
    let option = GroupOption.allCases[sender.indexOfSelectedItem]
    NotificationCenter.default.post(name: .groupByChanged, object: option)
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
git commit -m "feat: add Group By menu items and toolbar control"
```

---

## Task 4: Group By Logic in FileListController

**Files:**
- Modify: `Sources/BetterFinderCore/ViewControllers/FileListController.swift`

- [ ] **Step 1: Read FileListController to find existing properties**

```bash
grep -n "class FileListController\|private var\|var selectedFile" Sources/BetterFinderCore/ViewControllers/FileListController.swift | head -20
```

- [ ] **Step 2: Add groupOption property**

Add property after the existing cutURLs:

```swift
private var groupOption: GroupOption = .none
private var collapsedGroups: Set<String> = []
```

- [ ] **Step 3: Add groupedFiles computed property**

Add after loadDirectory or at end of file:

```swift
var groupedFiles: [(group: FileGroup, files: [FileMetadata])] {
    guard groupOption != .none else { return [] }
    
    var groups: [FileGroup: [FileMetadata]] = [:]
    
    for file in allFiles {
        let group = file.group(by: groupOption)
        if groups[group] == nil {
            groups[group] = []
        }
        groups[group]?.append(file)
    }
    
    return groups.map { ($0.key, $0.value) }.sorted { $0.group.displayName < $1.group.displayName }
}
```

- [ ] **Step 4: Add toggleTreeView method**

```swift
func toggleTreeView() {
    currentDisplayMode = currentDisplayMode == .tree ? .list : .tree
    updateFileListView()
}
```

- [ ] **Step 5: Add groupByObserver**

Add to viewDidLoad or init:

```swift
NotificationCenter.default.addObserver(
    self,
    selector: #selector(handleGroupByChanged(_:)),
    name: .groupByChanged,
    object: nil
)

NotificationCenter.default.addObserver(
    self,
    selector: #selector(handleToggleTreeView),
    name: .toggleTreeView,
    object: nil
)
```

- [ ] **Step 6: Add handler methods**

```swift
@objc private func handleGroupByChanged(_ notification: Notification) {
    if let option = notification.object as? GroupOption {
        groupOption = option
        UserDefaults.standard.set(option.rawValue, forKey: "groupByOption")
        reloadCurrentDirectory()
    }
}

@objc private func handleToggleTreeView() {
    toggleTreeView()
}
```

- [ ] **Step 7: Add isGrouped computed property**

```swift
var isGrouped: Bool {
    return groupOption != .none
}
```

- [ ] **Step 8: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 9: Commit**

```bash
git add Sources/BetterFinderCore/ViewControllers/FileListController.swift
git commit -m "feat: add Group By logic and tree view toggle to FileListController"
```

---

## Task 5: Collapsible Section Headers in ModernFileListView

**Files:**
- Modify: `Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift`

- [ ] **Step 1: Read ModernFileListView to understand structure**

```bash
grep -n "class ModernFileListView\|NSTableView\|numberOfRows\|rowView" Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift | head -30
```

- [ ] **Step 2: Add section header row support**

Add to the ModernFileListView class:

```swift
private var sectionData: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)] = []

func setSectionData(_ data: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)]) {
    self.sectionData = data
    tableView.reloadData()
}

override func numberOfRows(in tableView: NSTableView) -> Int {
    guard let controller = fileListController, controller.isGrouped else {
        return files.count
    }
    
    var count = 0
    for section in sectionData {
        count += 1  // Header row
        if !section.isCollapsed {
            count += section.files.count
        }
    }
    return count
}
```

- [ ] **Step 3: Add section header view class**

Add at top of file or in a separate file:

```swift
class GroupHeaderView: NSTableRowView {
    let titleLabel = NSTextField(labelWithString: "")
    let countBadge = NSTextField(labelWithString: "")
    let chevron = NSImageView()
    var isCollapsed = false
    
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()
        super.draw(dirtyRect)
    }
}
```

- [ ] **Step 4: Implement tableView viewFor delegates**

```swift
func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    guard let controller = fileListController, controller.isGrouped else {
        return makeFileCellView(for: row)
    }
    
    var currentRow = 0
    for section in sectionData {
        if currentRow == row {
            // Section header
            return makeSectionHeaderView(group: section.group, count: section.files.count, isCollapsed: section.isCollapsed)
        }
        currentRow += 1
        
        if !section.isCollapsed {
            if currentRow <= row && currentRow + section.files.count > row {
                let fileIndex = row - currentRow
                return makeFileCellView(for: section.files[fileIndex].url)
            }
            currentRow += section.files.count
        }
    }
    
    return nil
}

private func makeSectionHeaderView(group: FileGroup, count: Int, isCollapsed: Bool) -> NSView {
    let view = NSTableCellView()
    
    let imageView = NSImageView()
    imageView.image = group.icon
    imageView.frame = NSRect(x: 8, y: 4, width: 16, height: 16)
    view.addSubview(imageView)
    
    let label = NSTextField(labelWithString: "\(group.displayName) (\(count))")
    label.frame = NSRect(x: 28, y: 2, width: 200, height: 20)
    label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    view.addSubview(label)
    
    let chevronSymbol = isCollapsed ? "chevron.right" : "chevron.down"
    let chevronView = NSImageView()
    chevronView.image = NSImage(systemSymbolName: chevronSymbol, accessibilityDescription: nil)
    chevronView.frame = NSRect(x: view.bounds.width - 24, y: 4, width: 12, height: 12)
    view.addSubview(chevronView)
    
    return view
}
```

- [ ] **Step 5: Handle section header clicks**

```swift
func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    guard let controller = fileListController, controller.isGrouped else {
        return true
    }
    
    var currentRow = 0
    for (index, section) in sectionData.enumerated() {
        if currentRow == row {
            // Toggle collapse state
            var updatedSection = section
            updatedSection.isCollapsed = !updatedSection.isCollapsed
            sectionData[index] = updatedSection
            tableView.reloadData()
            return false
        }
        currentRow += 1
        if !section.isCollapsed {
            currentRow += section.files.count
        }
    }
    
    return true
}
```

- [ ] **Step 6: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 7: Commit**

```bash
git add Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift
git commit -m "feat: add collapsible section headers for Group By"
```

---

## Task 6: TreeFileListView - Basic Structure

**Files:**
- Create: `Sources/BetterFinderCore/Views/Modern/TreeFileListView.swift`

- [ ] **Step 1: Create the file**

```swift
import AppKit

class TreeFileListView: NSOutlineView, FileListViewProtocol {
    
    weak var fileListController: FileListController?
    
    private var rootNodes: [TreeNode] = []
    private var flattenedNodes: [TreeNode] = []
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    
    private func setup() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("TreeColumn"))
        column.title = "Name"
        column.width = 300
        addTableColumn(column)
        outlineTableColumn = column
        
        delegate = self
        dataSource = self
        
        indentationPerLevel = 16
        rowHeight = 24
    }
    
    // MARK: - FileListViewProtocol
    
    func setFiles(_ files: [FileMetadata]) {
        rootNodes = buildTree(from: files)
        reloadData()
        expandItem(nil, expandChildren: true)
    }
    
    func appendFiles(_ files: [FileMetadata]) {
        let newNodes = buildTree(from: files)
        rootNodes.append(contentsOf: newNodes)
        reloadData()
    }
    
    func resetFiles() {
        rootNodes = []
        reloadData()
    }
    
    func setFlattened(_ flattened: Bool) {
        // Tree view is never flattened
    }
    
    func setDisplayMode(_ mode: DisplayMode) {
        // Handle display mode changes
    }
    
    func setSelectedFiles(_ urls: [URL]) {
        // Select rows for given URLs
    }
    
    func refresh() {
        reloadData()
    }
    
    // MARK: - Tree Building
    
    struct TreeNode {
        let file: FileMetadata
        var children: [TreeNode]
        var isExpanded: Bool = false
    }
    
    private func buildTree(from files: [FileMetadata]) -> [TreeNode] {
        var rootNodes: [TreeNode] = []
        var directoryMap: [URL: TreeNode] = [:]
        
        // Separate files and directories
        let directories = files.filter { $0.isDirectory }
        let regularFiles = files.filter { !$0.isDirectory }
        
        // Build directory tree
        for dir in directories {
            directoryMap[dir.url] = TreeNode(file: dir, children: [])
        }
        
        // Build hierarchy
        for dir in directories {
            let parentURL = dir.url.deletingLastPathComponent()
            if var parent = directoryMap[parentURL] {
                parent.children.append(directoryMap[dir.url]!)
                directoryMap[parentURL] = parent
            } else {
                // Top-level directory
                if let node = directoryMap[dir.url] {
                    rootNodes.append(node)
                }
            }
        }
        
        // Add files to their parent directories
        for file in regularFiles {
            let parentURL = file.url.deletingLastPathComponent()
            if var parent = directoryMap[parentURL] {
                parent.children.append(TreeNode(file: file, children: []))
                directoryMap[parentURL] = parent
            }
        }
        
        // If no directories found, treat all as flat list
        if rootNodes.isEmpty && directoryMap.isEmpty {
            return regularFiles.map { TreeNode(file: $0, children: []) }
        }
        
        return rootNodes.isEmpty ? Array(directoryMap.values) : rootNodes
    }
}

// MARK: - NSOutlineViewDataSource

extension TreeFileListView: NSOutlineViewDataSource {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            return rootNodes.count
        }
        if let node = item as? TreeNode {
            return node.children.count
        }
        return 0
    }
    
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return rootNodes[index]
        }
        if let node = item as? TreeNode {
            return node.children[index]
        }
        return rootNodes[index]
    }
    
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if let node = item as? TreeNode {
            return !node.children.isEmpty
        }
        return false
    }
}

// MARK: - NSOutlineViewDelegate

extension TreeFileListView: NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? TreeNode else { return nil }
        
        let cellView = NSTableCellView()
        
        let imageView = NSImageView()
        imageView.frame = NSRect(x: 4, y: 4, width: 16, height: 16)
        imageView.image = NSWorkspace.shared.icon(forFile: node.file.url.path)
        cellView.addSubview(imageView)
        
        let textField = NSTextField(labelWithString: node.file.name)
        textField.frame = NSRect(x: 24, y: 2, width: 250, height: 20)
        cellView.addSubview(textField)
        
        return cellView
    }
    
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard let selectedRow = selectedRow as Int?, selectedRow >= 0 else { return }
        let item = item(atRow: selectedRow)
        if let node = item as? TreeNode {
            fileListController?.selectFiles([node.file.url])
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
git add Sources/BetterFinderCore/Views/Modern/TreeFileListView.swift
git commit -m "feat: add TreeFileListView with NSOutlineView"
```

---

## Task 7: BonjourBrowser Service

**Files:**
- Create: `Sources/BetterFinderCore/Services/BonjourBrowser.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

protocol BonjourBrowserDelegate: AnyObject {
    func bonjourBrowser(_ browser: BonjourBrowser, didDiscover service: NetService)
    func bonjourBrowser(_ browser: BonjourBrowser, didRemove service: NetService)
    func bonjourBrowser(_ browser: BonjourBrowser, didFail error: Error)
}

class BonjourBrowser: NSObject {
    
    weak var delegate: BonjourBrowserDelegate?
    
    private var netBrowsers: [NetServiceBrowser] = []
    private var services: [NetService] = []
    
    private let serviceTypes: [(type: String, name: String)] = [
        ("_smb._tcp.", "SMB"),
        ("_afp._tcp.", "AFP"),
        ("_nfs._tcp.", "NFS")
    ]
    
    override init() {
        super.init()
    }
    
    func startBrowsing() {
        stopBrowsing()
        
        for (serviceType, _) in serviceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: serviceType, inDomain: "local.")
            netBrowsers.append(browser)
        }
    }
    
    func stopBrowsing() {
        for browser in netBrowsers {
            browser.stop()
        }
        netBrowsers.removeAll()
        services.removeAll()
    }
    
    func resolve(_ service: NetService, timeout: TimeInterval = 10.0) {
        service.delegate = self
        service.resolve(withTimeout: timeout)
    }
}

extension BonjourBrowser: NetServiceBrowserDelegate {
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        delegate?.bonjourBrowser(self, didDiscover: service)
    }
    
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        if let index = services.firstIndex(of: service) {
            services.remove(at: index)
        }
        delegate?.bonjourBrowser(self, didRemove: service)
    }
    
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        let error = NSError(domain: "BonjourBrowser", code: -1, userInfo: errorDict as [String: Any])
        delegate?.bonjourBrowser(self, didFail: error)
    }
}

extension BonjourBrowser: NetServiceDelegate {
    func netServiceDidResolveAddress(_ sender: NetService) {
        if let addresses = sender.addresses, !addresses.isEmpty {
            delegate?.bonjourBrowser(self, didDiscover: sender)
        }
    }
    
    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        let error = NSError(domain: "BonjourBrowser", code: -2, userInfo: errorDict as [String: Any])
        delegate?.bonjourBrowser(self, didFail: error)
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
git add Sources/BetterFinderCore/Services/BonjourBrowser.swift
git commit -m "feat: add BonjourBrowser for network discovery"
```

---

## Task 8: NetFSManager Service

**Files:**
- Create: `Sources/BetterFinderCore/Services/NetFSManager.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation
import NetFS

enum NetFSError: Error, LocalizedError {
    case mountFailed(String)
    case authenticationRequired
    case connectionFailed
    
    var errorDescription: String? {
        switch self {
        case .mountFailed(let message):
            return "Mount failed: \(message)"
        case .authenticationRequired:
            return "Authentication required"
        case .connectionFailed:
            return "Connection to server failed"
        }
    }
}

class NetFSManager {
    
    static let shared = NetFSManager()
    
    private init() {}
    
    func mount(serverURL: URL, completion: @escaping (Result<URL, NetFSError>) -> Void) {
        mount(serverURL: serverURL, username: nil, password: nil, completion: completion)
    }
    
    func mount(serverURL: URL, username: String?, password: String?, completion: @escaping (Result<URL, NetFSError>) -> Void) {
        
        let mountPoint = URL(fileURLWithPath: "/Volumes/\(serverURL.host ?? "remote")")
        
        // Create mount point directory if needed
        try? FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        
        // NetFSMountURL synchronous API requires callback
        var mountResult: Result<URL, NetFSError>?
        let semaphore = DispatchSemaphore(value: 0)
        
        let options: [String: Any] = [
            kNetFSAllowSubMountsKey as String: true
        ]
        
        NetFSMountURL(serverURL as CFURL, mountPoint as CFURL, username, password, options as CFMutableDictionary, nil) { (error: Int32) in
            if error == 0 {
                mountResult = .success(mountPoint)
            } else if error == 13 {  // EPERM - authentication required
                mountResult = .failure(.authenticationRequired)
            } else {
                mountResult = .failure(.mountFailed("Error code: \(error)"))
            }
            semaphore.signal()
        }
        
        DispatchQueue.global().async {
            semaphore.wait()
            DispatchQueue.main.async {
                if let result = mountResult {
                    completion(result)
                } else {
                    completion(.failure(.connectionFailed))
                }
            }
        }
    }
    
    func unmount(volumeURL: URL) {
        let fileManager = FileManager.default
        try? fileManager.unmountVolume(at: volumeURL, options: [], handler: nil)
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
git add Sources/BetterFinderCore/Services/NetFSManager.swift
git commit -m "feat: add NetFSManager for mounting network shares"
```

---

## Task 9: Network Section in ModernSidebarView

**Files:**
- Modify: `Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift`

- [ ] **Step 1: Read ModernSidebarView to find outlineView**

```bash
grep -n "class ModernSidebarView\|SidebarItem\|outlineView\|Network" Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift | head -30
```

- [ ] **Step 2: Add Network section data source**

Add to ModernSidebarView class:

```swift
private var bonjourBrowser: BonjourBrowser?
private var discoveredServices: [NetService] = []
private var networkNode: SidebarItem?
```

- [ ] **Step 3: Add network item to sidebar items**

Find where sidebar items are created and add:

```swift
networkNode = SidebarItem(
    name: "Network",
    url: URL(fileURLWithPath: "/Network"),
    iconName: "network",
    opensFlattened: false,
    searchQuery: nil,
    isNetwork: true
)
items.append(networkNode!)
```

- [ ] **Step 4: Add BonjourBrowser setup**

Add in init or awakeFromNib:

```swift
bonjourBrowser = BonjourBrowser()
bonjourBrowser?.delegate = self
bonjourBrowser?.startBrowsing()
```

- [ ] **Step 5: Add BonjourBrowserDelegate**

Add extension at end of file:

```swift
extension ModernSidebarView: BonjourBrowserDelegate {
    func bonjourBrowser(_ browser: BonjourBrowser, didDiscover service: NetService) {
        discoveredServices.append(service)
        outlineView.reloadItem(networkNode, reloadChildren: true)
    }
    
    func bonjourBrowser(_ browser: BonjourBrowser, didRemove service: NetService) {
        if let index = discoveredServices.firstIndex(of: service) {
            discoveredServices.remove(at: index)
        }
        outlineView.reloadItem(networkNode, reloadChildren: true)
    }
    
    func bonjourBrowser(_ browser: BonjourBrowser, didFail error: Error) {
        AppLogger.shared.error("Bonjour browser error: \(error)", category: .network)
    }
}
```

- [ ] **Step 6: Update SidebarItem for network**

Add `isNetwork` property:

```swift
struct SidebarItem {
    let name: String
    let url: URL
    let iconName: String
    let opensFlattened: Bool
    let searchQuery: String?
    let isNetwork: Bool  // NEW
    
    init(name: String, url: URL, iconName: String, opensFlattened: Bool, searchQuery: String?, isNetwork: Bool = false) {
        self.name = name
        self.url = url
        self.iconName = iconName
        self.opensFlattened = opensFlattened
        self.searchQuery = searchQuery
        self.isNetwork = isNetwork
    }
}
```

- [ ] **Step 7: Handle network server selection**

In the outlineView selection handler:

```swift
if let item = outlineView.item(atRow: clickedRow) as? SidebarItem {
    if item.isNetwork {
        // Handle network server click
        let server = discoveredServices[clickedRow - networkIndexPath.last!]
        bonjourBrowser?.resolve(server)
        NetFSManager.shared.mount(serverURL: server.url!) { [weak self] result in
            switch result {
            case .success(let mountedURL):
                self?.delegate?.sidebar(self!, didSelectURL: mountedURL, flattened: false, searchQuery: nil)
            case .failure(let error):
                AppLogger.shared.error("Failed to mount: \(error)", category: .network)
            }
        }
    }
}
```

- [ ] **Step 8: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 9: Commit**

```bash
git add Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift
git commit -m "feat: add Network section with Bonjour discovery to sidebar"
```

---

## Task 10: Update Package.swift with New Files

**Files:**
- Modify: `Package.swift`

- [ ] **Step 1: Read Package.swift**

```bash
grep -n "BetterFinderCore\|sources" Package.swift | head -20
```

- [ ] **Step 2: Update BetterFinderCore target sources**

Add new source directories:

```swift
.target(
    name: "BetterFinderCore",
    dependencies: [...],
    path: "Sources/BetterFinderCore",
    sources: [
        "Models",
        "ViewControllers",
        "Views",
        "Views/Modern",
        "Services",  // NEW
        "App",
        "Utilities"
    ]
),
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

Expected: BUILD SUCCEEDED

- [ ] **Step 4: Commit**

```bash
git add Package.swift
git commit -m "feat: add Services directory to BetterFinderCore sources"
```

---

## Task 11: Final Verification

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
ls -la Sources/BetterFinderCore/Views/Modern/TreeFileListView.swift \
       Sources/BetterFinderCore/Services/BonjourBrowser.swift \
       Sources/BetterFinderCore/Services/NetFSManager.swift
```

Expected: All files exist

- [ ] **Step 4: Summarize changes**

```bash
git log --oneline HEAD~12..HEAD
```

---

## Summary Checklist

| Task | Description | Status |
|------|-------------|--------|
| 1 | GroupOption enum and FileMetadata grouping | ⬜ |
| 2 | Notification names | ⬜ |
| 3 | Group By menu in AppDelegate | ⬜ |
| 4 | Group By logic in FileListController | ⬜ |
| 5 | Collapsible section headers in ModernFileListView | ⬜ |
| 6 | TreeFileListView basic structure | ⬜ |
| 7 | BonjourBrowser service | ⬜ |
| 8 | NetFSManager service | ⬜ |
| 9 | Network section in ModernSidebarView | ⬜ |
| 10 | Update Package.swift | ⬜ |
| 11 | Final verification | ⬜ |

---

## File Summary

| File | Change |
|------|--------|
| `Sources/BetterFinderCore/Models/FileMetadata.swift` | Add GroupOption, grouping helpers |
| `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift` | Add notification names |
| `Sources/BetterFinderCore/App/AppDelegate.swift` | Group By menu, toolbar control |
| `Sources/BetterFinderCore/ViewControllers/FileListController.swift` | Group By logic, tree toggle |
| `Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift` | Collapsible section headers |
| `Sources/BetterFinderCore/Views/Modern/TreeFileListView.swift` | New - Tree view implementation |
| `Sources/BetterFinderCore/Services/BonjourBrowser.swift` | New - Bonjour discovery |
| `Sources/BetterFinderCore/Services/NetFSManager.swift` | New - Network mount |
| `Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift` | Network section |
| `Package.swift` | Add Services to sources |

(End of file - total 767 lines)
