import AppKit
import MetalKit

final class MetalShellView: NSView {
    private let mtkView: MetalShellMTKView
    private let listRenderer: MetalListRenderer
    private let shellRenderer: MetalShellRenderer
    private let interaction = MetalShellInteractionLayer()

    private var sidebarEntries: [MetalShellInteractionLayer.SidebarEntry] = []
    private var currentDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    private var files: [FileMetadata] = []
    private var loadTask: Task<Void, Never>?
    private var hoveredListIndex: Int?

    override init(frame frameRect: NSRect) {
        fatalError("Use MetalShellView.makeOrNil(frame:) to handle fallbacks")
    }

    private init(frame frameRect: NSRect, device: MTLDevice) throws {
        self.mtkView = MetalShellMTKView(frame: .zero, device: device)
        self.listRenderer = MetalListRenderer(device: device)
        self.shellRenderer = try MetalShellRenderer(device: device, listRenderer: listRenderer)
        super.init(frame: frameRect)
        setupViews()
        setupSidebarEntries()
        bindInteraction()
        selectSidebar(index: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func makeOrNil(frame: NSRect) -> MetalShellView? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            return try MetalShellView(frame: frame, device: device)
        } catch {
            print("[MetalShellView] Failed to create Metal shell: \(error)")
            return nil
        }
    }

    deinit {
        loadTask?.cancel()
    }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor

        mtkView.translatesAutoresizingMaskIntoConstraints = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.delegate = shellRenderer
        addSubview(mtkView)

        NSLayoutConstraint.activate([
            mtkView.topAnchor.constraint(equalTo: topAnchor),
            mtkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mtkView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        mtkView.onMouseDown = { [weak self] event in
            self?.handleMouseDown(event)
        }
        mtkView.onMouseMoved = { [weak self] event in
            self?.handleMouseMoved(event)
        }
        mtkView.onMouseDragged = { [weak self] event in
            self?.handleMouseDragged(event)
        }
        mtkView.onMouseUp = { [weak self] _ in
            self?.handleMouseUp()
        }
        mtkView.onScrollWheel = { [weak self] event in
            self?.handleScrollWheel(event)
        }
        mtkView.onKeyDown = { [weak self] event in
            self?.interaction.handleKeyDown(event) ?? false
        }
    }

    private func setupSidebarEntries() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        sidebarEntries = [
            .init(title: "Home", url: home),
            .init(title: "Desktop", url: home.appendingPathComponent("Desktop")),
            .init(title: "Documents", url: home.appendingPathComponent("Documents")),
            .init(title: "Downloads", url: home.appendingPathComponent("Downloads")),
            .init(title: "Applications", url: URL(fileURLWithPath: "/Applications"))
        ]
        interaction.setSidebarEntries(sidebarEntries, selectedIndex: 0)
        shellRenderer.setSidebar(
            rows: sidebarEntries.map { .init(title: $0.title) },
            selectedIndex: 0,
            hoveredIndex: nil
        )
    }

    private func bindInteraction() {
        interaction.onSidebarSelectionChanged = { [weak self] selected, hovered in
            guard let self else { return }
            shellRenderer.setSidebar(
                rows: sidebarEntries.map { .init(title: $0.title) },
                selectedIndex: selected,
                hoveredIndex: hovered
            )
        }

        interaction.onSidebarOpen = { [weak self] entry in
            self?.loadDirectory(entry.url)
        }

        interaction.onListSelectionChanged = { [weak self] indices in
            guard let self else { return }
            listRenderer.selectedIndices = indices
            updateInspectorCards()
        }

        interaction.onListHoverChanged = { [weak self] index in
            guard let self else { return }
            hoveredListIndex = index
            listRenderer.hoverIndex = index
            listRenderer.hoverBreadcrumb = hoverBreadcrumb(for: index)
        }

        interaction.onListOpenSelection = { [weak self] in
            self?.openCurrentSelection()
        }

        interaction.onListGoUp = { [weak self] in
            guard let self else { return }
            loadDirectory(currentDirectory.deletingLastPathComponent())
        }

        interaction.onScrollOffsetChanged = { [weak self] offset in
            self?.listRenderer.scrollOffset = offset
        }

        listRenderer.onFrame = { [weak self] delta in
            self?.interaction.step(delta: delta)
        }
    }

