import AppKit
import Combine
import Quartz

class MainWindowController: NSWindowController, FileListControllerDelegate, NSWindowRestoration {
    
    // MARK: - Controllers
    private let sidebarView = ModernSidebarView()
    private let paneContainer: PaneContainerController
    private let inspectorController = InspectorController()
    private var commandPaletteController: CommandPaletteWindowController?
    private var goToController: GoToWindowController?
    private var batchRenameController: BatchRenameWindowController?
    private var getInfoController: GetInfoWindowController?
    private lazy var homepageController = HomepageViewController()
    private var isShowingHomepage = false
    
    // MARK: - Layout
    private let splitViewController = NSSplitViewController()
    private var sidebarItem: NSSplitViewItem!
    private var contentItem: NSSplitViewItem!
    private var inspectorItem: NSSplitViewItem!
    
    // MARK: - Toolbar
    private let toolbar = NSToolbar(identifier: "MainToolbar")
    private var searchField: NSSearchField?
    private var viewModeControl: NSSegmentedControl?
    private var flattenedMode: Bool = false
    private var displayMode: FileListDisplayMode = .list
    
    private var cancellables = Set<AnyCancellable>()
    private var iconSizeThrottleWorkItem: DispatchWorkItem?
    
    // MARK: - Quick Look
    private var quickLookItems: [URL] = []
    private var didPerformWindowSetup = false

    private static func defaultInitialDirectory() -> URL {
        if let benchmarkDirectory = BenchmarkConfiguration.current?.initialDirectory,
           FileManager.default.fileExists(atPath: benchmarkDirectory.path) {
            return benchmarkDirectory
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
    
    // MARK: - Init
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        
        window.center()
        window.minSize = NSSize(width: 600, height: 400)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.styleMask.insert(.fullSizeContentView)
        window.backgroundColor = .windowBackgroundColor
        window.minSize = NSSize(width: 600, height: 400)
        
        self.init(window: window)
        
        setupSplitView()
        loadDisplayModePreference()
        setupToolbar()
    }
    
    override init(window: NSWindow?) {
        self.paneContainer = PaneContainerController(
            initialDirectory: Self.defaultInitialDirectory(),
            delegate: nil  // Will be set in windowDidLoad
        )
        super.init(window: window)
    }
    
    init(fileListController: FileListController) {
        self.paneContainer = PaneContainerController(
            initialDirectory: fileListController.currentDirectoryURL(),
            delegate: nil  // Will be set in windowDidLoad
        )
        super.init(window: nil)
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupSplitView() {
        splitViewController.splitView.isVertical = true
        splitViewController.splitView.dividerStyle = .thin
        
        // Sidebar
        sidebarItem = NSSplitViewItem(sidebarWithViewController: NSViewController())
        let sidebarContainer = NSView()
        sidebarContainer.translatesAutoresizingMaskIntoConstraints = false
        sidebarItem.viewController.view = sidebarContainer
        
        // Add vibrancy to sidebar
        let effectView = NSVisualEffectView()
        effectView.blendingMode = .behindWindow
        effectView.material = .sidebar
        effectView.state = .followsWindowActiveState
        effectView.translatesAutoresizingMaskIntoConstraints = false
        
        sidebarContainer.addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            effectView.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor)
        ])
        
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(sidebarView)
        NSLayoutConstraint.activate([
            sidebarView.topAnchor.constraint(equalTo: effectView.topAnchor),
            sidebarView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            sidebarView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            sidebarView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])
        
        sidebarItem.minimumThickness = DesignSystem.Layout.sidebarMinWidth
        sidebarItem.maximumThickness = DesignSystem.Layout.sidebarMaxWidth
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .init(250)
        splitViewController.addSplitViewItem(sidebarItem)
        
        // Content
        contentItem = NSSplitViewItem(viewController: paneContainer)
        contentItem.minimumThickness = 400
        contentItem.holdingPriority = .init(100)
        splitViewController.addSplitViewItem(contentItem)
        
