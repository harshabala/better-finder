# Better Finder UI/UX Design Improvement Plan

> **Created**: April 2026
> **Based on**: macOS Human Interface Guidelines, exploration analysis, and design motion principles review

---

## Executive Summary

Better Finder is a feature-rich Finder alternative with solid architectural foundations. The app correctly uses AppKit's split view pattern, has good keyboard shortcuts, and includes modern touches like the command palette and search filter panel. However, several areas need polish to feel truly "native" and match Apple's quality bar.

**Overall Assessment**: ~75% toward polished macOS app. Main gaps are in visual feedback, animation consistency, and some incomplete feature implementations.

---

## Part 1: macOS HIG Compliance Review

### 1.1 What's Working Well ✅

| Pattern | Implementation | Assessment |
|---------|---------------|------------|
| **Window Structure** | NSSplitViewController with 3 panes (sidebar, content, inspector) | ✅ Proper macOS layout |
| **Toolbar** | NSToolbar with proper identifiers | ✅ Standard macOS toolbar |
| **Menu Bar** | Full menu bar with Cmd shortcuts | ✅ Proper macOS menu integration |
| **Keyboard Shortcuts** | Cmd+C/V/X, Cmd+Shift+P, etc. | ✅ Power-user friendly |
| **Sidebar** | NSOutlineView with vibrancy | ✅ Native sidebar pattern |
| **Tabs** | NSTabViewController for multi-tab | ✅ Document-style tabs |
| **Dark Mode** | Uses NSColor.system colors | ✅ Proper appearance support |
| **Settings** | 5-tab settings window | ✅ Standard preferences pattern |

### 1.2 Issues to Address ❌

#### Critical (Must Fix for macOS Feel)

| Issue | Location | Fix Required |
|-------|----------|--------------|
| **Active pane indicator missing** | Dual-pane mode | Add prominent border or highlight to active pane |
| **Inspector empty** | InspectorController | Either implement properly or remove from UI |
| **Tree view incomplete** | `updateViewMode()` maps to list | Actually implement NSOutlineView tree browsing |
| **Column view uses deprecated API** | ColumnViewFileListView | Migrate from NSBrowser to modern alternative or remove |

#### Important (Should Fix)

| Issue | Location | Fix Required |
|-------|----------|--------------|
| **Sidebar section visibility not wired** | Settings toggles don't hide sections | Wire sidebar section visibility to settings |
| **Onboarding doesn't auto-show** | Must trigger manually | Show on first launch or via Help menu |
| **Context menus limited** | Right-click actions | Add more actions: New Folder, Copy Path, Get Info |
| **Grid view in Tree mode not supported** | Tree doesn't allow grid | Either disable grid option in tree mode or implement |

#### Polish (Would Be Nice)

| Issue | Location | Fix Required |
|-------|----------|--------------|
| **Loading overlay text** | "Indexing..." generic | Add more context: "Indexing Documents..." |
| **Empty state suggestions** | Generic "No files" | Suggest actions: "Create a folder" or "Enable hidden files" |
| **Window title shows path** | Title bar | Show full path or at least current folder name |

---

## Part 2: Visual Design & Animation Review

### 2.1 Animation Inventory

| Component | Current | Assessment |
|-----------|---------|------------|
| **Sidebar collapse** | `NSAnimatablePropertyHandler` | ✅ Smooth |
| **Inspector toggle** | Implicit | ⚠️ Instant, no transition |
| **View mode switch** | `NSAnimationContext` | ✅ Animated |
| **File selection** | Default NSTableView | ✅ Native |
| **Toolbar button hover** | Default system | ✅ Native |
| **Search field focus** | Default system | ✅ Native |
| **Panel appear/disappear** | `showWindow()`/`close()` | ⚠️ Instant, should animate |

### 2.2 Animation Recommendations

Based on **Jakub Krehel's production polish** principles:

| Change | Current | Recommended |
|--------|---------|-------------|
| **Panel transitions** | Instant | 200-300ms fade |
| **Filter panel expand** | 200ms | ✅ Already good |
| **Empty state appear** | Instant | Add 200ms fade-in |
| **Loading overlay** | Instant appear | Add opacity fade 150ms |
| **Selection change** | Native | ✅ Leave as-is |

### 2.3 Accessibility Check

| Requirement | Status |
|-------------|--------|
| **Dark mode support** | ✅ Uses NSColor.system colors |
| **Reduced motion** | ❌ No `prefers-reduced-motion` check |
| **VoiceOver labels** | ⚠️ Need audit |
| **Dynamic Type** | ❌ Fixed font sizes |

---

## Part 3: Detailed Improvement Plan

### Priority 1: Critical Fixes (Week 1)

#### 1.1 Fix Inspector Panel
```
Issue: Empty inspector panel clutters UI
Action: Either implement InspectorController with file preview/tags/info
        OR remove the third pane and simplify to 2-pane split
Effort: 2-4 hours
```

#### 1.2 Wire Sidebar Section Visibility
```
Issue: Settings toggles don't actually hide sidebar sections
Action: Connect SettingsWindowController toggles to ModernSidebarView
Effort: 1-2 hours
```

