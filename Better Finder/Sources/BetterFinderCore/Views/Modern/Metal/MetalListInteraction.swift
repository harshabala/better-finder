import AppKit

struct MetalListInteractionResult {
    let selectionChanged: Bool
    let shouldOpenSelection: Bool
    let doubleClickIndex: Int?
    let marqueeRect: CGRect?
}

final class MetalListInteraction {
    struct GridLayout {
        let columns: Int
        let itemSize: CGSize
        let spacing: CGFloat
        let inset: CGFloat
    }

    private(set) var selectedIndices = IndexSet()
    private(set) var hoverIndex: Int?
    private var lastSelectionAnchor: Int?
    private var filesCount: Int = 0
    private var displayMode: FileListDisplayMode = .list
    private var gridLayout: GridLayout?

    private var dragStartPoint: CGPoint?
    private var dragStartRow: Int?
    private var isDraggingSelection = false
    private var pendingSingleClickOpen = false
    private var dragModifiers: NSEvent.ModifierFlags = []
    private var dragSelectionBase = IndexSet()
    private var marqueeRect: CGRect?

    func marqueeRectExists() -> Bool {
        return marqueeRect != nil
    }

    func updateFilesCount(_ count: Int) {
        filesCount = max(0, count)
        selectedIndices = IndexSet(selectedIndices.filter { $0 < filesCount })
        if let hoverIndex, hoverIndex >= filesCount {
            self.hoverIndex = nil
        }
    }