        // Inspector
        inspectorItem = NSSplitViewItem(viewController: inspectorController)
        inspectorItem.minimumThickness = DesignSystem.Layout.inspectorMinWidth
        inspectorItem.maximumThickness = DesignSystem.Layout.inspectorMaxWidth
        inspectorItem.canCollapse = true
        inspectorItem.isCollapsed = true
        inspectorItem.holdingPriority = .init(250)
        splitViewController.addSplitViewItem(inspectorItem)
        
        // DON'T set contentViewController here - it triggers view loading during init!
        // Will be set in windowDidLoad() instead
        // DON'T set contentViewController here - it triggers view loading during init!
    }
    
    override func windowDidLoad() {
        super.windowDidLoad()
        performWindowSetup()
    }
    
    func performWindowSetup() {
        guard !didPerformWindowSetup else { return }
        didPerformWindowSetup = true
        
        // Set the contentViewController - this triggers view loading
        contentViewController = splitViewController
        
        // Set up delegates
        setupDelegates()
        paneContainer.setFileDelegate(self)
        
        // Apply split positions
        applyInitialSplitPositions()
        
        // Show the window
        // Window state restoration is safe: restoreState(with:) validates URLs
        // and falls back to home directory if the restored path is unreachable.
        window?.isRestorable = true
        window?.identifier = NSUserInterfaceItemIdentifier("MainWindow")
        window?.restorationClass = MainWindowController.self

        if let contentVC = contentViewController {
            window?.makeFirstResponder(contentVC)
        }
    }
    
    // MARK: - State Restoration
    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        // Encode current directory if possible
        if let dir = paneContainer.activeFileListController()?.currentDirectoryURL() {
            coder.encode(dir, forKey: "CurrentDirectory")
        }
        // Encode view state
        coder.encode(displayMode == .grid ? "grid" : (displayMode == .columns ? "columns" : "list"), forKey: "DisplayMode")
        coder.encode(flattenedMode, forKey: "FlattenedMode")
        coder.encode(isShowingHomepage, forKey: "IsShowingHomepage")
    }
    
    override func restoreState(with coder: NSCoder) {
        super.restoreState(with: coder)

        // Restore view mode
        if let savedMode = coder.decodeObject(of: NSString.self, forKey: "DisplayMode") as String? {
            let mode: FileListDisplayMode = savedMode == "grid" ? .grid : (savedMode == "columns" ? .columns : .list)
            applyDisplayMode(mode, updateControl: true)
        }

        // Restore flattened mode
        if coder.decodeBool(forKey: "FlattenedMode") {
            setFlattenedMode(true)
        }

        // Restore homepage or directory
        if coder.decodeBool(forKey: "IsShowingHomepage") {
            showHomepage()
            return
        }

        if let url = coder.decodeObject(of: NSURL.self, forKey: "CurrentDirectory") as URL? {
            let isReachable: Bool
            do {
                isReachable = try url.checkResourceIsReachable()
            } catch {
                AppLogger.shared.warning(
                    "Failed to validate restored directory; falling back to home directory",
                    category: .ui,
                    metadata: [
                        "path": url.path,
                        "error": error.localizedDescription
                    ]
                )
                isReachable = false
            }
            let target = isReachable ? url : FileManager.default.homeDirectoryForCurrentUser
            paneContainer.openDirectory(target, inNewTab: false)
        }
    }
    
    static func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder, completionHandler: @escaping (NSWindow?, Error?) -> Void) {
        let controller = MainWindowController()
        // We let the restoreState instance method handle the actual data restoration later
        completionHandler(controller.window, nil)
    }
    
    private func applyInitialSplitPositions() {
        let splitView = splitViewController.splitView
        splitView.layoutSubtreeIfNeeded()

        var totalWidth = splitView.bounds.width
        if totalWidth <= 0 {
            totalWidth = window?.contentLayoutRect.width ?? window?.frame.width ?? 0
        }

        guard totalWidth > 0 else {
            // Prevent infinite loop: only retry once after a delay
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.applyInitialSplitPositions()
            }
            return
        }

        let sidebarWidth: CGFloat = 220
        splitView.setPosition(sidebarWidth, ofDividerAt: 0)

        if inspectorItem.isCollapsed {
            // Content takes all remaining space
        } else {
            let inspectorWidth: CGFloat = 280
            let rightDivider = max(sidebarWidth + 400, totalWidth - inspectorWidth)
            splitView.setPosition(rightDivider, ofDividerAt: 1)
        }
    }
    
    private func setupToolbar() {
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.showsBaselineSeparator = false
        window?.toolbar = toolbar
    }




    
    private func setupDelegates() {
        sidebarView.delegate = self
        paneContainer.setFileDelegate(self)
        homepageController.delegate = self
    }

    @objc func showCommandPalette(_ sender: Any?) {
        var commands: [CommandPaletteWindowController.Command] = [
            .init(title: "Toggle Sidebar", shortcut: "⌘\\") { [weak self] in self?.toggleSidebar(nil) },
            .init(title: "Toggle Inspector", shortcut: "⌥⌘I") { [weak self] in self?.toggleInspector(nil) },
            .init(title: "Go Up", shortcut: "⌘U") { [weak self] in self?.goUp(nil) },
            .init(title: "Search", shortcut: "⌘F") { [weak self] in self?.focusSearch(nil) },
            .init(title: "Toggle Flattened Folder Mode", shortcut: "⌥⌘F") { [weak self] in self?.toggleFlattenedView(nil) },
            .init(title: "Reload Folder", shortcut: "⌘R") { [weak self] in
                self?.paneContainer.activeFileListController()?.reloadCurrentDirectory()
            },
            .init(title: "Go To…", shortcut: "⌘G") { [weak self] in
                self?.showGoTo(nil)
            },
            .init(title: "Batch Rename…", shortcut: "⌥⌘R") { [weak self] in
                self?.showBatchRename(nil)
            },
            .init(title: "Toggle Hidden Files", shortcut: nil) {
                SettingsManager.shared.showHiddenFiles.toggle()
            },
            .init(title: "Toggle Second Pane", shortcut: nil) { [weak self] in
                self?.paneContainer.toggleSecondPane()
            },
            .init(title: "Split Vertical", shortcut: nil) { [weak self] in
                self?.paneContainer.setOrientation(.vertical)
            },
            .init(title: "Split Horizontal", shortcut: nil) { [weak self] in
                self?.paneContainer.setOrientation(.horizontal)
            },
            .init(title: "New Tab", shortcut: "⌘T") { [weak self] in
                self?.paneContainer.newTab()
            },
            .init(title: "Close Tab", shortcut: "⌘W") { [weak self] in
                self?.paneContainer.closeTab()
            }
        ]
        
        let selection = paneContainer.activeFileListController()?.currentSelection()
        let currentDir = paneContainer.activeFileListController()?.currentDirectoryURL()
            ?? FileManager.default.homeDirectoryForCurrentUser
        if let selection {
            commands.append(.init(title: "Open \"\(selection.name)\"", shortcut: "↩") { [weak self] in
                self?.openSelection(selection)
            })
            commands.append(.init(title: "Get Info", shortcut: "⌘I") { [weak self] in
                self?.showGetInfo(nil)
            })
            commands.append(.init(title: "Reveal \"\(selection.name)\" in Finder", shortcut: nil) {
                NSWorkspace.shared.activateFileViewerSelecting([selection.url])
            })
            commands.append(.init(title: "Copy Path of \"\(selection.name)\"", shortcut: nil) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(selection.url.path, forType: .string)
            })
            commands.append(.init(title: "Open in Right Pane", shortcut: nil) { [weak self] in
                self?.paneContainer.openDirectoryInTrailingPane(selection.url)
            })
        } else {
            commands.append(.init(title: "Reveal Current Folder in Finder", shortcut: nil) {
                NSWorkspace.shared.activateFileViewerSelecting([currentDir])
            })
            commands.append(.init(title: "Copy Current Folder Path", shortcut: nil) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(currentDir.path, forType: .string)
            })
        }
        
        let recent = paneContainer.activeFileListController()?.recentDirectories(limit: 6) ?? []
        if !recent.isEmpty {
            for url in recent {
                let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
                commands.append(.init(title: "Open Recent: \(name)", shortcut: nil) { [weak self] in
                    self?.paneContainer.openDirectory(url, inNewTab: false)
                })
            }
        }
        
        if commandPaletteController == nil {
            commandPaletteController = CommandPaletteWindowController(
                commands: commands,
                searchProvider: { [weak self] query, completion in
                    self?.buildCommandPaletteSearch(query: query, completion: completion)
                }
            )
        } else {
            commandPaletteController?.updateCommands(
                commands,
                searchProvider: { [weak self] query, completion in
                    self?.buildCommandPaletteSearch(query: query, completion: completion)
                }
            )
        }
        commandPaletteController?.show(relativeTo: window)
    }

    func currentFileListController() -> FileListController? {
        paneContainer.activeFileListController()
    }

    private func buildCommandPaletteSearch(query: String, completion: @escaping ([CommandPaletteWindowController.Command]) -> Void) {
        guard let controller = paneContainer.activeFileListController() else {
            completion([])
            return
        }
        let currentDir = controller.currentDirectoryURL()
        let includeHidden = SettingsManager.shared.showHiddenFiles
        let localLimit = 20
        
        DispatchQueue.global(qos: .userInitiated).async {
            let metadataIndex = ServiceLocator.shared.resolve(MetadataIndex.self) ?? MetadataIndex.shared
            let localMatches = metadataIndex.searchDescendants(
                parentPath: currentDir.path,
                query: query,
                includeHidden: includeHidden,
                limit: localLimit
            )
            
            let localCommands = localMatches.map { file in
                let parent = file.url.deletingLastPathComponent().path
                let relative = parent.hasPrefix(currentDir.path)
                    ? parent.replacingOccurrences(of: currentDir.path, with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    : parent
                let suffix = relative.isEmpty ? "—" : relative
                let title = "In \(currentDir.lastPathComponent): \(file.name) — \(suffix)"
                return CommandPaletteWindowController.Command(
                    title: title,
                    shortcut: nil
                ) { [weak self] in
                    self?.openSelection(file)
                }
            }
            
            GlobalSearchManager.shared.search(query: query, limit: 40) { globalResults in
                let localPaths = Set(localMatches.map { $0.url.path })
                let globalCommands = globalResults
                    .filter { !localPaths.contains($0.url.path) }
                    .map { file in
                        let parent = file.url.deletingLastPathComponent().path
                        let title = "Open \(file.name) — \(parent)"
                        return CommandPaletteWindowController.Command(
                            title: title,
                            shortcut: nil
                        ) { [weak self] in
                            self?.openSelection(file)
                        }
                    }
                completion(localCommands + globalCommands)
            }
        }
    }

    private func openSelection(_ selection: FileMetadata) {
        if selection.isDirectory {
            paneContainer.openDirectory(selection.url, inNewTab: false)
        } else {
            NSWorkspace.shared.open(selection.url)
        }
    }
}