    private func selectSidebar(index: Int) {
        guard sidebarEntries.indices.contains(index) else { return }
        loadDirectory(sidebarEntries[index].url)
    }

    private func loadDirectory(_ directory: URL) {
        loadTask?.cancel()
        currentDirectory = directory
        shellRenderer.setCurrentDirectory(directory.path)
        hoveredListIndex = nil
        listRenderer.hoverIndex = nil
        listRenderer.hoverBreadcrumb = nil

        loadTask = Task {
            var merged: [FileMetadata] = []
            let stream = await AsyncFileManager.shared.contentsOfDirectory(
                at: directory,
                sort: .name,
                showHidden: SettingsManager.shared.showHiddenFiles
            )
            do {
                for try await batch in stream {
                    if Task.isCancelled { return }
                    merged.append(contentsOf: batch)
                    await MainActor.run {
                        self.applyFiles(merged)
                    }
                }
            } catch {
                await MainActor.run {
                    self.applyFiles([])
                }
            }
        }
    }

    private func applyFiles(_ files: [FileMetadata]) {
        self.files = files
        listRenderer.files = files
        listRenderer.isFlattened = false
        listRenderer.baseDirectory = currentDirectory
        listRenderer.displayMode = .list
        interaction.updateFilesCount(files.count, displayMode: .list)
        updateContentMetrics()
        updateInspectorCards()
    }

    override func layout() {
        super.layout()
        updateContentMetrics()
    }

    private func updateContentMetrics() {
        let contentHeight = CGFloat(files.count) * DesignSystem.Layout.rowHeight
        let viewportHeight = max(0, shellRenderer.currentLayout.content.height)
        listRenderer.contentHeight = contentHeight
        interaction.updateViewport(contentHeight: contentHeight, viewportHeight: viewportHeight)
    }

    private func updateInspectorCards() {
        let selected = interaction.currentSelectedIndices().first
        guard let idx = selected, files.indices.contains(idx) else {
            shellRenderer.setInspector(cards: [
                .init(title: "Selection", value: "No file selected"),
                .init(title: "Directory", value: currentDirectory.lastPathComponent.isEmpty ? currentDirectory.path : currentDirectory.lastPathComponent)
            ])
            return
        }

        let file = files[idx]
        shellRenderer.setInspector(cards: [
            .init(title: "Name", value: file.name),
            .init(title: "Type", value: file.type),
            .init(title: "Size", value: file.isDirectory ? "--" : file.humanSize),
            .init(title: "Modified", value: file.relativeDateString),
            .init(title: "Path", value: file.url.path)
        ])
    }

    private func openCurrentSelection() {
        guard let idx = interaction.currentSelectedIndices().first,
              files.indices.contains(idx) else { return }
        let file = files[idx]
        if file.isDirectory {
            loadDirectory(file.url)
        } else {
            NSWorkspace.shared.open(file.url)
        }
    }

