import AppKit
import MetalKit

final class MetalFileListView: NSView, FileListViewProtocol, NSDraggingSource {
    weak var fileListDelegate: ModernFileListDelegate?

    private let headerView = FileListHeaderView()
    private let mtkView: MetalListMTKView
    private let renderer: MetalListRenderer
    private let scrollController = MetalListScrollController()

    private var files: [FileMetadata] = []
    private var contentHeight: CGFloat = 0
    private var isFlattened = false
    private var baseDirectory: URL?
    private let interaction = MetalListInteraction()
    private var displayMode: FileListDisplayMode = .list

    /// The caller must verify `MTLCreateSystemDefaultDevice() != nil` before
    /// constructing this view.  If Metal is unavailable, use ModernFileListView.
    override init(frame frameRect: NSRect) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            // preconditionFailure is preferred over fatalError — it is optimised
            // away in Release builds so the app won't crash silently.
            preconditionFailure("MetalFileListView requires Metal support. The caller must check MTLCreateSystemDefaultDevice() before construction.")
        }

        self.mtkView = MetalListMTKView(frame: .zero, device: device)
        self.renderer = MetalListRenderer(device: device)
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        renderer.cleanup()
        mtkView.delegate = nil
    }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.cgColor

        registerForDraggedTypes([.fileURL])

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.setShowsPath(isFlattened)
        addSubview(headerView)

        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.delegate = renderer
        mtkView.translatesAutoresizingMaskIntoConstraints = false
        mtkView.mouseDownHandler = { [weak self] event in
            self?.handleMouseDown(event)
        }
        mtkView.mouseMovedHandler = { [weak self] event in
            self?.handleMouseMoved(event)
        }
        mtkView.mouseDraggedHandler = { [weak self] event in
            self?.handleMouseDragged(event)
        }
        mtkView.mouseUpHandler = { [weak self] _ in
            self?.handleMouseUp()
        }
        mtkView.scrollWheelHandler = { [weak self] event in
            self?.handleScrollWheel(event)
        }
        mtkView.rightMouseHandler = { [weak self] event in
            self?.handleRightMouse(event)
        }
        mtkView.keyDownHandler = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        addSubview(mtkView)

        scrollController.rowHeightProvider = { [weak self] in
            guard let self else { return DesignSystem.Layout.rowHeight }
            switch self.displayMode {
            case .list, .columns, .tree:
                return DesignSystem.Layout.rowHeight
            case .grid:
                return DesignSystem.Layout.gridItemSize.height + DesignSystem.Spacing.md
            }
        }
        scrollController.onOffsetChanged = { [weak self] offset in
            self?.renderer.scrollOffset = offset
        }
        renderer.onFrame = { [weak self] dt in
            self?.scrollController.step(dt)
        }

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 24),

            mtkView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            mtkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mtkView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

    }

    override func layout() {
        super.layout()
        updateContentSize()
        updateMetalFrame()
    }

    private func updateContentSize() {
        let height: CGFloat
        switch displayMode {
        case .list, .columns, .tree:
            height = CGFloat(files.count) * DesignSystem.Layout.rowHeight
            interaction.updateGridLayout(nil)
        case .grid:
            let layout = gridLayout()
            interaction.updateGridLayout(layout)
            let rows = max(1, Int(ceil(Double(files.count) / Double(layout.columns))))
            height = CGFloat(rows) * (layout.itemSize.height + layout.spacing) + layout.inset * 2
        }
        contentHeight = height
        scrollController.contentHeight = height
        renderer.contentHeight = height
        scrollController.clampOffset()
        scrollController.onOffsetChanged?(scrollController.offset)
    }

    private func updateMetalFrame() {
        renderer.viewportSize = mtkView.bounds.size
        scrollController.viewportHeight = mtkView.bounds.height
        scrollController.clampOffset()
    }

    // MARK: - FileListViewProtocol
    func setFiles(_ files: [FileMetadata]) {
        self.files = files
        renderer.files = files
        interaction.updateFilesCount(files.count)
        renderer.resetThumbnailCache()
        updateContentSize()
    }

    func appendFiles(_ newFiles: [FileMetadata]) {
        guard !newFiles.isEmpty else { return }
        files.append(contentsOf: newFiles)
        renderer.files = files
        interaction.updateFilesCount(files.count)
        updateContentSize()
    }

    func resetFiles() {
        files.removeAll()
        renderer.files = []
        interaction.reset()
        renderer.selectedIndices = []
        renderer.resetThumbnailCache()
        updateContentSize()
    }

    func setFlattened(_ enabled: Bool, baseDirectory: URL) {
        isFlattened = enabled
        self.baseDirectory = baseDirectory
        headerView.setShowsPath(enabled)
        renderer.isFlattened = enabled
        renderer.baseDirectory = baseDirectory
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        interaction.updateDisplayMode(mode)
        renderer.displayMode = mode
        headerView.isHidden = (mode == .grid)
        updateContentSize()
    }

    func selectedFile() -> FileMetadata? {
        let selectedIndices = interaction.selectedIndices
        guard let idx = selectedIndices.first, idx >= 0, idx < files.count else { return nil }
        return files[idx]
    }

    func selectedFiles() -> [FileMetadata] {
        interaction.selectedIndices.compactMap { idx in
            guard idx >= 0 && idx < files.count else { return nil }
            return files[idx]
        }
    }

    func goBack() {
        fileListDelegate?.fileListDidRequestGoBack(self)
    }

    func goForward() {
        fileListDelegate?.fileListDidRequestGoForward(self)
    }

    func selectAll() {
        interaction.selectAll()
        renderer.selectedIndices = interaction.selectedIndices
        fileListDelegate?.fileListDidChangeSelection(self)
    }

    // MARK: - Dragging Destination
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return fileListDelegate?.fileList(self, validateDrop: sender) ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        return fileListDelegate?.fileList(self, acceptDrop: sender) ?? false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return [.copy, .move]
        default:
            return [.move]
        }
    }

    // MARK: - Input
    private func handleMouseDown(_ event: NSEvent) {
        let point = mtkView.convert(event.locationInWindow, from: nil)
        let result = interaction.handleMouseDown(
            point: point,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight,
            modifiers: event.modifierFlags,
            clickCount: event.clickCount
        )
        if result.selectionChanged {
            renderer.selectedIndices = interaction.selectedIndices
            renderer.selectionTriggered = true
            fileListDelegate?.fileListDidChangeSelection(self)
        }
        if let doubleIndex = result.doubleClickIndex, doubleIndex >= 0, doubleIndex < files.count {
            renderer.triggerPulse(for: doubleIndex)
            fileListDelegate?.fileList(self, didDoubleClickFile: files[doubleIndex])
        }
        renderer.marqueeRect = result.marqueeRect
    }

    private func handleMouseMoved(_ event: NSEvent) {
        let point = mtkView.convert(event.locationInWindow, from: nil)
        let didChange = interaction.handleMouseMoved(
            point: point,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight
        )
        if didChange {
            renderer.hoverIndex = interaction.hoverIndex
            renderer.hoverBreadcrumb = hoverBreadcrumbText()
        }
    }

    private func handleMouseDragged(_ event: NSEvent) {
        let point = mtkView.convert(event.locationInWindow, from: nil)
        let result = interaction.handleMouseDragged(
            point: point,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight,
            viewportHeight: mtkView.bounds.height,
            modifiers: event.modifierFlags
        )
        if result.selectionChanged {
            renderer.selectedIndices = interaction.selectedIndices
            fileListDelegate?.fileListDidChangeSelection(self)
        }
        
        // Start dragging session if needed
        if !result.selectionChanged && !selectedFiles().isEmpty && !interaction.marqueeRectExists() {
            let selected = selectedFiles()
            let items = selected.map { NSDraggingItem(pasteboardWriter: $0.url as NSURL) }
            beginDraggingSession(with: items, event: event, source: self)
        }
        
        renderer.marqueeRect = result.marqueeRect
    }

    private func handleMouseUp() {
        let result = interaction.handleMouseUp()
        if result.shouldOpenSelection {
            triggerPulseForSelection()
            fileListDelegate?.fileListDidRequestOpenSelection(self)
        }
        renderer.marqueeRect = nil
    }

    private func handleScrollWheel(_ event: NSEvent) {
        scrollController.handleScrollWheel(event)
    }

    private func handleRightMouse(_ event: NSEvent) {
        let point = mtkView.convert(event.locationInWindow, from: nil)
        let row = interaction.rowIndex(
            point: point,
            scrollOffset: scrollController.offset,
            rowHeight: DesignSystem.Layout.rowHeight
        )
        guard row >= 0 && row < files.count else { return }
        interaction.selectOnly(row)
        renderer.selectedIndices = interaction.selectedIndices

        let file = files[row]
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(contextOpen), keyEquivalent: "")
        menu.addItem(withTitle: "Reveal in Finder", action: #selector(contextReveal), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Path", action: #selector(contextCopyPath), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Move to Trash", action: #selector(contextMoveToTrash), keyEquivalent: "")
        if file.isDirectory {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Search in Folder", action: #selector(contextSearch), keyEquivalent: "")
            menu.addItem(withTitle: "Pin to Favorites", action: #selector(contextPin), keyEquivalent: "")
            menu.addItem(withTitle: "Pin as Flattened Root", action: #selector(contextPinFlattened), keyEquivalent: "")
        }
        menu.items.forEach { $0.target = self }
        NSMenu.popUpContextMenu(menu, with: event, for: mtkView)
    }

    private func gridLayout() -> MetalListInteraction.GridLayout {
        let inset: CGFloat = 16
        let spacing: CGFloat = 16
        let targetWidth: CGFloat = 150
        let available = max(0, mtkView.bounds.width - inset * 2)
        let columns = max(1, Int((available + spacing) / (targetWidth + spacing)))
        let actualWidth = (available - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let itemHeight = actualWidth + 36
        return MetalListInteraction.GridLayout(columns: columns, itemSize: CGSize(width: actualWidth, height: itemHeight), spacing: spacing, inset: inset)
    }

    private func triggerPulseForSelection() {
        if let index = interaction.selectedIndices.first {
            renderer.triggerPulse(for: index)
        }
    }

    private func hoverBreadcrumbText() -> String? {
        guard let idx = interaction.hoverIndex, idx >= 0, idx < files.count else { return nil }
        let file = files[idx]
        let path = file.url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var displayPath = path
        if path.hasPrefix(home) {
            displayPath = "~" + path.dropFirst(home.count)
        }
        let components = displayPath.split(separator: "/").map(String.init)
        if components.count <= 4 {
            return components.joined(separator: " / ")
        }
        let tail = components.suffix(3)
        return "… / " + tail.joined(separator: " / ")
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
            triggerPulseForSelection()
            fileListDelegate?.fileListDidRequestOpenSelection(self)
            return true
        }
        // ⌘⌫ — Move to Trash
        if event.keyCode == 51 && event.modifierFlags.contains(.command) {
            moveSelectionToTrash()
            return true
        }
        if event.keyCode == 51 { // Delete/Backspace
            fileListDelegate?.fileListDidRequestGoUp(self)
            return true
        }
        if event.keyCode == 49 { // Space
            // Quick Look
            if let file = selectedFile() {
                fileListDelegate?.fileList(self, didTriggerPreview: file)
                return true
            }
        }
        if event.keyCode == 34 && event.modifierFlags.contains(.command) { // ⌘I
            if let file = selectedFile() {
                fileListDelegate?.fileList(self, didRequestGetInfo: file)
                return true
            }
        }
        return false
    }

    @objc private func contextOpen() {
        fileListDelegate?.fileListDidRequestOpenSelection(self)
    }

    @objc private func contextReveal() {
        guard let file = selectedFile() else { return }
        fileListDelegate?.fileList(self, revealFile: file)
    }

    @objc private func contextCopyPath() {
        guard let file = selectedFile() else { return }
        fileListDelegate?.fileList(self, copyPathFor: file)
    }

    @objc private func contextSearch() {
        guard let file = selectedFile() else { return }
        fileListDelegate?.fileList(self, searchInFolder: file)
    }

    @objc private func contextPin() {
        guard let file = selectedFile() else { return }
        fileListDelegate?.fileList(self, pinFavorite: file)
    }

    @objc private func contextPinFlattened() {
        guard let file = selectedFile() else { return }
        fileListDelegate?.fileList(self, pinFlattenedRoot: file)
    }

    @objc private func contextMoveToTrash() {
        moveSelectionToTrash()
    }

    private func moveSelectionToTrash() {
        let selected = selectedFiles()
        guard !selected.isEmpty else { return }
        
        Task {
            let urls = selected.map { $0.url }
            if await TrashManager.shared.moveToTrash(urls) != nil {
                await MainActor.run {
                    let trashedPaths = Set(urls.map { $0.path })
                    let remaining = files.filter { !trashedPaths.contains($0.url.path) }
                    setFiles(remaining)
                    interaction.reset()
                    renderer.selectedIndices = []
                    fileListDelegate?.fileListDidChangeSelection(self)
                }
            }
        }
    }

    var selectedRow: Int {
        interaction.selectedIndices.first ?? -1
    }

    func cellView(atRow row: Int) -> NSTableCellView? {
        nil
    }

    func setSectionData(_ data: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)]) {
    }

    var sectionData: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)] {
        return []
    }
}

final class MetalListMTKView: MTKView {
    var mouseDownHandler: ((NSEvent) -> Void)?
    var mouseMovedHandler: ((NSEvent) -> Void)?
    var mouseDraggedHandler: ((NSEvent) -> Void)?
    var mouseUpHandler: ((NSEvent) -> Void)?
    var rightMouseHandler: ((NSEvent) -> Void)?
    var keyDownHandler: ((NSEvent) -> Bool)?
    var scrollWheelHandler: ((NSEvent) -> Void)?

    override func mouseDown(with event: NSEvent) {
        mouseDownHandler?(event)
        super.mouseDown(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        mouseMovedHandler?(event)
        super.mouseMoved(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        mouseDraggedHandler?(event)
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        mouseUpHandler?(event)
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        rightMouseHandler?(event)
        super.rightMouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        scrollWheelHandler?(event)
    }

    override func keyDown(with event: NSEvent) {
        if let handled = keyDownHandler?(event), handled {
            return
        }
        super.keyDown(with: event)
    }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let options: NSTrackingArea.Options = [.mouseMoved, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
        window?.acceptsMouseMovedEvents = true
    }
}