// MARK: - Toolbar Delegate
extension MainWindowController: NSToolbarDelegate {
    
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return [
            .toggleSidebar,
            .flexibleSpace,
            .init("navigation"),
            .init("viewMode"),
            .init("flattened"),
            .init("groupBy"),
            .flexibleSpace,
            .init("search"),
            .init("inspector")
        ]
    }
    
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return toolbarDefaultItemIdentifiers(toolbar)
    }
    
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        
        switch itemIdentifier.rawValue {
        case "navigation":
            return createNavigationItem()
            
        case "viewMode":
            return createViewModeItem()
            
        case "iconSizeSlider":
            return createIconSizeSliderItem()
            
        case "flattened":
            return createFlattenedItem()
            
        case "groupBy":
            return createGroupByItem()
            
        case "search":
            return createSearchItem()
            
        case "inspector":
            return createInspectorItem()
            
        default:
            return nil
        }
    }
    
    private func createNavigationItem() -> NSToolbarItemGroup {
        let backItem = NSToolbarItem(itemIdentifier: .init("back"))
        backItem.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")
        backItem.target = self
        backItem.action = #selector(goBack(_:))
        
        let forwardItem = NSToolbarItem(itemIdentifier: .init("forward"))
        forwardItem.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward")
        forwardItem.target = self
        forwardItem.action = #selector(goForward(_:))
        
        let upItem = NSToolbarItem(itemIdentifier: .init("up"))
        upItem.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "Up")
        upItem.target = self
        upItem.action = #selector(goUp(_:))
        
        let group = NSToolbarItemGroup(itemIdentifier: .init("navigation"))
        group.subitems = [backItem, forwardItem, upItem]
        group.selectionMode = .momentary
        return group
    }
    
    private func createViewModeItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("viewMode"))
        
        let segmented = NSSegmentedControl(
            images: [
                NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Grid")!,
                NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "List")!,
                NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Columns")!
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(viewModeChanged)
        )
        
        segmented.segmentStyle = .separated
        
        switch displayMode {
        case .list: segmented.selectedSegment = 1
        case .grid: segmented.selectedSegment = 0
        case .columns: segmented.selectedSegment = 2
        case .tree: segmented.selectedSegment = 1
        }
        
        self.viewModeControl = segmented
        item.view = segmented
        return item
    }
    
    private func createIconSizeSliderItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("iconSizeSlider"))
        
        let slider = NSSlider(value: Double(SettingsManager.shared.gridIconSize), minValue: 64, maxValue: 256, target: self, action: #selector(iconSizeSliderChanged(_:)))
        slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 100).isActive = true
        slider.controlSize = .small
        
        item.view = slider
        item.label = "Icon Size"
        item.toolTip = "Adjust grid icon size"
        return item
    }
    
    private func createFlattenedItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("flattened"))
        
        let button = NSButton()
        button.bezelStyle = .texturedRounded
        button.image = NSImage(systemSymbolName: "square.stack.3d.down.right", accessibilityDescription: "Flattened View")
        button.target = self
        button.action = #selector(toggleFlattenedView)
        button.state = flattenedMode ? .on : .off
        
        item.view = button
        return item
    }
    
    private func createGroupByItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("groupBy"))
        
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: GroupOption.allCases.map { $0.rawValue })
        popup.target = self
        popup.action = #selector(groupByChanged(_:))
        popup.controlSize = .small
        
        item.view = popup
        item.label = "Group By"
        item.paletteLabel = "Group By"
        item.toolTip = "Group files by criteria"
        
        return item
    }
    
    private func createSearchItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("search"))
        
        let search = NSSearchField()
        search.placeholderString = "Search"
        search.sendsSearchStringImmediately = true
        search.sendsWholeSearchString = false
        search.recentsAutosaveName = "BetterFinderSearchRecents"
        search.widthAnchor.constraint(equalToConstant: 200).isActive = true
        search.target = self
        search.action = #selector(searchChanged(_:))
        search.searchMenuTemplate = Self.buildSearchMenu()
        
        self.searchField = search
        item.view = search
        return item
    }
    
    private func createInspectorItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("inspector"))
        item.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Inspector")
        item.target = self
        item.action = #selector(toggleInspector(_:))
        return item
    }
    
    // MARK: - Actions
    @objc func goBack(_ sender: Any?) {
        // Implement history
        paneContainer.activeFileListController()?.goBack()
    }
    
    @objc func goForward(_ sender: Any?) {
        // Implement forward history
        paneContainer.activeFileListController()?.goForward()
    }
    
    @objc func goUp(_ sender: Any?) {
        paneContainer.activeFileListController()?.goUp()
    }
    
    @objc private func viewModeChanged(_ sender: NSSegmentedControl) {
        // Segment order matches createViewModeItem: 0=Grid, 1=List, 2=Columns
        switch sender.selectedSegment {
        case 0:
            applyDisplayMode(.grid, updateControl: false)
        case 1:
            applyDisplayMode(.list, updateControl: false)
        case 2:
            applyDisplayMode(.columns, updateControl: false)
        default:
            break
        }
    }

    @objc func toggleFlattenedView(_ sender: Any?) {
        if let button = sender as? NSButton {
            setFlattenedMode(button.state == .on)
        } else {
            setFlattenedMode(!flattenedMode)
        }
    }
    
    @objc func iconSizeSliderChanged(_ sender: NSSlider) {
        SettingsManager.shared.gridIconSize = CGFloat(sender.doubleValue)
        guard let controller = paneContainer.activeFileListController(),
              controller.currentDisplayMode == .grid else { return }
        // Throttle layout refreshes to avoid churn during continuous dragging
        iconSizeThrottleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak controller] in
            controller?.triggerLayoutRefresh()
        }
        iconSizeThrottleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }
    
    @objc func openTerminalHere(_ sender: Any?) {
        guard let controller = paneContainer.activeFileListController() else { return }
        let directory = controller.currentDirectory
        
        // Use AppleScript to open Terminal at location
        let script = """
        tell application "Terminal"
            activate
            do script "cd '\(directory.path.replacingOccurrences(of: "'", with: "'\\''"))'"
        end tell
        """
        
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
        }
    }

    private func setFlattenedMode(_ enabled: Bool) {
        flattenedMode = enabled
        paneContainer.setFlattenedMode(enabled)
        sidebarView.setFlattenedEnabled(enabled)
        
        // Find flattened toolbar item and update state if needed
        if let toolbar = window?.toolbar {
            for item in toolbar.items {
                if item.itemIdentifier.rawValue == "flattened", let button = item.view as? NSButton {
                    button.state = enabled ? .on : .off
                }
            }
        }
    }

    private func applyDisplayMode(_ mode: FileListDisplayMode, updateControl: Bool) {
        displayMode = mode
        paneContainer.setDisplayMode(mode)
        
        if updateControl {
            // Segment order matches createViewModeItem: 0=Grid, 1=List, 2=Columns
            switch mode {
            case .grid: viewModeControl?.selectedSegment = 0
            case .list: viewModeControl?.selectedSegment = 1
            case .columns: viewModeControl?.selectedSegment = 2
            case .tree: viewModeControl?.selectedSegment = 1
            }
        }
        
        // Save preference
        UserDefaults.standard.set(mode == .grid ? "grid" : (mode == .columns ? "columns" : (mode == .tree ? "tree" : "list")), forKey: "FileListDisplayMode")
    }
    
    private func loadDisplayModePreference() {
        let saved = UserDefaults.standard.string(forKey: "FileListDisplayMode")
        var mode: FileListDisplayMode = .list
        if saved == "grid" {
            mode = .grid
        } else if saved == "columns" {
            mode = .columns
        }
        applyDisplayMode(mode, updateControl: true)
    }

    private func applySearch(_ query: String) {
        searchField?.stringValue = query
        paneContainer.activeFileListController()?.search(query: query)
    }

    func runAutomationSearch(_ query: String) {
        applySearch(query)
    }
    
    @objc private func searchChanged(_ sender: NSSearchField) {
        paneContainer.activeFileListController()?.search(query: sender.stringValue)
    }
    
    @objc private func groupByChanged(_ sender: NSPopUpButton) {
        let option = GroupOption.allCases[sender.indexOfSelectedItem]
        NotificationCenter.default.post(name: .groupByChanged, object: option)
    }
    
    @objc func toggleInspector(_ sender: Any?) {
        if DesignSystem.prefersReducedMotion() {
            inspectorItem.isCollapsed.toggle()
        } else {
            inspectorItem.animator().isCollapsed.toggle()
        }
    }

    @objc func toggleSidebar(_ sender: Any?) {
        if DesignSystem.prefersReducedMotion() {
            sidebarItem.isCollapsed.toggle()
        } else {
            sidebarItem.animator().isCollapsed.toggle()
        }
    }
    
    @objc func focusSearch(_ sender: Any?) {
        if let searchField = searchField {
            window?.makeFirstResponder(searchField)
        }
    }

    @objc func reloadCurrentFolder(_ sender: Any?) {
        paneContainer.activeFileListController()?.reloadCurrentDirectory()
    }

    @objc func newTab(_ sender: Any?) {
        paneContainer.newTab()
    }

    @objc func closeTab(_ sender: Any?) {
        paneContainer.closeTab()
    }

    @objc func toggleSecondPane(_ sender: Any?) {
        paneContainer.toggleSecondPane()
    }

    @objc func showGoTo(_ sender: Any?) {
        let controller = paneContainer.activeFileListController()
        let currentDir = controller?.currentDirectoryURL() ?? FileManager.default.homeDirectoryForCurrentUser
        let recents = controller?.recentDirectories(limit: 10) ?? []
        if goToController == nil {
            goToController = GoToWindowController()
        }
        goToController?.show(relativeTo: window, currentDirectory: currentDir, recents: recents) { [weak self] url in
            self?.paneContainer.openDirectory(url, inNewTab: false)
        }
    }

    @objc func showBatchRename(_ sender: Any?) {
        guard let controller = paneContainer.activeFileListController() else { return }
        let items = controller.currentSelections().map { $0.url }
        guard !items.isEmpty else { return }
        if batchRenameController == nil {
            batchRenameController = BatchRenameWindowController()
        }
        batchRenameController?.show(relativeTo: window, items: items)
    }

    @objc func showGetInfo(_ sender: Any?) {
        guard let controller = paneContainer.activeFileListController() else { return }
        guard let selection = controller.currentSelection() else { return }
        
        if getInfoController == nil {
            getInfoController = GetInfoWindowController()
        }
        getInfoController?.show(for: [selection.url], relativeTo: window)
    }
    
    @objc func undoFileOperation(_ sender: Any?) {
        Task {
            let success = await FileOperationHistory.shared.undo()
            if success {
                paneContainer.activeFileListController()?.reloadCurrentDirectory()
            }
        }
    }
    
    @objc func redoFileOperation(_ sender: Any?) {
        Task {
            let success = await FileOperationHistory.shared.redo()
            if success {
                paneContainer.activeFileListController()?.reloadCurrentDirectory()
            }
        }
    }
    
    @objc func moveSelectionToTrash(_ sender: Any?) {
        guard let controller = paneContainer.activeFileListController() else { return }
        let selections = controller.currentSelections()
        guard !selections.isEmpty else { return }
        
        Task {
            let urls = selections.map { $0.url }
            if let trashedURLs = await TrashManager.shared.moveToTrash(urls) {
                for (original, trashed) in zip(urls, trashedURLs) {
                    FileOperationHistory.shared.record(.trash(original: original, trashedURL: trashed))
                }
                controller.reloadCurrentDirectory()
            }
        }
    }
    
    private static func buildSearchMenu() -> NSMenu {
        let menu = NSMenu(title: "Search")
        
        let recentsTitle = NSMenuItem(title: "Recent Searches", action: nil, keyEquivalent: "")
        recentsTitle.tag = Int(NSSearchField.recentsTitleMenuItemTag)
        menu.addItem(recentsTitle)
        
        let recents = NSMenuItem(title: "Recents", action: nil, keyEquivalent: "")
        recents.tag = Int(NSSearchField.recentsMenuItemTag)
        menu.addItem(recents)
        
        menu.addItem(.separator())
        
        let clear = NSMenuItem(title: "Clear", action: nil, keyEquivalent: "")
        clear.tag = Int(NSSearchField.clearRecentsMenuItemTag)
        menu.addItem(clear)
        
        return menu
    }
}

