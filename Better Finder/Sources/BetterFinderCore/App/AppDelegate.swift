import AppKit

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

public class AppDelegate: NSObject, NSApplicationDelegate {
    var mainWindowControllers: Set<MainWindowController> = []
    var settingsWindowController: SettingsWindowController?
    private var hasConfiguredFileSystemEvents = false
    private let benchmarkConfiguration = BenchmarkConfiguration.current
    private var benchmarkObservers: [NSObjectProtocol] = []
    private var thumbnailManager: ThumbnailManager?
    private var indexingManager: IndexingManager?
    private var memoryPressureHandler: MemoryPressureHandler?
    private let startupProfiler = StartupProfiler.shared
    
    private var toggleSidebarItem: NSMenuItem?
    private var toggleInspectorItem: NSMenuItem?
    private var goUpItem: NSMenuItem?
    private var searchItem: NSMenuItem?
    private var commandPaletteItem: NSMenuItem?
    private var reloadItem: NSMenuItem?
    private var toggleFlattenItem: NSMenuItem?
    private var newTabItem: NSMenuItem?
    private var closeTabItem: NSMenuItem?
    private var togglePaneItem: NSMenuItem?
    private var goToItem: NSMenuItem?
    private var batchRenameItem: NSMenuItem?
    private var delayedIndexingWorkItem: DispatchWorkItem?
    
    var onboardingWindowController: OnboardingWindowController?
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        startupProfiler.markPhaseStart(.appInit)
        AppLogger.shared.info("Application did finish launching", category: .app)
        SettingsManager.shared.applyTheme()
        NSWindow.allowsAutomaticWindowTabbing = true
        setupMenu()
        memoryPressureHandler = MemoryPressureHandler.shared
        memoryPressureHandler?.startMonitoring()
        startupProfiler.markPhaseEnd(.appInit)
        startupProfiler.markPhaseStart(.windowCreation)
        configureBenchmarkAutomationIfNeeded()

        // Render the explorer immediately for fast perceived startup.
        showMainWindow()
        
