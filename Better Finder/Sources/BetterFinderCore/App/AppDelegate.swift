import AppKit


public class AppDelegate: NSObject, NSApplicationDelegate {
    var mainWindowController: MainWindowController?
    var metalShellWindowController: MetalShellWindowController?
    var settingsWindowController: SettingsWindowController?
    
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
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsManager.shared.applyTheme()
        setupMenu()
        
        if shouldUseMetalShell() {
            metalShellWindowController = MetalShellWindowController()
            metalShellWindowController?.showWindow(nil)
        } else {
            mainWindowController = MainWindowController()
            mainWindowController?.showWindow(nil)
            bindMenuTargets()
        }
        configureFileSystemEvents()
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
        
        NSApp.activate(ignoringOtherApps: true)
    }

    private func shouldUseMetalShell() -> Bool {
        if SettingsManager.shared.useMetalShell { return true }
        let env = ProcessInfo.processInfo.environment["BF_USE_METAL_SHELL"] ?? ""
        return env == "1" || env.lowercased() == "true"
    }
    
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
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
        
        // View menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu
        
        let toggleSidebar = NSMenuItem(title: "Toggle Sidebar", action: #selector(MainWindowController.toggleSidebar(_:)), keyEquivalent: "\\")
        toggleSidebar.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(toggleSidebar)
        toggleSidebarItem = toggleSidebar
        
        let toggleInspector = NSMenuItem(title: "Toggle Inspector", action: #selector(MainWindowController.toggleInspector(_:)), keyEquivalent: "i")
        toggleInspector.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(toggleInspector)
        toggleInspectorItem = toggleInspector
        
        let commandPalette = NSMenuItem(title: "Command Palette", action: #selector(MainWindowController.showCommandPalette(_:)), keyEquivalent: "k")
        commandPalette.keyEquivalentModifierMask = [.command]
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

        let newTab = NSMenuItem(title: "New Tab", action: #selector(MainWindowController.newTab(_:)), keyEquivalent: "t")
        newTab.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(newTab)
        newTabItem = newTab
        
        let closeTab = NSMenuItem(title: "Close Tab", action: #selector(MainWindowController.closeTab(_:)), keyEquivalent: "w")
        closeTab.keyEquivalentModifierMask = [.command]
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

        let batch = NSMenuItem(title: "Batch Rename…", action: #selector(MainWindowController.showBatchRename(_:)), keyEquivalent: "r")
        batch.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(batch)
        batchRenameItem = batch
        
        // Go menu
        let goMenuItem = NSMenuItem()
        mainMenu.addItem(goMenuItem)
        let goMenu = NSMenu(title: "Go")
        goMenuItem.submenu = goMenu
        
        let goUp = NSMenuItem(title: "Go Up", action: #selector(MainWindowController.goUp(_:)), keyEquivalent: "u")
        goUp.keyEquivalentModifierMask = [.command]
        goMenu.addItem(goUp)
        goUpItem = goUp
        
        // Find menu
        let findMenuItem = NSMenuItem()
        mainMenu.addItem(findMenuItem)
        let findMenu = NSMenu(title: "Find")
        findMenuItem.submenu = findMenu
        
        let find = NSMenuItem(title: "Search", action: #selector(MainWindowController.focusSearch(_:)), keyEquivalent: "f")
        find.keyEquivalentModifierMask = [.command]
        findMenu.addItem(find)
        searchItem = find
    }
    
    private func bindMenuTargets() {
        let target = mainWindowController
        toggleSidebarItem?.target = target
        toggleInspectorItem?.target = target
        goUpItem?.target = target
        searchItem?.target = target
        commandPaletteItem?.target = target
        reloadItem?.target = target
        toggleFlattenItem?.target = target
        newTabItem?.target = target
        closeTabItem?.target = target
        togglePaneItem?.target = target
        goToItem?.target = target
        batchRenameItem?.target = target
    }

    private func configureFileSystemEvents() {
        let config = IndexingPaths.current(defaults: UserDefaults.standard)
        FileSystemEventsMonitor.shared.updateWatchedPaths(config.paths)
        delayedIndexingWorkItem?.cancel()
        let workItem = DispatchWorkItem {
            IndexingManager.shared.warmDirectories(config.roots, depth: 2, includeHidden: false)
            IndexingManager.shared.startGlobalIndexing(roots: config.roots, includeHidden: false)
        }
        delayedIndexingWorkItem = workItem
        // Let the initial window render before indexing work starts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: workItem)
    }
    
    @objc private func handleFavoritesChange() {
        configureFileSystemEvents()
    }
}