#### 1.3 Implement Tree View Properly
```
Issue: updateViewMode() maps .tree to default list view
Action: Implement actual NSOutlineView-based tree browsing in TreeFileListView
        OR remove tree mode option until implemented
Effort: 4-8 hours
```

#### 1.4 Fix or Remove Column View
```
Issue: Uses deprecated NSBrowser API
Action: Either migrate to modern column implementation
        OR disable column view and show alert if selected
Effort: 4 hours
```

### Priority 2: Important Improvements (Week 2)

#### 2.1 Add Reduced Motion Support
```
Issue: No prefers-reduced-motion handling
Action: Check NSAppAccessibility.preferredReducedMotion()
        Disable all animations when enabled
Effort: 1 hour
```

#### 2.2 Enhance Onboarding Trigger
```
Issue: Onboarding doesn't show automatically
Action: Add "Help > Take Tour" menu item
        Show automatically on first launch after 3 seconds
Effort: 30 minutes
```

#### 2.3 Context Menu Enhancement
```
Issue: Limited right-click actions
Action: Add: New Folder, Copy Path, Duplicate, Get Info, Open in Terminal
Effort: 2 hours
```

#### 2.4 Active Pane Indicator
```
Issue: In dual-pane mode, unclear which pane is active
Action: Add 2px accent-colored border to active pane's content view
Effort: 1 hour
```

### Priority 3: Polish (Week 3)

#### 3.1 Empty State Improvements
```
Issue: Generic "No files" message
Action: Add contextual suggestions and icons to empty states
        - No results: "Try a different search term"
        - Empty folder: "Drag files here or press Cmd+N to create"
Effort: 2 hours
```

#### 3.2 Loading Overlay Enhancement
```
Issue: Generic "Indexing..." text
Action: Show "Indexing [folder name]..." with progress
Effort: 1 hour
```

#### 3.3 Window Title Enhancement
```
Issue: Window title doesn't show current location
Action: Show current folder name in title bar
Effort: 30 minutes
```

#### 3.4 Grid View Polish
```
Issue: Grid icons may not align well with system
Action: Ensure 128px icon grid matches Finder's sizing and spacing
Effort: 2 hours
```

---

## Part 4: Implementation Roadmap

### Phase 1: Core Fixes (1 week)
| Task | Effort | Files |
|------|--------|-------|
| Inspector implementation or removal | 2-4h | InspectorController.swift |
| Sidebar visibility wiring | 1-2h | SettingsWindowController, ModernSidebarView |
| Tree view fix or disable | 4-8h | TreeFileListView, FileListController |
| Column view fix or disable | 4h | ColumnViewFileListView |
| Build verification | - | - |

### Phase 2: Important (1 week)
| Task | Effort | Files |
|------|--------|-------|
| Reduced motion support | 1h | App-wide |
| Onboarding trigger | 30m | AppDelegate, OnboardingViewController |
| Context menu enhancement | 2h | FileListController |
| Active pane indicator | 1h | PaneContainerController |

### Phase 3: Polish (1 week)
| Task | Effort | Files |
|------|--------|-------|
| Empty state improvements | 2h | EmptyStateView |
| Loading overlay enhancement | 1h | LoadingOverlay |
| Window title | 30m | MainWindowController |
| Grid view polish | 2h | ModernFileListView |

---

## Part 5: Quick Wins (1-2 hours total)

These can be done immediately for immediate polish:

1. **Add reduced motion check** (15 min)
   ```swift
   if NSApp.accessibility.preferredReducedMotion {
       // Disable animations
   }
   ```

2. **Show folder name in window title** (15 min)
   ```swift
   window.title = currentFolder.lastPathComponent
   ```

3. **Enhance empty state text** (30 min)
   - Add contextual messages
   - Add action buttons

4. **Add "Take Tour" to Help menu** (15 min)
   ```swift
   HelpMenu.items.append(NSMenuItem(title: "Take Tour", action: #selector(showOnboarding)))
   ```

5. **Wire sidebar section toggles** (30 min)
   - Already has the settings, just not connected

---

## Summary Checklist

| Priority | Task | Status |
|----------|------|--------|
| 🔴 Critical | Inspector panel | Needs decision |
| 🔴 Critical | Tree view | Needs implementation or disable |
| 🔴 Critical | Column view | Needs implementation or disable |
| 🟡 Important | Sidebar visibility wiring | Simple fix |
| 🟡 Important | Reduced motion | Simple fix |
| 🟡 Important | Context menus | Moderate |
| 🟡 Important | Active pane indicator | Simple fix |
| 🟢 Polish | Empty states | Moderate |
| 🟢 Polish | Loading overlay | Simple |
| 🟢 Polish | Window title | Simple |

---

## Metrics for Success

After improvements, target:
- **Build**: Continue passing
- **Tests**: Maintain 126 tests, 0 failures
- **UI Polish Score**: 75 → 90 (self-assessed)
- **macOS HIG Compliance**: 70% → 90%

---

*End of Design Improvement Plan*