// MARK: - Homepage Switching
extension MainWindowController {
    func showHomepage() {
        guard !isShowingHomepage else { return }
        isShowingHomepage = true
        crossfadeContentTo(homepageController)
    }

    func showFileBrowser() {
        guard isShowingHomepage else { return }
        isShowingHomepage = false
        crossfadeContentTo(paneContainer)
    }

    private func crossfadeContentTo(_ newController: NSViewController) {
        let contentView = contentItem.viewController.view

        // Snapshot the current content
        guard let snapshot = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) else {
            contentItem.viewController = newController
            updateWindowTitle()
            return
        }
        contentView.cacheDisplay(in: contentView.bounds, to: snapshot)

        let snapshotImage = NSImage(size: contentView.bounds.size)
        snapshotImage.addRepresentation(snapshot)

        let overlayView = NSImageView(image: snapshotImage)
        overlayView.frame = contentView.bounds
        overlayView.autoresizingMask = [.width, .height] as NSView.AutoresizingMask
        overlayView.wantsLayer = true

        // Swap the view controller underneath
        contentItem.viewController = newController
        newController.view.addSubview(overlayView)

        if DesignSystem.prefersReducedMotion() {
            overlayView.removeFromSuperview()
            updateWindowTitle()
            return
        }

        // Fade out the snapshot
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = DesignSystem.Animation.fast
            ctx.timingFunction = DesignSystem.Animation.easeOut
            overlayView.animator().alphaValue = 0
        }, completionHandler: {
            overlayView.removeFromSuperview()
            self.updateWindowTitle()
        })
    }

    func updateWindowTitle() {
        guard let window, !isShowingHomepage else {
            window?.title = "Better Finder"
            return
        }
        let currentDir = paneContainer.activeFileListController()?.currentDirectoryURL() ?? FileManager.default.homeDirectoryForCurrentUser
        window.title = currentDir.lastPathComponent.isEmpty ? currentDir.path : currentDir.lastPathComponent
    }
}