    private func hoverBreadcrumb(for index: Int?) -> String? {
        guard let idx = index, files.indices.contains(idx) else { return nil }
        let file = files[idx]
        let path = file.url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    // MARK: - Drag & Drop Support
    
    // We need to detect drag initiation
    private var dragStartPoint: NSPoint?
    
    private func handleMouseDown(_ event: NSEvent) {
        dragStartPoint = event.locationInWindow
        
        let point = mtkView.convert(event.locationInWindow, from: nil)
        interaction.handleMouseDown(
            point: point,
            modifiers: event.modifierFlags,
            clickCount: event.clickCount,
            layout: shellRenderer.currentLayout
        )
        mtkView.window?.makeFirstResponder(mtkView)
    }

    private func handleMouseMoved(_ event: NSEvent) {
        let point = mtkView.convert(event.locationInWindow, from: nil)
        interaction.handleMouseMoved(point: point, layout: shellRenderer.currentLayout)
    }

    private func handleMouseDragged(_ event: NSEvent) {
        // Check if this is a drag start (moved more than a few pixels)
        if let start = dragStartPoint {
            let current = event.locationInWindow
            let distance = hypot(current.x - start.x, current.y - start.y)
            if distance > 5 {
                if attemptDragStart(event) {
                    dragStartPoint = nil
                    return
                }
            }
        }
        
        let point = mtkView.convert(event.locationInWindow, from: nil)
        interaction.handleMouseDragged(point: point, modifiers: event.modifierFlags, layout: shellRenderer.currentLayout)
    }

    private func attemptDragStart(_ event: NSEvent) -> Bool {
        // Only allow drag if we are hovering over a selected item
        // or a specific item that becomes selected
        let point = mtkView.convert(event.locationInWindow, from: nil)
        
        // Check list items
        if let index = interaction.hitTestList(point: point, layout: shellRenderer.currentLayout) {
             // If not selected, select it (unless creating a multi-selection)
            if !interaction.currentSelectedIndices().contains(index) {
                interaction.selectIndex(index, modifiers: [])
            }
            
            let selectedIndices = interaction.currentSelectedIndices()
            let validIndices = selectedIndices.filter { files.indices.contains($0) }
            if validIndices.isEmpty { return false }
            
            let dragItems = validIndices.map { idx -> NSDraggingItem in
                let file = files[idx]
                let provider = NSFilePromiseProvider(fileType: file.extension, delegate: self)
                provider.userInfo = ["url": file.url]
                
                let item = NSDraggingItem(pasteboardWriter: provider)
                
                // Fancy Drag Image
                // We'll just use a simple screenshot of the row for now, or a generic icon
                let image = NSImage(size: NSSize(width: 200, height: 40), flipped: false) { rect in
                    NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
                    rect.fill()
                    let str = file.name as NSString
                    let attrs: [NSAttributedString.Key: Any] = [
                        .foregroundColor: NSColor.labelColor,
                        .font: NSFont.systemFont(ofSize: 13)
                    ]
                    str.draw(at: NSPoint(x: 10, y: 10), withAttributes: attrs)
                    return true
                }
                
                // Center the image on the mouse
                let component = NSDraggingImageComponent(key: .icon)
                component.contents = image
                component.frame = NSRect(origin: .zero, size: image.size)
                item.imageComponentsProvider = { [component] }
                
                // Set the dragging frame
                // We'd ideally map this to the actual Metal row rect
                let dragOrigin = mtkView.convert(point, to: nil)
                item.draggingFrame = NSRect(origin: dragOrigin, size: image.size)
                
                return item
            }
            
            let session = beginDraggingSession(with: dragItems, event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
            return true
        }
        
        return false
    }

    private func handleMouseUp() {
        dragStartPoint = nil
        interaction.handleMouseUp(layout: shellRenderer.currentLayout)
    }
    
    private func handleScrollWheel(_ event: NSEvent) {
        let point = mtkView.convert(event.locationInWindow, from: nil)
        interaction.handleScrollWheel(event: event, point: point, layout: shellRenderer.currentLayout)
    }
}

extension MetalShellView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }
}

extension MetalShellView: NSFilePromiseProviderDelegate {
    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        guard let info = filePromiseProvider.userInfo as? [String: Any],
              let url = info["url"] as? URL else { return "file" }
        return url.lastPathComponent
    }
    
    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let info = filePromiseProvider.userInfo as? [String: Any],
              let sourceURL = info["url"] as? URL else {
            completionHandler(NSError(domain: "BetterFinder", code: 1, userInfo: nil))
            return
        }
        
        do {
            try FileManager.default.copyItem(at: sourceURL, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

final class MetalShellMTKView: MTKView {
    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseMoved: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onScrollWheel: ((NSEvent) -> Void)?
    
    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
        // super.mouseDown(with: event) // Don't forward to super if we want correct drag behavior? 
        // actually for MTKView super might be needed for internal state
    }

    override func mouseMoved(with event: NSEvent) {
        onMouseMoved?(event)
    }

    override func mouseDragged(with event: NSEvent) {
        onMouseDragged?(event)
    }

    override func mouseUp(with event: NSEvent) {
        onMouseUp?(event)
    }

    override func scrollWheel(with event: NSEvent) {
        onScrollWheel?(event)
    }

    override func keyDown(with event: NSEvent) {
        if let handled = onKeyDown?(event), handled {
            return
        }
        super.keyDown(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let options: NSTrackingArea.Options = [.mouseMoved, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
        _ = window
    }
}
