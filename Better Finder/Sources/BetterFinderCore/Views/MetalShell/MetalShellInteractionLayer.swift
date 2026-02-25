import AppKit

final class MetalShellInteractionLayer {
    struct SidebarEntry {
        let title: String
        let url: URL
    }

    private let listInteraction = MetalListInteraction()
    private let scrollController = MetalListScrollController()

    private(set) var sidebarEntries: [SidebarEntry] = []
    private(set) var selectedSidebarIndex: Int = 0
    private(set) var hoveredSidebarIndex: Int?

    var onSidebarSelectionChanged: ((Int, Int?) -> Void)?
    var onSidebarOpen: ((SidebarEntry) -> Void)?
    var onListSelectionChanged: ((IndexSet) -> Void)?
    var onListHoverChanged: ((Int?) -> Void)?
    var onListOpenSelection: (() -> Void)?
    var onListGoUp: (() -> Void)?
    var onScrollOffsetChanged: ((CGFloat) -> Void)?

    init() {
        scrollController.rowHeightProvider = { DesignSystem.Layout.rowHeight }
        scrollController.onOffsetChanged = { [weak self] value in
            self?.onScrollOffsetChanged?(value)
        }
    }

    func setSidebarEntries(_ entries: [SidebarEntry], selectedIndex: Int = 0) {
        sidebarEntries = entries
        selectedSidebarIndex = min(max(0, selectedIndex), max(0, entries.count - 1))
        onSidebarSelectionChanged?(selectedSidebarIndex, hoveredSidebarIndex)
    }

    func updateFilesCount(_ count: Int, displayMode: FileListDisplayMode) {
        listInteraction.updateFilesCount(count)
        listInteraction.updateDisplayMode(displayMode)
    }

    func updateViewport(contentHeight: CGFloat, viewportHeight: CGFloat) {
        scrollController.contentHeight = contentHeight
        scrollController.viewportHeight = viewportHeight
        scrollController.clampOffset()
    }

    func step(delta: CFTimeInterval) {
        scrollController.step(delta)
    }

    func currentScrollOffset() -> CGFloat {
        scrollController.offset
    }

    func currentSelectedIndices() -> IndexSet {
        listInteraction.selectedIndices
    }

    func handleMouseMoved(point: CGPoint, layout: MetalShellRenderer.Layout) {
        if layout.sidebar.contains(point) {
            hoveredSidebarIndex = sidebarIndex(at: point, layout: layout)
            onSidebarSelectionChanged?(selectedSidebarIndex, hoveredSidebarIndex)
            return
        }

        hoveredSidebarIndex = nil
        onSidebarSelectionChanged?(selectedSidebarIndex, nil)

        guard layout.content.contains(point) else {
            onListHoverChanged?(nil)
            return
        }
        let local = CGPoint(x: point.x - layout.content.minX, y: point.y - layout.content.minY)
        let changed = listInteraction.handleMouseMoved(
            point: local,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight
        )
        if changed {
            onListHoverChanged?(listInteraction.hoverIndex)
        }
    }

    func handleMouseDown(point: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int, layout: MetalShellRenderer.Layout) {
        if layout.sidebar.contains(point) {
            if let index = sidebarIndex(at: point, layout: layout),
               sidebarEntries.indices.contains(index) {
                selectedSidebarIndex = index
                onSidebarSelectionChanged?(selectedSidebarIndex, hoveredSidebarIndex)
                onSidebarOpen?(sidebarEntries[index])
            }
            return
        }

        guard layout.content.contains(point) else { return }
        let local = CGPoint(x: point.x - layout.content.minX, y: point.y - layout.content.minY)
        let result = listInteraction.handleMouseDown(
            point: local,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight,
            modifiers: modifiers,
            clickCount: clickCount
        )
        if result.selectionChanged {
            onListSelectionChanged?(listInteraction.selectedIndices)
        }
        if result.doubleClickIndex != nil {
            onListOpenSelection?()
        }
    }

    func handleMouseDragged(point: CGPoint, modifiers: NSEvent.ModifierFlags, layout: MetalShellRenderer.Layout) {
        guard layout.content.contains(point) else { return }
        let local = CGPoint(x: point.x - layout.content.minX, y: point.y - layout.content.minY)
        let result = listInteraction.handleMouseDragged(
            point: local,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight,
            viewportHeight: layout.content.height,
            modifiers: modifiers
        )
        if result.selectionChanged {
            onListSelectionChanged?(listInteraction.selectedIndices)
        }
    }

    func handleMouseUp(layout _: MetalShellRenderer.Layout) {
        let result = listInteraction.handleMouseUp()
        if result.shouldOpenSelection {
            onListOpenSelection?()
        }
    }

    func handleScrollWheel(event: NSEvent, point: CGPoint, layout: MetalShellRenderer.Layout) {
        guard layout.content.contains(point) else { return }
        scrollController.handleScrollWheel(event)
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == 36 || event.keyCode == 76 {
            onListOpenSelection?()
            return true
        }
        if event.keyCode == 51 {
            onListGoUp?()
            return true
        }
        return false
    }

    func hitTestList(point: CGPoint, layout: MetalShellRenderer.Layout) -> Int? {
        guard layout.content.contains(point) else { return nil }
        let local = CGPoint(x: point.x - layout.content.minX, y: point.y - layout.content.minY)
        return listInteraction.hitTest(
            point: local,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight
        )
    }

    func selectIndex(_ index: Int, modifiers: NSEvent.ModifierFlags) {
        listInteraction.selectIndex(index, modifiers: modifiers)
        onListSelectionChanged?(listInteraction.selectedIndices)
    }

    private func sidebarIndex(at point: CGPoint, layout: MetalShellRenderer.Layout) -> Int? {
        let rowStart = layout.sidebar.minY + 34
        let rowHeight: CGFloat = 30
        let y = point.y - rowStart
        guard y >= 0 else { return nil }
        let index = Int(floor(y / rowHeight))
        return sidebarEntries.indices.contains(index) ? index : nil
    }
}
