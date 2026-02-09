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
        guard let device = MTLCreateSystemDefaultDevice() else {
            self.mtkView = MetalShellMTKView(frame: .zero, device: nil)
            self.listRenderer = MetalListRenderer(device: MTLCreateSystemDefaultDevice()!)
            self.shellRenderer = MetalShellRenderer(device: MTLCreateSystemDefaultDevice()!, listRenderer: MetalListRenderer(device: MTLCreateSystemDefaultDevice()!))
            super.init(frame: frameRect)
            return
        }

        self.mtkView = MetalShellMTKView(frame: .zero, device: device)
        self.listRenderer = MetalListRenderer(device: device)
        self.shellRenderer = MetalShellRenderer(device: device, listRenderer: listRenderer)
        super.init(frame: frameRect)
        setupViews()
        setupSidebarEntries()
        bindInteraction()
        selectSidebar(index: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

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
        mtkView.keyDownHandler = { [weak self] event in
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

    private func handleMouseDown(_ event: NSEvent) {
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
        let point = mtkView.convert(event.locationInWindow, from: nil)
        interaction.handleMouseDragged(point: point, modifiers: event.modifierFlags, layout: shellRenderer.currentLayout)
    }

    private func handleMouseUp() {
        interaction.handleMouseUp(layout: shellRenderer.currentLayout)
    }

    private func handleScrollWheel(_ event: NSEvent) {
        let point = mtkView.convert(event.locationInWindow, from: nil)
        interaction.handleScrollWheel(event: event, point: point, layout: shellRenderer.currentLayout)
    }
}

final class MetalShellMTKView: MTKView {
    var mouseDownHandler: ((NSEvent) -> Void)?
    var mouseMovedHandler: ((NSEvent) -> Void)?
    var mouseDraggedHandler: ((NSEvent) -> Void)?
    var mouseUpHandler: ((NSEvent) -> Void)?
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