    func updateDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
    }

    func updateGridLayout(_ layout: GridLayout?) {
        gridLayout = layout
    }

    func reset() {
        selectedIndices.removeAll()
        hoverIndex = nil
        lastSelectionAnchor = nil
        filesCount = 0
        dragStartPoint = nil
        dragStartRow = nil
        isDraggingSelection = false
        pendingSingleClickOpen = false
        marqueeRect = nil
    }

    func selectOnly(_ index: Int) {
        guard index >= 0 && index < filesCount else { return }
        selectedIndices = IndexSet(integer: index)
        lastSelectionAnchor = index
    }
    
    func selectAll() {
        guard filesCount > 0 else { return }
        selectedIndices = IndexSet(integersIn: 0..<filesCount)
        lastSelectionAnchor = 0
    }
    
    func selectIndex(_ index: Int, modifiers: NSEvent.ModifierFlags) {
        let isCommand = modifiers.contains(.command)
        let isShift = modifiers.contains(.shift)
        
        if isShift, let anchor = lastSelectionAnchor {
            let range = (min(anchor, index))...(max(anchor, index))
            selectedIndices = IndexSet(range)
        } else if isCommand {
            if selectedIndices.contains(index) {
                selectedIndices.remove(index)
            } else {
                selectedIndices.insert(index)
            }
            lastSelectionAnchor = index
        } else {
            selectedIndices = IndexSet(integer: index)
            lastSelectionAnchor = index
        }
    }

    func hitTest(point: CGPoint, scrollOffset: CGFloat, rowHeight: CGFloat) -> Int? {
        let index = indexAt(point: point, scrollOffset: scrollOffset, rowHeight: rowHeight)
        return (index >= 0 && index < filesCount) ? index : nil
    }

    func handleMouseDown(
        point: CGPoint,
        scrollOffset: CGFloat,
        rowHeight: CGFloat,
        modifiers: NSEvent.ModifierFlags,
        clickCount: Int
    ) -> MetalListInteractionResult {
        let row = indexAt(point: point, scrollOffset: scrollOffset, rowHeight: rowHeight)
        guard row >= 0 && row < filesCount else {
            pendingSingleClickOpen = false
            return MetalListInteractionResult(selectionChanged: false, shouldOpenSelection: false, doubleClickIndex: nil, marqueeRect: nil)
        }

        let isCommand = modifiers.contains(.command)
        let isShift = modifiers.contains(.shift)
        var selectionChanged = false

        if isShift, let anchor = lastSelectionAnchor {
            let range = (min(anchor, row))...(max(anchor, row))
            selectedIndices = IndexSet(range)
            selectionChanged = true
        } else if isCommand {
            if selectedIndices.contains(row) {
                selectedIndices.remove(row)
            } else {
                selectedIndices.insert(row)
            }
            lastSelectionAnchor = row
            selectionChanged = true
        } else {
            selectedIndices = IndexSet(integer: row)
            lastSelectionAnchor = row
            selectionChanged = true
        }

        dragStartPoint = point
        dragStartRow = row
        isDraggingSelection = false
        marqueeRect = nil
        dragSelectionBase = selectedIndices
        dragModifiers = modifiers

        let shouldOpen = SettingsManager.shared.openOnSingleClick && !isCommand && !isShift && clickCount == 1
        pendingSingleClickOpen = shouldOpen
        let doubleClick = clickCount >= 2 ? row : nil
        if doubleClick != nil { pendingSingleClickOpen = false }
        return MetalListInteractionResult(selectionChanged: selectionChanged, shouldOpenSelection: false, doubleClickIndex: doubleClick, marqueeRect: marqueeRect)
    }

    func handleMouseDragged(point: CGPoint, scrollOffset: CGFloat, rowHeight: CGFloat, viewportHeight: CGFloat, modifiers: NSEvent.ModifierFlags) -> MetalListInteractionResult {
        guard let startPoint = dragStartPoint else {
            return MetalListInteractionResult(selectionChanged: false, shouldOpenSelection: false, doubleClickIndex: nil, marqueeRect: marqueeRect)
        }
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let dist = sqrt(dx * dx + dy * dy)
        if !isDraggingSelection && dist < 3 {
            return MetalListInteractionResult(selectionChanged: false, shouldOpenSelection: false, doubleClickIndex: nil, marqueeRect: marqueeRect)
        }

        isDraggingSelection = true
        pendingSingleClickOpen = false

        let startRow = dragStartRow ?? indexAt(point: startPoint, scrollOffset: scrollOffset, rowHeight: rowHeight)
        let currentRow = indexAt(point: point, scrollOffset: scrollOffset, rowHeight: rowHeight, clamp: true)
        let lower = max(0, min(startRow, currentRow))
        let upper = min(filesCount - 1, max(startRow, currentRow))
        let dragRange = IndexSet(lower...upper)

        let flags = modifiers.isEmpty ? dragModifiers : modifiers
        let isCommand = flags.contains(.command)
        let isShift = flags.contains(.shift)

        if isShift, let anchor = lastSelectionAnchor {
            let rLower = max(0, min(anchor, currentRow))
            let rUpper = min(filesCount - 1, max(anchor, currentRow))
            let range = IndexSet(rLower...rUpper)
            selectedIndices = isCommand ? dragSelectionBase.union(range) : range
        } else if isCommand {
            selectedIndices = dragSelectionBase.union(dragRange)
        } else {
            selectedIndices = dragRange
        }

        let minX = min(startPoint.x, point.x)
        let minY = max(0, min(startPoint.y, point.y))
        let maxX = max(startPoint.x, point.x)
        let maxY = min(viewportHeight, max(startPoint.y, point.y))
        marqueeRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)

        return MetalListInteractionResult(selectionChanged: true, shouldOpenSelection: false, doubleClickIndex: nil, marqueeRect: marqueeRect)
    }

    func handleMouseUp() -> MetalListInteractionResult {
        let shouldOpen = pendingSingleClickOpen && !isDraggingSelection
        pendingSingleClickOpen = false
        isDraggingSelection = false
        dragStartPoint = nil
        dragStartRow = nil
        marqueeRect = nil
        return MetalListInteractionResult(selectionChanged: false, shouldOpenSelection: shouldOpen, doubleClickIndex: nil, marqueeRect: nil)
    }

    func handleMouseMoved(point: CGPoint, scrollOffset: CGFloat, rowHeight: CGFloat) -> Bool {
        let row = indexAt(point: point, scrollOffset: scrollOffset, rowHeight: rowHeight)
        let clamped: Int? = (row >= 0 && row < filesCount) ? row : nil
        if clamped != hoverIndex {
            hoverIndex = clamped
            return true
        }
        return false
    }

    func rowIndex(point: CGPoint, scrollOffset: CGFloat, rowHeight: CGFloat, clamp: Bool = false) -> Int {
        return indexAt(point: point, scrollOffset: scrollOffset, rowHeight: rowHeight, clamp: clamp)
    }

    private func indexAt(point: CGPoint, scrollOffset: CGFloat, rowHeight: CGFloat, clamp: Bool = false) -> Int {
        switch displayMode {
        case .list, .columns, .tree:
            let y = point.y + scrollOffset
            guard rowHeight > 0 else { return -1 }
            let raw = Int(floor(y / rowHeight))
            if clamp {
                return min(max(raw, 0), max(filesCount - 1, 0))
            }
            return raw
        case .grid:
            guard let layout = gridLayout else { return -1 }
            let x = point.x - layout.inset
            let y = point.y + scrollOffset - layout.inset
            if x < 0 || y < 0 { return -1 }
            let col = Int(floor(x / (layout.itemSize.width + layout.spacing)))
            let row = Int(floor(y / (layout.itemSize.height + layout.spacing)))
            if col < 0 || col >= layout.columns { return -1 }
            let index = row * layout.columns + col
            if clamp {
                return min(max(index, 0), max(filesCount - 1, 0))
            }
            return index
        }
    }
}
