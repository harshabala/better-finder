# Tree View, Group By, Network Shares - Design Specification

> **Status:** Approved
> **Date:** 2026-04-01

## Overview

Implement three features to achieve parity with FilePilot:
1. **Tree View** - Hierarchical folder navigation as a toggle view mode
2. **Group By** - Organize files in collapsible sections by type/date/size
3. **Network Shares** - Connect to SMB/AFP/NFS servers via Bonjour discovery

These features share a common theme: enhanced navigation paradigms. They integrate into the existing architecture without major restructuring.

---

## Architecture Overview

### Component Hierarchy

```
MainWindowController (NSSplitViewController)
├── Sidebar (ModernSidebarView)
│   ├── Favorites section
│   ├── Recents section
│   ├── Network section (NEW - Bonjour discovery)
│   └── Places section
├── Content (PaneContainerController)
│   └── PaneController
│       └── TabViewController
│           └── FileListController
│               ├── ModernFileListView (list/grid + Group By)
│               ├── TreeFileListView (NEW - tree mode)
│               ├── MetalFileListView
│               └── ColumnViewFileListView
└── Inspector
```

### Key Design Principles

1. **Tree View implements `FileListViewProtocol`** - Toggled via existing display mode mechanism
2. **Group By adds collapsible section headers** - Works with list/grid/tree via delegation
3. **Network uses Bonjour (NSNetServiceBrowser)** - No third-party dependencies
4. **Group By + Tree View together** - Groups appear as collapsible sections within tree hierarchy

---

## Feature 1: Tree View

### Implementation

New `TreeFileListView` class implementing `FileListViewProtocol`, using `NSOutlineView` with `NSTreeController`.

### File Structure

```
Sources/BetterFinderCore/Views/Modern/
├── TreeFileListView.swift (NEW)
```

### Key Behaviors

- Hierarchical display of folders and files
- Expand/collapse with arrow keys and click
- Indentation shows hierarchy level
- Cut/copy/paste works within tree
- Drag & drop within tree moves files between folders
- Syncs selection with sidebar selection

### Data Model

```swift
struct TreeNode {
    let file: FileMetadata
    var children: [TreeNode]
    var isExpanded: Bool
}
```

### Data Flow

```
Sidebar selection → FileListController.loadDirectory(url, flattened: false) →
TreeFileListView.setFiles(hierarchical) → NSOutlineView reloadData
```

### Interface Additions

**DisplayMode enum** (extend existing):
```swift
enum DisplayMode {
    case list
    case grid
    case column
    case tree  // NEW
}
```

**FileListViewProtocol extension**:
```swift
func setFlattened(_ flattened: Bool)
func setDisplayMode(_ mode: DisplayMode)
```

### Keyboard Shortcuts

| Key | Action |
|-----|--------|
| Left Arrow | Collapse selected |
| Right Arrow | Expand selected |
| Enter | Open selected |
| Space | Quick Look |

---

## Feature 2: Group By

### Implementation

Extends `FileListController` with `GroupOption` enum and grouping logic. Collapsible sections in `ModernFileListView`.

### Group Options

```swift
enum GroupOption {
    case none       // No grouping (default)
    case type       // Group by file extension
    case date       // Group by modification date
    case size       // Group by file size
}
```

### Group Definitions

**By Type:**
| Group | Extensions |
|-------|------------|
| Images | jpg, jpeg, png, gif, bmp, tiff, webp, heic, svg, psd, ai |
| Documents | pdf, doc, docx, txt, rtf, pages, odt, xls, xlsx, ppt, pptx |
| Code | swift, m, h, c, cpp, js, ts, py, rb, go, rs, java, kt |
| Media | mp3, mp4, mov, avi, mkv, wmv, flac, aac, m4a, wav |
| Archives | zip, tar, gz, rar, 7z, dmg, pkg |
| Apps | app |