        AppLogger.shared.debug("Checking Full Disk Access", category: .app)
        // Perform check asynchronously so launch/UI never blocks on permission checks.
        DispatchQueue.global(qos: .userInitiated).async {
            let hasAccess = self.shouldSkipOnboarding() || PermissionsManager.shared.hasFullDiskAccess
            
            DispatchQueue.main.async {
                if hasAccess {
                    AppLogger.shared.notice("Full Disk Access available; enabling indexing and watchers", category: .app)
                    self.onboardingWindowController?.close()
                    self.onboardingWindowController = nil
                    self.configureFileSystemEventsIfNeeded()
                } else {
                    AppLogger.shared.notice("Full Disk Access missing; showing onboarding", category: .app)
                    self.showOnboardingWindow()
                    IndexingManager.shared.statusSubject.send("Full Disk Access needed for complete indexing")
                }
            }
        }
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFavoritesChange),
            name: .favoritesDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFavoritesChange),
            name: .flattenedRootsDidChange,
            object: nil
        )
        // Listen for window closing to clean up controllers
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: nil)

        // Present error alerts from data/security layers (decoupled from managers)
        NotificationCenter.default.addObserver(self, selector: #selector(handleMetadataIndexError(_:)), name: .metadataIndexError, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSecurityError(_:)), name: .securityManagerError, object: nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleCutSelection),
            name: .cutSelection,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePasteCutFiles),
            name: .pasteCutFiles,
            object: nil
        )
        
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let hasVisibleWindow = NSApp.windows.contains { !$0.isMiniaturized && $0.isVisible }
            if !hasVisibleWindow {
                self.showMainWindow()
            }
        }
        AppLogger.shared.info("Application launch flow completed", category: .app)

        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString),
              url.scheme == "betterfinder" else {
            return
        }
        
        DispatchQueue.main.async {
            switch url.host {
            case "open":
                if let path = url.queryParameters["path"] {
                    let fileURL = URL(fileURLWithPath: path)
                    guard FileManager.default.isReadableFile(atPath: path) else {
                        AppLogger.shared.warning("URL handler: path not readable: \(path)", category: .app)
                        return
                    }
                    NotificationCenter.default.post(name: .navigateToURL, object: fileURL)
                }
            case "search":
                if let query = url.queryParameters["query"] {
                    NotificationCenter.default.post(name: .performGlobalSearch, object: query)
                }
            default:
                break
            }
        }
    }
    
    @objc func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }

        // Remove from our sets if present
        if let controller = mainWindowControllers.first(where: { $0.window === window }) {
            mainWindowControllers.remove(controller)
        }
    }

    private var lastErrorAlertTime = Date.distantPast

    @objc func handleMetadataIndexError(_ notification: Notification) {
        // Rate limit: suppress if shown within the last 30 seconds
        guard Date().timeIntervalSince(lastErrorAlertTime) > 30 else { return }
        lastErrorAlertTime = Date()

        let message = notification.userInfo?["message"] as? String ?? "An indexing error occurred."
        let alert = NSAlert()
        alert.messageText = "Indexing Error"
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.runModal()
    }

    @objc func handleSecurityError(_ notification: Notification) {
        guard Date().timeIntervalSince(lastErrorAlertTime) > 30 else { return }
        lastErrorAlertTime = Date()

        let message = notification.userInfo?["message"] as? String ?? "A security error occurred."
        let alert = NSAlert()
        alert.messageText = "Security Error"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    @objc func editCut(_ sender: Any?) {
        NotificationCenter.default.post(name: .cutSelection, object: nil)
    }

    @objc func editPaste(_ sender: Any?) {
        NotificationCenter.default.post(name: .pasteCutFiles, object: nil)
    }

    @objc private func handleCutSelection() {
        activeFileListController()?.cutSelection()
    }

    @objc private func handlePasteCutFiles() {
        activeFileListController()?.pasteCutFiles()
    }

    private func activeFileListController() -> FileListController? {
        mainWindowControllers.first?.currentFileListController()
    }

    func showMainWindow() {
        AppLogger.shared.debug("Showing main window", category: .app)
        do {
            let controller = MainWindowController()
            mainWindowControllers.insert(controller)
            // Programmatic window controllers may skip windowDidLoad on some launch paths.
            // Force one-time UI wiring before first show to avoid blank windows.
            controller.performWindowSetup()
            controller.showWindow(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.startupProfiler.markPhaseEnd(.windowCreation)
                self?.startupProfiler.markPhaseStart(.indexWarmup)
                
                Task {
                    await IndexWarmupManager.shared.warmup()
                    self?.startupProfiler.markPhaseEnd(.indexWarmup)
                    self?.startupProfiler.markPhaseStart(.ready)
                    self?.startupProfiler.logMetrics()
                }
            }
            DispatchQueue.main.async {
                let window = controller.window
                let visibility = (window?.isVisible ?? false) ? "visible" : "not_visible"
                PerformanceTelemetry.shared.completeAppLaunch(
                    context: [
                        "window_visible": visibility,
                        "window_count": "\(self.mainWindowControllers.count)"
                    ]
                )
                NotificationCenter.default.post(name: .benchmarkLaunchInteractive, object: controller)
            }
        }
    }
    
    func showOnboardingWindow() {
        AppLogger.shared.debug("Showing onboarding window", category: .app)
        onboardingWindowController = OnboardingWindowController()
        onboardingWindowController?.showWindow(nil)
    }
    
    func onboardingDidComplete() {
        onboardingWindowController?.close()
        onboardingWindowController = nil
        if mainWindowControllers.isEmpty {
            showMainWindow()
        }
        configureFileSystemEventsIfNeeded()
    }

    private func shouldSkipOnboarding() -> Bool {
        let env = ProcessInfo.processInfo.environment["BF_SKIP_ONBOARDING"] ?? ""
        return env == "1" || env.lowercased() == "true"
    }
    
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    public func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool {
        false
    }

    public func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool {
        false
    }

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
    
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }
    
    @objc func newWindow(_ sender: Any?) {
        showMainWindow()
    }
    
    private func setupMenu() {
        let mainMenu = NSMenu()
        NSApp.mainMenu = mainMenu
        
        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "Better Finder")
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "Quit Better Finder", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        
        // File menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu
        
        let newWindowItem = NSMenuItem(title: "New Window", action: #selector(newWindow(_:)), keyEquivalent: "n")
        newWindowItem.target = self // AppDelegate handles this
        fileMenu.addItem(newWindowItem)
        
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        
        // Edit menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        
        let undoItem = NSMenuItem(title: "Undo", action: #selector(MainWindowController.undoFileOperation(_:)), keyEquivalent: "z")
        undoItem.keyEquivalentModifierMask = [.command]
        editMenu.addItem(undoItem)
        
        let redoItem = NSMenuItem(title: "Redo", action: #selector(MainWindowController.redoFileOperation(_:)), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        
        editMenu.addItem(.separator())
        
        let moveToTrash = createMenuItem(title: "Move to Trash", action: #selector(MainWindowController.moveSelectionToTrash(_:)), hotkeyAction: .moveToTrash)
        editMenu.addItem(moveToTrash)

        editMenu.addItem(.separator())

        let cutItem = NSMenuItem(title: "Cut", action: #selector(editCut(_:)), keyEquivalent: "x")
        editMenu.addItem(cutItem)

        let pasteItem = NSMenuItem(title: "Paste", action: #selector(editPaste(_:)), keyEquivalent: "v")
        editMenu.addItem(pasteItem)
        
        // View menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu
        
        let toggleSidebar = NSMenuItem(title: "Toggle Sidebar", action: #selector(MainWindowController.toggleSidebar(_:)), keyEquivalent: "\\")
        toggleSidebar.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(toggleSidebar)
        toggleSidebarItem = toggleSidebar
        
        let toggleInspector = createMenuItem(title: "Toggle Inspector", action: #selector(MainWindowController.toggleInspector(_:)), hotkeyAction: .showInspector)
        viewMenu.addItem(toggleInspector)
        toggleInspectorItem = toggleInspector
        
        let commandPalette = createMenuItem(title: "Command Palette", action: #selector(MainWindowController.showCommandPalette(_:)), hotkeyAction: .commandPalette)
        viewMenu.addItem(commandPalette)
        commandPaletteItem = commandPalette

        let flatten = NSMenuItem(title: "Toggle Flattened Folder Mode", action: #selector(MainWindowController.toggleFlattenedView(_:)), keyEquivalent: "f")
        flatten.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(flatten)
        toggleFlattenItem = flatten

        let reload = NSMenuItem(title: "Reload Folder", action: #selector(MainWindowController.reloadCurrentFolder(_:)), keyEquivalent: "r")
        reload.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(reload)
        reloadItem = reload

        let newTab = createMenuItem(title: "New Tab", action: #selector(MainWindowController.newTab(_:)), hotkeyAction: .newTab)
        viewMenu.addItem(newTab)
        newTabItem = newTab
        
        let closeTab = createMenuItem(title: "Close Tab", action: #selector(MainWindowController.closeTab(_:)), hotkeyAction: .closeTab)
        viewMenu.addItem(closeTab)
        closeTabItem = closeTab

        let togglePane = NSMenuItem(title: "Toggle Second Pane", action: #selector(MainWindowController.toggleSecondPane(_:)), keyEquivalent: "d")
        togglePane.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(togglePane)
        togglePaneItem = togglePane

        let goTo = NSMenuItem(title: "Go To…", action: #selector(MainWindowController.showGoTo(_:)), keyEquivalent: "g")
        goTo.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(goTo)
        goToItem = goTo

        let batch = createMenuItem(title: "Batch Rename…", action: #selector(MainWindowController.showBatchRename(_:)), hotkeyAction: .batchRename)
        viewMenu.addItem(batch)
        batchRenameItem = batch

        let groupByMenu = NSMenu()
        groupByMenu.addItem(withTitle: "None", action: #selector(groupByNone(_:)), keyEquivalent: "")
        groupByMenu.addItem(withTitle: "Type", action: #selector(groupByType(_:)), keyEquivalent: "")
        groupByMenu.addItem(withTitle: "Date", action: #selector(groupByDate(_:)), keyEquivalent: "")
        groupByMenu.addItem(withTitle: "Size", action: #selector(groupBySize(_:)), keyEquivalent: "")

        let groupByItem = NSMenuItem(title: "Group By", action: nil, keyEquivalent: "")
        groupByItem.submenu = groupByMenu
        viewMenu.addItem(groupByItem)
        
        // Go menu
        let goMenuItem = NSMenuItem()
        mainMenu.addItem(goMenuItem)
        let goMenu = NSMenu(title: "Go")
        goMenuItem.submenu = goMenu
        
        let goUp = createMenuItem(title: "Go Up", action: #selector(MainWindowController.goUp(_:)), hotkeyAction: .goToParent)
        goMenu.addItem(goUp)
        goUpItem = goUp
        
        let terminal = createMenuItem(title: "Open Terminal Here", action: #selector(MainWindowController.openTerminalHere(_:)), hotkeyAction: .openTerminalHere)
        goMenu.addItem(terminal)
        
        // Find menu
        let findMenuItem = NSMenuItem()
        mainMenu.addItem(findMenuItem)
        let findMenu = NSMenu(title: "Find")
        findMenuItem.submenu = findMenu
        
        let find = createMenuItem(title: "Search", action: #selector(MainWindowController.focusSearch(_:)), hotkeyAction: .search)
        findMenu.addItem(find)
        searchItem = find
        
        // Help menu
        let helpMenuItem = NSMenuItem()
        mainMenu.addItem(helpMenuItem)
        let helpMenu = NSMenu(title: "Help")
        helpMenuItem.submenu = helpMenu
        
        let takeTour = NSMenuItem(title: "Take Tour", action: #selector(takeTour(_:)), keyEquivalent: "")
        takeTour.target = self
        helpMenu.addItem(takeTour)
    }
    
    @objc func takeTour(_ sender: Any?) {
        showOnboardingWindow()
    }
    
    private func createMenuItem(title: String, action: Selector, hotkeyAction: HotkeyManager.Action) -> NSMenuItem {
        let hk = HotkeyManager.shared
        let item = NSMenuItem(title: title, action: action, keyEquivalent: hk.keyEquivalent(for: hotkeyAction))
        item.keyEquivalentModifierMask = hk.modifierMask(for: hotkeyAction)
        return item
    }
    
    // bindMenuTargets is less relevant with multiple windows, as First Responder should handle it.
    // But we can keep it nil-targeted (nil targets First Responder).
    // The previous implementation hardcoded the target to `mainWindowController`.
    // Now we should let the Responder Chain handle it.
    // So we DON'T set targets for these items in `setupMenu` (wait, I already did set them above to be nil-targeted by default?)
    // In `setupMenu` above, I removed `bindMenuTargets` call and implementation.
    // And I removed the specific item variables (toggleSidebarItem, etc) from being used?
    // Wait, I declared them at top but didn't use them in setupMenu except for assignment.
    // And I removed `bindMenuTargets`.
    // By default, NSMenuItem with nil target targets the First Responder.
    // `MainWindowController` should be in the responder chain if it's the key window.
    // So this is actually IMPROVED.
    
    private func configureFileSystemEvents() {
        let config = IndexingPaths.current(defaults: UserDefaults.standard)
        FileSystemEventsMonitor.shared.updateWatchedPaths(config.paths)
        delayedIndexingWorkItem?.cancel()
        let shouldRunGlobalIndexing = shouldEnableGlobalIndexing()
        let workItem = DispatchWorkItem {
            if shouldRunGlobalIndexing {
                IndexingManager.shared.warmDirectories(config.roots, depth: 1, includeHidden: false)
                IndexingManager.shared.startGlobalIndexing(roots: config.roots, includeHidden: false)
            } else {
                IndexingManager.shared.statusSubject.send("Safe mode: full background indexing disabled")
            }
        }
        delayedIndexingWorkItem = workItem
        // Let the initial window render before indexing work starts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: workItem)
    }

    private func configureFileSystemEventsIfNeeded() {
        guard !hasConfiguredFileSystemEvents else { return }
        hasConfiguredFileSystemEvents = true
        configureFileSystemEvents()
    }
    
    private func shouldEnableGlobalIndexing() -> Bool {
        let disableEnv = ProcessInfo.processInfo.environment["BF_DISABLE_GLOBAL_INDEXING"] ?? ""
        if disableEnv == "1" || disableEnv.lowercased() == "true" {
            return false
        }
        let env = ProcessInfo.processInfo.environment["BF_ENABLE_GLOBAL_INDEXING"] ?? ""
        if env == "1" || env.lowercased() == "true" {
            return true
        }
        // Safety-first default: keep launch indexing shallow unless explicitly enabled.
        return false
    }
    
    @objc private func handleFavoritesChange() {
        guard hasConfiguredFileSystemEvents else { return }
        configureFileSystemEvents()
    }
    
    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open New Window", action: #selector(newWindow(_:)), keyEquivalent: "")
        return menu
    }
    
    public func applicationWillTerminate(_ notification: Notification) {
        AppLogger.shared.info("Application will terminate; stopping native indexer daemon", category: .app)
        NativeIndexer.shared.stopDaemon()
        benchmarkObservers.forEach(NotificationCenter.default.removeObserver)
        benchmarkObservers.removeAll()
    }

    private func configureBenchmarkAutomationIfNeeded() {
        guard let benchmarkConfiguration else { return }

        benchmarkObservers.append(
            NotificationCenter.default.addObserver(
                forName: .benchmarkDirectoryLoadComplete,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let self else { return }
                guard let loadedPath = notification.userInfo?["path"] as? String else { return }
                if let expectedPath = benchmarkConfiguration.initialDirectory?.path, expectedPath != loadedPath {
                    return
                }

                if benchmarkConfiguration.scenario == .directoryLoad {
                    NSApp.terminate(nil)
                } else if benchmarkConfiguration.scenario == .search,
                          let query = benchmarkConfiguration.searchQuery,
                          !query.isEmpty {
                    self.mainWindowControllers.first?.runAutomationSearch(query)
                }
            }
        )

        benchmarkObservers.append(
            NotificationCenter.default.addObserver(
                forName: .benchmarkSearchResultsVisible,
                object: nil,
                queue: .main
            ) { _ in
                if benchmarkConfiguration.scenario == .search {
                    NSApp.terminate(nil)
                }
            }
        )

        benchmarkObservers.append(
            NotificationCenter.default.addObserver(
                forName: .benchmarkLaunchInteractive,
                object: nil,
                queue: .main
            ) { _ in
                if benchmarkConfiguration.scenario == .launch {
                    NSApp.terminate(nil)
                }
            }
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + benchmarkConfiguration.timeoutSeconds) {
            NSApp.terminate(nil)
        }
    }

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
}