// MARK: - Sidebar Delegate
extension MainWindowController: ModernSidebarDelegate {
    func sidebar(_ sidebar: ModernSidebarView, didSelectURL url: URL, flattened: Bool, searchQuery: String?) {
        showFileBrowser()
        if flattened {
            setFlattenedMode(true)
        }
        paneContainer.openDirectory(url, inNewTab: false)
        updateWindowTitle()
        if let searchQuery {
            applySearch(searchQuery)
        }
    }
    
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool) {
        setFlattenedMode(enabled)
    }
    
    func sidebarDidSelectMyComputer(_ sidebar: ModernSidebarView) {
        showHomepage()
    }
}

// MARK: - Homepage Delegate
extension MainWindowController: HomepageDelegate {
    func homepage(_ controller: HomepageViewController, didSelectURL url: URL) {
        showFileBrowser()
        paneContainer.openDirectory(url, inNewTab: false)
        updateWindowTitle()
    }
}

// MARK: - FileList Delegate
extension MainWindowController {
    func fileListController(_ controller: FileListController, didTriggerPreview file: FileMetadata) {
        // Toggle Quick Look panel for spacebar preview
        quickLookItems = [file.url]
        if QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        } else {
            QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
        }
    }
    
    func fileListController(_ controller: FileListController, openInSecondaryPane file: FileMetadata) {
        if file.isDirectory {
            paneContainer.openDirectoryInTrailingPane(file.url)
        } else {
            NSWorkspace.shared.open(file.url)
        }
    }

    func fileListController(_ controller: FileListController, searchInFolder file: FileMetadata) {
        if file.isDirectory {
            paneContainer.openDirectory(file.url, inNewTab: false)
            focusSearch(nil)
        }
    }

    func fileListController(_ controller: FileListController, pinFavorite file: FileMetadata) {
        if file.isDirectory {
            sidebarView.addFavorite(url: file.url)
        }
    }
    
    func fileListController(_ controller: FileListController, pinFlattenedRoot file: FileMetadata) {
        if file.isDirectory {
            sidebarView.addFlattenedRoot(url: file.url)
        }
    }
    
    func fileListController(_ controller: FileListController, didToggleFlattened enabled: Bool) {
        setFlattenedMode(enabled)
    }

    func fileListController(_ controller: FileListController, saveFlattenedSearch query: String, root: URL) {
        sidebarView.addFlattenedSearch(root: root, query: query)
    }

    func fileListController(_ controller: FileListController, didRequestGetInfo file: FileMetadata) {
        if getInfoController == nil {
            getInfoController = GetInfoWindowController()
        }
        getInfoController?.show(for: [file.url], relativeTo: window)
    }

    func fileListController(_ controller: FileListController, didSelectFile file: FileMetadata?) {
        if let file = file {
            if inspectorItem.isCollapsed {
                if DesignSystem.prefersReducedMotion() {
                    inspectorItem.isCollapsed = false
                } else {
                    inspectorItem.animator().isCollapsed = false
                }
            }
            inspectorController.preview(file: file)
        }
    }
}

// MARK: - Quick Look Panel
extension MainWindowController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        return true
    }
    
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }
    
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
    
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        return quickLookItems.count
    }
    
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard index >= 0 && index < quickLookItems.count else { return nil }
        return quickLookItems[index] as NSURL
    }
}