**By Date:**
| Group | Criteria |
|-------|----------|
| Today | modificationDate == calendar.startOfDay(for: today) |
| Yesterday | modificationDate == calendar.startOfDay(for: yesterday) |
| This Week | modificationDate in this week |
| This Month | modificationDate in this month |
| This Year | modificationDate in this year |
| Older | modificationDate before this year |

**By Size:**
| Group | Criteria |
|-------|----------|
| Tiny | size < 1MB |
| Small | 1MB <= size < 10MB |
| Medium | 10MB <= size < 100MB |
| Large | 100MB <= size < 1GB |
| Huge | size >= 1GB |

### UI Components

**Toolbar dropdown:**
- Label: "Group By"
- Options: None, Type, Date, Size
- Persisted in UserDefaults

**Section header:**
- Icon + group name + count badge
- Example: "Images (12)"
- Click to expand/collapse
- Collapse state persisted per-group

### Behavior with Tree View

When both Tree View and Group By are enabled:
- Groups appear as collapsible sections within each tree level
- Example:
  ```
  ▼ Documents (5)
    ▼ 2024 (3)
        file1.pdf
        file2.docx
  ```

---

## Feature 3: Network Shares

### Implementation

Extends `ModernSidebarView` with Bonjour-based server discovery via `NSNetServiceBrowser`.

### File Structure

```
Sources/BetterFinderCore/
├── Services/
│   ├── BonjourBrowser.swift (NEW)
│   └── NetFSManager.swift (NEW)
```

### Bonjour Service Types

```swift
enum NetworkServiceType {
    case smb    // _smb._tcp
    case afp    // _afp._tcp
    case nfs    // _nfs._tcp
}
```

### UI: Sidebar Network Section

**Structure:**
```
▼ Network
  🔍 Scanning...
```
or when servers found:
```
▼ Network
  💻 Mac-Pro.local (SMB)
  📁 FileServer (AFP)
```
or when empty:
```
▼ Network
  No servers found
```

**Actions:**
- Click section header → Rescan for servers
- Click server → Mount and navigate
- Cmd+Click → Mount in new pane

### Mount Flow

```
User clicks server
    → BonjourBrowser.resolve(server)
    → NetFSManager.mount(url, username?, password?)
    → On success: FileListController.loadDirectory(mountedURL)
    → On auth required: Show credential dialog
    → On failure: Show error alert
```

### Error Handling

| Error | User Message |
|-------|--------------|
| Connection refused | "Cannot connect to [server]. The server may be unavailable." |
| Authentication failed | "Invalid username or password." + retry with credentials |
| Mount failed | "Failed to mount [server]: [error]" |

---

## Testing Strategy

### Unit Tests
- `TreeNode` hierarchy building
- GroupBy logic for all options
- BonjourBrowser service filtering

### Integration Tests
- Tree view expand/collapse state
- Group By persistence across sessions
- Network mount/unmount cycle

---

## Dependencies

- **No new external dependencies**
- Uses built-in frameworks: AppKit, Foundation, NetFS

---

## Files to Create/Modify

### New Files
| File | Purpose |
|------|---------|
| `Sources/BetterFinderCore/Views/Modern/TreeFileListView.swift` | Tree view implementation |
| `Sources/BetterFinderCore/Services/BonjourBrowser.swift` | Bonjour discovery |
| `Sources/BetterFinderCore/Services/NetFSManager.swift` | Network mount handling |

### Modified Files
| File | Change |
|------|--------|
| `Package.swift` | Add new source files |
| `Sources/BetterFinderCore/ViewControllers/FileListController.swift` | Add GroupOption, grouping logic |
| `Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift` | Collapsible section headers |
| `Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift` | Network section |
| `Sources/BetterFinderCore/Models/FileMetadata.swift` | Grouping category helper |
| `Sources/BetterFinderCore/App/AppDelegate.swift` | Toolbar menu items |
| `Sources/BetterFinderCore/Utilities/BenchmarkConfiguration.swift` | Notification names |
