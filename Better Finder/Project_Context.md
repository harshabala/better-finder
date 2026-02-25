# Better Finder Project Context

## Mission
To build the fastest, most premium file manager for macOS, superior to Finder.
- **Engine**: C++ Indexing + SQLite + WAL Mode.
- **Rendering**: Metal-accelerated UI (120fps).
- **UX**: Instant navigation, indeterminate progress feedback, polished onboarding.

## Recent Changes (Feb 2026)
1. **Storage Optimization**: Implemented WAL Checkpointing (`maybeCheckpointWal`) to prevent DB bloat (50GB+ -> Optimized).
2. **Stability**: Fixed Layout Loop in `ModernFileListView` (epsilon check) and Zombie Indexer processes (`stopDaemon` on generic termination).
3. **UI Polish**: 
    - Updated Onboarding with SF Symbols and "Metal/Speed" branding.
    - Added "Enable Animations" toggle in Settings.
    - Added Dock Menu ("Open New Window").
4. **Build System**:
    - Created `create_dmg.sh` for one-click release building.
    - Fixed build errors in `OnboardingWindowController` and `MetadataIndex`.

## Usage
- **Build Release**: Run `./create_dmg.sh`. Artifact is in `~/Downloads`.
- **Restart Context**: Use this file to ground future agents.

# Source Code

<file path="Package.swift">
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BetterFinder",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "BetterFinder", targets: ["BetterFinder"]),
        .executable(name: "BetterFinderIndexer", targets: ["BetterFinderIndexer"]),
        .executable(name: "BetterFinderIndexerCPP", targets: ["BetterFinderIndexerCPP"]),
        .library(name: "BetterFinderCore", targets: ["BetterFinderCore"])
    ],
    targets: [
        .target(
            name: "BetterFinderCore",
            path: "Sources/BetterFinderCore",
            exclude: [
                "App/AppIcon.png",
                "Managers/SharedIndexMap 2.swift",
                "Views/MetalShell/MetalShellRenderer 2.swift",
                "Views/MetalShell/MetalShellView 2.swift"
            ],
            resources: [
                .process("App/AppIcon.png"),
                .process("Views/Modern/Metal/Shaders.metal")
            ],
            linkerSettings: [
                .linkedFramework("Quartz"),
                .linkedFramework("AVKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreServices"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "BetterFinder",
            dependencies: ["BetterFinderCore"],
            path: "Sources/BetterFinder",
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "BetterFinderIndexer",
            dependencies: ["BetterFinderCore"],
            path: "Sources/BetterFinderIndexer",
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "BetterFinderIndexerCPP",
            path: "Sources/BetterFinderIndexerCPP",
            sources: ["main.cpp"],
            cxxSettings: [
                .unsafeFlags(["-std=c++17"])
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "BetterFinderTests",
            dependencies: ["BetterFinderCore"],
            path: "Tests/BetterFinderTests"
        )
    ]
)

</file>

<file path="Sources/BetterFinder/main.swift">
import AppKit
import Foundation

import BetterFinderCore

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)

if let smokeValue = ProcessInfo.processInfo.environment["BF_SMOKE_TEST_SECONDS"],
   let seconds = Double(smokeValue),
   seconds > 0 {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        NSApp.terminate(nil)
    }
}

app.run()

</file>

<file path="Sources/BetterFinderCore/App/AppDelegate.swift">
import AppKit


public class AppDelegate: NSObject, NSApplicationDelegate {
    var mainWindowControllers: Set<MainWindowController> = []
    var metalShellWindowControllers: Set<MetalShellWindowController> = []
    var settingsWindowController: SettingsWindowController?
    private var hasConfiguredFileSystemEvents = false
    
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
        print("[AppDelegate] applicationDidFinishLaunching started")
        SettingsManager.shared.applyTheme()
        NSWindow.allowsAutomaticWindowTabbing = false
        setupMenu()

        // Render the explorer immediately for fast perceived startup.
        showMainWindow()
        
        print("[AppDelegate] Checking Full Disk Access...")
        // Perform check asynchronously so launch/UI never blocks on permission checks.
        DispatchQueue.global(qos: .userInitiated).async {
            let hasAccess = self.shouldSkipOnboarding() || PermissionsManager.shared.hasFullDiskAccess
            
            DispatchQueue.main.async {
                if hasAccess {
                    print("[AppDelegate] FDA granted, enabling indexing/watchers")
                    self.onboardingWindowController?.close()
                    self.onboardingWindowController = nil
                    self.configureFileSystemEventsIfNeeded()
                } else {
                    print("[AppDelegate] FDA not granted, running in limited mode")
                    self.onboardingWindowController?.close()
                    self.onboardingWindowController = nil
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
        
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let hasVisibleWindow = NSApp.windows.contains { !$0.isMiniaturized && $0.isVisible }
            if !hasVisibleWindow {
                self.showMainWindow()
            }
        }
        print("[AppDelegate] applicationDidFinishLaunching completed")
    }
    
    @objc func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        
        // Remove from our sets if present
        if let controller = mainWindowControllers.first(where: { $0.window === window }) {
            mainWindowControllers.remove(controller)
        }
        if let controller = metalShellWindowControllers.first(where: { $0.window === window }) {
            metalShellWindowControllers.remove(controller)
        }
    }

    func showMainWindow() {
        print("[AppDelegate] showMainWindow called")
        if shouldUseMetalShell() {
            print("[AppDelegate] Using Metal shell")
            let controller = MetalShellWindowController()
            metalShellWindowControllers.insert(controller)
            controller.showWindow(nil)
        } else {
            print("[AppDelegate] Using standard window controller")
            let controller = MainWindowController()
            mainWindowControllers.insert(controller)
            // Programmatic window controllers may skip windowDidLoad on some launch paths.
            // Force one-time UI wiring before first show to avoid blank windows.
            controller.performWindowSetup()
            controller.showWindow(nil)
        }
    }
    
    func showOnboardingWindow() {
        print("[AppDelegate] showOnboardingWindow called")
        onboardingWindowController = OnboardingWindowController()
        print("[AppDelegate] OnboardingWindowController created: \(onboardingWindowController != nil)")
        onboardingWindowController?.showWindow(nil)
        print("[AppDelegate] Onboarding window shown")
    }
    
    func onboardingDidComplete() {
        onboardingWindowController?.close()
        onboardingWindowController = nil
        if mainWindowControllers.isEmpty && metalShellWindowControllers.isEmpty {
            showMainWindow()
        }
        configureFileSystemEventsIfNeeded()
    }

    private func shouldUseMetalShell() -> Bool {
        if SettingsManager.shared.useMetalShell { return true }
        let env = ProcessInfo.processInfo.environment["BF_USE_METAL_SHELL"] ?? ""
        return env == "1" || env.lowercased() == "true"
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
        print("[AppDelegate] applicationWillTerminate: Stopping indexer daemon")
        NativeIndexer.shared.stopDaemon()
    }
}

</file>

<file path="Sources/BetterFinderCore/App/OnboardingWindowController.swift">
import AppKit

class OnboardingWindowController: NSWindowController {
    
    private let titleLabel = NSTextField(labelWithString: "Welcome to Better Finder")
    private let descriptionLabel = NSTextField(labelWithString: "Better Finder needs Full Disk Access to index and search your files efficiently. Without this permission, it cannot see most of your documents.")
    private let grantButton = NSButton(title: "Grant Access in Settings", target: nil, action: nil)
    private let checkStatusButton = NSButton(title: "I Have Granted Access", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "Waiting for permission...")
    
    private var timer: Timer?
    
    convenience init() {
        print("[OnboardingWindowController] init started")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "Welcome to Better Finder"
        window.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor
        
        // Make sure window appears in front
        window.level = .normal
        window.collectionBehavior = [.canJoinAllSpaces]
        
        self.init(window: window)
        setupUI()
        
        // CRITICAL: Actually show the window!
        print("[OnboardingWindowController] About to show window")
        print("[OnboardingWindowController] Window frame: \(window.frame)")
        print("[OnboardingWindowController] Screen frame: \(NSScreen.main?.frame ?? .zero)")
        
        // Activate app and show window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        
        print("[OnboardingWindowController] Window shown, isVisible: \(window.isVisible)")
        print("[OnboardingWindowController] Window isKeyWindow: \(window.isKeyWindow)")
        print("[OnboardingWindowController] Window level: \(window.level.rawValue)")
    }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        // Title
        titleLabel.font = DesignSystem.Typography.display.nsFont
        titleLabel.textColor = DesignSystem.Colors.textPrimary.nsColor
        titleLabel.alignment = .center

        // Features
        let feature1 = makeFeatureRow(icon: "cpu", title: "Metal Powered", description: "Hardware accelerated UI for buttery smooth performance.")
        let feature2 = makeFeatureRow(icon: "bolt.fill", title: "Instant Speed", description: "Engineered for raw speed using C++ and SQLite.")
        let feature3 = makeFeatureRow(icon: "internaldrive", title: "Deep Access", description: "Finds system files and hidden caches that Finder hides.")
        
        let featuresStack = NSStackView(views: [feature1, feature2, feature3])
        featuresStack.orientation = .vertical
        featuresStack.alignment = .leading
        featuresStack.spacing = 24
        featuresStack.translatesAutoresizingMaskIntoConstraints = false
        
        // Permission Section
        let permTitle = NSTextField(labelWithString: "Permission Required")
        permTitle.font = .systemFont(ofSize: 14, weight: .bold)
        
        descriptionLabel.stringValue = "Better Finder needs Full Disk Access to power its deep search engine."
        descriptionLabel.font = DesignSystem.Typography.bodyLarge.nsFont
        descriptionLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        descriptionLabel.alignment = .center
        descriptionLabel.cell?.wraps = true
        descriptionLabel.maximumNumberOfLines = 0
        
        // Buttons
        grantButton.bezelStyle = .rounded
        grantButton.controlSize = .large
        grantButton.target = self
        grantButton.action = #selector(openSettings)
        
        checkStatusButton.bezelStyle = .rounded
        checkStatusButton.controlSize = .regular
        checkStatusButton.target = self
        checkStatusButton.action = #selector(checkStatus)
        
        statusLabel.font = DesignSystem.Typography.labelSmall.nsFont
        statusLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        statusLabel.alignment = .center

        let mainStack = NSStackView(views: [titleLabel, featuresStack, permTitle, descriptionLabel, grantButton, checkStatusButton, statusLabel])
        mainStack.orientation = .vertical
        mainStack.spacing = 16
        mainStack.alignment = .centerX
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        
        contentView.addSubview(mainStack)
        
        NSLayoutConstraint.activate([
            mainStack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            mainStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            mainStack.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -60),
            
            featuresStack.leadingAnchor.constraint(equalTo: mainStack.leadingAnchor),
            featuresStack.trailingAnchor.constraint(equalTo: mainStack.trailingAnchor),
            
            descriptionLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor)
        ])
        
        startPolling()
    }

    private func makeFeatureRow(icon: String, title: String, description: String) -> NSView {
        let imageView = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
        imageView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        imageView.contentTintColor = DesignSystem.Colors.primary.nsColor
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.widthAnchor.constraint(equalToConstant: 30).isActive = true
        imageView.heightAnchor.constraint(equalToConstant: 30).isActive = true
        
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .bold)
        titleLabel.textColor = .labelColor
        
        let descLabel = NSTextField(labelWithString: description)
        descLabel.font = .systemFont(ofSize: 12)
        descLabel.textColor = .secondaryLabelColor
        descLabel.cell?.wraps = true
        descLabel.maximumNumberOfLines = 2
        
        let textStack = NSStackView(views: [titleLabel, descLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        
        let rowStack = NSStackView(views: [imageView, textStack])
        rowStack.orientation = .horizontal
        rowStack.alignment = .top
        rowStack.spacing = 12
        
        return rowStack
    }
    
    @objc private func openSettings() {
        if !PermissionsManager.shared.requestFullDiskAccess() {
            statusLabel.stringValue = "Unable to open System Settings automatically."
            statusLabel.textColor = NSColor.systemRed
        }
    }
    
    @objc private func checkStatus() {
        if PermissionsManager.shared.hasFullDiskAccess {
            // Success!
            statusLabel.stringValue = "✅ Permission Granted!"
            statusLabel.textColor = NSColor.systemGreen
            
            // Wait a moment then close and notify app delegate
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.close()
                (NSApp.delegate as? AppDelegate)?.onboardingDidComplete()
            }
            stopPolling()
        } else {
            statusLabel.stringValue = "Still waiting... Please enable Full Disk Access."
            statusLabel.textColor = NSColor.systemOrange
        }
    }
    
    private func startPolling() {
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.checkStatus()
        }
    }
    
    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }
    
    deinit {
        stopPolling()
    }
}

</file>

<file path="Sources/BetterFinderCore/Design/DesignSystem.swift">
import AppKit

public struct DesignSystem {
    
    // MARK: - Colors (Semantic)
    public enum Colors {
        // Backgrounds
        public static let background = ColorToken(light: 0xF7F6F3, dark: 0x0B0C0E)
        public static let surfaceBase = ColorToken(light: 0xFFFFFF, dark: 0x14161A)
        public static let surfaceHover = ColorToken(light: 0xF1F0EE, dark: 0x1B1E24)
        public static let surfaceActive = ColorToken(light: 0xEBEAE7, dark: 0x232730)
        
        // Text
        public static let textPrimary = ColorToken(light: 0x37352F, dark: 0xF2F4F7)
        public static let textSecondary = ColorToken(light: 0x787774, dark: 0xA0A7B4)
        public static let textTertiary = ColorToken(light: 0x9B9A97, dark: 0x7A828F)
        
        // Accents
        public static let primary = ColorToken(light: 0x5E6AD2, dark: 0x6F7AE0)
        public static let selection = ColorToken(light: 0xEDECE9, dark: 0x2A2E36) // Subtle neutral
        
        public static let separator = ColorToken(light: 0xE9E9E7, dark: 0x2A2E36)
    }
    
    // MARK: - Typography (Inter/System)
    public enum Typography {
        public static let display = FontToken(size: 22, weight: .bold, preferredName: "Inter")
        public static let headingLarge = FontToken(size: 18, weight: .semibold, preferredName: "Inter")
        public static let headingMedium = FontToken(size: 15, weight: .semibold, preferredName: "Inter")
        
        public static let bodyLarge = FontToken(size: 14, weight: .regular, preferredName: "Inter")
        public static let bodyMedium = FontToken(size: 13, weight: .regular, preferredName: "Inter")
        public static let bodySmall = FontToken(size: 12, weight: .regular, preferredName: "Inter")
        
        public static let labelMedium = FontToken(size: 11, weight: .medium, preferredName: "Inter")
        public static let labelSmall = FontToken(size: 10, weight: .medium, preferredName: "Inter")
        
        public static let captionMedium = FontToken(size: 11, weight: .regular, preferredName: "Inter")
    }
    
    // MARK: - Layout & Spacing
    public enum Layout {
        public static let rowHeight: CGFloat = 30
        public static let sidebarRowHeight: CGFloat = 30
        public static let pathBarHeight: CGFloat = 34
        
        public static let iconSizeSmall: CGFloat = 16
        public static let iconSizeMedium: CGFloat = 20 // Standard file icon
        public static let iconSizeLarge: CGFloat = 32
        
        public static let sidebarMinWidth: CGFloat = 200
        public static let sidebarMaxWidth: CGFloat = 300
        
        public static let inspectorMinWidth: CGFloat = 250
        public static let inspectorMaxWidth: CGFloat = 400
        
        public static let gridItemSize = CGSize(width: 140, height: 168)
    }
    
    public enum Spacing {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
    }
    
    public enum Radius {
        public static let sm: CGFloat = 4
        public static let md: CGFloat = 6
        public static let lg: CGFloat = 8
        public static let xl: CGFloat = 12
    }
    
    // MARK: - Animation
    public enum Animation {
        public static let fast: TimeInterval = 0.12
        public static let medium: TimeInterval = 0.20
        public static let slow: TimeInterval = 0.30
        
        public static let easeOut = CAMediaTimingFunction(name: .easeOut)
        public static let spring = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1.0)
    }
}

// MARK: - Helpers
public struct ColorToken {
    let light: Int
    let dark: Int
    
    public var nsColor: NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(dark) : hex(light)
        }
    }
    
    private func hex(_ hex: Int) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}

public struct FontToken {
    let size: CGFloat
    let weight: NSFont.Weight
    let preferredName: String?
    
    public var nsFont: NSFont {
        if let preferredName, let preferred = NSFont(name: preferredName, size: size) {
            return preferred
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }
}
// MARK: - Utilities
public extension NSColor {
    func toFloat4() -> SIMD4<Float> {
        let color = usingColorSpace(.deviceRGB) ?? self
        return SIMD4<Float>(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }
}

</file>

<file path="Sources/BetterFinderCore/Design/IconSystem.swift">
import AppKit

public enum IconSystem {
    
    // MARK: - File Type Icons (SF Symbols)
    public enum FileType {
        case folder(variant: FolderVariant = .default)
        case code(language: CodeLanguage)
        case document(type: DocumentType)
        case media(type: MediaType)
        case archive
        case application
        case unknown
        
        public enum FolderVariant {
            case `default`, desktop, downloads, documents, applications
            case pictures, music, movies, cloud, shared
        }
        
        public enum CodeLanguage {
            case swift, javascript, python, rust, go, cpp, generic
        }
        
        public enum DocumentType {
            case text, pdf, presentation, spreadsheet, markdown
        }
        
        public enum MediaType {
            case image, video, audio
        }
        
        var symbolName: String {
            switch self {
            case .folder(let variant):
                switch variant {
                case .default: return "folder.fill"
                case .desktop: return "desktopcomputer"
                case .downloads: return "arrow.down.circle.fill"
                case .documents: return "doc.text.fill"
                case .applications: return "app.fill"
                case .pictures: return "photo.stack.fill"
                case .music: return "music.note.list"
                case .movies: return "film.stack.fill"
                case .cloud: return "icloud.fill"
                case .shared: return "person.2.fill"
                }
                
            case .code(let language):
                switch language {
                case .swift: return "swift"
                case .javascript: return "curlybraces"
                case .python, .rust, .go, .cpp, .generic: return "chevron.left.forwardslash.chevron.right"
                }
                
            case .document(let type):
                switch type {
                case .text: return "doc.text"
                case .pdf: return "doc.richtext.fill"
                case .presentation: return "rectangle.on.rectangle.angled"
                case .spreadsheet: return "tablecells"
                case .markdown: return "doc.plaintext"
                }
                
            case .media(let type):
                switch type {
                case .image: return "photo.fill"
                case .video: return "film.fill"
                case .audio: return "music.note"
                }
                
            case .archive:
                return "archivebox.fill"
                
            case .application:
                return "app.fill"
                
            case .unknown:
                return "doc"
            }
        }
        
        var color: NSColor {
            switch self {
            case .folder: return DesignSystem.Colors.primary.nsColor
            case .code: return muted(0x8F73D4)
            case .document: return muted(0x4E6C9A)
            case .media(.image): return muted(0xD9827B)
            case .media(.video): return muted(0x8AA5D6)
            case .media(.audio): return muted(0xD4A24D)
            case .archive: return muted(0xA1A1A1)
            case .application: return muted(0x4D9FA6)
            case .unknown: return DesignSystem.Colors.textTertiary.nsColor
            }
        }
        
        private func muted(_ hex: Int) -> NSColor {
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(red: r, green: g, blue: b, alpha: 1.0)
        }
    }
    
    // MARK: - Icon Cache with Pre-rendering
    private static let cache = NSCache<NSString, NSImage>()
    
    public static func icon(
        for metadata: FileMetadata,
        size: CGFloat = DesignSystem.Layout.iconSizeMedium,
        style: IconStyle = .monotone
    ) -> NSImage {
        
        let cacheKey = "\(metadata.url.path)-\(size)-\(style.rawValue)" as NSString
        
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        
        let fileType = determineFileType(for: metadata)
        let symbolName = fileType.symbolName
        
        guard let baseImage = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: metadata.name
        ) else {
            return NSWorkspace.shared.icon(forFile: metadata.url.path)
        }
        
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        let image = baseImage.withSymbolConfiguration(config) ?? baseImage
        
        // Apply style
        switch style {
        case .monotone:
            image.isTemplate = true
        case .colored:
            // Tint with file type color
            let tinted = image.tinted(with: fileType.color)
            cache.setObject(tinted, forKey: cacheKey)
            return tinted
        case .hierarchical:
            // Use SF Symbols hierarchical rendering
            let hierarchical = image.withSymbolConfiguration(
                .init(hierarchicalColor: fileType.color)
            ) ?? image
            cache.setObject(hierarchical, forKey: cacheKey)
            return hierarchical
        }
        
        cache.setObject(image, forKey: cacheKey)
        return image
    }
    
    public enum IconStyle: String {
        case monotone
        case colored
        case hierarchical
    }
    
    private static func determineFileType(for metadata: FileMetadata) -> FileType {
        if metadata.isDirectory {
            let name = metadata.name
            switch name {
            case "Desktop": return .folder(variant: .desktop)
            case "Downloads": return .folder(variant: .downloads)
            case "Documents": return .folder(variant: .documents)
            case "Applications": return .folder(variant: .applications)
            case "Pictures": return .folder(variant: .pictures)
            case "Music": return .folder(variant: .music)
            case "Movies": return .folder(variant: .movies)
            default: return .folder(variant: .default)
            }
        }
        
        let ext = metadata.url.pathExtension.lowercased()
        
        // Code files
        switch ext {
        case "swift": return .code(language: .swift)
        case "js", "ts", "jsx", "tsx": return .code(language: .javascript)
        case "py": return .code(language: .python)
        case "rs": return .code(language: .rust)
        case "go": return .code(language: .go)
        case "c", "cpp", "h", "hpp": return .code(language: .cpp)
        case "rb", "php", "java", "kt": return .code(language: .generic)
        default: break
        }
        
        // Documents
        switch ext {
        case "txt", "rtf": return .document(type: .text)
        case "pdf": return .document(type: .pdf)
        case "md", "markdown": return .document(type: .markdown)
        case "key", "ppt", "pptx": return .document(type: .presentation)
        case "numbers", "xls", "xlsx", "csv": return .document(type: .spreadsheet)
        default: break
        }
        
        // Media
        switch ext {
        case "png", "jpg", "jpeg", "gif", "heic", "svg", "webp": return .media(type: .image)
        case "mp4", "mov", "avi", "mkv", "webm": return .media(type: .video)
        case "mp3", "wav", "m4a", "flac", "aac": return .media(type: .audio)
        default: break
        }
        
        // Archives
        switch ext {
        case "zip", "tar", "gz", "rar", "7z", "dmg": return .archive
        default: break
        }
        
        // Applications
        if ext == "app" {
            return .application
        }
        
        return .unknown
    }
}

// MARK: - NSImage Tinting Extension
extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let image = self.copy() as! NSImage
        image.lockFocus()
        
        color.set()
        
        let imageRect = NSRect(origin: .zero, size: image.size)
        imageRect.fill(using: .sourceAtop)
        
        image.unlockFocus()
        return image
    }
}

</file>

<file path="Sources/BetterFinderCore/Design/Spring.swift">
import Foundation

struct Spring {
    var value: Float
    var target: Float
    var velocity: Float = 0
    var config: Config
    
    struct Config {
        /// The stiffness of the spring. Higher values mean the spring will move faster/snap harder.
        let stiffness: Float
        /// The damping ratio. 1.0 is critically damped (no overshoot). < 1.0 is underdamped (bouncy).
        let damping: Float
        
        static let defaultSpring = Config(stiffness: 150, damping: 15)
        static let gentle = Config(stiffness: 80, damping: 12)
        static let snappy = Config(stiffness: 250, damping: 20)
    }
    
    init(value: Float, target: Float, config: Config = .defaultSpring) {
        self.value = value
        self.target = target
        self.config = config
    }
    
    /// Updates the spring physics for a given time step.
    /// - Parameter delta: The time elapsed since the last update (in seconds).
    mutating func update(delta: Float) {
        // Semi-implicit Euler integration
        let displacement = value - target
        let acceleration = -config.stiffness * displacement - config.damping * velocity
        velocity += acceleration * delta
        value += velocity * delta
        
        // Snap to target if very close and slow to stop infinite micro-oscillations
        if abs(velocity) < 0.01 && abs(value - target) < 0.001 {
            value = target
            velocity = 0
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/AppState.swift">
import Foundation
import Combine

public class AppState: ObservableObject {
    public static let shared = AppState()
    
    @Published public var isPrivateMode: Bool = false
    
    private init() {}
    
    public func togglePrivateMode() {
        isPrivateMode.toggle()
    }
}

extension Notification.Name {
    static let favoritesDidChange = Notification.Name("FavoritesDidChange")
    static let flattenedRootsDidChange = Notification.Name("FlattenedRootsDidChange")
}

</file>

<file path="Sources/BetterFinderCore/Managers/AsyncFileManager.swift">
import Foundation

public actor AsyncFileManager {
    
    public static let shared = AsyncFileManager()
    private let fileManager = FileManager.default
    private var cache: [String: [FileMetadata]] = [:]
    private var cacheDates: [String: Date] = [:]
    private let cacheTTL: TimeInterval = 30

    public func invalidateCache(for path: String) {
        let normalized = path.hasSuffix("/") ? path : path + "/"
        let keys = cache.keys.filter {
            $0.hasPrefix("flat|\(path)|") ||
            $0.hasPrefix("dir|\(path)|") ||
            $0.hasPrefix("flat|\(normalized)") ||
            $0.hasPrefix("dir|\(normalized)")
        }
        for key in keys {
            cache.removeValue(forKey: key)
            cacheDates.removeValue(forKey: key)
        }
        MetadataIndex.shared.markDirty(path)
    }

    public func invalidateAllCache() {
        cache.removeAll()
        cacheDates.removeAll()
    }
    
    // Stream directory contents for instant UI feedback
    public func contentsOfDirectory(
        at url: URL,
        sort: SortOption = .name,
        showHidden: Bool = false
    ) -> AsyncThrowingStream<[FileMetadata], Error> {
        
        DebugLogger.shared.log("AsyncFileManager: contentsOfDirectory request for \(url.path)")
        return AsyncThrowingStream { continuation in
            let task = Task {
                let key = cacheKey(url: url, showHidden: showHidden, flattened: false)
                if let cached = cache[key],
                   let cachedDate = cacheDates[key],
                   Date().timeIntervalSince(cachedDate) < cacheTTL {
                    continuation.yield(sortBatch(cached, by: sort))
                    continuation.finish()
                    return
                }
                
                let directoryPath = url.path
                let isIndexingActive = IndexingManager.shared.isIndexingSubject.value
                if !isIndexingActive {
                    if let mtime = directoryMTime(url),
                       !MetadataIndex.shared.isDirty(directoryPath),
                       let state = MetadataIndex.shared.directoryState(path: directoryPath),
                       abs(state.mtime - mtime) < 0.001 {
                        let indexed = MetadataIndex.shared.listChildren(parentPath: directoryPath, includeHidden: showHidden)
                        if !indexed.isEmpty {
                            continuation.yield(sortBatch(indexed, by: sort))
                            continuation.finish()
                            return
                        }
                    }
                }
                
                let resourceKeys: [URLResourceKey] = [
                    .fileSizeKey,
                    .contentModificationDateKey,
                    .isDirectoryKey,
                    .isHiddenKey,
                    .contentTypeKey
                ]
                
                let options: FileManager.DirectoryEnumerationOptions = showHidden
                    ? [.skipsPackageDescendants]
                    : [.skipsHiddenFiles, .skipsPackageDescendants]
                
                do {
                    // Stream entries instead of materializing a full URL array first.
                    // This keeps launch-time memory bounded and lets the first files paint quickly.
                    let enumerationOptions: FileManager.DirectoryEnumerationOptions = options.union([.skipsSubdirectoryDescendants])
                    guard let enumerator = fileManager.enumerator(
                        at: url,
                        includingPropertiesForKeys: resourceKeys,
                        options: enumerationOptions,
                        errorHandler: { failingURL, error in
                            DebugLogger.shared.log("AsyncFileManager: Enumerator error at \(failingURL.path): \(error)")
                            return true
                        }
                    ) else {
                        throw NSError(
                            domain: NSCocoaErrorDomain,
                            code: NSFileReadUnknownError,
                            userInfo: [NSURLErrorKey: url]
                        )
                    }

                    var batch: [FileMetadata] = []
                    var allFiles: [FileMetadata] = []
                    let batchSize = 100
                    let firstBatchSize = 20
                    var emittedFirstBatch = false
                    
                    while let fileURL = enumerator.nextObject() as? URL {
                        if Task.isCancelled { break }
                        
                        let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
                        if let metadata = MetadataHotCache.shared.metadata(for: fileURL, resourceValues: values) {
                            batch.append(metadata)
                            allFiles.append(metadata)

                            let shouldEmitFirstBatch = !emittedFirstBatch && batch.count >= firstBatchSize
                            let shouldEmitRegularBatch = emittedFirstBatch && batch.count >= batchSize
                            if shouldEmitFirstBatch || shouldEmitRegularBatch {
                                let sortedBatch = sortBatch(batch, by: sort)
                                continuation.yield(sortedBatch)
                                emittedFirstBatch = true
                                batch.removeAll(keepingCapacity: true)
                                await Task.yield()
                            }
                        }
                    }
                    
                    if !batch.isEmpty {
                        let sortedBatch = sortBatch(batch, by: sort)
                        continuation.yield(sortedBatch)
                    }

                    cache[key] = allFiles
                    cacheDates[key] = Date()
                    
                    if !isIndexingActive, let mtime = directoryMTime(url) {
                        MetadataIndex.shared.replaceChildren(
                            parentPath: directoryPath,
                            items: allFiles,
                            directoryMTime: mtime
                        )
                    }
                    
                    DebugLogger.shared.log("AsyncFileManager: Finished loading \(directoryPath). Items: \(allFiles.count)")
                    continuation.finish()
                } catch {
                    DebugLogger.shared.log("AsyncFileManager: Error loading \(directoryPath): \(error)")
                    continuation.finish(throwing: error)
                    return
                }
            }
            
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    // Flattened directory contents (recursive)
    public func flattenedContents(
        at url: URL,
        sort: SortOption = .name,
        showHidden: Bool = false
    ) -> AsyncThrowingStream<[FileMetadata], Error> {
        return AsyncThrowingStream { continuation in
            let task = Task {
                let maxFlattenedResults = 20_000
                let key = cacheKey(url: url, showHidden: showHidden, flattened: true)
                if let cached = cache[key],
                   let cachedDate = cacheDates[key],
                   Date().timeIntervalSince(cachedDate) < cacheTTL {
                    continuation.yield(sortBatch(cached, by: sort))
                    continuation.finish()
                    return
                }
                
                let indexed = MetadataIndex.shared.listDescendants(
                    parentPath: url.path,
                    includeHidden: showHidden,
                    limit: maxFlattenedResults
                )
                if !indexed.isEmpty {
                    let sorted = sortBatch(indexed, by: sort)
                    let batchSize = 200
                    var i = 0
                    while i < sorted.count {
                        let end = min(i + batchSize, sorted.count)
                        continuation.yield(Array(sorted[i..<end]))
                        i = end
                    }
                    cache[key] = indexed
                    cacheDates[key] = Date()
                    continuation.finish()
                    return
                }
                
                let resourceKeys: [URLResourceKey] = [
                    .fileSizeKey,
                    .contentModificationDateKey,
                    .isDirectoryKey,
                    .isHiddenKey,
                    .contentTypeKey
                ]
                let options: FileManager.DirectoryEnumerationOptions = showHidden
                    ? [.skipsPackageDescendants]
                    : [.skipsHiddenFiles, .skipsPackageDescendants]
                
                guard let enumerator = fileManager.enumerator(
                    at: url,
                    includingPropertiesForKeys: resourceKeys,
                    options: options
                ) else {
                    continuation.finish()
                    return
                }
                
                var batch: [FileMetadata] = []
                var allFiles: [FileMetadata] = []
                let batchSize = 200
                
                while let next = enumerator.nextObject() {
                    if Task.isCancelled { break }
                    if allFiles.count >= maxFlattenedResults { break }
                    guard let fileURL = next as? URL else { continue }
                    let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
                    if let metadata = MetadataHotCache.shared.metadata(for: fileURL, resourceValues: values) {
                        batch.append(metadata)
                        allFiles.append(metadata)
                        if batch.count >= batchSize {
                            continuation.yield(sortBatch(batch, by: sort))
                            batch.removeAll(keepingCapacity: true)
                            await Task.yield()
                        }
                    }
                }
                
                if !batch.isEmpty {
                    continuation.yield(sortBatch(batch, by: sort))
                }
                
                cache[key] = allFiles
                cacheDates[key] = Date()
                continuation.finish()
            }
            
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
    
    // Efficient Search using Enumerator
    public func search(in directory: URL, query: String) async throws -> [FileMetadata] {
        if query.count >= 2 {
            let cached = MetadataIndex.shared.searchByName(in: directory.path, query: query)
            if !cached.isEmpty {
                return cached
            }
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var results: [FileMetadata] = []
                let fileManager = FileManager.default
                let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
                
                // Enumerator is much faster than manual recursion as it uses fts(3) or similar internally
                guard let enumerator = fileManager.enumerator(
                    at: directory,
                    includingPropertiesForKeys: [], // Load properties later only for matches to save mem
                    options: options
                ) else {
                    continuation.resume(returning: [])
                    return
                }
                
                for case let fileURL as URL in enumerator {
                    if fileURL.lastPathComponent.localizedCaseInsensitiveContains(query) {
                        if let metadata = MetadataHotCache.shared.metadata(for: fileURL) {
                            results.append(metadata)
                        }
                    }
                    
                    // Limit search depth prevents blowing up on /
                    if enumerator.level > 10 {
                        enumerator.skipDescendants()
                    }
                }
                continuation.resume(returning: results)
            }
        }
    }
    
    /// Fuzzy search with scoring - returns results sorted by match quality
    public func fuzzySearch(in directory: URL, query: String) async throws -> [FileMetadata] {
        // First try cache
        if query.count >= 2 {
            let cached = MetadataIndex.shared.searchByName(in: directory.path, query: query)
            if !cached.isEmpty {
                let filtered = FuzzyMatcher.filter(items: cached, query: query, keyPath: \.name)
                return filtered.map { $0.item }
            }
        }
        
        // Fall back to enumeration with fuzzy matching
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var candidates: [FileMetadata] = []
                let fileManager = FileManager.default
                let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
                
                guard let enumerator = fileManager.enumerator(
                    at: directory,
                    includingPropertiesForKeys: [],
                    options: options
                ) else {
                    continuation.resume(returning: [])
                    return
                }
                
                for case let fileURL as URL in enumerator {
                    let name = fileURL.lastPathComponent
                    let matchResult = FuzzyMatcher.match(query: query, target: name)
                    
                    if matchResult.isMatch {
                        if let metadata = MetadataHotCache.shared.metadata(for: fileURL) {
                            candidates.append(metadata)
                        }
                    }
                    
                    if enumerator.level > 10 {
                        enumerator.skipDescendants()
                    }
                }
                
                // Sort by fuzzy score
                let sorted = FuzzyMatcher.filter(items: candidates, query: query, keyPath: \.name)
                continuation.resume(returning: sorted.map { $0.item })
            }
        }
    }
    
    private func sortBatch(_ files: [FileMetadata], by option: SortOption) -> [FileMetadata] {
        switch option {
        case .name: return files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .date: return files.sorted { $0.modificationDate > $1.modificationDate }
        case .size: return files.sorted { $0.size > $1.size }
        case .type: return files.sorted { $0.type < $1.type }
        }
    }

    private func cacheKey(url: URL, showHidden: Bool, flattened: Bool) -> String {
        "\(flattened ? "flat" : "dir")|\(url.path)|\(showHidden)"
    }
    
    private func directoryMTime(_ url: URL) -> TimeInterval? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate?.timeIntervalSince1970
    }
}

public enum SortOption {
    case name, date, size, type
}

</file>

<file path="Sources/BetterFinderCore/Managers/DebugLogger.swift">
import Foundation

public final class DebugLogger {
    public static let shared = DebugLogger()
    private let logURL: URL
    private let enabled: Bool
    
    private init() {
        #if DEBUG
        self.enabled = true
        #else
        let env = ProcessInfo.processInfo.environment["BF_DEBUG_LOG"] ?? ""
        self.enabled = (env == "1" || env.lowercased() == "true")
        #endif

        if let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first {
             logURL = desktop.appendingPathComponent("BetterFinder_Debug_Log.txt")
        } else {
             // Fallback to tmp
             logURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("BetterFinder_Debug_Log.txt")
        }

        guard enabled else { return }

        let header = "=== BetterFinder Debug Log Started at \(Date()) ===\n"
        try? header.write(to: logURL, atomically: true, encoding: .utf8)
        print("DebugLogger: Logging to \(logURL.path)")
    }
    
    public func log(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
        guard enabled else { return }
        let fileName = (file as NSString).lastPathComponent
        let timestamp = Date().formatted(date: .omitted, time: .standard)
        let formatted = "[\(timestamp)] [\(fileName):\(line)] \(message)\n"
        
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            if let data = formatted.data(using: .utf8) {
                handle.write(data)
            }
            try? handle.close()
        } else {
             // Fallback
             if let data = formatted.data(using: .utf8),
                let handle = try? FileHandle(forWritingTo: logURL) {
                 handle.seekToEndOfFile()
                 handle.write(data)
                 try? handle.close()
             }
        }
        print(formatted, terminator: "")
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/FileOperationHistory.swift">
import Foundation

/// Manages undo/redo for file operations
public final class FileOperationHistory {
    public static let shared = FileOperationHistory()
    
    public enum Operation {
        case move(source: URL, destination: URL)
        case copy(source: URL, destination: URL)
        case trash(original: URL, trashedURL: URL)
        case rename(original: URL, renamed: URL)
    }
    
    private var undoStack: [Operation] = []
    private var redoStack: [Operation] = []
    private let maxHistory = 50
    
    private init() {}
    
    /// Record an operation for undo
    public func record(_ operation: Operation) {
        undoStack.append(operation)
        if undoStack.count > maxHistory {
            undoStack.removeFirst()
        }
        redoStack.removeAll() // Clear redo when new action is performed
    }
    
    /// Undo the last operation
    @discardableResult
    public func undo() async -> Bool {
        guard let operation = undoStack.popLast() else { return false }
        
        let success: Bool
        switch operation {
        case .move(let source, let destination):
            // Move back
            success = await moveFile(from: destination, to: source)
            if success { redoStack.append(operation) }
            
        case .copy(_, let destination):
            // Delete the copy
            success = await deleteFile(destination)
            if success { redoStack.append(operation) }
            
        case .trash(let original, let trashedURL):
            // Move from trash back to original
            success = await moveFile(from: trashedURL, to: original)
            if success { redoStack.append(operation) }
            
        case .rename(let original, let renamed):
            // Rename back
            success = await moveFile(from: renamed, to: original)
            if success { redoStack.append(operation) }
        }
        
        return success
    }
    
    /// Redo the last undone operation
    @discardableResult
    public func redo() async -> Bool {
        guard let operation = redoStack.popLast() else { return false }
        
        let success: Bool
        switch operation {
        case .move(let source, let destination):
            success = await moveFile(from: source, to: destination)
            if success { undoStack.append(operation) }
            
        case .copy(let source, let destination):
            success = await copyFile(from: source, to: destination)
            if success { undoStack.append(operation) }
            
        case .trash(let original, _):
            if let trashedURL = await TrashManager.shared.moveToTrash(original) {
                undoStack.append(.trash(original: original, trashedURL: trashedURL))
                success = true
            } else {
                success = false
            }
            
        case .rename(let original, let renamed):
            success = await moveFile(from: original, to: renamed)
            if success { undoStack.append(operation) }
        }
        
        return success
    }
    
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    
    public var undoActionName: String? {
        guard let op = undoStack.last else { return nil }
        switch op {
        case .move: return "Undo Move"
        case .copy: return "Undo Copy"
        case .trash: return "Undo Trash"
        case .rename: return "Undo Rename"
        }
    }
    
    public var redoActionName: String? {
        guard let op = redoStack.last else { return nil }
        switch op {
        case .move: return "Redo Move"
        case .copy: return "Redo Copy"
        case .trash: return "Redo Trash"
        case .rename: return "Redo Rename"
        }
    }
    
    // MARK: - Private Helpers
    private func moveFile(from source: URL, to destination: URL) async -> Bool {
        do {
            try FileManager.default.moveItem(at: source, to: destination)
            return true
        } catch {
            #if DEBUG
            print("[FileOperationHistory] Move failed: \(error)")
            #endif
            return false
        }
    }
    
    private func copyFile(from source: URL, to destination: URL) async -> Bool {
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            return true
        } catch {
            #if DEBUG
            print("[FileOperationHistory] Copy failed: \(error)")
            #endif
            return false
        }
    }
    
    private func deleteFile(_ url: URL) async -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            #if DEBUG
            print("[FileOperationHistory] Delete failed: \(error)")
            #endif
            return false
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/FileOperationProgress.swift">
import Foundation

/// Tracks progress of file operations (copy, move, delete)
public final class FileOperationProgress: ObservableObject {
    public enum OperationType: String {
        case copy = "Copying"
        case move = "Moving"
        case delete = "Deleting"
    }
    
    public struct Item {
        public let source: URL
        public let destination: URL?
        public var bytesCompleted: Int64 = 0
        public var totalBytes: Int64
        public var isComplete: Bool = false
        
        public init(source: URL, destination: URL?, bytesCompleted: Int64 = 0, totalBytes: Int64, isComplete: Bool = false) {
            self.source = source
            self.destination = destination
            self.bytesCompleted = bytesCompleted
            self.totalBytes = totalBytes
            self.isComplete = isComplete
        }
    }
    
    @Published public var operationType: OperationType
    @Published public var items: [Item]
    @Published public var currentIndex: Int = 0
    @Published public var totalBytesCompleted: Int64 = 0
    @Published public var totalBytes: Int64 = 0
    @Published public var isCancelled: Bool = false
    @Published public var isComplete: Bool = false
    @Published public var error: Error?
    
    public var currentItem: Item? {
        guard currentIndex >= 0 && currentIndex < items.count else { return nil }
        return items[currentIndex]
    }
    
    public var overallProgress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(totalBytesCompleted) / Double(totalBytes)
    }
    
    public var currentFileName: String {
        currentItem?.source.lastPathComponent ?? ""
    }
    
    public var statusText: String {
        "\(operationType.rawValue) \(currentIndex + 1) of \(items.count)"
    }
    
    public init(operationType: OperationType, items: [Item]) {
        self.operationType = operationType
        self.items = items
        self.totalBytes = items.reduce(0) { $0 + $1.totalBytes }
    }
    
    public func updateProgress(itemIndex: Int, bytesCompleted: Int64) {
        guard itemIndex >= 0 && itemIndex < items.count else { return }
        items[itemIndex].bytesCompleted = bytesCompleted
        totalBytesCompleted = items.reduce(0) { $0 + $1.bytesCompleted }
    }
    
    public func markItemComplete(at index: Int) {
        guard index >= 0 && index < items.count else { return }
        items[index].isComplete = true
        currentIndex = index + 1
        if currentIndex >= items.count {
            isComplete = true
        }
    }
    
    public func cancel() {
        isCancelled = true
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/FileSystemEventsMonitor.swift">
import Foundation
import CoreServices

public final class FileSystemEventsMonitor {
    public static let shared = FileSystemEventsMonitor()
    
    private var stream: FSEventStreamRef?
    private var watchedPaths: [String] = []
    private let eventQueue = DispatchQueue(label: "BetterFinder.FSEvents", qos: .utility)
    public var onEvent: ((String) -> Void)?
    private var pendingPaths = Set<String>()
    private var flushWorkItem: DispatchWorkItem?
    private let flushInterval: TimeInterval = 0.35
    private let maxPendingPaths = 512
    
    private init() {}
    
    public func updateWatchedPaths(_ paths: [String]) {
        let normalized = Array(Set(paths.filter { !$0.isEmpty })).sorted()
        guard normalized != watchedPaths else { return }
        watchedPaths = normalized
        restartStream()
    }
    
    public func stop() {
        eventQueue.sync {
            flushWorkItem?.cancel()
            flushWorkItem = nil
            pendingPaths.removeAll()
        }
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
    
    private func restartStream() {
        stop()
        guard !watchedPaths.isEmpty else { return }
        
        let paths = watchedPaths as NSArray
        var context = FSEventStreamContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents |
                                             kFSEventStreamCreateFlagNoDefer |
                                             kFSEventStreamCreateFlagUseCFTypes)
        
        let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { (_, clientCallbackInfo, numEvents, eventPaths, eventFlags, _) in
                guard let clientCallbackInfo else { return }
                let monitor = Unmanaged<FileSystemEventsMonitor>.fromOpaque(clientCallbackInfo).takeUnretainedValue()
                let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
                for path in paths {
                    monitor.handleEvent(path: path)
                }
            },
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            flags
        )
        
        guard let stream else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, eventQueue)
        FSEventStreamStart(stream)
    }
    
    private func handleEvent(path: String) {
        let normalizedPath = IndexingPaths.normalize(path)
        let normalizedParent = IndexingPaths.normalize(
            URL(fileURLWithPath: normalizedPath).deletingLastPathComponent().path
        )
        
        if pendingPaths.count < maxPendingPaths {
            pendingPaths.insert(normalizedPath)
            pendingPaths.insert(normalizedParent)
        }
        
        guard flushWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.flushPendingEvents()
        }
        flushWorkItem = work
        eventQueue.asyncAfter(deadline: .now() + flushInterval, execute: work)
    }
    
    private func flushPendingEvents() {
        let paths = pendingPaths
        pendingPaths.removeAll()
        flushWorkItem = nil
        
        for path in paths {
            MetadataIndex.shared.markDirty(path)
            MetadataHotCache.shared.invalidate(path: path)
            Task { await AsyncFileManager.shared.invalidateCache(for: path) }
            onEvent?(path)
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/FuzzyMatcher.swift">
import Foundation

/// High-performance fuzzy matcher with scoring for file names
public struct FuzzyMatcher {
    
    /// Match result with score and matched ranges
    public struct MatchResult {
        public let score: Int
        public let matchedRanges: [Range<String.Index>]
        
        public static let noMatch = MatchResult(score: 0, matchedRanges: [])
        
        public var isMatch: Bool { score > 0 }
    }
    
    /// Match a query against a target string
    /// Returns a score > 0 if matched, 0 if no match
    /// Higher scores indicate better matches
    public static func match(query: String, target: String) -> MatchResult {
        let queryLower = query.lowercased()
        let targetLower = target.lowercased()
        
        guard !queryLower.isEmpty else { return MatchResult(score: 1000, matchedRanges: []) }
        guard !targetLower.isEmpty else { return .noMatch }
        
        // Quick check: all query chars must exist in target
        var targetIndex = targetLower.startIndex
        for char in queryLower {
            guard let foundIndex = targetLower[targetIndex...].firstIndex(of: char) else {
                return .noMatch
            }
            targetIndex = targetLower.index(after: foundIndex)
        }
        
        // Calculate score with multiple factors
        var score = 0
        var matchedRanges: [Range<String.Index>] = []
        
        // Exact match bonus
        if targetLower == queryLower {
            return MatchResult(score: 10000, matchedRanges: [target.startIndex..<target.endIndex])
        }
        
        // Prefix match bonus (e.g., "doc" -> "Documents")
        if targetLower.hasPrefix(queryLower) {
            score += 5000
            let end = target.index(target.startIndex, offsetBy: query.count)
            matchedRanges.append(target.startIndex..<end)
            return MatchResult(score: score, matchedRanges: matchedRanges)
        }
        
        // Contains as substring bonus
        if let range = targetLower.range(of: queryLower) {
            score += 3000
            // Convert to original string indices
            let start = target.index(target.startIndex, offsetBy: targetLower.distance(from: targetLower.startIndex, to: range.lowerBound))
            let end = target.index(target.startIndex, offsetBy: targetLower.distance(from: targetLower.startIndex, to: range.upperBound))
            matchedRanges.append(start..<end)
            return MatchResult(score: score, matchedRanges: matchedRanges)
        }
        
        // Fuzzy match: consecutive character matching with bonuses
        var queryIdx = queryLower.startIndex
        var targetIdx = targetLower.startIndex
        var consecutiveMatches = 0
        var prevMatchIdx: String.Index? = nil
        var currentRangeStart: String.Index? = nil
        
        while queryIdx < queryLower.endIndex && targetIdx < targetLower.endIndex {
            let queryChar = queryLower[queryIdx]
            let targetChar = targetLower[targetIdx]
            
            if queryChar == targetChar {
                // Base match score
                score += 100
                
                // Consecutive match bonus
                if let prev = prevMatchIdx, targetLower.index(after: prev) == targetIdx {
                    consecutiveMatches += 1
                    score += consecutiveMatches * 50
                    
                    // Extend current range
                } else {
                    consecutiveMatches = 1
                    
                    // Close previous range, start new one
                    if let start = currentRangeStart, let prev = prevMatchIdx {
                        let origStart = target.index(target.startIndex, offsetBy: targetLower.distance(from: targetLower.startIndex, to: start))
                        let origEnd = target.index(target.startIndex, offsetBy: targetLower.distance(from: targetLower.startIndex, to: targetLower.index(after: prev)))
                        matchedRanges.append(origStart..<origEnd)
                    }
                    currentRangeStart = targetIdx
                }
                
                // Word boundary bonus (after _, -, /, . or at start, or CamelCase)
                if targetIdx == targetLower.startIndex {
                    score += 200
                } else {
                    let prevTarget = targetLower.index(before: targetIdx)
                    let prevChar = targetLower[prevTarget]
                    if prevChar == "_" || prevChar == "-" || prevChar == "/" || prevChar == "." || prevChar == " " {
                        score += 200
                    }
                    // CamelCase: lowercase followed by uppercase in original
                    if target[targetIdx].isUppercase && target[prevTarget].isLowercase {
                        score += 150
                    }
                }
                
                prevMatchIdx = targetIdx
                queryIdx = queryLower.index(after: queryIdx)
            }
            
            targetIdx = targetLower.index(after: targetIdx)
        }
        
        // Close final range
        if let start = currentRangeStart, let prev = prevMatchIdx {
            let origStart = target.index(target.startIndex, offsetBy: targetLower.distance(from: targetLower.startIndex, to: start))
            let origEnd = target.index(target.startIndex, offsetBy: targetLower.distance(from: targetLower.startIndex, to: targetLower.index(after: prev)))
            matchedRanges.append(origStart..<origEnd)
        }
        
        // Did we match all query characters?
        guard queryIdx == queryLower.endIndex else {
            return .noMatch
        }
        
        // Length penalty: prefer shorter targets for same query
        let lengthPenalty = max(0, (target.count - query.count) * 2)
        score = max(1, score - lengthPenalty)
        
        return MatchResult(score: score, matchedRanges: matchedRanges)
    }
    
    /// Batch match and sort results by score descending
    public static func filter<T>(
        items: [T],
        query: String,
        keyPath: KeyPath<T, String>
    ) -> [(item: T, result: MatchResult)] {
        guard !query.isEmpty else {
            return items.map { ($0, MatchResult(score: 1000, matchedRanges: [])) }
        }
        
        return items
            .map { item -> (T, MatchResult) in
                let target = item[keyPath: keyPath]
                let result = match(query: query, target: target)
                return (item, result)
            }
            .filter { $0.1.isMatch }
            .sorted { $0.1.score > $1.1.score }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/GlobalSearchManager.swift">
import Foundation

final class GlobalSearchManager {
    static let shared = GlobalSearchManager()
    
    private let queue = DispatchQueue(label: "BetterFinder.GlobalSearch", qos: .userInitiated)
    
    private init() {}
    
    func search(query: String, limit: Int = 50, completion: @escaping ([FileMetadata]) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            completion([])
            return
        }
        
        queue.async {
            // Use FTS for instant search
            let indexed = MetadataIndex.shared.ftsSearch(query: trimmed, limit: limit)
            DispatchQueue.main.async {
                completion(indexed)
            }
            
            if indexed.count >= limit { return }
            
            SpotlightSearchManager.shared.search(query: trimmed) { urls in
                let existingPaths = Set(indexed.map { $0.url.path })
                let additional = urls
                    .filter { !existingPaths.contains($0.path) }
                    .prefix(limit - indexed.count)
                    .compactMap { MetadataHotCache.shared.metadata(for: $0) }
                
                if !additional.isEmpty {
                    DispatchQueue.main.async {
                        completion(indexed + additional)
                    }
                }
            }
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/HotkeyManager.swift">
import AppKit
import Combine

/// Manages customizable keyboard shortcuts
public class HotkeyManager: ObservableObject {
    public static let shared = HotkeyManager()
    
    /// All supported hotkey actions
    public enum Action: String, CaseIterable, Identifiable {
        // Navigation
        case newTab = "New Tab"
        case closeTab = "Close Tab"
        case nextTab = "Next Tab"
        case previousTab = "Previous Tab"
        case goBack = "Go Back"
        case goForward = "Go Forward"
        case goToParent = "Go to Parent"
        case goToHome = "Go to Home"
        
        // File Operations
        case newFolder = "New Folder"
        case newFile = "New File"
        case rename = "Rename"
        case copy = "Copy"
        case paste = "Paste"
        case duplicate = "Duplicate"
        case moveToTrash = "Move to Trash"
        
        // View
        case search = "Search"
        case showInspector = "Show Inspector"
        case quickLook = "Quick Look"
        case getInfo = "Get Info"
        case toggleHidden = "Toggle Hidden Files"
        case viewAsList = "View as List"
        case viewAsGrid = "View as Grid"
        case viewAsColumns = "View as Columns"
        
        // Window
        case openSettings = "Open Settings"
        case newWindow = "New Window"
        case batchRename = "Batch Rename"
        case commandPalette = "Command Palette"
        case openTerminalHere = "Open Terminal Here"
        
        public var id: String { rawValue }
    }
    
    /// Keyboard shortcut configuration
    public struct Shortcut: Codable, Equatable {
        public var key: String
        public var modifiers: NSEvent.ModifierFlags
        
        public init(key: String, modifiers: NSEvent.ModifierFlags) {
            self.key = key
            self.modifiers = modifiers
        }
        
        /// Display string like "⌘T" or "⇧⌘N"
        public var displayString: String {
            var result = ""
            if modifiers.contains(.control) { result += "⌃" }
            if modifiers.contains(.option) { result += "⌥" }
            if modifiers.contains(.shift) { result += "⇧" }
            if modifiers.contains(.command) { result += "⌘" }
            result += key.uppercased()
            return result
        }
        
        // Custom Codable for NSEvent.ModifierFlags
        enum CodingKeys: String, CodingKey {
            case key, modifiersRaw
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            key = try container.decode(String.self, forKey: .key)
            let raw = try container.decode(UInt.self, forKey: .modifiersRaw)
            modifiers = NSEvent.ModifierFlags(rawValue: raw)
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(key, forKey: .key)
            try container.encode(modifiers.rawValue, forKey: .modifiersRaw)
        }
    }
    
    /// Current hotkey assignments
    @Published public private(set) var hotkeys: [Action: Shortcut] = [:]
    
    /// Default hotkeys
    public static let defaults: [Action: Shortcut] = [
        // Navigation
        .newTab: Shortcut(key: "t", modifiers: .command),
        .closeTab: Shortcut(key: "w", modifiers: .command),
        .nextTab: Shortcut(key: "]", modifiers: [.command, .shift]),
        .previousTab: Shortcut(key: "[", modifiers: [.command, .shift]),
        .goBack: Shortcut(key: "[", modifiers: .command),
        .goForward: Shortcut(key: "]", modifiers: .command),
        .goToParent: Shortcut(key: "UpArrow", modifiers: .command),
        .goToHome: Shortcut(key: "h", modifiers: [.command, .shift]),
        
        // File Operations
        .newFolder: Shortcut(key: "n", modifiers: [.command, .shift]),
        .newFile: Shortcut(key: "n", modifiers: [.command, .option]),
        .rename: Shortcut(key: "Return", modifiers: []),
        .copy: Shortcut(key: "c", modifiers: .command),
        .paste: Shortcut(key: "v", modifiers: .command),
        .duplicate: Shortcut(key: "d", modifiers: .command),
        .moveToTrash: Shortcut(key: "Backspace", modifiers: .command),
        
        // View
        .search: Shortcut(key: "f", modifiers: .command),
        .showInspector: Shortcut(key: "i", modifiers: [.command, .option]),
        .quickLook: Shortcut(key: " ", modifiers: []),
        .getInfo: Shortcut(key: "i", modifiers: .command),
        .toggleHidden: Shortcut(key: ".", modifiers: [.command, .shift]),
        .viewAsList: Shortcut(key: "1", modifiers: .command),
        .viewAsGrid: Shortcut(key: "2", modifiers: .command),
        .viewAsColumns: Shortcut(key: "3", modifiers: .command),
        
        // Window
        .openSettings: Shortcut(key: ",", modifiers: .command),
        .newWindow: Shortcut(key: "n", modifiers: .command),
        .batchRename: Shortcut(key: "r", modifiers: [.command, .option]),
        .commandPalette: Shortcut(key: "p", modifiers: [.command, .shift]),
        .openTerminalHere: Shortcut(key: "`", modifiers: .command)
    ]
    
    private let userDefaultsKey = "CustomHotkeys"
    
    private init() {
        loadHotkeys()
    }
    
    /// Load hotkeys from UserDefaults, falling back to defaults
    private func loadHotkeys() {
        hotkeys = Self.defaults
        
        if let data = UserDefaults.standard.data(forKey: userDefaultsKey),
           let saved = try? JSONDecoder().decode([String: Shortcut].self, from: data) {
            for (actionRaw, shortcut) in saved {
                if let action = Action(rawValue: actionRaw) {
                    hotkeys[action] = shortcut
                }
            }
        }
    }
    
    /// Save hotkeys to UserDefaults
    private func saveHotkeys() {
        let dict = Dictionary(uniqueKeysWithValues: hotkeys.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: userDefaultsKey)
        }
    }
    
    /// Update a hotkey
    public func setShortcut(_ shortcut: Shortcut, for action: Action) {
        hotkeys[action] = shortcut
        saveHotkeys()
    }
    
    /// Reset an action to default
    public func resetToDefault(_ action: Action) {
        hotkeys[action] = Self.defaults[action]
        saveHotkeys()
    }
    
    /// Reset all hotkeys to defaults
    public func resetAllToDefaults() {
        hotkeys = Self.defaults
        saveHotkeys()
    }
    
    /// Get shortcut for action
    public func shortcut(for action: Action) -> Shortcut? {
        hotkeys[action]
    }
    
    /// Get key equivalent for menu item
    public func keyEquivalent(for action: Action) -> String {
        hotkeys[action]?.key ?? ""
    }
    
    /// Get modifier mask for menu item
    public func modifierMask(for action: Action) -> NSEvent.ModifierFlags {
        hotkeys[action]?.modifiers ?? []
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/IconManager.swift">
import AppKit

public class IconManager {
    public static let shared = IconManager()
    
    private let iconCache = NSCache<NSString, NSImage>()
    
    private init() {
        iconCache.countLimit = 200
    }
    
    public func icon(for url: URL, isDirectory: Bool) -> NSImage {
        let ext = url.pathExtension.lowercased()
        let cacheKey = cacheKeyFor(isDirectory: isDirectory, extension: ext, name: url.lastPathComponent)
        
        if let cached = iconCache.object(forKey: cacheKey as NSString) {
            return cached
        }
        
        let symbolName = symbolNameFor(isDirectory: isDirectory, extension: ext, name: url.lastPathComponent)
        
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            image.isTemplate = true
            iconCache.setObject(image, forKey: cacheKey as NSString)
            return image
        }
        
        // Fallback to workspace icon
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    
    private func cacheKeyFor(isDirectory: Bool, extension ext: String, name: String) -> String {
        if isDirectory {
            // Special folders get unique keys
            switch name {
            case "Desktop", "Downloads", "Documents", "Applications":
                return "dir_\(name)"
            default:
                return "dir_folder"
            }
        }
        return "file_\(ext.isEmpty ? "unknown" : ext)"
    }
    
    private func symbolNameFor(isDirectory: Bool, extension ext: String, name: String) -> String {
        if isDirectory {
            switch name {
            case "Desktop": return "desktopcomputer"
            case "Downloads": return "arrow.down.circle"
            case "Documents": return "doc.text.fill"
            case "Applications": return "app.fill"
            default: return "folder.fill"
            }
        }
        
        switch ext {
        case "swift", "js", "py", "c", "cpp", "h", "ts", "go", "rs":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "txt", "rtf":
            return "doc.text"
        case "png", "jpg", "jpeg", "gif", "webp", "heic":
            return "photo"
        case "pdf":
            return "doc.text.fill"
        case "zip", "dmg", "tar", "gz", "rar":
            return "archivebox"
        case "mp3", "wav", "m4a", "flac", "aac":
            return "music.note"
        case "mp4", "mov", "avi", "mkv":
            return "film"
        case "json", "xml", "yaml", "yml":
            return "curlybraces"
        case "html", "css":
            return "globe"
        default:
            return "doc"
        }
    }
}


</file>

<file path="Sources/BetterFinderCore/Managers/IndexingManager.swift">
import Foundation
import Combine

public struct IndexingProgressSnapshot {
    public let fractionCompleted: Double
    public let completedDirectories: Int
    public let estimatedTotalDirectories: Int
}

public final class IndexingManager {
    public static let shared = IndexingManager()
    
    private let queue = DispatchQueue(label: "BetterFinder.IndexingManager", qos: .utility)
    private let fileManager = FileManager.default
    private var isGlobalIndexing = false

    private struct ProgressState {
        var processedDirectories: Int
        var estimatedTotalDirectories: Int
        var lastPublishedFraction: Double
    }
    
    // Progress Publishing
    public let isIndexingSubject = CurrentValueSubject<Bool, Never>(false)
    public let statusSubject = CurrentValueSubject<String, Never>("Indexing idle")
    public let progressSubject = CurrentValueSubject<IndexingProgressSnapshot, Never>(
        IndexingProgressSnapshot(fractionCompleted: 0, completedDirectories: 0, estimatedTotalDirectories: 0)
    )
    
    private init() {}
    
    public func warmDirectories(_ urls: [URL], depth: Int = 2, includeHidden: Bool = false) {
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        queue.async { [weak self] in
            guard let self else { return }
            self.isIndexingSubject.send(true)
            defer {
                self.isIndexingSubject.send(false)
            }
            
            let unique = Array(Set(urls.map { $0.standardizedFileURL }))
                .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
                .sorted { $0.path < $1.path }
            
            if NativeIndexer.shared.index(roots: unique, depth: depth, includeHidden: includeHidden) {
                SharedIndexMap.shared.forceReload()
                return
            }
            for url in unique {
                self.indexDirectory(url, depth: depth, includeHidden: includeHidden, excluded: excluded)
            }
        }
    }

    public func startGlobalIndexing(roots: [URL], includeHidden: Bool = false) {
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.isGlobalIndexing else {
                self.statusSubject.send("Indexing already in progress")
                return
            }
            self.isGlobalIndexing = true
            self.isIndexingSubject.send(true)
            var progress = ProgressState(
                processedDirectories: 0,
                estimatedTotalDirectories: 0,
                lastPublishedFraction: 0
            )
            self.publishProgress(&progress, status: "Indexing started")
            defer {
                self.isGlobalIndexing = false
                self.isIndexingSubject.send(false)
                self.progressSubject.send(
                    IndexingProgressSnapshot(
                        fractionCompleted: 1,
                        completedDirectories: progress.processedDirectories,
                        estimatedTotalDirectories: max(progress.estimatedTotalDirectories, progress.processedDirectories)
                    )
                )
            }
            
            let unique = Array(Set(roots.map { $0.standardizedFileURL }))
                .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
                .sorted { $0.path < $1.path }
            progress.estimatedTotalDirectories = max(1, unique.count)
                
            guard !unique.isEmpty else {
                self.statusSubject.send("No paths to index")
                return
            }
            
            if !NativeIndexer.shared.index(roots: unique, depth: -1, includeHidden: includeHidden) {
                for root in unique {
                    self.indexRecursively(root, includeHidden: includeHidden, excluded: excluded, progress: &progress)
                }
            } else {
                progress.processedDirectories = max(progress.processedDirectories, progress.estimatedTotalDirectories)
                self.publishProgress(&progress, status: "Indexing: native pass complete")
                SharedIndexMap.shared.forceReload()
            }
            progress.processedDirectories = max(progress.processedDirectories, progress.estimatedTotalDirectories)
            self.publishProgress(&progress, status: "Indexing complete")
            self.statusSubject.send("Indexing complete")
        }
    }

    public func runGlobalIndexingSync(roots: [URL], includeHidden: Bool = false) {
        print("IndexingManager: runGlobalIndexingSync called with roots: \(roots.map { $0.path })")
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        let unique = Array(Set(roots.map { $0.standardizedFileURL }))
            .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
            .sorted { $0.path < $1.path }
        
        print("IndexingManager: unique roots after expansion/exclusion: \(unique.map { $0.path })")
        guard !unique.isEmpty else { 
            print("IndexingManager: unique roots empty, returning")
            return 
        }
        if NativeIndexer.shared.index(roots: unique, depth: -1, includeHidden: includeHidden) {
            print("IndexingManager: NativeIndexer success")
            SharedIndexMap.shared.forceReload()
            return
        }
        print("IndexingManager: NativeIndexer failed or disabled, falling back to Swift indexer")
        for root in unique {
            indexRecursively(root, includeHidden: includeHidden, excluded: excluded)
        }
    }
    
    private func indexDirectory(_ url: URL, depth: Int, includeHidden: Bool, excluded: [String]) {
        guard depth >= 0 else { return }
        if IndexingPaths.isExcluded(url.path, excluded: excluded) { return }
        
        let path = url.path
        if let mtime = directoryMTime(url),
           !MetadataIndex.shared.isDirty(path),
           let state = MetadataIndex.shared.directoryState(path: path),
           abs(state.mtime - mtime) < 0.001 {
            return
        }
        
        let resourceKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .isHiddenKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let options: FileManager.DirectoryEnumerationOptions = includeHidden
            ? [.skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        
        guard let mtime = directoryMTime(url) else { return }
        
        let urls = (try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: resourceKeys,
            options: options
        )) ?? []
        
        var entries: [MetadataIndex.IndexedEntry] = []
        entries.reserveCapacity(urls.count)

        for fileURL in urls {
            if IndexingPaths.isExcluded(fileURL.path, excluded: excluded) {
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
            let isDir = values?.isDirectory ?? false
            let isHidden = values?.isHidden ?? false
            let size = Int64(values?.fileSize ?? 0)
            let fileMtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let ext = fileURL.pathExtension
            let entry = MetadataIndex.IndexedEntry(
                path: fileURL.path,
                parent: url.path,
                name: fileURL.lastPathComponent,
                extension_: ext,
                isDirectory: isDir,
                isHidden: isHidden,
                size: size,
                mtime: fileMtime
            )
            entries.append(entry)
        }

        MetadataIndex.shared.replaceChildren(parentPath: url.path, entries: entries, directoryMTime: mtime)

        guard depth > 0 else { return }
        for entry in entries where entry.isDirectory {
            indexDirectory(URL(fileURLWithPath: entry.path), depth: depth - 1, includeHidden: includeHidden, excluded: excluded)
        }
    }

    private func indexRecursively(_ root: URL, includeHidden: Bool, excluded: [String]) {
        var progress = ProgressState(
            processedDirectories: 0,
            estimatedTotalDirectories: 1,
            lastPublishedFraction: 0
        )
        indexRecursively(root, includeHidden: includeHidden, excluded: excluded, progress: &progress)
    }

    private func indexRecursively(_ root: URL, includeHidden: Bool, excluded: [String], progress: inout ProgressState) {
        var stack: [URL] = [root]
        progress.estimatedTotalDirectories = max(progress.estimatedTotalDirectories, 1)
        let resourceKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .isHiddenKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let options: FileManager.DirectoryEnumerationOptions = includeHidden
            ? [.skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        
        while let dir = stack.popLast() {
            progress.processedDirectories += 1
            publishProgress(&progress, status: "Indexing: \(dir.lastPathComponent)")
            print("IndexingManager: popping \(dir.path) from stack")
            if IndexingPaths.isExcluded(dir.path, excluded: excluded) {
                print("IndexingManager: \(dir.path) is excluded, skipping")
                continue
            }
            let _ = dir.path
            
            let urls = (try? fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: resourceKeys,
                options: options
            )) ?? []
            print("IndexingManager: found \(urls.count) items in \(dir.path)")
            
            var entries: [MetadataIndex.IndexedEntry] = []
            entries.reserveCapacity(urls.count)
            
            for fileURL in urls {
                if IndexingPaths.isExcluded(fileURL.path, excluded: excluded) {
                    continue
                }
                let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
                let isDir = values?.isDirectory ?? false
                let isHidden = values?.isHidden ?? false
                let size = Int64(values?.fileSize ?? 0)
                let fileMtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                let ext = fileURL.pathExtension
                let entry = MetadataIndex.IndexedEntry(
                    path: fileURL.path,
                    parent: dir.path,
                    name: fileURL.lastPathComponent,
                    extension_: ext,
                    isDirectory: isDir,
                    isHidden: isHidden,
                    size: size,
                    mtime: fileMtime
                )
                entries.append(entry)
                if isDir {
                    stack.append(fileURL)
                    progress.estimatedTotalDirectories += 1
                }
            }

            if let mtime = directoryMTime(dir) {
                MetadataIndex.shared.replaceChildren(parentPath: dir.path, entries: entries, directoryMTime: mtime)
            }
        }
    }

    private func publishProgress(_ state: inout ProgressState, status: String) {
        let total = max(state.estimatedTotalDirectories, 1)
        let rawFraction = Double(state.processedDirectories) / Double(total)
        let clampedFraction = min(1.0, max(rawFraction, state.lastPublishedFraction))
        state.lastPublishedFraction = clampedFraction
        progressSubject.send(
            IndexingProgressSnapshot(
                fractionCompleted: clampedFraction,
                completedDirectories: state.processedDirectories,
                estimatedTotalDirectories: total
            )
        )
        statusSubject.send(status)
    }
    
    private func directoryMTime(_ url: URL) -> TimeInterval? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate?.timeIntervalSince1970
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/IndexingPaths.swift">
import Foundation

public struct IndexingPaths {
    public static func excludedPrefixes(defaults: UserDefaults = .standard) -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var excludes = Set<String>()

        // Avoid TCC prompts and high-churn media/cloud libraries by default.
        let builtIns: [URL] = [
            home.appendingPathComponent("Music"),
            home.appendingPathComponent("Movies"),
            home.appendingPathComponent("Pictures"),
            home.appendingPathComponent("Library/CloudStorage"),
            home.appendingPathComponent("Library/Mobile Documents"),
            home.appendingPathComponent("Library/Containers/com.apple.Music"),
            // Do not index/watch Better Finder's own database and caches.
            home.appendingPathComponent("Library/Application Support/BetterFinder"),
            home.appendingPathComponent("Library/Caches/BetterFinder"),
            home.appendingPathComponent("Library/Logs/BetterFinder"),
            home.appendingPathComponent("Library/Saved Application State/com.betterfinder.app.savedState")
        ]
        for url in builtIns {
            excludes.insert(normalize(url.path))
        }

        if let custom = defaults.array(forKey: "IndexingExcludedPaths") as? [String] {
            for path in custom where !path.isEmpty {
                excludes.insert(normalize(path))
            }
        }

        return excludes.sorted()
    }

    public static func isExcluded(_ path: String, defaults: UserDefaults = .standard) -> Bool {
        isExcluded(path, excluded: excludedPrefixes(defaults: defaults))
    }

    public static func isExcluded(_ path: String, excluded: [String]) -> Bool {
        let normalized = normalize(path)
        for prefix in excluded {
            if normalized == prefix || normalized.hasPrefix(prefix + "/") {
                return true
            }
        }
        return false
    }

    public static func current(defaults: UserDefaults = .standard) -> (paths: [String], roots: [URL]) {
        var pathSet = Set<String>()
        var rootSet = Set<URL>()
        let excluded = excludedPrefixes(defaults: defaults)
        let fm = FileManager.default
        
        func add(_ url: URL) {
            let standardized = url.standardizedFileURL
            // Guardrail: avoid indexing whole-system roots by default.
            if standardized.path == "/" || standardized.path == "/System" || standardized.path == "/Volumes" {
                return
            }
            guard !isExcluded(standardized.path, excluded: excluded) else { return }
            rootSet.insert(standardized)
            pathSet.insert(standardized.path)
        }
        
        func addIfDirectory(_ url: URL) {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
            add(url)
        }
        
        let home = fm.homeDirectoryForCurrentUser
        // Keep default scope intentionally narrow for predictable memory/CPU at launch.
        addIfDirectory(home.appendingPathComponent("Desktop"))
        addIfDirectory(home.appendingPathComponent("Documents"))
        addIfDirectory(home.appendingPathComponent("Downloads"))
        add(URL(fileURLWithPath: "/Applications"))
        
        if let favorites = defaults.array(forKey: "Favorites") as? [String] {
            for path in favorites {
                add(URL(fileURLWithPath: path))
            }
        }

        if let flattenedRoots = defaults.array(forKey: "FlattenedRoots") as? [String] {
            for path in flattenedRoots {
                add(URL(fileURLWithPath: path))
            }
        }

        if rootSet.isEmpty {
            add(home)
        }
        
        let paths = Array(pathSet).sorted()
        let roots = Array(rootSet).sorted { $0.path < $1.path }
        return (paths, roots)
    }

    public static func normalize(_ path: String) -> String {
        if path == "/" { return path }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
    }


}

</file>

<file path="Sources/BetterFinderCore/Managers/MetadataHotCache.swift">
import Foundation

final class MetadataHotCache {
    static let shared = MetadataHotCache()

    private let cache = NSCache<NSString, FileMetadataBox>()
    private let queue = DispatchQueue(label: "BetterFinder.MetadataHotCache", qos: .utility)
    private let keys: Set<URLResourceKey> = [
        .fileSizeKey,
        .contentModificationDateKey,
        .isDirectoryKey,
        .isHiddenKey,
        .contentTypeKey
    ]

    private init() {
        cache.countLimit = 20000
    }

    func metadata(for url: URL,
                  fallbackName: String? = nil,
                  fallbackIsDirectory: Bool? = nil,
                  fallbackIsHidden: Bool? = nil,
                  fallbackSize: Int64? = nil,
                  fallbackMtime: TimeInterval? = nil,
                  fallbackType: String? = nil) -> FileMetadata? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
        }

        let values = try? url.resourceValues(forKeys: keys)
        let size = Int64(values?.fileSize ?? Int(fallbackSize ?? 0))
        let modificationDate = values?.contentModificationDate ?? (fallbackMtime != nil ? Date(timeIntervalSince1970: fallbackMtime!) : Date())
        let isDirectory = values?.isDirectory ?? fallbackIsDirectory ?? false
        let isHidden = values?.isHidden ?? fallbackIsHidden ?? false
        let type = values?.contentType?.localizedDescription ?? fallbackType ?? "Unknown"
        let name = fallbackName ?? url.lastPathComponent

        let metadata = FileMetadata(
            cachedURL: url,
            name: name,
            size: size,
            modificationDate: modificationDate,
            isDirectory: isDirectory,
            isHidden: isHidden,
            type: type
        )

        cache.setObject(FileMetadataBox(metadata), forKey: key)
        return metadata
    }

    func metadata(for url: URL, resourceValues: URLResourceValues?) -> FileMetadata? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
        }

        let values = resourceValues ?? (try? url.resourceValues(forKeys: keys))
        let size = Int64(values?.fileSize ?? 0)
        let modificationDate = values?.contentModificationDate ?? Date()
        let isDirectory = values?.isDirectory ?? false
        let isHidden = values?.isHidden ?? false
        let type = values?.contentType?.localizedDescription ?? "Unknown"

        let metadata = FileMetadata(
            cachedURL: url,
            name: url.lastPathComponent,
            size: size,
            modificationDate: modificationDate,
            isDirectory: isDirectory,
            isHidden: isHidden,
            type: type
        )

        cache.setObject(FileMetadataBox(metadata), forKey: key)
        return metadata
    }

    func warm(urls: [URL]) {
        guard !urls.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            for url in urls {
                _ = self.metadata(for: url)
            }
        }
    }

    /// Creates FileMetadata purely from index data without any filesystem calls
    func cachedMetadata(
        for url: URL,
        name: String,
        extension ext: String,
        isDirectory: Bool,
        isHidden: Bool,
        size: Int64,
        mtime: TimeInterval
    ) -> FileMetadata? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
        }

        let type = MetadataHotCache.typeString(isDirectory: isDirectory, extension: ext)
        let metadata = FileMetadata(
            cachedURL: url,
            name: name,
            size: size,
            modificationDate: Date(timeIntervalSince1970: mtime),
            isDirectory: isDirectory,
            isHidden: isHidden,
            type: type
        )

        cache.setObject(FileMetadataBox(metadata), forKey: key)
        return metadata
    }

    private static func typeString(isDirectory: Bool, extension ext: String) -> String {
        if isDirectory { return "Folder" }
        if ext.isEmpty { return "File" }
        return ext.uppercased() + " file"
    }

    func invalidate(path: String) {
        cache.removeObject(forKey: path as NSString)
    }

    func invalidateAll() {
        cache.removeAllObjects()
    }
}

final class FileMetadataBox: NSObject {
    let value: FileMetadata

    init(_ value: FileMetadata) {
        self.value = value
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/MetadataIndex.swift">
import Foundation
import AppKit
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class MetadataIndex {
    static let shared = MetadataIndex()

    struct IndexedEntry {
        let path: String
        let parent: String
        let name: String
        let extension_: String
        let isDirectory: Bool
        let isHidden: Bool
        let size: Int64
        let mtime: TimeInterval
    }

    private let queue = DispatchQueue(label: "BetterFinder.MetadataIndex")
    private var db: OpaquePointer?
    private var dbPath: String?
    private var dirtyDirectories = Set<String>()
    private var writeOperationCount = 0
    private let walCheckpointInterval = 64
    private let walHardLimitBytes: UInt64 = 512 * 1024 * 1024

    private init() {
        queue.sync {
            openDatabase()
            createTables()
        }
    }
    
    // For testing
    func reopen(at path: String? = nil) {
        queue.sync {
            if db != nil {
                maybeCheckpointWal(forceTruncate: true)
                sqlite3_close(db)
                db = nil
            }
            if let path = path {
                setenv("BF_INDEX_DB_PATH", path, 1)
            }
            openDatabase()
            createTables()
        }
    }

    func markDirty(_ path: String) {
        queue.async {
            self.dirtyDirectories.insert(path)
        }
    }

    func clearDirty(_ path: String) {
        queue.async {
            self.dirtyDirectories.remove(path)
        }
    }

    func reset() {
        queue.sync {
            execute("DELETE FROM directories;")
            execute("DELETE FROM files;")
            execute("DELETE FROM files_fts;")
            maybeCheckpointWal(afterWrite: true, forceTruncate: true)
            dirtyDirectories.removeAll()
        }
    }

    func isDirty(_ path: String) -> Bool {
        let path = IndexingPaths.normalize(path)
        return queue.sync {
            dirtyDirectories.contains(path)
        }
    }


    func wait() {
        queue.sync { }
    }




    func directoryState(path: String) -> (mtime: TimeInterval, lastScan: TimeInterval)? {
        let path = IndexingPaths.normalize(path)
        return queue.sync {
            guard db != nil else { return nil }
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = "SELECT mtime, last_scan FROM directories WHERE path = ? LIMIT 1;"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            sqlite3_bind_text(statement, 1, (path as NSString).utf8String, -1, sqliteTransient)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            let mtime = sqlite3_column_double(statement, 0)
            let lastScan = sqlite3_column_double(statement, 1)
            return (mtime, lastScan)
        }
    }

    func listChildren(parentPath: String, includeHidden: Bool) -> [FileMetadata] {
        let parentPath = IndexingPaths.normalize(parentPath)
        if let shared = SharedIndexMap.shared.entries(in: parentPath, includeHidden: includeHidden) {
            return shared
        }
        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, extension, is_dir, is_hidden, size, mtime
            FROM files
            WHERE parent = ?
            ORDER BY name COLLATE NOCASE ASC;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (parentPath as NSString).utf8String, -1, sqliteTransient)

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let ext = String(cString: sqlite3_column_text(statement, 2))
                let isDir = sqlite3_column_int(statement, 3) == 1
                let isHidden = sqlite3_column_int(statement, 4) == 1
                let size = sqlite3_column_int64(statement, 5)
                let mtime = sqlite3_column_double(statement, 6)
                if !includeHidden && isHidden { continue }

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.cachedMetadata(
                    for: url,
                    name: name,
                    extension: ext,
                    isDirectory: isDir,
                    isHidden: isHidden,
                    size: size,
                    mtime: mtime
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func listDescendants(parentPath: String, includeHidden: Bool, limit: Int = 50000) -> [FileMetadata] {
        if let shared = SharedIndexMap.shared.descendants(of: parentPath, includeHidden: includeHidden, limit: limit) {
            return shared
        }
        var base = parentPath
        if base.count > 1 && base.hasSuffix("/") {
            base.removeLast()
        }
        let escapedBase = base
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likeQuery = escapedBase == "/" ? "/%" : "\(escapedBase)/%"
        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, is_dir, is_hidden
            FROM files
            WHERE path LIKE ? ESCAPE '\\'
            ORDER BY name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (likeQuery as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 2, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func searchDescendants(parentPath: String, query: String, includeHidden: Bool, limit: Int = 200) -> [FileMetadata] {
        let parentPath = IndexingPaths.normalize(parentPath)
        if let shared = SharedIndexMap.shared.searchDescendants(parent: parentPath, query: query, includeHidden: includeHidden, limit: limit) {
            return shared
        }
        let base = parentPath

        let escapedBase = base
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let escapedQuery = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likePath = escapedBase == "/" ? "/%" : "\(escapedBase)/%"
        let likeName = "%\(escapedQuery)%"

        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, is_dir, is_hidden
            FROM files
            WHERE path LIKE ? ESCAPE '\\' AND name LIKE ? ESCAPE '\\'
            ORDER BY name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (likePath as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 2, (likeName as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 3, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func replaceChildren(parentPath: String, items: [FileMetadata], directoryMTime: TimeInterval) {
        let parentPath = IndexingPaths.normalize(parentPath)
        let entries = items.map { item in
            let path = IndexingPaths.normalize(item.url.path)
            let ext = URL(fileURLWithPath: path).pathExtension
            return IndexedEntry(
                path: path,
                parent: parentPath,

                name: item.name,
                extension_: ext,
                isDirectory: item.isDirectory,
                isHidden: item.isHidden,
                size: item.size,
                mtime: item.modificationDate.timeIntervalSince1970
            )
        }
        replaceChildren(parentPath: parentPath, entries: entries, directoryMTime: directoryMTime)
    }

    func replaceChildren(parentPath: String, entries: [IndexedEntry], directoryMTime: TimeInterval) {
        let parentPath = IndexingPaths.normalize(parentPath)
        let normalizedEntries = entries.map { entry in
            IndexedEntry(
                path: IndexingPaths.normalize(entry.path),
                parent: parentPath,
                name: entry.name,
                extension_: entry.extension_,
                isDirectory: entry.isDirectory,
                isHidden: entry.isHidden,
                size: entry.size,
                mtime: entry.mtime
            )
        }
        queue.async {
            guard self.db != nil else { return }
            
            var success = false
            var retries = 0
            while !success && retries < 5 {
                if self.execute("BEGIN IMMEDIATE TRANSACTION;") == SQLITE_OK {
                    self.deleteChildren(parentPath: parentPath)
                    self.upsertDirectoryState(path: parentPath, mtime: directoryMTime)
                    self.upsertEntries(normalizedEntries)
                    
                    if self.execute("COMMIT;") == SQLITE_OK {
                        success = true
                        self.dirtyDirectories.remove(parentPath)
                    } else {
                         _ = self.execute("ROLLBACK;")
                    }
                } else {
                    DebugLogger.shared.log("MetadataIndex: Busy/Locked, retrying \(retries + 1)/5")
                    Thread.sleep(forTimeInterval: 0.1 * Double(retries + 1))
                }
                retries += 1
            }
            if !success {
                let msg = "MetadataIndex: Failed to update children for \(parentPath) after retries"
                DebugLogger.shared.log(msg)
                print(msg)
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "Indexing Error"
                    alert.informativeText = "The application couldn't write to the index due to a database lock. Please restart the app if this persists.\nPath: \(parentPath)"
                    alert.alertStyle = .critical
                    alert.runModal()
                }
            }
        }
    }


    func searchByName(in directory: String, query: String, limit: Int = 200) -> [FileMetadata] {
        let directory = IndexingPaths.normalize(directory)
        let escaped = query

            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likeQuery = "%\(escaped)%"
        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, is_dir, is_hidden
            FROM files
            WHERE parent = ? AND name LIKE ? ESCAPE '\\'
            ORDER BY name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (directory as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 2, (likeQuery as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 3, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func searchAllByName(query: String, limit: Int = 200) -> [FileMetadata] {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likeQuery = "%\(escaped)%"
        return queue.sync {
            guard let db = db else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql: String
            if query.isEmpty {
                sql = "SELECT path, name, is_dir, is_hidden FROM files ORDER BY name COLLATE NOCASE ASC LIMIT ?;"
            } else {
                sql = """
                SELECT path, name, is_dir, is_hidden
                FROM files
                WHERE name LIKE ? ESCAPE '\\'
                ORDER BY name COLLATE NOCASE ASC
                LIMIT ?;
                """
            }
            
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            
            if query.isEmpty {
                sqlite3_bind_int(statement, 1, Int32(limit))
            } else {
                sqlite3_bind_text(statement, 1, (likeQuery as NSString).utf8String, -1, sqliteTransient)
                sqlite3_bind_int(statement, 2, Int32(limit))
            }


            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1
                
                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results

        }
    }

    // MARK: - Private
    private func openDatabase() {
        let dbPath: String
        if let _ = getenv("BF_TEST_DB_IN_MEMORY") {
            dbPath = ":memory:"
        } else if let envPath = getenv("BF_INDEX_DB_PATH") {
            dbPath = String(cString: envPath)
        } else {
            let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            guard let appDir = supportURL?.appendingPathComponent("BetterFinder", isDirectory: true) else { return }
            try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
            dbPath = appDir.appendingPathComponent("metadata-index.sqlite").path
        }

        self.dbPath = dbPath
        if sqlite3_open(dbPath, &db) != SQLITE_OK {
            db = nil
            print("MetadataIndex: openDatabase failed for \(dbPath)")
        } else {
            print("MetadataIndex: openDatabase success for \(dbPath), db handle: \(db!)")
            // Enable WAL mode for better concurrency (only for file-based DBs)
            if dbPath != ":memory:" {
                execute("PRAGMA journal_mode = WAL;")
                execute("PRAGMA busy_timeout = 5000;")
                // Limit WAL to ~64MB to trigger faster checkpoints if autorelease fails
                execute("PRAGMA journal_size_limit = 67108864;")
            }
        }
    }

    private func createTables() {
        execute("PRAGMA journal_mode = WAL;")
        execute("PRAGMA synchronous = NORMAL;")
        execute("PRAGMA temp_store = MEMORY;")

        execute("""
        CREATE TABLE IF NOT EXISTS directories (
            path TEXT PRIMARY KEY,
            mtime REAL NOT NULL,
            last_scan REAL NOT NULL
        );
        """)

        execute("""
        CREATE TABLE IF NOT EXISTS files (
            path TEXT PRIMARY KEY,
            parent TEXT NOT NULL,
            name TEXT NOT NULL,
            extension TEXT NOT NULL DEFAULT '',
            is_dir INTEGER NOT NULL,
            is_hidden INTEGER NOT NULL,
            size INTEGER NOT NULL DEFAULT 0,
            mtime REAL NOT NULL DEFAULT 0
        );
        """)

        migrateFilesSchemaIfNeeded()

        execute("CREATE INDEX IF NOT EXISTS idx_files_parent ON files(parent);")
        execute("CREATE INDEX IF NOT EXISTS idx_files_name ON files(name);")

        // FTS5 for instant search
        execute("""
        CREATE VIRTUAL TABLE IF NOT EXISTS files_fts USING fts5(
            name, extension, path, content='files', content_rowid='rowid'
        );
        """)

        // Triggers to keep FTS in sync
        execute("""
        CREATE TRIGGER IF NOT EXISTS files_ai AFTER INSERT ON files BEGIN
            INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path);
        END;
        """)
        execute("""
        CREATE TRIGGER IF NOT EXISTS files_ad AFTER DELETE ON files BEGIN
            INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path);
        END;
        """)
        execute("""
        CREATE TRIGGER IF NOT EXISTS files_au AFTER UPDATE ON files BEGIN
            INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path);
            INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path);
        END;
        """)
    }

    private func migrateFilesSchemaIfNeeded() {
        guard db != nil else { return }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, "PRAGMA table_info(files);", -1, &statement, nil) == SQLITE_OK else { return }
        var columns: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) {
                columns.append(String(cString: name))
            }
        }

        // Check if we need to add new columns
        if !columns.contains("extension") && columns.contains("path") {
            execute("ALTER TABLE files ADD COLUMN extension TEXT NOT NULL DEFAULT '';")
        }
        if !columns.contains("size") && columns.contains("path") {
            execute("ALTER TABLE files ADD COLUMN size INTEGER NOT NULL DEFAULT 0;")
        }
        if !columns.contains("mtime") && columns.contains("path") {
            execute("ALTER TABLE files ADD COLUMN mtime REAL NOT NULL DEFAULT 0;")
        }

        // Legacy migration: remove old columns if present
        if columns.contains("mod") || columns.contains("type") {
            execute("DROP TABLE IF EXISTS files;")
        }
    }

    @discardableResult
    private func execute(_ sql: String) -> Int32 {
        guard let db = db else { 
            print("MetadataIndex: execute failed - db is nil")
            return SQLITE_ERROR
        }
        var error: UnsafeMutablePointer<Int8>?
        let result = sqlite3_exec(db, sql, nil, nil, &error)
        if result != SQLITE_OK {
            let msg = error != nil ? String(cString: error!) : "unknown error"
            if result != SQLITE_BUSY && result != SQLITE_LOCKED {
                print("MetadataIndex: SQL error executing \(sql): \(msg)")
            }
            if error != nil { sqlite3_free(error) }
        }
        return result
    }

    private func deleteChildren(parentPath: String) {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "DELETE FROM files WHERE parent = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(statement, 1, (parentPath as NSString).utf8String, -1, sqliteTransient)
        sqlite3_step(statement)
    }

    private func upsertDirectoryState(path: String, mtime: TimeInterval) {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = """
        INSERT INTO directories (path, mtime, last_scan)
        VALUES (?, ?, ?)
        ON CONFLICT(path) DO UPDATE SET mtime=excluded.mtime, last_scan=excluded.last_scan;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(statement, 1, (path as NSString).utf8String, -1, sqliteTransient)
        sqlite3_bind_double(statement, 2, mtime)
        sqlite3_bind_double(statement, 3, Date().timeIntervalSince1970)
        sqlite3_step(statement)
    }

    private func upsertEntries(_ items: [IndexedEntry]) {
        guard !items.isEmpty else { 
            print("MetadataIndex: upsertEntries called with empty list")
            return 
        }
        print("MetadataIndex: upserting \(items.count) entries")
        let sql = """
        INSERT INTO files (path, parent, name, extension, is_dir, is_hidden, size, mtime)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(path) DO UPDATE SET
            parent=excluded.parent,
            name=excluded.name,
            extension=excluded.extension,
            is_dir=excluded.is_dir,
            is_hidden=excluded.is_hidden,
            size=excluded.size,
            mtime=excluded.mtime;
        """
        var statement: OpaquePointer?
        let preRes = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        if preRes != SQLITE_OK {
            let msg = String(cString: sqlite3_errmsg(db))
            print("MetadataIndex: upsert prepare failed: \(msg) (\(preRes))")
            return
        }
        defer { sqlite3_finalize(statement) }

        for item in items {
            sqlite3_bind_text(statement, 1, (item.path as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 2, (item.parent as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 3, (item.name as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 4, (item.extension_ as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 5, item.isDirectory ? 1 : 0)
            sqlite3_bind_int(statement, 6, item.isHidden ? 1 : 0)
            sqlite3_bind_int64(statement, 7, item.size)
            sqlite3_bind_double(statement, 8, item.mtime)
            
            let res = sqlite3_step(statement)
            if res != SQLITE_DONE {
                print("MetadataIndex: upsert step failed for \(item.path): \(res)")
            }
            sqlite3_reset(statement)
        }
        print("MetadataIndex: upserted \(items.count) entries successfully")
        maybeCheckpointWal(afterWrite: true)
    }

    // MARK: - FTS Search
    func ftsSearch(query: String, limit: Int = 200) -> [FileMetadata] {
        let sanitized = query
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
        guard !sanitized.isEmpty else { return [] }
        let ftsQuery = "\"\(sanitized)\"*"

        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT f.path, f.name, f.extension, f.is_dir, f.is_hidden, f.size, f.mtime
            FROM files f
            WHERE f.path IN (SELECT path FROM files_fts WHERE files_fts MATCH ?)
            ORDER BY f.name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (ftsQuery as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 2, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let ext = String(cString: sqlite3_column_text(statement, 2))
                let isDir = sqlite3_column_int(statement, 3) == 1
                let isHidden = sqlite3_column_int(statement, 4) == 1
                let size = sqlite3_column_int64(statement, 5)
                let mtime = sqlite3_column_double(statement, 6)

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.cachedMetadata(
                    for: url,
                    name: name,
                    extension: ext,
                    isDirectory: isDir,
                    isHidden: isHidden,
                    size: size,
                    mtime: mtime
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }
    private func maybeCheckpointWal(afterWrite: Bool = false, forceTruncate: Bool = false) {
        if forceTruncate {
            execute("PRAGMA wal_checkpoint(TRUNCATE);")
            return
        }
        if afterWrite {
            writeOperationCount += 1
            if writeOperationCount >= walCheckpointInterval {
                writeOperationCount = 0
                // If WAL is huge (over hard limit), force TRUNCATE to reclaim disk space immediately
                if let dbPath = self.dbPath, 
                   let attrs = try? FileManager.default.attributesOfItem(atPath: dbPath + "-wal"),
                   let size = attrs[.size] as? UInt64, 
                   size > walHardLimitBytes {
                     print("MetadataIndex: WAL size \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) exceeds limit, forcing TRUNCATE")
                     execute("PRAGMA wal_checkpoint(TRUNCATE);")
                } else {
                     execute("PRAGMA wal_checkpoint(PASSIVE);")
                }
            }
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/NativeIndexer.swift">
import Foundation

public final class NativeIndexer {
    public static let shared = NativeIndexer()
    private var daemonProcess: Process?
    private var lastDaemonArgs: DaemonArgs?
    private var consecutiveFailures: Int = 0
    private let maxConsecutiveFailures = 3
    
    private struct DaemonArgs {
        let roots: [URL]
        let includeHidden: Bool
        let interval: Int
    }

    private init() {}

    public func index(roots: [URL], depth: Int, includeHidden: Bool) -> Bool {
        if getenv("BF_NO_NATIVE_INDEXER") != nil {
            return false
        }

        guard let binaryURL = locateBinary(), !roots.isEmpty else { return false }


        let dbPath = metadataIndexPath()
        let mapPath = SharedIndexMap.mapURL()?.path ?? ""
        let deltaPath = SharedIndexMap.deltaURL()?.path ?? ""
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        var args: [String] = ["--db", dbPath, "--depth", "\(depth)"]
        if !mapPath.isEmpty {
            args.append(contentsOf: ["--map", mapPath])
        }
        if !deltaPath.isEmpty {
            args.append(contentsOf: ["--delta", deltaPath])
        }
        for prefix in excluded {
            args.append(contentsOf: ["--exclude", prefix])
        }
        if includeHidden { args.append("--include-hidden") }
        for root in roots {
            args.append(contentsOf: ["--root", root.path])
        }

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = args
        process.standardOutput = nil
        process.standardError = nil
        if !mapPath.isEmpty || !deltaPath.isEmpty {
            var env = ProcessInfo.processInfo.environment
            if !mapPath.isEmpty {
                env["BF_INDEX_MAP_PATH"] = mapPath
            }
            if !deltaPath.isEmpty {
                env["BF_INDEX_DELTA_PATH"] = deltaPath
            }
            process.environment = env
        }

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    @discardableResult
    public func startDaemon(roots: [URL], includeHidden: Bool, interval: Int) -> Bool {
        guard let binaryURL = locateBinary(), !roots.isEmpty else { return false }
        if let running = daemonProcess, running.isRunning {
            return true
        }

        let dbPath = metadataIndexPath()
        let mapPath = SharedIndexMap.mapURL()?.path ?? ""
        let deltaPath = SharedIndexMap.deltaURL()?.path ?? ""
        let heartbeatPath = heartbeatFilePath()
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        var args: [String] = ["--daemon", "--interval", "\(max(5, interval))", "--db", dbPath, "--depth", "-1"]
        if !mapPath.isEmpty {
            args.append(contentsOf: ["--map", mapPath])
        }
        if !deltaPath.isEmpty {
            args.append(contentsOf: ["--delta", deltaPath])
        }
        args.append(contentsOf: ["--heartbeat", heartbeatPath])
        for prefix in excluded {
            args.append(contentsOf: ["--exclude", prefix])
        }
        if includeHidden { args.append("--include-hidden") }
        for root in roots {
            args.append(contentsOf: ["--root", root.path])
        }

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = args
        process.standardOutput = nil
        process.standardError = nil
        if !mapPath.isEmpty || !deltaPath.isEmpty {
            var env = ProcessInfo.processInfo.environment
            if !mapPath.isEmpty {
                env["BF_INDEX_MAP_PATH"] = mapPath
            }
            if !deltaPath.isEmpty {
                env["BF_INDEX_DELTA_PATH"] = deltaPath
            }
            process.environment = env
        }

        do {
            try process.run()
            daemonProcess = process
            lastDaemonArgs = DaemonArgs(roots: roots, includeHidden: includeHidden, interval: interval)
            consecutiveFailures = 0
            return true
        } catch {
            consecutiveFailures += 1
            return false
        }
    }

    private func metadataIndexPath() -> String {
        let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let appDir = supportURL?.appendingPathComponent("BetterFinder", isDirectory: true)
        return appDir?.appendingPathComponent("metadata-index.sqlite").path ?? "/tmp/BetterFinder/metadata-index.sqlite"
    }

    private func locateBinary() -> URL? {
        if let env = ProcessInfo.processInfo.environment["BF_INDEXER_CPP"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }

        if let resource = Bundle.main.url(forResource: "BetterFinderIndexerCPP", withExtension: nil) {
            return resource
        }

        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let candidate = execDir.appendingPathComponent("BetterFinderIndexerCPP")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        let cwd = FileManager.default.currentDirectoryPath
        let devCandidates = [
            "\(cwd)/.build/arm64-apple-macosx/debug/BetterFinderIndexerCPP",
            "\(cwd)/.build/arm64-apple-macosx/release/BetterFinderIndexerCPP",
            "\(cwd)/.build/debug/BetterFinderIndexerCPP",
            "\(cwd)/.build/release/BetterFinderIndexerCPP"
        ]
        for path in devCandidates where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        return nil
    }

    // MARK: - Health Monitoring

    private func heartbeatFilePath() -> String {
        let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let appDir = supportURL?.appendingPathComponent("BetterFinder", isDirectory: true)
        return appDir?.appendingPathComponent("indexer.heartbeat").path ?? "/tmp/BetterFinder/indexer.heartbeat"
    }

    /// Check if daemon process is running and has updated heartbeat recently
    public func isDaemonHealthy(stalledThreshold: TimeInterval = 600) -> Bool {
        // Check process is running
        guard let process = daemonProcess, process.isRunning else {
            return false
        }

        // Check heartbeat file is recent
        let path = heartbeatFilePath()
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let modDate = attrs[.modificationDate] as? Date else {
            // No heartbeat yet - daemon may still be starting
            return process.isRunning
        }

        let age = Date().timeIntervalSince(modDate)
        return age < stalledThreshold
    }

    /// Ensure daemon is running, auto-restarting if needed
    @discardableResult
    public func ensureDaemonRunning() -> Bool {
        // If healthy, nothing to do
        if isDaemonHealthy() {
            return true
        }

        // If we have saved args, try to restart
        guard let args = lastDaemonArgs else {
            return false
        }

        // Check if we've failed too many times
        if consecutiveFailures >= maxConsecutiveFailures {
            #if DEBUG
            print("[NativeIndexer] Max consecutive failures reached, not restarting")
            #endif
            return false
        }

        #if DEBUG
        print("[NativeIndexer] Daemon unhealthy, attempting restart...")
        #endif

        stopDaemon()
        return startDaemon(roots: args.roots, includeHidden: args.includeHidden, interval: args.interval)
    }

    /// Stop the daemon process gracefully
    public func stopDaemon() {
        guard let process = daemonProcess else { return }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        daemonProcess = nil
    }

    /// Reset failure count (call after successful manual intervention)
    public func resetFailures() {
        consecutiveFailures = 0
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/PermissionsManager.swift">
import Foundation
import AppKit

class PermissionsManager {
    static let shared = PermissionsManager()
    
    private init() {}
    
    /// Check if the app has Full Disk Access
    var hasFullDiskAccess: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let probes = fullDiskAccessProbeTargets(home: home)
        let results = probes.map { probeProtectedPath($0) }
        return Self.evaluateFullDiskAccess(from: results)
    }
    
    /// Opens the System Settings > Privacy & Security > Full Disk Access pane.
    @discardableResult
    func requestFullDiskAccess() -> Bool {
        let deepLinks = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy"
        ]

        for candidate in deepLinks {
            if openURLString(candidate) {
                return true
            }
        }

        // Fallback: open System Settings app directly.
        let settingsAppCandidates = [
            "/System/Applications/System Settings.app",
            "/Applications/System Settings.app",
            "/System/Applications/System Preferences.app",
            "/Applications/System Preferences.app"
        ]

        for appPath in settingsAppCandidates {
            let appURL = URL(fileURLWithPath: appPath)
            if FileManager.default.fileExists(atPath: appURL.path), NSWorkspace.shared.open(appURL) {
                return true
            }
        }

        // Last fallback through `open` command.
        if openViaCommand(arguments: ["-b", "com.apple.systempreferences"]) {
            return true
        }

        return false
    }

    enum ProbeResult {
        case granted
        case denied
        case notFound
    }

    private func fullDiskAccessProbeTargets(home: URL) -> [URL] {
        [
            home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db"),
            home.appendingPathComponent("Library/Safari/History.db"),
            home.appendingPathComponent("Library/Messages/chat.db"),
            home.appendingPathComponent("Library/Mail")
        ]
    }

    static func evaluateFullDiskAccess(from results: [ProbeResult]) -> Bool {
        if results.contains(.denied) {
            return false
        }
        return results.contains(.granted)
    }

    private func probeProtectedPath(_ url: URL) -> ProbeResult {
        do {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            if values.isDirectory == true {
                _ = try FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: nil,
                    options: [.skipsSubdirectoryDescendants]
                )
            } else {
                let handle = try FileHandle(forReadingFrom: url)
                _ = try handle.read(upToCount: 1)
                try? handle.close()
            }
            return .granted
        } catch {
            if isNotFoundError(error) {
                return .notFound
            }
            return isPermissionError(error) ? .denied : .denied
        }
    }

    private func isNotFoundError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == ENOENT {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            if underlying.domain == NSPOSIXErrorDomain && underlying.code == ENOENT {
                return true
            }
        }
        return false
    }

    private func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == EACCES || nsError.code == EPERM) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            if underlying.domain == NSPOSIXErrorDomain && (underlying.code == EACCES || underlying.code == EPERM) {
                return true
            }
        }
        return false
    }

    private func openURLString(_ target: String) -> Bool {
        guard let url = URL(string: target) else { return false }
        if NSWorkspace.shared.open(url) {
            return true
        }
        return openViaCommand(arguments: [target])
    }

    private func openViaCommand(arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = arguments
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/RecentLocationsManager.swift">
import Foundation

/// Tracks recently visited folder locations
final class RecentLocationsManager {
    static let shared = RecentLocationsManager()
    
    private let maxRecents = 10
    private let userDefaultsKey = "RecentLocations"
    
    private(set) var recentLocations: [URL] = []
    
    private init() {
        loadRecents()
    }
    
    func recordVisit(to url: URL) {
        guard url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            return
        }
        
        // Remove if already exists, then add to front
        recentLocations.removeAll { $0.path == url.path }
        recentLocations.insert(url, at: 0)
        
        // Trim to max
        if recentLocations.count > maxRecents {
            recentLocations = Array(recentLocations.prefix(maxRecents))
        }
        
        saveRecents()
        NotificationCenter.default.post(name: .recentLocationsDidChange, object: nil)
    }
    
    func clearRecents() {
        recentLocations = []
        saveRecents()
        NotificationCenter.default.post(name: .recentLocationsDidChange, object: nil)
    }
    
    private func loadRecents() {
        guard let paths = UserDefaults.standard.stringArray(forKey: userDefaultsKey) else { return }
        recentLocations = paths.compactMap { URL(fileURLWithPath: $0) }
    }
    
    private func saveRecents() {
        let paths = recentLocations.map { $0.path }
        UserDefaults.standard.set(paths, forKey: userDefaultsKey)
    }
}

extension Notification.Name {
    static let recentLocationsDidChange = Notification.Name("recentLocationsDidChange")
}

</file>

<file path="Sources/BetterFinderCore/Managers/SecurityManager.swift">
import Foundation
import LocalAuthentication
import Security
import AppKit

class SecurityManager {
    static let shared = SecurityManager()
    
    private init() {}
    
    // MARK: - Touch ID
    
    func authenticateUser(reason: String, completion: @escaping (Bool, Error?) -> Void) {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, authError in
                DispatchQueue.main.async {
                    completion(success, authError)
                }
            }
        } else {
            // Biometrics not available
            DispatchQueue.main.async {
                completion(false, error)
            }
        }
    }
    
    // MARK: - Integration
    
    func createEncryptedFolder(at url: URL, name: String, password: String, useTouchID: Bool, completion: @escaping (Bool) -> Void) {
        let dmgPath = url.appendingPathComponent(name).appendingPathExtension("dmg").path
        
        // Command to create encrypted sparse bundle
        // Note: Using 'hdiutil' via Process
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = [
            "create",
            "-size", "100m", // Start small, expandable
            "-encryption", "AES-128",
            "-volname", name,
            "-fs", "APFS",
            "-type", "SPARSE",
            "-passphrase", password,
            dmgPath
        ]
        
        do {
            try process.run()
            process.waitUntilExit()
            
            if process.terminationStatus == 0 {
                // Success
                if useTouchID {
                    savePasswordToKeychain(account: dmgPath, password: password)
                }
                completion(true)
            } else {
                print("hdiutil failed")
                completion(false)
            }
        } catch {
            print("Process failed: \(error)")
            completion(false)
        }
    }
    
    func secureUnlock(dmgURL: URL) {
        // Check keychain
        if let password = getPasswordFromKeychain(account: dmgURL.path) {
            
            authenticateUser(reason: "Unlock Secure Folder") { success, _ in
                if success {
                    self.mountDMG(url: dmgURL, password: password)
                } else {
                    self.showError("Authentication Failed")
                }
            }
        } else {
            self.showError("No Touch ID password found for this item.")
        }
    }
    
    private func mountDMG(url: URL, password: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        
        // Pass password via stdin to avoid history logging
        let pipe = Pipe()
        process.standardInput = pipe
        process.arguments = ["attach", "-stdinpass", url.path]
        
        do {
            try process.run()
            if let data = (password + "\n").data(using: .utf8) {
                pipe.fileHandleForWriting.write(data)
                pipe.fileHandleForWriting.closeFile()
            }
            process.waitUntilExit()
            
            if process.terminationStatus == 0 {
                // Success - Open Volume?
                // For now just mount
                print("Mounted!")
                // Ideally navigate to it
            }
        } catch {
            print("Mount failed: \(error)")
        }
    }
    
    // MARK: - Keychain Helpers
    
    private func savePasswordToKeychain(account: String, password: String) {
        let data = password.data(using: .utf8)!
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecValueData as String: data
        ]
        
        SecItemDelete(query as CFDictionary) // Delete old
        SecItemAdd(query as CFDictionary, nil)
    }
    
    private func getPasswordFromKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var dataTypeRef: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &dataTypeRef)
        
        if status == errSecSuccess, let data = dataTypeRef as? Data {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }
    
    private func showError(_ message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Security Error"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/SettingsManager.swift">
import AppKit
import Combine

class SettingsManager: ObservableObject {
    static let shared = SettingsManager()
    
    @Published var showHiddenFiles: Bool {
        didSet { UserDefaults.standard.set(showHiddenFiles, forKey: "ShowHiddenFiles") }
    }
    
    @Published var calculateFolderSizes: Bool {
        didSet { UserDefaults.standard.set(calculateFolderSizes, forKey: "CalculateFolderSizes") }
    }
    
    @Published var appTheme: AppTheme {
        didSet {
            UserDefaults.standard.set(appTheme.rawValue, forKey: "AppTheme")
            applyTheme()
        }
    }

    @Published var openOnSingleClick: Bool {
        didSet { UserDefaults.standard.set(openOnSingleClick, forKey: "OpenOnSingleClick") }
    }

    @Published var useMetalList: Bool {
        didSet { UserDefaults.standard.set(useMetalList, forKey: "UseMetalList") }
    }

    @Published var useMetalShell: Bool {
        didSet { UserDefaults.standard.set(useMetalShell, forKey: "UseMetalShell") }
    }
    
    @Published var gridIconSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(gridIconSize), forKey: "GridIconSize") }
    }

    @Published var animationsEnabled: Bool {
        didSet { UserDefaults.standard.set(animationsEnabled, forKey: "AnimationsEnabled") }
    }
    
    enum AppTheme: String, CaseIterable {
        case system = "System"
        case light = "Light"
        case dark = "Dark"
    }
    
    private init() {
        self.showHiddenFiles = UserDefaults.standard.bool(forKey: "ShowHiddenFiles")
        self.calculateFolderSizes = UserDefaults.standard.bool(forKey: "CalculateFolderSizes")
        if UserDefaults.standard.object(forKey: "OpenOnSingleClick") == nil {
            self.openOnSingleClick = true
            UserDefaults.standard.set(true, forKey: "OpenOnSingleClick")
        } else {
            self.openOnSingleClick = UserDefaults.standard.bool(forKey: "OpenOnSingleClick")
        }

        if UserDefaults.standard.object(forKey: "UseMetalList") == nil {
            self.useMetalList = false
            UserDefaults.standard.set(false, forKey: "UseMetalList")
        } else {
            self.useMetalList = UserDefaults.standard.bool(forKey: "UseMetalList")
        }

        if UserDefaults.standard.object(forKey: "UseMetalShell") == nil {
            self.useMetalShell = false
            UserDefaults.standard.set(false, forKey: "UseMetalShell")
        } else {
            self.useMetalShell = UserDefaults.standard.bool(forKey: "UseMetalShell")
        }
        
        if UserDefaults.standard.object(forKey: "GridIconSize") == nil {
            self.gridIconSize = 140
            UserDefaults.standard.set(140.0, forKey: "GridIconSize")
        } else {
            self.gridIconSize = CGFloat(UserDefaults.standard.double(forKey: "GridIconSize"))
        }

        if UserDefaults.standard.object(forKey: "AnimationsEnabled") == nil {
            self.animationsEnabled = true
            UserDefaults.standard.set(true, forKey: "AnimationsEnabled")
        } else {
            self.animationsEnabled = UserDefaults.standard.bool(forKey: "AnimationsEnabled")
        }
        
        if let savedTheme = UserDefaults.standard.string(forKey: "AppTheme"),
           let theme = AppTheme(rawValue: savedTheme) {
            self.appTheme = theme
        } else {
            self.appTheme = .system
        }
    }
    
    func applyTheme() {
        let appearance: NSAppearance?
        switch appTheme {
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        case .system: appearance = nil
        }
        NSApp.appearance = appearance
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/SharedIndexMap 2.swift">
import Foundation

final class SharedIndexMap {
    static let shared = SharedIndexMap()

    struct Entry {
        let path: String
        let parent: String
        let name: String
        let isDirectory: Bool
        let isHidden: Bool
        let size: Int64
        let mtime: TimeInterval
    }

    private let queue = DispatchQueue(label: "BetterFinder.SharedIndexMap")
    private var entriesByParent: [String: [Entry]] = [:]
    private var allEntries: [Entry] = []
    private var lastSignature: (mod: TimeInterval, size: UInt64)?
    private var hasLoaded = false

    private init() {}

    func entries(in parent: String, includeHidden: Bool) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }
            guard let entries = entriesByParent[parent] else { return [] }
            var results: [FileMetadata] = []
            results.reserveCapacity(entries.count)
            for entry in entries {
                if !includeHidden && entry.isHidden { continue }
                if let metadata = MetadataHotCache.shared.metadata(
                    for: URL(fileURLWithPath: entry.path),
                    fallbackName: entry.name,
                    fallbackIsDirectory: entry.isDirectory,
                    fallbackIsHidden: entry.isHidden,
                    fallbackSize: entry.size,
                    fallbackMtime: entry.mtime,
                    fallbackType: SharedIndexMap.typeString(for: entry)
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func descendants(of parent: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }
            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []
            for entry in allEntries {
                if !entry.path.hasPrefix(prefix) { continue }
                if !includeHidden && entry.isHidden { continue }
                if let metadata = MetadataHotCache.shared.metadata(
                    for: URL(fileURLWithPath: entry.path),
                    fallbackName: entry.name,
                    fallbackIsDirectory: entry.isDirectory,
                    fallbackIsHidden: entry.isHidden,
                    fallbackSize: entry.size,
                    fallbackMtime: entry.mtime,
                    fallbackType: SharedIndexMap.typeString(for: entry)
                ) {
                    results.append(metadata)
                    if results.count >= limit { break }
                }
            }
            return results
        }
    }

    func searchDescendants(parent: String, query: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        let lowerQuery = query.lowercased()
        return queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }
            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []
            for entry in allEntries {
                if !entry.path.hasPrefix(prefix) { continue }
                if !includeHidden && entry.isHidden { continue }
                if !entry.name.lowercased().contains(lowerQuery) { continue }
                if let metadata = MetadataHotCache.shared.metadata(
                    for: URL(fileURLWithPath: entry.path),
                    fallbackName: entry.name,
                    fallbackIsDirectory: entry.isDirectory,
                    fallbackIsHidden: entry.isHidden,
                    fallbackSize: entry.size,
                    fallbackMtime: entry.mtime,
                    fallbackType: SharedIndexMap.typeString(for: entry)
                ) {
                    results.append(metadata)
                    if results.count >= limit { break }
                }
            }
            return results
        }
    }

    func forceReload() {
        queue.sync {
            lastSignature = nil
            reloadIfNeededLocked()
        }
    }

    private func reloadIfNeededLocked() {
        guard let url = SharedIndexMap.mapURL() else { return }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return }
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if let sig = lastSignature, sig.mod == mod && sig.size == size {
            return
        }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return }
        parse(data: data)
        lastSignature = (mod, size)
        hasLoaded = true
    }

    private func parse(data: Data) {
        var cursor = 0
        func readUInt32() -> UInt32? {
            guard cursor + 4 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 4)].withUnsafeBytes { $0.load(as: UInt32.self) }
            cursor += 4
            return UInt32(littleEndian: value)
        }
        func readUInt64() -> UInt64? {
            guard cursor + 8 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 8)].withUnsafeBytes { $0.load(as: UInt64.self) }
            cursor += 8
            return UInt64(littleEndian: value)
        }
        func readInt64() -> Int64? {
            guard cursor + 8 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 8)].withUnsafeBytes { $0.load(as: Int64.self) }
            cursor += 8
            return Int64(littleEndian: value)
        }
        func readDouble() -> Double? {
            guard cursor + 8 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 8)].withUnsafeBytes { $0.load(as: Double.self) }
            cursor += 8
            return value
        }
        func readBytes(_ length: Int) -> String? {
            guard cursor + length <= data.count else { return nil }
            let slice = data[cursor..<(cursor + length)]
            cursor += length
            return String(data: slice, encoding: .utf8)
        }

        // header
        guard data.count >= 16 else { return }
        let magic = String(data: data[0..<8], encoding: .utf8) ?? ""
        guard magic.hasPrefix("BFIMAP") else { return }
        cursor = 8
        _ = readUInt32() // version
        guard let count = readUInt32() else { return }

        var entries: [Entry] = []
        entries.reserveCapacity(Int(count))

        for _ in 0..<count {
            guard let pathLen = readUInt32(),
                  let parentLen = readUInt32(),
                  let nameLen = readUInt32() else { break }
            guard cursor + 8 <= data.count else { break }
            let flags = data[cursor]
            cursor += 8 // flags + padding
            guard let size = readInt64(),
                  let mtime = readDouble(),
                  let path = readBytes(Int(pathLen)),
                  let parent = readBytes(Int(parentLen)),
                  let name = readBytes(Int(nameLen)) else { break }

            let entry = Entry(
                path: path,
                parent: parent,
                name: name,
                isDirectory: (flags & 0x1) != 0,
                isHidden: (flags & 0x2) != 0,
                size: size,
                mtime: mtime
            )
            entries.append(entry)
        }

        var map: [String: [Entry]] = [:]
        for entry in entries {
            map[entry.parent, default: []].append(entry)
        }

        entriesByParent = map
        allEntries = entries
    }

    private static func typeString(for entry: Entry) -> String {
        if entry.isDirectory { return "Folder" }
        let ext = URL(fileURLWithPath: entry.path).pathExtension
        if ext.isEmpty { return "File" }
        return ext.uppercased() + " file"
    }

    static func mapURL() -> URL? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return support?.appendingPathComponent("BetterFinder/index-map.bin")
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/SharedIndexMap.swift">
import Foundation

final class SharedIndexMap {
    static let shared = SharedIndexMap()

    struct Entry {
        let path: String
        let parent: String
        let name: String
        let isDirectory: Bool
        let isHidden: Bool
        let size: Int64
        let mtime: TimeInterval
    }

    private struct ParentBlock {
        let parentHash: UInt64
        let offset: UInt64
        let count: UInt32
    }

    private typealias Signature = (mod: TimeInterval, size: UInt64)

    private let queue = DispatchQueue(label: "BetterFinder.SharedIndexMap")
    private var mappedData: Data?
    private var parentBlocks: [UInt64: ParentBlock] = [:]  // hash -> block
    private var mapVersion: UInt32 = 0
    private var entryCount: UInt32 = 0
    private var parentTableOffset: UInt64 = 0
    private var mapSignature: Signature?
    private var deltaSignature: Signature?
    private var hasLoaded = false

    // Legacy fallback for v1 format
    private var legacyEntriesByParent: [String: [Entry]]?
    private var legacyAllEntries: [Entry]?

    // Defensive limits for on-disk map files.
    // Keep these conservative to avoid runaway memory usage from corrupt files.
    private let maxMapFileSizeBytes: UInt64 = 256 * 1024 * 1024
    private let maxDeltaFileSizeBytes: UInt64 = 32 * 1024 * 1024
    private let maxEntryCountLimit: UInt32 = 5_000_000
    private let maxLegacyEntryCountLimit: UInt32 = 500_000
    private let maxParentBlockCountLimit: UInt32 = 1_000_000
    private let maxStringFieldBytes: UInt32 = 16_384

    func reset() {
        queue.sync {
            mappedData = nil
            parentBlocks.removeAll()
            mapVersion = 0
            entryCount = 0
            parentTableOffset = 0
            mapSignature = nil
            deltaSignature = nil
            hasLoaded = false
            legacyEntriesByParent = nil
            legacyAllEntries = nil
        }
    }

    private init() {}

    private func markMapUnavailableLocked(signature: Signature?) {
        mappedData = nil
        parentBlocks.removeAll()
        mapVersion = 0
        entryCount = 0
        parentTableOffset = 0
        hasLoaded = false
        legacyEntriesByParent = nil
        legacyAllEntries = nil
        mapSignature = signature
        deltaSignature = nil
    }


    // MARK: - Version Detection
    
    /// Current format version (0 = no map, 1 = legacy, 2+ = offset table)
    var currentMapVersion: UInt32 {
        queue.sync {
            reloadIfNeededLocked()
            return mapVersion
        }
    }

    /// Returns true if map is v1 or older and should be re-indexed
    func needsMigration() -> Bool {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return true }
            return mapVersion < 2
        }
    }

    func entries(in parent: String, includeHidden: Bool) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }

            // Use offset table for v2, fallback to dictionary for v1
            if mapVersion >= 2, let data = mappedData {
                return entriesFromOffsetTable(parent: parent, includeHidden: includeHidden, data: data)
            } else if let legacy = legacyEntriesByParent?[parent] {
                return legacy.filter { includeHidden || !$0.isHidden }.compactMap { entryToMetadata($0) }

            }
            return nil
        }
    }

    private func entriesFromOffsetTable(parent: String, includeHidden: Bool, data: Data) -> [FileMetadata]? {
        let hash = fnvHash(parent)
        guard let block = parentBlocks[hash] else { return nil }

        var results: [FileMetadata] = []
        results.reserveCapacity(Int(block.count))


        var cursor = Int(block.offset)
        for _ in 0..<block.count {
            guard let entry = readEntry(data: data, cursor: &cursor) else { break }
            // Verify parent matches (hash collision check)
            guard entry.parent == parent else { continue }
            if !includeHidden && entry.isHidden { continue }
            if let metadata = entryToMetadata(entry) {
                results.append(metadata)
            }
        }
        return results
    }

    private func entryToMetadata(_ entry: Entry) -> FileMetadata? {
        let ext = URL(fileURLWithPath: entry.path).pathExtension
        return MetadataHotCache.shared.cachedMetadata(
            for: URL(fileURLWithPath: entry.path),
            name: entry.name,
            extension: ext,
            isDirectory: entry.isDirectory,
            isHidden: entry.isHidden,
            size: entry.size,
            mtime: entry.mtime
        )
    }

    func descendants(of parent: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }

            // For descendants, we need to scan all entries (no optimization for prefix search in offset table)
            guard let data = mappedData else { return nil }

            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []

            // Iterate all parent blocks and filter by prefix
            for block in parentBlocks.values {
                if results.count >= limit { break }

                var cursor = Int(block.offset)
                for _ in 0..<block.count {
                    guard let entry = readEntry(data: data, cursor: &cursor) else { break }
                    if !entry.path.hasPrefix(prefix) { continue }
                    if !includeHidden && entry.isHidden { continue }
                    if let metadata = entryToMetadata(entry) {
                        results.append(metadata)
                        if results.count >= limit { break }
                    }
                }
            }
            return results
        }
    }

    func searchDescendants(parent: String, query: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        let lowerQuery = query.lowercased()
        return queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded, let data = mappedData else { return nil }

            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []

            for block in parentBlocks.values {
                if results.count >= limit { break }

                var cursor = Int(block.offset)
                for _ in 0..<block.count {
                    guard let entry = readEntry(data: data, cursor: &cursor) else { break }
                    if !entry.path.hasPrefix(prefix) { continue }
                    if !includeHidden && entry.isHidden { continue }
                    if !entry.name.lowercased().contains(lowerQuery) { continue }
                    if let metadata = entryToMetadata(entry) {
                        results.append(metadata)
                        if results.count >= limit { break }
                    }
                }
            }
            return results
        }
    }

    func forceReload() {
        queue.sync {
            mapSignature = nil
            deltaSignature = nil
            reloadIfNeededLocked()
        }
    }

    private func reloadIfNeededLocked() {
        guard let mapURL = SharedIndexMap.mapURL(),
              let mapSig = signature(for: mapURL) else {
            return
        }

        if mapSig.size > maxMapFileSizeBytes {
            markMapUnavailableLocked(signature: mapSig)
            return
        }

        if mapSignature == nil || !signaturesEqual(mapSignature!, mapSig) {
            guard let data = try? Data(contentsOf: mapURL, options: [.mappedIfSafe]) else {
                markMapUnavailableLocked(signature: mapSig)
                return
            }

            if !parseMapHeader(data: data) {
                markMapUnavailableLocked(signature: mapSig)
                return
            }

            mappedData = data
            hasLoaded = true
            mapSignature = mapSig
            deltaSignature = nil
        }

        // Delta handling only for v1 legacy format
        if mapVersion < 2 {
            guard hasLoaded,
                  let deltaURL = SharedIndexMap.deltaURL(),
                  let deltaSig = signature(for: deltaURL) else {
                return
            }

            if deltaSig.size > maxDeltaFileSizeBytes {
                deltaSignature = deltaSig
                return
            }

            if deltaSignature == nil || !signaturesEqual(deltaSignature!, deltaSig) {
                if let data = try? Data(contentsOf: deltaURL, options: [.mappedIfSafe]) {
                    applyDeltaLegacy(data: data)
                }
                deltaSignature = deltaSig
            }
        }
    }

    private func parseMapHeader(data: Data) -> Bool {
        guard data.count >= 16 else { return false }
        var cursor = 0

        guard let magic = readBytes(data: data, cursor: &cursor, count: 8),
              let magicString = String(data: magic, encoding: .utf8),
              magicString.hasPrefix("BFIMAP") else {
            return false
        }

        guard let version = readUInt32(data: data, cursor: &cursor),
              let count = readUInt32(data: data, cursor: &cursor) else {
            return false
        }

        guard count <= maxEntryCountLimit else {
            return false
        }

        mapVersion = version
        entryCount = count
        parentBlocks.removeAll()
        legacyEntriesByParent = nil
        legacyAllEntries = nil

        if version >= 2 {
            // v2 format: read parent table offset and load parent blocks
            guard let tableOffset = readUInt64(data: data, cursor: &cursor),
                  tableOffset < UInt64(data.count) else {
                return false
            }
            parentTableOffset = tableOffset
            return loadParentTable(data: data)
        } else {
            // v1 format: parse all entries into legacy dictionaries
            guard count <= maxLegacyEntryCountLimit else {
                return false
            }
            return parseFullMapLegacy(data: data, cursor: cursor)
        }
    }

    private func loadParentTable(data: Data) -> Bool {
        guard parentTableOffset < UInt64(data.count) else { return false }
        var cursor = Int(parentTableOffset)

        guard let blockCount = readUInt32(data: data, cursor: &cursor),
              blockCount <= maxParentBlockCountLimit else {
            return false
        }

        parentBlocks.removeAll(keepingCapacity: true)
        parentBlocks.reserveCapacity(Int(blockCount))
        var totalInBlocks: UInt64 = 0

        for _ in 0..<blockCount {
            guard let hash = readUInt64(data: data, cursor: &cursor),
                  let offset = readUInt64(data: data, cursor: &cursor),
                  let count = readUInt32(data: data, cursor: &cursor) else {
                return false
            }
            // Skip reserved bytes.
            guard cursor + 4 <= data.count else { return false }
            cursor += 4

            guard offset < UInt64(data.count),
                  count <= maxEntryCountLimit else {
                return false
            }

            totalInBlocks += UInt64(count)
            guard totalInBlocks <= UInt64(maxEntryCountLimit) else {
                return false
            }

            parentBlocks[hash] = ParentBlock(parentHash: hash, offset: offset, count: count)
        }

        return true
    }

    private func parseFullMapLegacy(data: Data, cursor: Int) -> Bool {
        guard entryCount <= maxLegacyEntryCountLimit else { return false }
        var c = cursor
        var entries: [Entry] = []
        entries.reserveCapacity(Int(entryCount))

        for _ in 0..<entryCount {
            guard let entry = readEntry(data: data, cursor: &c) else { return false }
            entries.append(entry)
        }

        // Build legacy indexes
        var byParent: [String: [Entry]] = [:]
        for entry in entries {
            byParent[entry.parent, default: []].append(entry)
        }
        for key in byParent.keys {
            byParent[key]?.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        legacyEntriesByParent = byParent
        legacyAllEntries = entries
        return true
    }

    private func applyDeltaLegacy(data: Data) {
        // Only for v1 format compatibility
        guard mapVersion < 2 else { return }
        // ... delta logic unchanged ...
    }

    // FNV-1a 64-bit hash (must match C++ implementation)
    private func fnvHash(_ string: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }


    private func readEntry(data: Data, cursor: inout Int) -> Entry? {
        guard let pathLen = readUInt32(data: data, cursor: &cursor),
              let parentLen = readUInt32(data: data, cursor: &cursor),
              let nameLen = readUInt32(data: data, cursor: &cursor),
              let flags = readUInt8(data: data, cursor: &cursor) else {
            return nil
        }

        guard pathLen <= maxStringFieldBytes,
              parentLen <= maxStringFieldBytes,
              nameLen <= maxStringFieldBytes else {
            return nil
        }

        // Skip padding bytes.
        cursor += 7
        guard cursor <= data.count,
              let size = readInt64(data: data, cursor: &cursor),
              let mtime = readDouble(data: data, cursor: &cursor),
              let pathData = readBytes(data: data, cursor: &cursor, count: Int(pathLen)),
              let parentData = readBytes(data: data, cursor: &cursor, count: Int(parentLen)),
              let nameData = readBytes(data: data, cursor: &cursor, count: Int(nameLen)),
              let path = String(data: pathData, encoding: .utf8),
              let parent = String(data: parentData, encoding: .utf8),
              let name = String(data: nameData, encoding: .utf8) else {
            return nil
        }

        return Entry(
            path: path,
            parent: parent,
            name: name,
            isDirectory: (flags & 0x1) != 0,
            isHidden: (flags & 0x2) != 0,
            size: size,
            mtime: mtime
        )
    }

    private func readUInt8(data: Data, cursor: inout Int) -> UInt8? {
        guard cursor + 1 <= data.count else { return nil }
        let value = data[cursor]
        cursor += 1
        return value
    }

    private func readUInt32(data: Data, cursor: inout Int) -> UInt32? {
        let length = MemoryLayout<UInt32>.size
        guard cursor + length <= data.count else { return nil }
        var value: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &value) { buffer in
            data.copyBytes(to: buffer, from: cursor..<(cursor + length))
        }
        cursor += length
        return UInt32(littleEndian: value)
    }

    private func readInt64(data: Data, cursor: inout Int) -> Int64? {
        let length = MemoryLayout<Int64>.size
        guard cursor + length <= data.count else { return nil }
        var value: Int64 = 0
        _ = withUnsafeMutableBytes(of: &value) { buffer in
            data.copyBytes(to: buffer, from: cursor..<(cursor + length))
        }
        cursor += length
        return Int64(littleEndian: value)
    }

    private func readDouble(data: Data, cursor: inout Int) -> Double? {
        guard let bits = readUInt64(data: data, cursor: &cursor) else { return nil }
        return Double(bitPattern: bits)
    }

    private func readUInt64(data: Data, cursor: inout Int) -> UInt64? {
        let length = MemoryLayout<UInt64>.size
        guard cursor + length <= data.count else { return nil }
        var value: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &value) { buffer in
            data.copyBytes(to: buffer, from: cursor..<(cursor + length))
        }
        cursor += length
        return UInt64(littleEndian: value)
    }

    private func readBytes(data: Data, cursor: inout Int, count: Int) -> Data? {
        guard count >= 0, cursor + count <= data.count else { return nil }
        let slice = data[cursor..<(cursor + count)]
        cursor += count
        return Data(slice)
    }

    private func signature(for url: URL) -> Signature? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        return (mod, size)
    }

    private func signaturesEqual(_ lhs: Signature, _ rhs: Signature) -> Bool {
        lhs.mod == rhs.mod && lhs.size == rhs.size
    }

    private static func typeString(for entry: Entry) -> String {
        if entry.isDirectory { return "Folder" }
        let ext = URL(fileURLWithPath: entry.path).pathExtension
        if ext.isEmpty { return "File" }
        return ext.uppercased() + " file"
    }

    static func mapURL() -> URL? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return support?.appendingPathComponent("BetterFinder/index-map.bin")
    }

    static func deltaURL() -> URL? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return support?.appendingPathComponent("BetterFinder/index-map.delta")
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/SpotlightSearchManager.swift">
import Foundation

final class SpotlightSearchManager: NSObject {
    static let shared = SpotlightSearchManager()
    
    private var query: NSMetadataQuery?
    private var completion: (([URL]) -> Void)?
    
    func search(query text: String, completion: @escaping ([URL]) -> Void) {
        self.completion = completion
        
        query?.stop()
        query = NSMetadataQuery()
        guard let query else {
            completion([])
            return
        }
        
        query.searchScopes = [NSMetadataQueryUserHomeScope, NSMetadataQueryLocalComputerScope]
        query.predicate = NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, text)
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidFinish(_:)),
            name: .NSMetadataQueryDidFinishGathering,
            object: query
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidFinish(_:)),
            name: .NSMetadataQueryDidUpdate,
            object: query
        )
        
        query.start()
    }
    
    @objc private func queryDidFinish(_ notification: Notification) {
        guard let query = notification.object as? NSMetadataQuery else { return }
        var results: [URL] = []
        results.reserveCapacity(query.resultCount)
        
        for item in query.results {
            if let metadataItem = item as? NSMetadataItem,
               let path = metadataItem.value(forAttribute: NSMetadataItemPathKey) as? String {
                results.append(URL(fileURLWithPath: path))
            }
        }
        
        completion?(results)
        completion = nil
        query.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: query)
    }
}

</file>

<file path="Sources/BetterFinderCore/Managers/TagsManager.swift">
import Foundation

/// Manages Finder-compatible file tags using extended attributes
public final class TagsManager {
    public static let shared = TagsManager()
    
    /// Finder tag colors (index matches Finder's color picker order)
    public enum TagColor: Int, CaseIterable {
        case none = 0
        case gray = 1
        case green = 2
        case purple = 3
        case blue = 4
        case yellow = 5
        case red = 6
        case orange = 7
        
        public var name: String {
            switch self {
            case .none: return "None"
            case .gray: return "Gray"
            case .green: return "Green"
            case .purple: return "Purple"
            case .blue: return "Blue"
            case .yellow: return "Yellow"
            case .red: return "Red"
            case .orange: return "Orange"
            }
        }
        
        public var nsColor: NSColor {
            switch self {
            case .none: return .clear
            case .gray: return NSColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1)
            case .green: return NSColor(red: 0.3, green: 0.85, blue: 0.4, alpha: 1)
            case .purple: return NSColor(red: 0.7, green: 0.4, blue: 0.9, alpha: 1)
            case .blue: return NSColor(red: 0.3, green: 0.6, blue: 1.0, alpha: 1)
            case .yellow: return NSColor(red: 1.0, green: 0.85, blue: 0.3, alpha: 1)
            case .red: return NSColor(red: 1.0, green: 0.35, blue: 0.35, alpha: 1)
            case .orange: return NSColor(red: 1.0, green: 0.6, blue: 0.2, alpha: 1)
            }
        }
    }
    
    /// A file tag with name and optional color
    public struct Tag: Hashable, Codable {
        public let name: String
        public let colorIndex: Int
        
        public init(name: String, colorIndex: Int = 0) {
            self.name = name
            self.colorIndex = colorIndex
        }
        
        public var color: TagColor {
            TagColor(rawValue: colorIndex) ?? .none
        }
    }
    
    private let xattrName = "com.apple.metadata:_kMDItemUserTags"
    
    private init() {}
    
    // MARK: - Read Tags
    
    /// Get tags for a file URL
    public func tags(for url: URL) -> [Tag] {
        guard let data = getXattr(url: url, name: xattrName) else { return [] }
        
        // Tags are stored as a plist array of strings like "TagName\n6" where 6 is color index
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let tagStrings = plist as? [String] else { return [] }
        
        return tagStrings.compactMap { parseTag($0) }
    }
    
    private func parseTag(_ string: String) -> Tag? {
        let components = string.components(separatedBy: "\n")
        guard let name = components.first, !name.isEmpty else { return nil }
        let colorIndex = components.count > 1 ? Int(components[1]) ?? 0 : 0
        return Tag(name: name, colorIndex: colorIndex)
    }
    
    // MARK: - Write Tags
    
    /// Set tags for a file URL
    public func setTags(_ tags: [Tag], for url: URL) {
        let tagStrings = tags.map { "\($0.name)\n\($0.colorIndex)" }
        
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: tagStrings,
            format: .binary,
            options: 0
        ) else { return }
        
        setXattr(url: url, name: xattrName, data: data)
    }
    
    /// Add a tag to a file
    public func addTag(_ tag: Tag, to url: URL) {
        var current = tags(for: url)
        guard !current.contains(where: { $0.name == tag.name }) else { return }
        current.append(tag)
        setTags(current, for: url)
    }
    
    /// Remove a tag from a file
    public func removeTag(_ tag: Tag, from url: URL) {
        var current = tags(for: url)
        current.removeAll { $0.name == tag.name }
        setTags(current, for: url)
    }
    
    /// Clear all tags from a file
    public func clearTags(for url: URL) {
        removeXattr(url: url, name: xattrName)
    }
    
    // MARK: - Common Tags
    
    /// Get all unique tags from a list of files
    public func allTags(in urls: [URL]) -> [Tag] {
        var seen = Set<String>()
        var result: [Tag] = []
        
        for url in urls {
            for tag in tags(for: url) {
                if !seen.contains(tag.name) {
                    seen.insert(tag.name)
                    result.append(tag)
                }
            }
        }
        
        return result.sorted { $0.name < $1.name }
    }
    
    // MARK: - Extended Attributes Helpers
    
    private func getXattr(url: URL, name: String) -> Data? {
        let path = url.path
        let length = getxattr(path, name, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        
        var data = Data(count: length)
        let result = data.withUnsafeMutableBytes { ptr in
            getxattr(path, name, ptr.baseAddress, length, 0, 0)
        }
        
        return result > 0 ? data : nil
    }
    
    private func setXattr(url: URL, name: String, data: Data) {
        let path = url.path
        _ = data.withUnsafeBytes { ptr in
            setxattr(path, name, ptr.baseAddress, data.count, 0, 0)
        }
    }
    
    private func removeXattr(url: URL, name: String) {
        removexattr(url.path, name, 0)
    }
}

import AppKit

</file>

<file path="Sources/BetterFinderCore/Managers/ThumbnailManager.swift">
import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers
import CryptoKit

final class ThumbnailManager {
    static let shared = ThumbnailManager()
    
    private let cache = NSCache<NSString, NSImage>()
    private let ioQueue = DispatchQueue(label: "BetterFinder.ThumbnailIO", qos: .utility)
    private let generator = QLThumbnailGenerator.shared
    private let fileManager = FileManager.default
    
    private init() {
        cache.countLimit = 400
    }
    
    func supportsThumbnail(for url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) ||
            type.conforms(to: .movie) ||
            type.conforms(to: .pdf)
    }
    
    func cachedThumbnail(for url: URL, size: CGSize) -> NSImage? {
        let key = cacheKey(for: url, size: size)
        if let image = cache.object(forKey: key as NSString) {
            return image
        }
        let diskURL = diskURLForKey(key)
        if let data = try? Data(contentsOf: diskURL),
           let image = NSImage(data: data) {
            cache.setObject(image, forKey: key as NSString)
            return image
        }
        return nil
    }
    
    func requestThumbnail(for url: URL, size: CGSize, completion: @escaping (NSImage?) -> Void) {
        if let cached = cachedThumbnail(for: url, size: size) {
            completion(cached)
            return
        }
        
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .all
        )
        
        generator.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let self else { return }
            guard let rep else {
                completion(nil)
                return
            }
            let image = NSImage(cgImage: rep.cgImage, size: size)
            let key = self.cacheKey(for: url, size: size)
            self.cache.setObject(image, forKey: key as NSString)
            self.persist(image: image, key: key)
            completion(image)
        }
    }
    
    func prefetchThumbnails(for urls: [URL], size: CGSize) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            for url in urls {
                if self.cachedThumbnail(for: url, size: size) != nil {
                    continue
                }
                let request = QLThumbnailGenerator.Request(
                    fileAt: url,
                    size: size,
                    scale: NSScreen.main?.backingScaleFactor ?? 2.0,
                    representationTypes: .all
                )
                self.generator.generateBestRepresentation(for: request) { [weak self] rep, _ in
                    guard let self, let rep else { return }
                    let image = NSImage(cgImage: rep.cgImage, size: size)
                    let key = self.cacheKey(for: url, size: size)
                    self.cache.setObject(image, forKey: key as NSString)
                    self.persist(image: image, key: key)
                }
            }
        }
    }
    
    // MARK: - Disk Cache
    
    private func cacheKey(for url: URL, size: CGSize) -> String {
        let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let base = "\(url.path)-\(mod)-\(Int(size.width))x\(Int(size.height))"
        let digest = SHA256.hash(data: Data(base.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
    
    private func diskURLForKey(_ key: String) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let dir = support?.appendingPathComponent("BetterFinder/Thumbnails", isDirectory: true)
        if let dir {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent("\(key).png")
        }
        return URL(fileURLWithPath: "/tmp/\(key).png")
    }
    
    private func persist(image: NSImage, key: String) {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let pngData = bitmap.representation(using: .png, properties: [:]) else { return }
        let url = diskURLForKey(key)
        try? pngData.write(to: url)
    }
}

// QLThumbnailRepresentation.cgImage is non-optional in current SDKs.

</file>

<file path="Sources/BetterFinderCore/Managers/TrashManager.swift">
import Foundation
import AppKit

/// Manages trash operations using NSWorkspace
public final class TrashManager {
    public static let shared = TrashManager()
    
    private init() {}
    
    /// Move files to Trash
    /// - Parameter urls: Files to trash
    /// - Returns: URLs of items in Trash, or nil if failed
    @discardableResult
    public func moveToTrash(_ urls: [URL]) async -> [URL]? {
        guard !urls.isEmpty else { return [] }
        
        return await withCheckedContinuation { continuation in
            var trashedURLs: [URL] = []
            var errors: [Error] = []
            
            for url in urls {
                do {
                    var resultingURL: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
                    if let trashed = resultingURL as URL? {
                        trashedURLs.append(trashed)
                    }
                } catch {
                    errors.append(error)
                    #if DEBUG
                    print("[TrashManager] Failed to trash \(url.lastPathComponent): \(error)")
                    #endif
                }
            }
            
            continuation.resume(returning: errors.isEmpty ? trashedURLs : nil)
        }
    }
    
    /// Move single file to Trash
    @discardableResult
    public func moveToTrash(_ url: URL) async -> URL? {
        let result = await moveToTrash([url])
        return result?.first
    }
    
    /// Open Trash folder in Finder
    public func openTrash() {
        let trashURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
        NSWorkspace.shared.open(trashURL)
    }
    
    /// Empty the Trash (requires user confirmation via Finder)
    public func emptyTrash() {
        // AppleScript to empty trash with confirmation
        let script = """
        tell application "Finder"
            empty trash
        end tell
        """
        
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
            #if DEBUG
            if let error = error {
                print("[TrashManager] Empty trash error: \(error)")
            }
            #endif
        }
    }
    
    /// Get Trash URL
    public var trashURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
    }
    
    /// Check if file is in Trash
    public func isInTrash(_ url: URL) -> Bool {
        url.path.contains("/.Trash/")
    }
}

</file>

<file path="Sources/BetterFinderCore/Models/FileMetadata.swift">
import Foundation
import AppKit

public struct FileMetadata: Identifiable, Hashable, Sendable {
    public let id: URL
    public let url: URL
    public let name: String
    public let size: Int64
    public let modificationDate: Date
    public let isDirectory: Bool
    public let isHidden: Bool
    public let type: String
    public var `extension`: String { url.pathExtension }
    
    // Performance: Pre-calculated values
    public let humanSize: String
    public let relativeDateString: String
    
    private static let formatterQueue = DispatchQueue(label: "FileMetadata.Formatters")
    private static let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
    
    public init(url: URL, resourceValues: URLResourceValues? = nil) throws {
        self.id = url
        self.url = url
        self.name = url.lastPathComponent
        
        let values = try resourceValues ?? url.resourceValues(forKeys: [
            .fileSizeKey,
            .contentModificationDateKey,
            .isDirectoryKey,
            .isHiddenKey,
            .contentTypeKey
        ])
        
        let size = Int64(values.fileSize ?? 0)
        let modificationDate = values.contentModificationDate ?? Date()
        let isDirectory = values.isDirectory ?? false
        let isHidden = values.isHidden ?? false
        let type = values.contentType?.localizedDescription ?? "Unknown"
        
        // Pre-calculate expensive formatting
        let humanSize = FileMetadata.formatterQueue.sync {
            FileMetadata.sizeFormatter.string(fromByteCount: size)
        }
        let relativeDateString = FileMetadata.formatterQueue.sync {
            FileMetadata.relativeFormatter.localizedString(for: modificationDate, relativeTo: Date())
        }
        
        self.size = size
        self.modificationDate = modificationDate
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.type = type
        self.humanSize = humanSize
        self.relativeDateString = relativeDateString
    }

    internal init(
        cachedURL: URL,
        name: String,
        size: Int64,
        modificationDate: Date,
        isDirectory: Bool,
        isHidden: Bool,
        type: String
    ) {
        self.id = cachedURL
        self.url = cachedURL
        self.name = name
        self.size = size
        self.modificationDate = modificationDate
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.type = type
        
        let humanSize = FileMetadata.formatterQueue.sync {
            FileMetadata.sizeFormatter.string(fromByteCount: size)
        }
        let relativeDateString = FileMetadata.formatterQueue.sync {
            FileMetadata.relativeFormatter.localizedString(for: modificationDate, relativeTo: Date())
        }
        self.humanSize = humanSize
        self.relativeDateString = relativeDateString
    }
    
    /// Tags for this file (lazily fetched from extended attributes)
    public var tags: [TagsManager.Tag] {
        TagsManager.shared.tags(for: url)
    }
}

</file>

<file path="Sources/BetterFinderCore/ViewControllers/FileListController.swift">
import AppKit
import Combine
import Metal

class FileListController: NSViewController {
    
    // MARK: - Views
    private let containerView = NSView()
    private let pathBar = ModernPathBar()
    private let filterBar = NSView()
    private let filterStack = NSStackView()
    private let filterLabel = NSTextField(labelWithString: "Filter")
    private let filterControl = NSSegmentedControl()
    private let saveSearchButton = NSButton()

    private var fileListView: (NSView & FileListViewProtocol)
    private let listContainerView = NSView()
    private let loadingOverlay = LoadingOverlay()
    private let emptyStateView = EmptyStateView()
    private let statusBarView = NSVisualEffectView()
    
    // MARK: - State
    private(set) var currentDirectory: URL
    private var allFiles: [FileMetadata] = []
    private var loadTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var loadSafetyWorkItem: DispatchWorkItem?
    private var loadGeneration: UInt64 = 0
    private var loadSafetyGeneration: UInt64 = 0
    private var selectedFile: FileMetadata?
    private var recentDirectories: [URL] = []
    private var directoryWatcher: DispatchSourceFileSystemObject?
    private var directoryFD: CInt = -1
    private var reloadWorkItem: DispatchWorkItem?
    private var pendingWatchURL: URL?
    private var watchingSuppressedForIndexing = false
    private var lastReloadAt = Date.distantPast
    private var currentSearchQuery: String = ""
    private var flattenedMode: Bool = false
    private var filterBarHeight: NSLayoutConstraint?
    private var flattenedFilter: FlattenedFilter = .all
    private var displayMode: FileListDisplayMode = .list
    private var pendingLayoutRefresh = false
    
    private var cancellables = Set<AnyCancellable>()
    private var permissionStatusLabel: NSTextField?
    private var permissionActionButton: NSButton?
    private var permissionRefreshButton: NSButton?
    private var indexingStatusLabel: NSTextField?
    private var indexingProgressIndicator: NSProgressIndicator?
    private var indexingPercentLabel: NSTextField?
    private var indexingActionButton: NSButton?
    private var hasFullDiskAccess = false
    
    // MARK: - Settings
    private var sortOption: SortOption = .name
    private var showHidden: Bool = false
    private let liveDirectoryWatchingEnabled: Bool = {
        let env = ProcessInfo.processInfo.environment["BF_ENABLE_LIVE_RELOAD"] ?? ""
        return env == "1" || env.lowercased() == "true"
    }()

    private enum FlattenedFilter: Int {
        case all = 0
        case folders
        case files
        case media
        case docs
        case code
    }
    
    weak var delegate: FileListControllerDelegate?
    var onDirectoryChanged: ((URL) -> Void)?
    
    // MARK: - Init
    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.currentDirectory = directory
        
        // Initial View Setup
        self.fileListView = FileListController.makeDefaultListView()
        
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    deinit {
        loadSafetyWorkItem?.cancel()
        stopWatchingDirectory()
    }
    
    // MARK: - Lifecycle
    override func loadView() {
        view = containerView
        view.wantsLayer = true
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        print("[FileListController] viewDidLoad called")
        DebugLogger.shared.log("FileListController: viewDidLoad")
        setupViews()
        setupStatusBar()
        setupBindings()
        
        // Defer directory loading to next run loop to avoid blocking contentViewController assignment
        print("[FileListController] Deferring loadDirectory to next run loop")
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            print("[FileListController] Now loading directory: \(self.currentDirectory.path)")
            self.loadDirectory(self.currentDirectory)
        }
    }
    
    private func setupViews() {
        // Path bar
        pathBar.translatesAutoresizingMaskIntoConstraints = false
        pathBar.delegate = self
        containerView.addSubview(pathBar)

        // Filter bar (flattened mode only)
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.wantsLayer = true
        filterBar.layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
        containerView.addSubview(filterBar)

        filterStack.orientation = .horizontal
        filterStack.alignment = .centerY
        filterStack.spacing = DesignSystem.Spacing.sm
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterBar.addSubview(filterStack)

        filterLabel.font = DesignSystem.Typography.labelSmall.nsFont
        filterLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        filterStack.addArrangedSubview(filterLabel)

        filterControl.segmentCount = 6
        filterControl.setLabel("All", forSegment: 0)
        filterControl.setLabel("Folders", forSegment: 1)
        filterControl.setLabel("Files", forSegment: 2)
        filterControl.setLabel("Media", forSegment: 3)
        filterControl.setLabel("Docs", forSegment: 4)
        filterControl.setLabel("Code", forSegment: 5)
        filterControl.selectedSegment = 0
        filterControl.trackingMode = .selectOne
        filterControl.target = self
        filterControl.action = #selector(filterChanged(_:))
        filterStack.addArrangedSubview(filterControl)

        saveSearchButton.isBordered = false
        saveSearchButton.image = NSImage(systemSymbolName: "bookmark", accessibilityDescription: "Save Search")
        saveSearchButton.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        saveSearchButton.target = self
        saveSearchButton.action = #selector(saveSearchTapped)
        saveSearchButton.toolTip = "Save Flattened Search"
        saveSearchButton.isHidden = true
        filterStack.addArrangedSubview(saveSearchButton)
        
        // File list container
        listContainerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(listContainerView)
        
        statusBarView.translatesAutoresizingMaskIntoConstraints = false
        statusBarView.material = .headerView
        statusBarView.blendingMode = .withinWindow
        statusBarView.state = .active
        statusBarView.wantsLayer = true
        statusBarView.layer?.borderWidth = 1
        statusBarView.layer?.borderColor = DesignSystem.Colors.separator.nsColor.cgColor
        containerView.addSubview(statusBarView)
        
        // Add current list view
        addCurrentListView()
        
        // Loading overlay
        loadingOverlay.translatesAutoresizingMaskIntoConstraints = false
        loadingOverlay.isHidden = true
        containerView.addSubview(loadingOverlay)
        
        // Empty state
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        containerView.addSubview(emptyStateView)
        
        let safeTop = containerView.safeAreaLayoutGuide.topAnchor
        filterBarHeight = filterBar.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            pathBar.topAnchor.constraint(equalTo: safeTop),
            pathBar.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            pathBar.heightAnchor.constraint(equalToConstant: 40),
            
            filterBar.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            filterBar.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            filterBarHeight!,
            
            filterStack.leadingAnchor.constraint(equalTo: filterBar.leadingAnchor, constant: DesignSystem.Spacing.md),
            filterStack.trailingAnchor.constraint(lessThanOrEqualTo: filterBar.trailingAnchor, constant: -DesignSystem.Spacing.md),
            filterStack.centerYAnchor.constraint(equalTo: filterBar.centerYAnchor),
        
            listContainerView.topAnchor.constraint(equalTo: filterBar.bottomAnchor),
            listContainerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            listContainerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            listContainerView.bottomAnchor.constraint(equalTo: statusBarView.topAnchor),

            statusBarView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            statusBarView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            statusBarView.bottomAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.bottomAnchor),
            statusBarView.heightAnchor.constraint(equalToConstant: 38),

            loadingOverlay.topAnchor.constraint(equalTo: listContainerView.topAnchor),
            loadingOverlay.leadingAnchor.constraint(equalTo: listContainerView.leadingAnchor),
            loadingOverlay.trailingAnchor.constraint(equalTo: listContainerView.trailingAnchor),
            loadingOverlay.bottomAnchor.constraint(equalTo: listContainerView.bottomAnchor),

            emptyStateView.centerXAnchor.constraint(equalTo: listContainerView.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: listContainerView.centerYAnchor),
            emptyStateView.widthAnchor.constraint(lessThanOrEqualTo: listContainerView.widthAnchor, constant: -80),
            emptyStateView.heightAnchor.constraint(equalToConstant: 200)
        ])
    }
    
    private func setupBindings() {
        // Observe settings changes
        SettingsManager.shared.$showHiddenFiles
            .sink { [weak self] show in
                self?.showHidden = show
                if let dir = self?.currentDirectory {
                    self?.loadDirectory(dir)
                }
            }
            .store(in: &cancellables)

        IndexingManager.shared.isIndexingSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isIndexing in
                guard let self else { return }
                if isIndexing {
                    self.watchingSuppressedForIndexing = true
                    self.stopWatchingDirectory()
                } else if self.watchingSuppressedForIndexing, let url = self.pendingWatchURL {
                    self.watchingSuppressedForIndexing = false
                    self.startWatchingDirectory(url)
                }
                self.indexingActionButton?.title = isIndexing ? "Indexing..." : "Start Indexing"
                self.indexingActionButton?.isEnabled = !isIndexing
                if !isIndexing,
                   self.indexingStatusLabel?.stringValue.isEmpty ?? true {
                    self.indexingStatusLabel?.stringValue = "Indexing idle"
                }
            }
            .store(in: &cancellables)

        IndexingManager.shared.progressSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snapshot in
                guard let self else { return }
                let fraction = min(max(snapshot.fractionCompleted, 0), 1)
                
                if fraction == 0 {
                    self.indexingProgressIndicator?.isIndeterminate = true
                    self.indexingProgressIndicator?.startAnimation(nil)
                } else {
                    self.indexingProgressIndicator?.isIndeterminate = false
                    self.indexingProgressIndicator?.stopAnimation(nil)
                    self.indexingProgressIndicator?.doubleValue = fraction
                }
                
                self.indexingPercentLabel?.stringValue = "\(Int((fraction * 100).rounded()))%"
                if snapshot.estimatedTotalDirectories > 0 {
                    self.indexingProgressIndicator?.toolTip = "Indexed \(snapshot.completedDirectories) of ~\(snapshot.estimatedTotalDirectories) folders"
                } else {
                    self.indexingProgressIndicator?.toolTip = nil
                }
            }
            .store(in: &cancellables)

        IndexingManager.shared.statusSubject
            .receive(on: DispatchQueue.main)
            .throttle(for: .milliseconds(150), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] status in
                self?.indexingStatusLabel?.stringValue = status
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshPermissionStatus()
            }
            .store(in: &cancellables)

        refreshPermissionStatus()
    }
    
    // MARK: - Loading
    func loadDirectory(_ url: URL, animated: Bool = true) {
        // Cancel previous load
        loadTask?.cancel()
        cancelLoadSafetyTimeout()
        loadGeneration &+= 1
        let generation = loadGeneration
        
        currentDirectory = url
        onDirectoryChanged?(url)
        updateRecents(with: url)
        startWatchingDirectory(url)
        pathBar.setURL(url)
        pathBar.setFlattenedEnabled(flattenedMode)
        updateFilterBarVisibility()
        allFiles.removeAll()
        emptyStateView.isHidden = true
        emptyStateView.configure(title: "No Files", subtitle: "This folder is empty", iconSystemName: "folder")
        fileListView.resetFiles()
        fileListView.setFlattened(flattenedMode, baseDirectory: url)
        loadingOverlay.hide()
        
        // Show loading
        if animated {
            loadingOverlay.show()
            scheduleLoadSafetyTimeout(for: url, generation: generation)
        }
        
        loadTask = Task {
            var accumulated: [FileMetadata] = []
            
            do {
                let stream: AsyncThrowingStream<[FileMetadata], Error>
                if flattenedMode {
                    stream = await AsyncFileManager.shared.flattenedContents(
                        at: url,
                        sort: sortOption,
                        showHidden: showHidden
                    )
                } else {
                    stream = await AsyncFileManager.shared.contentsOfDirectory(
                        at: url,
                        sort: sortOption,
                        showHidden: showHidden
                    )
                }
                
                for try await batch in stream {
                    guard !Task.isCancelled else { return }
                    guard self.isCurrentLoad(generation, url: url) else { return }
                    
                    accumulated.append(contentsOf: batch)
                    
                    await MainActor.run {
                        guard self.isCurrentLoad(generation, url: url) else { return }
                        self.allFiles.append(contentsOf: batch)
                        self.emptyStateView.isHidden = true
                        if self.currentSearchQuery.isEmpty {
                            self.fileListView.appendFiles(batch)
                        }
                        
                        // Hide loading after first batch
                        if animated && !self.loadingOverlay.isHidden {
                            self.loadingOverlay.hide()
                        }
                        self.cancelLoadSafetyTimeout(for: generation)
                    }
                }
                
                await MainActor.run {
                    guard self.isCurrentLoad(generation, url: url) else { return }
                    self.allFiles = accumulated
                    if self.flattenedMode {
                        self.applyFlattenedFilter()
                    } else if self.currentSearchQuery.isEmpty {
                        self.emptyStateView.configure(title: "No Files", subtitle: "This folder is empty", iconSystemName: "folder")
                        self.emptyStateView.isHidden = !accumulated.isEmpty
                    } else {
                        self.search(query: self.currentSearchQuery)
                    }
                    self.loadingOverlay.hide()
                    self.cancelLoadSafetyTimeout(for: generation)
                }
                guard self.isCurrentLoad(generation, url: url) else { return }
                self.prefetchForInstantFeel(files: accumulated)
                
            } catch {
                await MainActor.run {
                    guard self.isCurrentLoad(generation, url: url) else { return }
                    self.loadingOverlay.hide()
                    self.cancelLoadSafetyTimeout(for: generation)
                    self.emptyStateView.configure(
                        title: "Unable to Open Folder",
                        subtitle: error.localizedDescription,
                        iconSystemName: "exclamationmark.triangle"
                    )
                    self.emptyStateView.isHidden = false
                    self.showError(error)
                }
            }
        }
    }
    
    // MARK: - Search
    func search(query: String) {
        searchTask?.cancel()
        currentSearchQuery = query
        
        guard !query.isEmpty else {
            if flattenedMode {
                applyFlattenedFilter()
            } else {
                fileListView.setFiles(allFiles)
            }
            return
        }

        if flattenedMode {
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.applyFlattenedFilter()
                }
            }
        } else {
            searchTask = Task {
                do {
                    try await Task.sleep(nanoseconds: 150_000_000)
                    guard !Task.isCancelled else { return }
                    
                    // Use fuzzy search for better matching
                    let results = try await AsyncFileManager.shared.fuzzySearch(
                        in: currentDirectory,
                        query: query
                    )
                    
                    guard !Task.isCancelled else { return }
                    
                    await MainActor.run {
                        self.fileListView.setFiles(results)
                    }
                } catch {
                    print("Search error: \(error)")
                }
            }
        }
    }
    
    // MARK: - Actions
    func goUp() {
        let parent = currentDirectory.deletingLastPathComponent()
        loadDirectory(parent)
    }
    
    func reloadCurrentDirectory() {
        loadDirectory(currentDirectory)
    }
    
    func triggerLayoutRefresh() {
        guard !pendingLayoutRefresh else { return }
        pendingLayoutRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLayoutRefresh = false
            self.fileListView.needsLayout = true
            self.fileListView.needsDisplay = true
        }
    }
    
    private func addCurrentListView() {
        fileListView.translatesAutoresizingMaskIntoConstraints = false
        fileListView.delegate = self
        listContainerView.addSubview(fileListView)
        fileListView.setDisplayMode(displayMode)
        
        NSLayoutConstraint.activate([
            fileListView.topAnchor.constraint(equalTo: listContainerView.topAnchor),
            fileListView.leadingAnchor.constraint(equalTo: listContainerView.leadingAnchor),
            fileListView.trailingAnchor.constraint(equalTo: listContainerView.trailingAnchor),
            fileListView.bottomAnchor.constraint(equalTo: listContainerView.bottomAnchor)
        ])
    }
    
    func updateViewMode(_ mode: FileListDisplayMode) {
        guard mode != displayMode else { return }
        
        // Remove current view
        fileListView.removeFromSuperview()
        
        // Create new view based on mode
        switch mode {
        case .list:
            fileListView = FileListController.makeDefaultListView()
        case .grid:
            let gridView = ModernFileListView()
            fileListView = gridView
        case .columns:
            fileListView = ColumnViewFileListView()
        }
        
        displayMode = mode
        addCurrentListView()
        
        // Restore state
        fileListView.setFiles(allFiles)
        if flattenedMode {
            fileListView.setFlattened(true, baseDirectory: currentDirectory)
        }
    }

    // MARK: - API
    func currentDirectoryURL() -> URL {
        currentDirectory
    }

    func currentSelection() -> FileMetadata? {
        selectedFile
    }

    func currentSelections() -> [FileMetadata] {
        fileListView.selectedFiles()
    }

    func currentDisplayMode() -> FileListDisplayMode {
        displayMode
    }

    func recentDirectories(limit: Int = 6) -> [URL] {
        Array(recentDirectories.prefix(limit))
    }
    
    func setSort(_ option: SortOption) {
        sortOption = option
        loadDirectory(currentDirectory)
    }

    func setFlattenedMode(_ enabled: Bool) {
        guard flattenedMode != enabled else { return }
        flattenedMode = enabled
        pathBar.setFlattenedEnabled(enabled)
        updateFilterBarVisibility()
        loadDirectory(currentDirectory)
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        updateViewMode(mode)
    }

    // MARK: - Flattened Filters
    private func updateFilterBarVisibility() {
        let visible = flattenedMode
        filterBar.isHidden = !visible
        filterBarHeight?.constant = visible ? 30 : 0
        filterControl.selectedSegment = flattenedFilter.rawValue
        updateSaveSearchVisibility()
    }

    @objc private func filterChanged(_ sender: NSSegmentedControl) {
        flattenedFilter = FlattenedFilter(rawValue: sender.selectedSegment) ?? .all
        applyFlattenedFilter()
    }

    @objc private func saveSearchTapped() {
        let query = currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        delegate?.fileListController(self, saveFlattenedSearch: query, root: currentDirectory)
    }

    private func applyFlattenedFilter() {
        guard flattenedMode else { return }
        var filtered = allFiles
        
        switch flattenedFilter {
        case .all:
            break
        case .folders:
            filtered = filtered.filter { $0.isDirectory }
        case .files:
            filtered = filtered.filter { !$0.isDirectory }
        case .media:
            filtered = filtered.filter { !$0.isDirectory && Self.mediaExtensions.contains($0.url.pathExtension.lowercased()) }
        case .docs:
            filtered = filtered.filter { !$0.isDirectory && Self.docExtensions.contains($0.url.pathExtension.lowercased()) }
        case .code:
            filtered = filtered.filter { !$0.isDirectory && Self.codeExtensions.contains($0.url.pathExtension.lowercased()) }
        }
        
        let query = currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            let lower = query.lowercased()
            filtered = filtered.filter { $0.name.lowercased().contains(lower) }
        }
        
        fileListView.setFiles(filtered)
        emptyStateView.isHidden = !filtered.isEmpty
        updateSaveSearchVisibility()
    }

    private func updateSaveSearchVisibility() {
        let visible = flattenedMode && !currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        saveSearchButton.isHidden = !visible
        saveSearchButton.contentTintColor = visible ? DesignSystem.Colors.primary.nsColor : DesignSystem.Colors.textSecondary.nsColor
    }

    private func prefetchForInstantFeel(files: [FileMetadata]) {
        // Stability mode: avoid opportunistic background warm-indexing from navigation.
        // Manual indexing via the status bar remains available.
        let candidates = files.filter { !$0.isDirectory && ThumbnailManager.shared.supportsThumbnail(for: $0.url) }
        if !candidates.isEmpty {
            let urls = candidates.prefix(40).map { $0.url }
            ThumbnailManager.shared.prefetchThumbnails(for: urls, size: CGSize(width: 320, height: 320))
        }
    }

    private func prefetchAdjacentDirectories() {
        // No-op in stability mode; avoid background warm-indexing churn while navigating.
    }
    
    private func showError(_ error: Error) {
        indexingStatusLabel?.stringValue = "Folder load error"
        DebugLogger.shared.log("FileListController: load error - \(error.localizedDescription)")
    }

    private static func makeDefaultListView() -> (NSView & FileListViewProtocol) {
        let env = ProcessInfo.processInfo.environment["BF_ENABLE_METAL_LIST"] ?? ""
        let metalOptIn = env == "1" || env.lowercased() == "true"
        let shouldUseMetal = metalOptIn && SettingsManager.shared.useMetalList && MTLCreateSystemDefaultDevice() != nil
        if shouldUseMetal {
            DebugLogger.shared.log("FileListController: Using MetalFileListView")
            return MetalFileListView(frame: .zero)
        }
        if SettingsManager.shared.useMetalList && !metalOptIn {
            DebugLogger.shared.log("FileListController: Metal list requested but disabled in safe mode (set BF_ENABLE_METAL_LIST=1 to opt in)")
        }
        DebugLogger.shared.log("FileListController: Falling back to ModernFileListView")
        return ModernFileListView(frame: .zero)
    }
}

// MARK: - ModernFileListDelegate
extension FileListController: ModernFileListDelegate {
    func fileListDidChangeSelection(_ fileList: FileListViewProtocol) {
        selectedFile = fileList.selectedFile()
        prefetchAdjacentDirectories()
    }
    
    func fileList(_ fileList: FileListViewProtocol, didDoubleClickFile file: FileMetadata) {
        if file.isDirectory {
            loadDirectory(file.url)
        } else {
            NSWorkspace.shared.open(file.url)
        }
    }
    
    func fileList(_ fileList: FileListViewProtocol, didTriggerPreview file: FileMetadata) {
        delegate?.fileListController(self, didTriggerPreview: file)
    }

    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol) {
        guard let file = fileList.selectedFile() else { return }
        if file.isDirectory {
            loadDirectory(file.url)
        } else {
            NSWorkspace.shared.open(file.url)
        }
    }

    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol) {
        goUp()
    }
    
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
    
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(file.url.path, forType: .string)
    }
    
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata) {
        delegate?.fileListController(self, openInSecondaryPane: file)
    }

    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata) {
        delegate?.fileListController(self, searchInFolder: file)
    }

    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata) {
        delegate?.fileListController(self, pinFavorite: file)
    }
    
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata) {
        delegate?.fileListController(self, pinFlattenedRoot: file)
    }
    
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata) {
        delegate?.fileListController(self, didRequestGetInfo: file)
    }
    
    // MARK: - Drag & Drop Support
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation {
        // Only allow moving for now to keep it safe
        return .move
    }
    
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool {
        guard let items = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else { return false }
        
        let fileManager = FileManager.default
        var success = true
        var count = 0
        
        for srcURL in items {
            let destURL = currentDirectory.appendingPathComponent(srcURL.lastPathComponent)
            
            // Skip if same location
            if srcURL.deletingLastPathComponent() == currentDirectory { continue }
            
            do {
                try fileManager.moveItem(at: srcURL, to: destURL)
                count += 1
            } catch {
                print("Failed to move \(srcURL.lastPathComponent): \(error)")
                success = false
            }
        }
        
        if count > 0 {
            // Refresh directory to show new files
            loadDirectory(currentDirectory)
        }
        
        return success
    }
}

// MARK: - Path Bar Delegate
extension FileListController: ModernPathBarDelegate {
    func pathBar(_ pathBar: ModernPathBar, didSelectURL url: URL) {
        loadDirectory(url)
    }
    
    func pathBarDidToggleFlattened(_ pathBar: ModernPathBar, enabled: Bool) {
        delegate?.fileListController(self, didToggleFlattened: enabled)
    }
}

// MARK: - Delegate Protocol
protocol FileListControllerDelegate: AnyObject {
    func fileListController(_ controller: FileListController, didTriggerPreview file: FileMetadata)
    func fileListController(_ controller: FileListController, openInSecondaryPane file: FileMetadata)
    func fileListController(_ controller: FileListController, searchInFolder file: FileMetadata)
    func fileListController(_ controller: FileListController, pinFavorite file: FileMetadata)
    func fileListController(_ controller: FileListController, pinFlattenedRoot file: FileMetadata)
    func fileListController(_ controller: FileListController, didToggleFlattened enabled: Bool)
    func fileListController(_ controller: FileListController, saveFlattenedSearch query: String, root: URL)
    func fileListController(_ controller: FileListController, didRequestGetInfo file: FileMetadata)
}

extension FileListControllerDelegate {
    func fileListController(_ controller: FileListController, openInSecondaryPane file: FileMetadata) {}
    func fileListController(_ controller: FileListController, searchInFolder file: FileMetadata) {}
    func fileListController(_ controller: FileListController, pinFavorite file: FileMetadata) {}
    func fileListController(_ controller: FileListController, pinFlattenedRoot file: FileMetadata) {}
    func fileListController(_ controller: FileListController, didToggleFlattened enabled: Bool) {}
    func fileListController(_ controller: FileListController, saveFlattenedSearch query: String, root: URL) {}
    func fileListController(_ controller: FileListController, didRequestGetInfo file: FileMetadata) {}
}

// MARK: - Recents
private extension FileListController {
    static let mediaExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "bmp", "svg",
        "mp4", "mov", "m4v", "avi", "mkv", "webm",
        "mp3", "wav", "m4a", "flac", "aac", "ogg"
    ]
    
    static let docExtensions: Set<String> = [
        "pdf", "txt", "rtf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "md", "csv"
    ]
    
    static let codeExtensions: Set<String> = [
        "swift", "js", "ts", "tsx", "jsx", "py", "go", "rb", "rs", "c", "cpp", "h", "hpp",
        "m", "mm", "java", "kt", "cs", "php", "html", "css", "json", "yaml", "yml", "toml",
        "sh", "zsh", "bash", "sql", "lua", "pl"
    ]
    
    func updateRecents(with url: URL) {
        recentDirectories.removeAll { $0.path == url.path }
        recentDirectories.insert(url, at: 0)
        if recentDirectories.count > 20 {
            recentDirectories = Array(recentDirectories.prefix(20))
        }
        // Also update global recents manager
        RecentLocationsManager.shared.recordVisit(to: url)
    }
    
    func startWatchingDirectory(_ url: URL) {
        pendingWatchURL = url
        guard liveDirectoryWatchingEnabled else {
            stopWatchingDirectory()
            return
        }
        if IndexingManager.shared.isIndexingSubject.value {
            watchingSuppressedForIndexing = true
            return
        }
        stopWatchingDirectory()
        directoryFD = open(url.path, O_EVTONLY)
        guard directoryFD >= 0 else { return }
        
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: directoryFD,
            eventMask: [.write, .delete, .rename],
            queue: DispatchQueue.global(qos: .utility)
        )
        
        source.setEventHandler { [weak self] in
            self?.scheduleReload()
        }
        
        source.setCancelHandler { [weak self] in
            if let fd = self?.directoryFD, fd >= 0 {
                close(fd)
            }
            self?.directoryFD = -1
        }
        
        directoryWatcher = source
        source.resume()
    }
    
    func stopWatchingDirectory() {
        directoryWatcher?.cancel()
        directoryWatcher = nil
        reloadWorkItem?.cancel()
        reloadWorkItem = nil
    }
    
    func scheduleReload() {
        guard liveDirectoryWatchingEnabled else { return }
        if IndexingManager.shared.isIndexingSubject.value { return }
        let now = Date()
        if now.timeIntervalSince(lastReloadAt) < 1.0 { return }
        reloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if IndexingManager.shared.isIndexingSubject.value { return }
                self.lastReloadAt = Date()
                self.reloadCurrentDirectory()
            }
        }
        reloadWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    // MARK: - Status Bar UI
    private func setupStatusBar() {
        let contentStack = NSStackView()
        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        statusBarView.addSubview(contentStack)

        let permissionLabel = NSTextField(labelWithString: "Full Disk Access: checking...")
        permissionLabel.font = DesignSystem.Typography.labelSmall.nsFont
        permissionLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        self.permissionStatusLabel = permissionLabel
        contentStack.addArrangedSubview(permissionLabel)

        let refreshButton = NSButton(title: "Re-check", target: self, action: #selector(refreshPermissionsTapped))
        refreshButton.bezelStyle = .inline
        refreshButton.controlSize = .small
        self.permissionRefreshButton = refreshButton
        contentStack.addArrangedSubview(refreshButton)

        let permissionButton = NSButton(title: "Open Settings", target: self, action: #selector(openPermissionSettingsTapped))
        permissionButton.bezelStyle = .rounded
        permissionButton.controlSize = .small
        self.permissionActionButton = permissionButton
        contentStack.addArrangedSubview(permissionButton)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(spacer)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        contentStack.setHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let indexingLabel = NSTextField(labelWithString: "Indexing idle")
        indexingLabel.font = DesignSystem.Typography.labelSmall.nsFont
        indexingLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        indexingLabel.alignment = .right
        self.indexingStatusLabel = indexingLabel
        contentStack.addArrangedSubview(indexingLabel)

        let progressIndicator = NSProgressIndicator()
        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.doubleValue = 0
        progressIndicator.controlSize = .small
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator.widthAnchor.constraint(equalToConstant: 180).isActive = true
        self.indexingProgressIndicator = progressIndicator
        contentStack.addArrangedSubview(progressIndicator)

        let percentLabel = NSTextField(labelWithString: "0%")
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        percentLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        percentLabel.alignment = .right
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        percentLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        self.indexingPercentLabel = percentLabel
        contentStack.addArrangedSubview(percentLabel)

        let indexingButton = NSButton(title: "Start Indexing", target: self, action: #selector(startIndexingTapped))
        indexingButton.bezelStyle = .rounded
        indexingButton.controlSize = .small
        self.indexingActionButton = indexingButton
        contentStack.addArrangedSubview(indexingButton)

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: statusBarView.leadingAnchor, constant: 10),
            contentStack.trailingAnchor.constraint(equalTo: statusBarView.trailingAnchor, constant: -10),
            contentStack.topAnchor.constraint(equalTo: statusBarView.topAnchor, constant: 6),
            contentStack.bottomAnchor.constraint(equalTo: statusBarView.bottomAnchor, constant: -6)
        ])
    }

    @objc private func refreshPermissionsTapped() {
        refreshPermissionStatus()
    }

    @objc private func openPermissionSettingsTapped() {
        if PermissionsManager.shared.requestFullDiskAccess() {
            permissionStatusLabel?.stringValue = "System Settings opened. Grant access, then click Re-check."
            permissionStatusLabel?.textColor = DesignSystem.Colors.textSecondary.nsColor
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                self?.refreshPermissionStatus()
            }
        } else {
            permissionStatusLabel?.stringValue = "Unable to open System Settings"
            permissionStatusLabel?.textColor = NSColor.systemRed
        }
    }

    @objc private func startIndexingTapped() {
        guard !IndexingManager.shared.isIndexingSubject.value else { return }
        let hasAccess = PermissionsManager.shared.hasFullDiskAccess
        hasFullDiskAccess = hasAccess
        guard hasAccess else {
            indexingStatusLabel?.stringValue = "Indexing paused: Full Disk Access required"
            permissionStatusLabel?.stringValue = "Full Disk Access: missing (limited mode)"
            permissionStatusLabel?.textColor = NSColor.systemOrange
            return
        }
        let config = IndexingPaths.current(defaults: .standard)
        let roots = config.roots.isEmpty ? [currentDirectory] : config.roots
        guard !roots.isEmpty else {
            indexingStatusLabel?.stringValue = "No index roots configured"
            return
        }
        indexingStatusLabel?.stringValue = "Indexing requested..."
        IndexingManager.shared.statusSubject.send("Indexing requested...")
        indexingProgressIndicator?.doubleValue = 0
        indexingPercentLabel?.stringValue = "0%"
        indexingActionButton?.isEnabled = false
        IndexingManager.shared.startGlobalIndexing(roots: roots, includeHidden: false)
    }

    private func refreshPermissionStatus() {
        permissionStatusLabel?.stringValue = "Full Disk Access: checking..."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let hasAccess = PermissionsManager.shared.hasFullDiskAccess
            DispatchQueue.main.async {
                self.hasFullDiskAccess = hasAccess
                if hasAccess {
                    self.permissionStatusLabel?.stringValue = "Full Disk Access: granted"
                    self.permissionStatusLabel?.textColor = NSColor.systemGreen
                } else {
                    self.permissionStatusLabel?.stringValue = "Full Disk Access: missing (limited mode)"
                    self.permissionStatusLabel?.textColor = NSColor.systemOrange
                }
            }
        }
    }

    private func scheduleLoadSafetyTimeout(for url: URL, generation: UInt64) {
        cancelLoadSafetyTimeout()
        loadSafetyGeneration = generation
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.loadSafetyGeneration == generation else { return }
            guard self.currentDirectory.path == url.path else { return }
            guard !self.loadingOverlay.isHidden else { return }

            self.loadingOverlay.hide()
            guard self.allFiles.isEmpty else { return }

            let folderName = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            self.emptyStateView.configure(
                title: "Loading Is Taking Longer Than Expected",
                subtitle: "Scanning \(folderName). Files will appear as soon as they are discovered.",
                iconSystemName: "hourglass"
            )
            self.emptyStateView.isHidden = false
        }
        loadSafetyWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: workItem)
    }

    private func cancelLoadSafetyTimeout(for generation: UInt64? = nil) {
        if let generation = generation, generation != loadSafetyGeneration {
            return
        }
        loadSafetyWorkItem?.cancel()
        loadSafetyWorkItem = nil
    }

    private func isCurrentLoad(_ generation: UInt64, url: URL) -> Bool {
        loadGeneration == generation && currentDirectory.path == url.path
    }
}

</file>

<file path="Sources/BetterFinderCore/ViewControllers/InspectorController.swift">
import AppKit
import Quartz

class InspectorController: NSViewController {
    
    private let containerView = NSView()
    private let previewView = QLPreviewView()
    private let infoStack = NSStackView()
    
    private var currentFile: FileMetadata?
    
    override func loadView() {
        view = containerView
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
    }
    
    private func setupViews() {
        // Preview
        previewView.translatesAutoresizingMaskIntoConstraints = false
        previewView.autostarts = true
        containerView.addSubview(previewView)
        
        // Info stack
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = DesignSystem.Spacing.md
        infoStack.edgeInsets = NSEdgeInsets(
            top: DesignSystem.Spacing.md,
            left: DesignSystem.Spacing.md,
            bottom: DesignSystem.Spacing.md,
            right: DesignSystem.Spacing.md
        )
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(infoStack)
        
        NSLayoutConstraint.activate([
            previewView.topAnchor.constraint(equalTo: containerView.topAnchor),
            previewView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            previewView.heightAnchor.constraint(equalTo: containerView.heightAnchor, multiplier: 0.5),
            
            infoStack.topAnchor.constraint(equalTo: previewView.bottomAnchor),
            infoStack.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            infoStack.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        ])
    }
    
    func preview(file: FileMetadata) {
        currentFile = file
        
        // Update preview
        previewView.previewItem = file.url as QLPreviewItem
        
        // Update info
        rebuildInfo()
    }
    
    private func rebuildInfo() {
        guard let file = currentFile else { return }
        
        infoStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        addInfoRow(label: "Name", value: file.name)
        addInfoRow(label: "Size", value: file.humanSize)
        addInfoRow(label: "Modified", value: file.relativeDateString)
        addInfoRow(label: "Type", value: file.type)
    }
    
    private func addInfoRow(label: String, value: String) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = DesignSystem.Spacing.sm
        
        let labelView = NSTextField(labelWithString: label + ":")
        labelView.font = DesignSystem.Typography.labelMedium.nsFont
        labelView.textColor = DesignSystem.Colors.textSecondary.nsColor
        labelView.setContentHuggingPriority(.required, for: .horizontal)
        
        let valueView = NSTextField(labelWithString: value)
        valueView.font = DesignSystem.Typography.bodyMedium.nsFont
        valueView.textColor = DesignSystem.Colors.textPrimary.nsColor
        valueView.lineBreakMode = .byTruncatingMiddle
        
        row.addArrangedSubview(labelView)
        row.addArrangedSubview(valueView)
        
        infoStack.addArrangedSubview(row)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/BatchRenameWindowController.swift">
import AppKit

final class BatchRenameWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    
    struct RenameItem {
        let url: URL
        let original: String
        let proposed: String
    }
    
    private let visualView = NSVisualEffectView()
    private let findField = NSTextField()
    private let replaceField = NSTextField()
    private let prefixField = NSTextField()
    private let suffixField = NSTextField()
    private let startField = NSTextField()
    
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let applyButton = NSButton(title: "Apply", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    
    private var items: [URL] = []
    private var preview: [RenameItem] = []
    
    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        panel.isMovableByWindowBackground = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        setupUI()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        visualView.material = .hudWindow
        visualView.state = .active
        visualView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(visualView)
        
        let grid = NSGridView(views: [
            [label("Find"), findField],
            [label("Replace"), replaceField],
            [label("Prefix"), prefixField],
            [label("Suffix"), suffixField],
            [label("Start #"), startField]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(grid)
        
        startField.stringValue = "1"
        
        for field in [findField, replaceField, prefixField, suffixField, startField] {
            field.target = self
            field.action = #selector(fieldsChanged)
        }
        
        let oldCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Old"))
        oldCol.title = "Current"
        oldCol.width = 300
        let newCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("New"))
        newCol.title = "New"
        newCol.width = 300
        tableView.addTableColumn(oldCol)
        tableView.addTableColumn(newCol)
        tableView.headerView = nil
        tableView.rowHeight = 24
        tableView.dataSource = self
        tableView.delegate = self
        tableView.selectionHighlightStyle = .none
        
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(scrollView)
        
        applyButton.target = self
        applyButton.action = #selector(applyRename)
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        
        applyButton.bezelStyle = .rounded
        cancelButton.bezelStyle = .rounded
        
        let buttonStack = NSStackView(views: [cancelButton, applyButton])
        buttonStack.spacing = 8
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(buttonStack)
        
        NSLayoutConstraint.activate([
            visualView.topAnchor.constraint(equalTo: contentView.topAnchor),
            visualView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            visualView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            visualView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            
            grid.topAnchor.constraint(equalTo: visualView.topAnchor, constant: 16),
            grid.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -16),
            
            scrollView.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: buttonStack.topAnchor, constant: -12),
            
            buttonStack.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -16),
            buttonStack.bottomAnchor.constraint(equalTo: visualView.bottomAnchor, constant: -12)
        ])
    }
    
    func show(relativeTo window: NSWindow?, items: [URL]) {
        self.items = items
        reloadPreview()
        
        guard let panel = self.window else { return }
        if let window {
            let size = panel.frame.size
            let origin = NSPoint(x: window.frame.midX - size.width / 2, y: window.frame.midY - size.height / 2 + 60)
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(findField)
    }
    
    @objc private func fieldsChanged() {
        reloadPreview()
    }
    
    private func reloadPreview() {
        let find = findField.stringValue
        let replace = replaceField.stringValue
        let prefix = prefixField.stringValue
        let suffix = suffixField.stringValue
        let start = Int(startField.stringValue) ?? 1
        
        preview = items.enumerated().map { idx, url in
            let name = url.lastPathComponent
            let base = (find.isEmpty ? name : name.replacingOccurrences(of: find, with: replace))
            let numbered = "\(prefix)\(base)\(suffix)"
            let numberedWithIndex = items.count > 1 ? numberedWithSequence(numbered, index: start + idx) : numbered
            return RenameItem(url: url, original: name, proposed: numberedWithIndex)
        }
        
        let proposedNames = Set(preview.map { $0.proposed })
        applyButton.isEnabled = proposedNames.count == preview.count
        tableView.reloadData()
    }
    
    private func numberedWithSequence(_ name: String, index: Int) -> String {
        if name.contains("{n}") {
            return name.replacingOccurrences(of: "{n}", with: "\(index)")
        }
        return name
    }
    
    @objc private func applyRename() {
        let fm = FileManager.default
        for item in preview {
            let dest = item.url.deletingLastPathComponent().appendingPathComponent(item.proposed)
            do {
                if item.url != dest {
                    try fm.moveItem(at: item.url, to: dest)
                }
            } catch {
                showError(error)
                return
            }
        }
        close()
    }
    
    @objc private func cancel() {
        close()
    }
    
    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Rename Error"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }
    
    private func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = DesignSystem.Typography.bodySmall.nsFont
        label.textColor = DesignSystem.Colors.textSecondary.nsColor
        return label
    }
    
    // MARK: - TableView
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        preview.count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("PreviewCell")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = identifier
            let text = NSTextField(labelWithString: "")
            text.translatesAutoresizingMaskIntoConstraints = false
            text.font = DesignSystem.Typography.bodySmall.nsFont
            text.textColor = DesignSystem.Colors.textPrimary.nsColor
            cell?.addSubview(text)
            cell?.textField = text
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 8),
                text.centerYAnchor.constraint(equalTo: cell!.centerYAnchor)
            ])
        }
        let item = preview[row]
        if tableColumn?.identifier.rawValue == "Old" {
            cell?.textField?.stringValue = item.original
        } else {
            cell?.textField?.stringValue = item.proposed
        }
        return cell
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/CommandPaletteWindowController.swift">
import AppKit

final class CommandPaletteWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    
    struct Command {
        let title: String
        let shortcut: String?
        let action: () -> Void
    }
    
    private let visualView = NSVisualEffectView()
    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    
    private var commands: [Command]
    private var filtered: [Command]
    private var searchProvider: ((String, @escaping ([Command]) -> Void) -> Void)?
    private var searchToken = UUID()
    
    init(commands: [Command], searchProvider: ((String, @escaping ([Command]) -> Void) -> Void)? = nil) {
        self.commands = commands
        self.filtered = commands
        self.searchProvider = searchProvider
        
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        panel.isMovableByWindowBackground = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        
        super.init(window: panel)
        setupUI()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        visualView.material = .hudWindow
        visualView.state = .active
        visualView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(visualView)
        
        searchField.placeholderString = "Search commands or files"
        searchField.font = DesignSystem.Typography.bodyMedium.nsFont
        searchField.focusRingType = .none
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(searchField)
        
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Command"))
        column.width = 480
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.delegate = self
        tableView.dataSource = self
        tableView.selectionHighlightStyle = .regular
        tableView.focusRingType = .none
        tableView.target = self
        tableView.doubleAction = #selector(runSelected)
        
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            visualView.topAnchor.constraint(equalTo: contentView.topAnchor),
            visualView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            visualView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            visualView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            
            searchField.topAnchor.constraint(equalTo: visualView.topAnchor, constant: 16),
            searchField.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -16),
            searchField.heightAnchor.constraint(equalToConstant: 28),
            
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: visualView.bottomAnchor, constant: -8)
        ])
        
        tableView.reloadData()
        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }
    
    func show(relativeTo window: NSWindow?) {
        guard let paletteWindow = self.window else { return }
        searchField.stringValue = ""
        applyFilter(query: "")
        if let window {
            let size = paletteWindow.frame.size
            let origin = NSPoint(
                x: window.frame.midX - size.width / 2,
                y: window.frame.midY - size.height / 2 + 80
            )
            paletteWindow.setFrameOrigin(origin)
        } else {
            paletteWindow.center()
        }
        paletteWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        paletteWindow.makeFirstResponder(searchField)
    }

    func updateCommands(_ commands: [Command], searchProvider: ((String, @escaping ([Command]) -> Void) -> Void)? = nil) {
        self.commands = commands
        if let searchProvider {
            self.searchProvider = searchProvider
        }
        applyFilter(query: searchField.stringValue)
    }
    
    // MARK: - Filtering
    
    func controlTextDidChange(_ obj: Notification) {
        applyFilter(query: searchField.stringValue)
    }
    
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            runSelected(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            tableView.window?.makeFirstResponder(tableView)
            if filtered.indices.contains(0) {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return true
        }
        return false
    }
    
    // MARK: - TableView
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        filtered.count
    }
    
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        return PaletteRowView()
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("CommandCell")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = identifier
            
            let title = NSTextField(labelWithString: "")
            title.translatesAutoresizingMaskIntoConstraints = false
            title.font = DesignSystem.Typography.bodyMedium.nsFont
            title.textColor = DesignSystem.Colors.textPrimary.nsColor
            
            let shortcut = NSTextField(labelWithString: "")
            shortcut.translatesAutoresizingMaskIntoConstraints = false
            shortcut.font = DesignSystem.Typography.bodySmall.nsFont
            shortcut.textColor = DesignSystem.Colors.textTertiary.nsColor
            shortcut.alignment = .right
            
            cell?.addSubview(title)
            cell?.addSubview(shortcut)
            cell?.textField = title
            
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 12),
                title.centerYAnchor.constraint(equalTo: cell!.centerYAnchor),
                
                shortcut.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -12),
                shortcut.centerYAnchor.constraint(equalTo: cell!.centerYAnchor)
            ])
            
            shortcut.setContentHuggingPriority(.required, for: .horizontal)
            shortcut.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        
        let command = filtered[row]
        cell?.textField?.stringValue = command.title
        if let shortcutField = cell?.subviews.compactMap({ $0 as? NSTextField }).last {
            shortcutField.stringValue = command.shortcut ?? ""
        }
        return cell
    }
    
    @objc private func runSelected(_ sender: Any?) {
        let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
        guard filtered.indices.contains(row) else { return }
        let command = filtered[row]
        close()
        command.action()
    }

    private func applyFilter(query rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            filtered = commands
            tableView.reloadData()
            if !filtered.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        if query.hasPrefix(">") {
            let trimmed = String(query.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                filtered = commands
            } else {
                filtered = commands.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            }
            tableView.reloadData()
            if !filtered.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        guard let searchProvider = searchProvider else {
            filtered = commands.filter { $0.title.localizedCaseInsensitiveContains(query) }
            tableView.reloadData()
            if !filtered.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        let token = UUID()
        searchToken = token
        filtered = []
        tableView.reloadData()
        
        searchProvider(query) { [weak self] results in
            guard let self, self.searchToken == token else { return }
            self.filtered = results.isEmpty
                ? self.commands.filter { $0.title.localizedCaseInsensitiveContains(query) }
                : results
            self.tableView.reloadData()
            if !self.filtered.isEmpty {
                self.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
        }
    }
}

final class PaletteRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        DesignSystem.Colors.selection.nsColor.setFill()
        let rect = bounds.insetBy(dx: 6, dy: 2)
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
    }
    
    override func drawBackground(in dirtyRect: NSRect) {
        DesignSystem.Colors.surfaceBase.nsColor.setFill()
        dirtyRect.fill()
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Components/TagEditorPopover.swift">
import AppKit

/// Popover for editing tags on selected files
class TagEditorPopover: NSPopover {
    
    private var urls: [URL] = []
    private let contentVC = TagEditorViewController()
    
    override init() {
        super.init()
        contentViewController = contentVC
        behavior = .transient
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    func show(for urls: [URL], relativeTo rect: NSRect, of view: NSView) {
        self.urls = urls
        contentVC.configure(urls: urls)
        show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }
}

class TagEditorViewController: NSViewController {
    
    private let stackView = NSStackView()
    private let inputField = NSTextField()
    private var urls: [URL] = []
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 200))
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
    }
    
    func configure(urls: [URL]) {
        self.urls = urls
        reloadTags()
    }
    
    private func setupViews() {
        view.wantsLayer = true
        
        // Input field for new tags
        inputField.placeholderString = "Add tag..."
        inputField.focusRingType = .none
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.target = self
        inputField.action = #selector(addTag)
        view.addSubview(inputField)
        
        // Stack for color buttons
        let colorStack = NSStackView()
        colorStack.orientation = .horizontal
        colorStack.spacing = 4
        colorStack.translatesAutoresizingMaskIntoConstraints = false
        
        for color in TagsManager.TagColor.allCases where color != .none {
            let btn = NSButton()
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 8
            btn.layer?.backgroundColor = color.nsColor.cgColor
            btn.isBordered = false
            btn.tag = color.rawValue
            btn.target = self
            btn.action = #selector(colorTapped(_:))
            btn.widthAnchor.constraint(equalToConstant: 16).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 16).isActive = true
            colorStack.addArrangedSubview(btn)
        }
        view.addSubview(colorStack)
        
        // Tag list stack
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        let scrollView = NSScrollView()
        scrollView.documentView = stackView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            inputField.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            inputField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            inputField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            
            colorStack.topAnchor.constraint(equalTo: inputField.bottomAnchor, constant: 8),
            colorStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            
            scrollView.topAnchor.constraint(equalTo: colorStack.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
    }
    
    private var selectedColorIndex = 0
    
    @objc private func colorTapped(_ sender: NSButton) {
        selectedColorIndex = sender.tag
    }
    
    @objc private func addTag() {
        let name = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        
        let tag = TagsManager.Tag(name: name, colorIndex: selectedColorIndex)
        for url in urls {
            TagsManager.shared.addTag(tag, to: url)
        }
        
        inputField.stringValue = ""
        reloadTags()
    }
    
    private func reloadTags() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        // Show combined tags from all files
        let allTags = TagsManager.shared.allTags(in: urls)
        
        for tag in allTags {
            let row = TagRowView(tag: tag) { [weak self] in
                self?.removeTag(tag)
            }
            stackView.addArrangedSubview(row)
        }
    }
    
    private func removeTag(_ tag: TagsManager.Tag) {
        for url in urls {
            TagsManager.shared.removeTag(tag, from: url)
        }
        reloadTags()
    }
}

/// Row in tag editor showing tag name with remove button
class TagRowView: NSView {
    
    init(tag: TagsManager.Tag, onRemove: @escaping () -> Void) {
        super.init(frame: .zero)
        
        let pill = TagPillView(tag: tag)
        pill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pill)
        
        let removeBtn = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove")!, target: nil, action: nil)
        removeBtn.isBordered = false
        removeBtn.translatesAutoresizingMaskIntoConstraints = false
        removeBtn.onAction = onRemove
        addSubview(removeBtn)
        
        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(equalTo: leadingAnchor),
            pill.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeBtn.leadingAnchor.constraint(equalTo: pill.trailingAnchor, constant: 4),
            removeBtn.trailingAnchor.constraint(equalTo: trailingAnchor),
            removeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 24)
        ])
    }
    
    required init?(coder: NSCoder) { fatalError() }
}

// Helper extension for button actions
extension NSButton {
    private struct AssociatedKeys {
        static var onActionKey: UInt8 = 0
    }
    
    var onAction: (() -> Void)? {
        get { objc_getAssociatedObject(self, &AssociatedKeys.onActionKey) as? () -> Void }
        set {
            objc_setAssociatedObject(self, &AssociatedKeys.onActionKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            target = self
            action = #selector(handleAction)
        }
    }
    
    @objc private func handleAction() {
        onAction?()
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Components/TagPillView.swift">
import AppKit

/// Small colored pill view for displaying a tag
class TagPillView: NSView {
    
    private let label = NSTextField(labelWithString: "")
    private let fileTag: TagsManager.Tag
    
    init(tag: TagsManager.Tag) {
        self.fileTag = tag
        super.init(frame: .zero)
        setupView()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupView() {
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.backgroundColor = fileTag.color.nsColor.withAlphaComponent(0.3).cgColor
        
        label.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        label.textColor = fileTag.color == .none ? .secondaryLabelColor : fileTag.color.nsColor
        label.stringValue = fileTag.name
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        addSubview(label)
        
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }
}

/// Horizontal stack of tag pills
class TagPillsStackView: NSStackView {
    
    func setTags(_ tags: [TagsManager.Tag]) {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        for tag in tags.prefix(3) { // Show max 3 tags
            let pill = TagPillView(tag: tag)
            addArrangedSubview(pill)
        }
        
        if tags.count > 3 {
            let more = NSTextField(labelWithString: "+\(tags.count - 3)")
            more.font = NSFont.systemFont(ofSize: 10)
            more.textColor = .secondaryLabelColor
            addArrangedSubview(more)
        }
    }
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        spacing = 4
        alignment = .centerY
    }
    
    required init?(coder: NSCoder) { fatalError() }
}

</file>

<file path="Sources/BetterFinderCore/Views/GetInfoWindowController.swift">
import AppKit

/// Window controller for displaying file information (Get Info)
public final class GetInfoWindowController: NSWindowController {
    
    private var fileURLs: [URL]?
    private let scrollView = NSScrollView()
    private let contentStack = NSStackView()
    
    public init() {
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Get Info"
        window.minSize = NSSize(width: 280, height: 300)
        window.center()
        
        super.init(window: window)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        guard let contentView = window?.contentView else { return }
        
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        contentView.addSubview(scrollView)
        
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = contentStack
        
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: contentView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor, constant: 16),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32)
        ])
    }
    
    public func show(for urls: [URL], relativeTo parentWindow: NSWindow?) {
        self.fileURLs = urls
        if urls.count == 1 {
            window?.title = "\(urls[0].lastPathComponent) — Info"
        } else {
            window?.title = "\(urls.count) Items — Info"
        }
        populateInfo(for: urls)
        
        if let parent = parentWindow {
            window?.setFrameOrigin(NSPoint(
                x: parent.frame.midX - (window?.frame.width ?? 320) / 2,
                y: parent.frame.midY - (window?.frame.height ?? 480) / 2
            ))
        }
        showWindow(nil)
    }
    
    private func populateInfo(for urls: [URL]) {
        // Clear existing
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        guard !urls.isEmpty else { return }
        
        if urls.count == 1 {
            populateSingleInfo(for: urls[0])
        } else {
            populateBatchInfo(for: urls)
        }
    }
    
    private func populateSingleInfo(for url: URL) {
        let fm = FileManager.default
        
        // Icon + Name
        let iconView = NSImageView()
        iconView.image = NSWorkspace.shared.icon(forFile: url.path)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64)
        ])
        
        let nameLabel = NSTextField(labelWithString: url.lastPathComponent)
        nameLabel.font = .boldSystemFont(ofSize: 16)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        
        let headerStack = NSStackView(views: [iconView, nameLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 12
        contentStack.addArrangedSubview(headerStack)
        
        addSeparator()
        
        // General Info Section
        addSectionHeader("General")
        
        addInfoRow("Kind:", getFileKind(url))
        addInfoRow("Location:", url.deletingLastPathComponent().path)
        
        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            if let size = attrs[.size] as? Int64 {
                addInfoRow("Size:", formatBytes(size))
            }
            if let created = attrs[.creationDate] as? Date {
                addInfoRow("Created:", formatDate(created))
            }
            if let modified = attrs[.modificationDate] as? Date {
                addInfoRow("Modified:", formatDate(modified))
            }
        }
        
        addSeparator()
        
        // Permissions Section
        addSectionHeader("Permissions")
        
        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            if let posix = attrs[.posixPermissions] as? NSNumber {
                addInfoRow("Permissions:", String(format: "%o", posix.intValue))
            }
            if let owner = attrs[.ownerAccountName] as? String {
                addInfoRow("Owner:", owner)
            }
            if let group = attrs[.groupOwnerAccountName] as? String {
                addInfoRow("Group:", group)
            }
        }
        
        let readable = fm.isReadableFile(atPath: url.path) ? "Yes" : "No"
        let writable = fm.isWritableFile(atPath: url.path) ? "Yes" : "No"
        let executable = fm.isExecutableFile(atPath: url.path) ? "Yes" : "No"
        
        addInfoRow("Readable:", readable)
        addInfoRow("Writable:", writable)
        addInfoRow("Executable:", executable)
    }
    
    private func populateBatchInfo(for urls: [URL]) {
        // Multiple Selection Interface
        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Multiple Items")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = .labelColor
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64)
        ])
        
        let nameLabel = NSTextField(labelWithString: "\(urls.count) items selected")
        nameLabel.font = .boldSystemFont(ofSize: 16)
        
        let headerStack = NSStackView(views: [iconView, nameLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 12
        contentStack.addArrangedSubview(headerStack)
        
        addSeparator()
        
        addSectionHeader("General")
        
        // Calculate total size
        var totalSize: Int64 = 0
        var kinds = Set<String>()
        let fm = FileManager.default
        
        for url in urls {
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int64 {
                totalSize += size
            }
            kinds.insert(getFileKind(url))
        }
        
        let kindString = kinds.count == 1 ? kinds.first! : "Various"
        addInfoRow("Kind:", kindString)
        addInfoRow("Size:", formatBytes(totalSize))
        
        // Location
        let parent = urls[0].deletingLastPathComponent()
        let allSameParent = urls.allSatisfy { $0.deletingLastPathComponent() == parent }
        if allSameParent {
            addInfoRow("Location:", parent.path)
        } else {
            addInfoRow("Location:", "Multiple locations")
        }
    }
    
    private func addSectionHeader(_ title: String) {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        contentStack.addArrangedSubview(label)
    }
    
    private func addInfoRow(_ label: String, _ value: String) {
        let labelField = NSTextField(labelWithString: label)
        labelField.font = .systemFont(ofSize: 11)
        labelField.textColor = .secondaryLabelColor
        labelField.setContentHuggingPriority(.required, for: .horizontal)
        
        let valueField = NSTextField(labelWithString: value)
        valueField.font = .systemFont(ofSize: 11)
        valueField.textColor = .labelColor
        valueField.lineBreakMode = .byTruncatingMiddle
        
        let row = NSStackView(views: [labelField, valueField])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .firstBaseline
        contentStack.addArrangedSubview(row)
    }
    
    private func addSeparator() {
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }
    
    private func getFileKind(_ url: URL) -> String {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        
        if isDir.boolValue {
            return "Folder"
        }
        
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "swift": return "Swift Source"
        case "py": return "Python Script"
        case "js": return "JavaScript"
        case "html": return "HTML Document"
        case "css": return "CSS Stylesheet"
        case "json": return "JSON Document"
        case "txt": return "Plain Text"
        case "md": return "Markdown Document"
        case "pdf": return "PDF Document"
        case "png", "jpg", "jpeg", "gif", "webp": return "Image"
        case "mp4", "mov", "avi", "mkv": return "Video"
        case "mp3", "wav", "aac", "flac": return "Audio"
        case "zip", "tar", "gz": return "Archive"
        case "app": return "Application"
        case "dmg": return "Disk Image"
        default: return ext.isEmpty ? "Document" : "\(ext.uppercased()) File"
        }
    }
    
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/GoToWindowController.swift">
import AppKit

final class GoToWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    
    struct Suggestion {
        let title: String
        let url: URL
    }
    
    private let visualView = NSVisualEffectView()
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    
    private var suggestions: [Suggestion] = []
    private var recents: [URL] = []
    private var currentDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    private var onSelect: ((URL) -> Void)?
    
    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 300),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        panel.isMovableByWindowBackground = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        
        super.init(window: panel)
        setupUI()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        visualView.material = .hudWindow
        visualView.state = .active
        visualView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(visualView)
        
        searchField.placeholderString = "Go to folder"
        searchField.focusRingType = .none
        searchField.font = DesignSystem.Typography.bodyMedium.nsFont
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(searchField)
        
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GoTo"))
        column.width = 480
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.selectionHighlightStyle = .regular
        tableView.focusRingType = .none
        tableView.delegate = self
        tableView.dataSource = self
        tableView.doubleAction = #selector(openSelected)
        
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            visualView.topAnchor.constraint(equalTo: contentView.topAnchor),
            visualView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            visualView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            visualView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            
            searchField.topAnchor.constraint(equalTo: visualView.topAnchor, constant: 16),
            searchField.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -16),
            searchField.heightAnchor.constraint(equalToConstant: 28),
            
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: visualView.bottomAnchor, constant: -8)
        ])
    }
    
    func show(relativeTo window: NSWindow?, currentDirectory: URL, recents: [URL], onSelect: @escaping (URL) -> Void) {
        self.currentDirectory = currentDirectory
        self.recents = recents
        self.onSelect = onSelect
        searchField.stringValue = ""
        reloadSuggestions(query: "")
        
        guard let panel = self.window else { return }
        if let window {
            let size = panel.frame.size
            let origin = NSPoint(
                x: window.frame.midX - size.width / 2,
                y: window.frame.midY - size.height / 2 + 80
            )
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(searchField)
    }
    
    // MARK: - Suggestions
    
    func controlTextDidChange(_ obj: Notification) {
        reloadSuggestions(query: searchField.stringValue)
    }
    
    private func reloadSuggestions(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            suggestions = recents.map { Suggestion(title: $0.lastPathComponent.isEmpty ? $0.path : $0.lastPathComponent, url: $0) }
            tableView.reloadData()
            if !suggestions.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        if trimmed.hasPrefix("/") {
            let url = URL(fileURLWithPath: trimmed)
            let parent = url.deletingLastPathComponent()
            let prefix = url.lastPathComponent.lowercased()
            let items = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            suggestions = items
                .filter { $0.lastPathComponent.lowercased().hasPrefix(prefix) }
                .map { Suggestion(title: $0.lastPathComponent, url: $0) }
        } else {
            let items = (try? FileManager.default.contentsOfDirectory(at: currentDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            suggestions = items
                .filter { $0.lastPathComponent.localizedCaseInsensitiveContains(trimmed) }
                .map { Suggestion(title: $0.lastPathComponent, url: $0) }
        }
        
        tableView.reloadData()
        if !suggestions.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }
    
    // MARK: - TableView
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        suggestions.count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("GoToCell")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = identifier
            
            let title = NSTextField(labelWithString: "")
            title.translatesAutoresizingMaskIntoConstraints = false
            title.font = DesignSystem.Typography.bodyMedium.nsFont
            title.textColor = DesignSystem.Colors.textPrimary.nsColor
            cell?.addSubview(title)
            cell?.textField = title
            
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 12),
                title.centerYAnchor.constraint(equalTo: cell!.centerYAnchor)
            ])
        }
        
        cell?.textField?.stringValue = suggestions[row].title
        return cell
    }
    
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            openSelected(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            tableView.window?.makeFirstResponder(tableView)
            if !suggestions.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return true
        }
        return false
    }
    
    @objc private func openSelected(_ sender: Any?) {
        let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
        if suggestions.indices.contains(row) {
            close()
            onSelect?(suggestions[row].url)
            return
        }
        
        let typed = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        let url = typed.hasPrefix("/") ? URL(fileURLWithPath: typed) : currentDirectory.appendingPathComponent(typed)
        close()
        onSelect?(url)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/MainWindowController.swift">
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
    
    // MARK: - Quick Look
    private var quickLookItems: [URL] = []
    private var didPerformWindowSetup = false
    
    // MARK: - Init
    convenience init() {
        print("[MainWindowController] convenience init started")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        
        window.center()
        window.minSize = NSSize(width: 600, height: 400)
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.backgroundColor = DesignSystem.Colors.background.nsColor
        print("[MainWindowController] Window created")
        
        self.init(window: window)
        print("[MainWindowController] Calling setupSplitView")
        
        setupSplitView()
        loadDisplayModePreference()
        setupToolbar()
        print("[MainWindowController] convenience init completed")
    }
    
    override init(window: NSWindow?) {
        self.paneContainer = PaneContainerController(
            initialDirectory: FileManager.default.homeDirectoryForCurrentUser,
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
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupSplitView() {
        print("[MainWindowController] setupSplitView started")
        splitViewController.splitView.isVertical = true
        splitViewController.splitView.dividerStyle = .thin
        
        // Sidebar
        print("[MainWindowController] Creating sidebar...")
        sidebarItem = NSSplitViewItem(viewController: NSViewController())
        sidebarItem.viewController.view = sidebarView
        sidebarItem.minimumThickness = DesignSystem.Layout.sidebarMinWidth
        sidebarItem.maximumThickness = DesignSystem.Layout.sidebarMaxWidth
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .init(250)
        print("[MainWindowController] Adding sidebar to split view...")
        splitViewController.addSplitViewItem(sidebarItem)
        print("[MainWindowController] Sidebar added")
        
        // Content
        print("[MainWindowController] Creating content item...")
        contentItem = NSSplitViewItem(viewController: paneContainer)
        contentItem.minimumThickness = 400
        contentItem.holdingPriority = .init(100)
        print("[MainWindowController] Adding content to split view...")
        splitViewController.addSplitViewItem(contentItem)
        print("[MainWindowController] Content added")
        
        // Inspector
        print("[MainWindowController] Creating inspector...")
        inspectorItem = NSSplitViewItem(viewController: inspectorController)
        inspectorItem.minimumThickness = DesignSystem.Layout.inspectorMinWidth
        inspectorItem.maximumThickness = DesignSystem.Layout.inspectorMaxWidth
        inspectorItem.canCollapse = true
        inspectorItem.isCollapsed = false
        inspectorItem.holdingPriority = .init(250)
        print("[MainWindowController] Adding inspector to split view...")
        splitViewController.addSplitViewItem(inspectorItem)
        print("[MainWindowController] Inspector added")
        
        // DON'T set contentViewController here - it triggers view loading during init!
        // Will be set in windowDidLoad() instead
        print("[MainWindowController] setupSplitView completed")
    }
    
    override func windowDidLoad() {
        print("[MainWindowController] ⚠️ windowDidLoad ENTRY - before super.windowDidLoad()")
        super.windowDidLoad()
        print("[MainWindowController] windowDidLoad called - after super.windowDidLoad()")
        performWindowSetup()
    }
    
    func performWindowSetup() {
        guard !didPerformWindowSetup else { return }
        didPerformWindowSetup = true
        print("[MainWindowController] performWindowSetup started")
        
        // Set the contentViewController - this triggers view loading
        contentViewController = splitViewController
        print("[MainWindowController] contentViewController assigned")
        
        // Set up delegates
        setupDelegates()
        paneContainer.setFileDelegate(self)
        print("[MainWindowController] Delegates configured")
        
        // Apply split positions
        applyInitialSplitPositions()
        
        // Show the window
        // Stability mode: disable window state restoration to avoid stale/invalid
        // restored payloads causing blank startup windows.
        window?.isRestorable = false
        window?.identifier = NSUserInterfaceItemIdentifier("MainWindow")
        window?.restorationClass = nil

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
    }
    
    override func restoreState(with coder: NSCoder) {
        super.restoreState(with: coder)
        if let url = coder.decodeObject(of: NSURL.self, forKey: "CurrentDirectory") as URL? {
            let isReachable = (try? url.checkResourceIsReachable()) ?? false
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
            // Window geometry may not be finalized yet during early launch.
            DispatchQueue.main.async { [weak self] in
                self?.applyInitialSplitPositions()
            }
            return
        }

        let sidebarWidth = DesignSystem.Layout.sidebarMinWidth
        let inspectorWidth = DesignSystem.Layout.inspectorMinWidth
        let minimumContentWidth: CGFloat = 400

        splitView.setPosition(sidebarWidth, ofDividerAt: 0)
        let rightDivider = max(sidebarWidth + minimumContentWidth, totalWidth - inspectorWidth)
        splitView.setPosition(rightDivider, ofDividerAt: 1)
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

    private func buildCommandPaletteSearch(query: String, completion: @escaping ([CommandPaletteWindowController.Command]) -> Void) {
        guard let controller = paneContainer.activeFileListController() else {
            completion([])
            return
        }
        let currentDir = controller.currentDirectoryURL()
        let includeHidden = SettingsManager.shared.showHiddenFiles
        let localLimit = 20
        
        DispatchQueue.global(qos: .userInitiated).async {
            let localMatches = MetadataIndex.shared.searchDescendants(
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
            .init("iconSizeSlider"),
            .init("flattened"),
            .flexibleSpace,
            .init("search"),
            .flexibleSpace,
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
        
        let upItem = NSToolbarItem(itemIdentifier: .init("up"))
        upItem.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "Up")
        upItem.target = self
        upItem.action = #selector(goUp(_:))
        
        let group = NSToolbarItemGroup(itemIdentifier: .init("navigation"))
        group.subitems = [backItem, upItem]
        return group
    }
    
    private func createViewModeItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("viewMode"))
        
        let segmented = NSSegmentedControl(
            images: [
                NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "List")!,
                NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Grid")!,
                NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Columns")!
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(viewModeChanged)
        )
        
        switch displayMode {
        case .list: segmented.selectedSegment = 0
        case .grid: segmented.selectedSegment = 1
        case .columns: segmented.selectedSegment = 2
        }
        
        self.viewModeControl = segmented
        item.view = segmented
        return item
    }
    
    private func createIconSizeSliderItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("iconSizeSlider"))
        
        let slider = NSSlider(value: Double(SettingsManager.shared.gridIconSize), minValue: 64, maxValue: 256, target: self, action: #selector(iconSizeSliderChanged(_:)))
        // Stability mode: avoid high-frequency relayout churn while dragging.
        slider.isContinuous = false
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
    }
    
    @objc func goUp(_ sender: Any?) {
        paneContainer.activeFileListController()?.goUp()
    }
    
    @objc private func viewModeChanged(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0:
            applyDisplayMode(.list, updateControl: false)
        case 1:
            applyDisplayMode(.grid, updateControl: false)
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
              controller.currentDisplayMode() == .grid else { return }
        controller.triggerLayoutRefresh()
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
            switch mode {
            case .list: viewModeControl?.selectedSegment = 0
            case .grid: viewModeControl?.selectedSegment = 1
            case .columns: viewModeControl?.selectedSegment = 2
            }
        }
        
        // Save preference
        UserDefaults.standard.set(mode == .grid ? "grid" : (mode == .columns ? "columns" : "list"), forKey: "FileListDisplayMode")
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
    
    @objc private func searchChanged(_ sender: NSSearchField) {
        paneContainer.activeFileListController()?.search(query: sender.stringValue)
    }
    
    @objc func toggleInspector(_ sender: Any?) {
        inspectorItem.animator().isCollapsed.toggle()
    }
    
    @objc func toggleSidebar(_ sender: Any?) {
        sidebarItem.animator().isCollapsed.toggle()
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

// MARK: - Sidebar Delegate
extension MainWindowController: ModernSidebarDelegate {
    func sidebar(_ sidebar: ModernSidebarView, didSelectURL url: URL, flattened: Bool, searchQuery: String?) {
        if flattened {
            setFlattenedMode(true)
        }
        paneContainer.openDirectory(url, inNewTab: false)
        if let searchQuery {
            applySearch(searchQuery)
        }
    }
    
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool) {
        setFlattenedMode(enabled)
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

</file>

<file path="Sources/BetterFinderCore/Views/MetalShell/MetalShellInteractionLayer.swift">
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

</file>

<file path="Sources/BetterFinderCore/Views/MetalShell/MetalShellRenderer 2.swift">
import AppKit
import MetalKit

final class MetalShellRenderer: NSObject, MTKViewDelegate {
    struct Vertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
        var color: SIMD4<Float>
        var clipRect: SIMD4<Float>
    }

    struct Uniforms {
        var viewportSize: SIMD2<Float>
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let samplerState: MTLSamplerState
    private let whiteTexture: MTLTexture

    private let titleAtlas: MetalGlyphAtlas
    private let labelAtlas: MetalGlyphAtlas

    private var vertexBuffer: MTLBuffer
    private var uniformBuffer: MTLBuffer
    private var vertices: [Vertex] = []

    private struct Layout {
        let toolbar: CGRect
        let sidebar: CGRect
        let inspector: CGRect
        let content: CGRect
    }

    init(device: MTLDevice) {
        self.device = device
        self.commandQueue = device.makeCommandQueue()!
        self.pipelineState = MetalShellRenderer.makePipeline(device: device)
        self.samplerState = MetalShellRenderer.makeSampler(device: device)

        let whiteDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        whiteDesc.usage = [.shaderRead]
        whiteDesc.storageMode = .shared
        self.whiteTexture = device.makeTexture(descriptor: whiteDesc)!
        var whitePixel: UInt32 = 0xFFFFFFFF
        whiteTexture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)

        self.titleAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.headingMedium.nsFont)
        self.labelAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodySmall.nsFont)

        self.vertexBuffer = device.makeBuffer(length: MemoryLayout<Vertex>.stride * 60000, options: [])!
        self.uniformBuffer = device.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: [])!
        super.init()
        vertices.reserveCapacity(30000)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor else { return }

        buildVertices(in: view.bounds.size)

        let uniforms = Uniforms(viewportSize: SIMD2<Float>(Float(view.bounds.width), Float(view.bounds.height)))
        uniformBuffer.contents().copyMemory(from: [uniforms], byteCount: MemoryLayout<Uniforms>.stride)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }

        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(uniformBuffer, offset: 0, index: 1)
        encoder.setFragmentSamplerState(samplerState, index: 0)

        let totalVertices = vertices.count
        if totalVertices > 0 {
            encoder.setFragmentTexture(whiteTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: totalVertices)
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func buildVertices(in size: CGSize) {
        vertices.removeAll(keepingCapacity: true)
        guard size.width > 0, size.height > 0 else { return }

        let viewport = CGRect(origin: .zero, size: size)
        let layout = computeLayout(in: size)
        let bg = DesignSystem.Colors.background.nsColor.toFloat4()
        let surface = DesignSystem.Colors.surfaceBase.nsColor.toFloat4()
        let separator = DesignSystem.Colors.separator.nsColor.toFloat4()
        let accent = DesignSystem.Colors.primary.nsColor.toFloat4()
        let textPrimary = DesignSystem.Colors.textPrimary.nsColor.toFloat4()
        let textSecondary = DesignSystem.Colors.textSecondary.nsColor.toFloat4()

        appendQuad(rect: viewport, texRect: fullTexRect, color: bg, clipRect: viewport, to: &vertices)
        appendQuad(rect: layout.toolbar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &vertices)
        appendQuad(rect: layout.sidebar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &vertices)
        appendQuad(rect: layout.inspector, texRect: fullTexRect, color: surface, clipRect: viewport, to: &vertices)

        let toolbarLine = CGRect(x: layout.toolbar.minX, y: layout.toolbar.maxY - 1, width: layout.toolbar.width, height: 1)
        appendQuad(rect: toolbarLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &vertices)

        let sidebarLine = CGRect(x: layout.sidebar.maxX - 1, y: layout.sidebar.minY, width: 1, height: layout.sidebar.height)
        let inspectorLine = CGRect(x: layout.inspector.minX, y: layout.inspector.minY, width: 1, height: layout.inspector.height)
        appendQuad(rect: sidebarLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &vertices)
        appendQuad(rect: inspectorLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &vertices)

        let titleRect = CGRect(x: layout.toolbar.minX + 16, y: layout.toolbar.minY + 10, width: layout.toolbar.width - 32, height: 24)
        _ = appendText("Better Finder — Metal Shell", in: titleRect, clipRect: viewport, color: textPrimary, atlas: titleAtlas, to: &vertices)

        let sidebarLabel = CGRect(x: layout.sidebar.minX + 16, y: layout.sidebar.minY + 12, width: layout.sidebar.width - 32, height: 16)
        _ = appendText("SIDEBAR", in: sidebarLabel, clipRect: viewport, color: textSecondary, atlas: labelAtlas, to: &vertices)

        let inspectorLabel = CGRect(x: layout.inspector.minX + 16, y: layout.inspector.minY + 12, width: layout.inspector.width - 32, height: 16)
        _ = appendText("INSPECTOR", in: inspectorLabel, clipRect: viewport, color: textSecondary, atlas: labelAtlas, to: &vertices)

        let contentLabel = CGRect(x: layout.content.minX + 16, y: layout.content.minY + 12, width: layout.content.width - 32, height: 16)
        _ = appendText("CONTENT (Metal list goes here)", in: contentLabel, clipRect: viewport, color: accent, atlas: labelAtlas, to: &vertices)

        if !vertices.isEmpty {
            let count = min(vertices.count, vertexBuffer.length / MemoryLayout<Vertex>.stride)
            vertexBuffer.contents().copyMemory(from: vertices, byteCount: count * MemoryLayout<Vertex>.stride)
        }
    }

    private func computeLayout(in size: CGSize) -> Layout {
        let toolbarHeight: CGFloat = 46
        let sidebarWidth: CGFloat = DesignSystem.Layout.sidebarMinWidth
        let inspectorWidth: CGFloat = DesignSystem.Layout.inspectorMinWidth
        let toolbar = CGRect(x: 0, y: 0, width: size.width, height: toolbarHeight)
        let sidebar = CGRect(x: 0, y: toolbarHeight, width: sidebarWidth, height: size.height - toolbarHeight)
        let inspector = CGRect(x: size.width - inspectorWidth, y: toolbarHeight, width: inspectorWidth, height: size.height - toolbarHeight)
        let content = CGRect(
            x: sidebar.maxX,
            y: toolbarHeight,
            width: max(0, size.width - sidebarWidth - inspectorWidth),
            height: size.height - toolbarHeight
        )
        return Layout(toolbar: toolbar, sidebar: sidebar, inspector: inspector, content: content)
    }

    private func appendText(_ text: String, in rect: CGRect, clipRect: CGRect, color: SIMD4<Float>, atlas: MetalGlyphAtlas, to vertices: inout [Vertex]) -> Int {
        guard !text.isEmpty else { return 0 }
        let glyphs = atlas.glyphs(for: text)
        let ellipsisGlyphs = atlas.getEllipsisGlyphs()
        let ellipsisWidth = atlas.getEllipsisWidth()
        let needsEllipsis = atlas.measureWidth(text) > rect.width
        let lineHeight = atlas.lineHeight
        let baseline = rect.minY + (rect.height - lineHeight) / 2 + atlas.ascent
        var x = rect.minX
        var count = 0

        for glyph in glyphs {
            let info = atlas.glyphInfo(for: glyph)
            let bbox = info.bbox
            let glyphX = x + bbox.origin.x
            let glyphY = baseline - bbox.maxY
            let glyphRect = CGRect(x: glyphX, y: glyphY, width: bbox.width, height: bbox.height)

            if bbox.isEmpty {
                x += info.advance
                continue
            }
            if glyphRect.maxX < rect.minX {
                x += info.advance
                continue
            }
            if needsEllipsis && glyphRect.maxX + ellipsisWidth > rect.maxX {
                for eg in ellipsisGlyphs {
                    let eInfo = atlas.glyphInfo(for: eg)
                    let eBBox = eInfo.bbox
                    if eBBox.isEmpty {
                        x += eInfo.advance
                        continue
                    }
                    let eX = x + eBBox.origin.x
                    let eY = baseline - eBBox.maxY
                    let eRect = CGRect(x: eX, y: eY, width: eBBox.width, height: eBBox.height)
                    appendQuad(rect: eRect, texRect: eInfo.texRect, color: color, clipRect: clipRect, to: &vertices)
                    count += 6
                    x += eInfo.advance
                }
                break
            }

            appendQuad(rect: glyphRect, texRect: info.texRect, color: color, clipRect: clipRect, to: &vertices)
            count += 6
            x += info.advance
        }
        return count
    }

    private let fullTexRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    private func appendQuad(rect: CGRect, texRect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let x = Float(rect.minX)
        let y = Float(rect.minY)
        let w = Float(rect.width)
        let h = Float(rect.height)

        let u0 = Float(texRect.minX)
        let v0 = Float(texRect.minY)
        let u1 = Float(texRect.maxX)
        let v1 = Float(texRect.maxY)

        let clip = SIMD4<Float>(Float(clipRect.minX), Float(clipRect.minY), Float(clipRect.width), Float(clipRect.height))

        vertices.append(Vertex(position: [x, y], texCoord: [u0, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))

        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y + h], texCoord: [u1, v1], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))
    }

    private static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState {
        let library = try? device.makeLibrary(source: shaderSource, options: nil)
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = library?.makeFunction(name: "vertex_main")
        pipeline.fragmentFunction = library?.makeFunction(name: "fragment_main")
        pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline.colorAttachments[0].isBlendingEnabled = true
        pipeline.colorAttachments[0].rgbBlendOperation = .add
        pipeline.colorAttachments[0].alphaBlendOperation = .add
        pipeline.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        pipeline.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        pipeline.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipeline.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try! device.makeRenderPipelineState(descriptor: pipeline)
    }

    private static func makeSampler(device: MTLDevice) -> MTLSamplerState {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        return device.makeSamplerState(descriptor: descriptor)!
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float2 position;
        float2 texCoord;
        float4 color;
        float4 clipRect;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 texCoord;
        float4 color;
        float2 screenPos;
        float4 clipRect;
    };

    struct Uniforms {
        float2 viewportSize;
    };

    vertex VertexOut vertex_main(const device VertexIn* vertices [[buffer(0)]],
                                 constant Uniforms& uniforms [[buffer(1)]],
                                 uint vid [[vertex_id]]) {
        VertexOut out;
        float2 pos = vertices[vid].position;
        float2 ndc;
        ndc.x = (pos.x / uniforms.viewportSize.x) * 2.0 - 1.0;
        ndc.y = 1.0 - (pos.y / uniforms.viewportSize.y) * 2.0;
        out.position = float4(ndc, 0.0, 1.0);
        out.texCoord = vertices[vid].texCoord;
        out.color = vertices[vid].color;
        out.screenPos = vertices[vid].position;
        out.clipRect = vertices[vid].clipRect;
        return out;
    }

    fragment float4 fragment_main(VertexOut in [[stage_in]],
                                  texture2d<float> tex [[texture(0)]],
                                  sampler smp [[sampler(0)]]) {
        float2 p = in.screenPos;
        float4 clip = in.clipRect;
        if (p.x < clip.x || p.x > (clip.x + clip.z) || p.y < clip.y || p.y > (clip.y + clip.w)) {
            discard_fragment();
        }
        float4 sample = tex.sample(smp, in.texCoord);
        return sample * in.color;
    }
    """
}

private extension NSColor {
    func toFloat4() -> SIMD4<Float> {
        let color = usingColorSpace(.deviceRGB) ?? self
        return SIMD4<Float>(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/MetalShell/MetalShellRenderer.swift">
import AppKit
import MetalKit

final class MetalShellRenderer: NSObject, MTKViewDelegate {
    struct Vertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
        var color: SIMD4<Float>
        var clipRect: SIMD4<Float>
    }

    struct Uniforms {
        var viewportSize: SIMD2<Float>
    }

    struct Layout {
        let toolbar: CGRect
        let sidebar: CGRect
        let inspector: CGRect
        let content: CGRect
    }

    struct SidebarRow {
        let title: String
    }

    struct InspectorCard {
        let title: String
        let value: String
    }

    private struct BatchCounts {
        var background: Int = 0
        var titleText: Int = 0
        var labelText: Int = 0
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let samplerState: MTLSamplerState
    private let whiteTexture: MTLTexture

    private let titleAtlas: MetalGlyphAtlas
    private let labelAtlas: MetalGlyphAtlas
    private let listRenderer: MetalListRenderer

    private var shellVertexBuffer: MTLBuffer
    private var shellUniformBuffer: MTLBuffer
    private var shellVertices: [Vertex] = []
    private var batchCounts = BatchCounts()

    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private(set) var currentLayout: Layout = Layout(toolbar: .zero, sidebar: .zero, inspector: .zero, content: .zero)

    private var sidebarRows: [SidebarRow] = []
    private var selectedSidebarIndex: Int = 0
    private var hoveredSidebarIndex: Int?
    private var inspectorCards: [InspectorCard] = []
    private var currentDirectory: String = ""

    init(device: MTLDevice, listRenderer: MetalListRenderer) {
        self.device = device
        self.listRenderer = listRenderer
        self.commandQueue = device.makeCommandQueue()!
        self.pipelineState = MetalShellRenderer.makePipeline(device: device)
        self.samplerState = MetalShellRenderer.makeSampler(device: device)

        let whiteDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        whiteDesc.usage = [.shaderRead]
        whiteDesc.storageMode = .shared
        self.whiteTexture = device.makeTexture(descriptor: whiteDesc)!
        var whitePixel: UInt32 = 0xFFFFFFFF
        whiteTexture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)

        self.titleAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.headingMedium.nsFont)
        self.labelAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodySmall.nsFont)

        self.shellVertexBuffer = device.makeBuffer(length: MemoryLayout<Vertex>.stride * 120000, options: [])!
        self.shellUniformBuffer = device.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: [])!
        super.init()
        shellVertices.reserveCapacity(80000)
    }

    func setSidebar(rows: [SidebarRow], selectedIndex: Int, hoveredIndex: Int?) {
        sidebarRows = rows
        selectedSidebarIndex = selectedIndex
        hoveredSidebarIndex = hoveredIndex
    }

    func setInspector(cards: [InspectorCard]) {
        inspectorCards = cards
    }

    func setCurrentDirectory(_ path: String) {
        currentDirectory = path
    }

    func layout(for size: CGSize) -> Layout {
        let toolbarHeight: CGFloat = 46
        let sidebarWidth: CGFloat = max(200, DesignSystem.Layout.sidebarMinWidth)
        let inspectorWidth: CGFloat = max(260, DesignSystem.Layout.inspectorMinWidth)
        let toolbar = CGRect(x: 0, y: 0, width: size.width, height: toolbarHeight)
        let sidebar = CGRect(x: 0, y: toolbarHeight, width: sidebarWidth, height: size.height - toolbarHeight)
        let inspector = CGRect(
            x: size.width - inspectorWidth,
            y: toolbarHeight,
            width: inspectorWidth,
            height: size.height - toolbarHeight
        )
        let content = CGRect(
            x: sidebar.maxX,
            y: toolbarHeight,
            width: max(0, size.width - sidebarWidth - inspectorWidth),
            height: size.height - toolbarHeight
        )
        return Layout(toolbar: toolbar, sidebar: sidebar, inspector: inspector, content: content)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor else { return }

        let now = CACurrentMediaTime()
        let delta = now - lastFrameTime
        lastFrameTime = now

        currentLayout = layout(for: view.bounds.size)

        // Prepare the list renderer in shell coordinates so we can encode it in the same pass.
        listRenderer.viewportSize = currentLayout.content.size
        listRenderer.renderOrigin = currentLayout.content.origin
        listRenderer.prepareFrame(delta: delta)

        buildShellVertices(in: view.bounds.size)

        let uniforms = Uniforms(viewportSize: SIMD2<Float>(Float(view.bounds.width), Float(view.bounds.height)))
        shellUniformBuffer.contents().copyMemory(from: [uniforms], byteCount: MemoryLayout<Uniforms>.stride)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }

        encodeShell(in: encoder)
        listRenderer.encodePrepared(in: encoder)

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func buildShellVertices(in size: CGSize) {
        shellVertices.removeAll(keepingCapacity: true)
        guard size.width > 0, size.height > 0 else { return }

        var bgVertices: [Vertex] = []
        var titleVertices: [Vertex] = []
        var labelVertices: [Vertex] = []

        let viewport = CGRect(origin: .zero, size: size)
        let bg = DesignSystem.Colors.background.nsColor.toFloat4()
        let surface = DesignSystem.Colors.surfaceBase.nsColor.toFloat4()
        let separator = DesignSystem.Colors.separator.nsColor.toFloat4()
        let primary = DesignSystem.Colors.textPrimary.nsColor.toFloat4()
        let secondary = DesignSystem.Colors.textSecondary.nsColor.toFloat4()
        let selection = DesignSystem.Colors.selection.nsColor.toFloat4()
        let hover = DesignSystem.Colors.surfaceHover.nsColor.toFloat4()

        appendQuad(rect: viewport, texRect: fullTexRect, color: bg, clipRect: viewport, to: &bgVertices)
        appendQuad(rect: currentLayout.toolbar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &bgVertices)
        appendQuad(rect: currentLayout.sidebar, texRect: fullTexRect, color: surface, clipRect: viewport, to: &bgVertices)
        appendQuad(rect: currentLayout.inspector, texRect: fullTexRect, color: surface, clipRect: viewport, to: &bgVertices)

        let toolbarLine = CGRect(
            x: currentLayout.toolbar.minX,
            y: currentLayout.toolbar.maxY - 1,
            width: currentLayout.toolbar.width,
            height: 1
        )
        appendQuad(rect: toolbarLine, texRect: fullTexRect, color: separator, clipRect: viewport, to: &bgVertices)
        appendQuad(
            rect: CGRect(x: currentLayout.sidebar.maxX - 1, y: currentLayout.sidebar.minY, width: 1, height: currentLayout.sidebar.height),
            texRect: fullTexRect,
            color: separator,
            clipRect: viewport,
            to: &bgVertices
        )
        appendQuad(
            rect: CGRect(x: currentLayout.inspector.minX, y: currentLayout.inspector.minY, width: 1, height: currentLayout.inspector.height),
            texRect: fullTexRect,
            color: separator,
            clipRect: viewport,
            to: &bgVertices
        )

        let titleRect = CGRect(x: 16, y: 10, width: currentLayout.toolbar.width - 32, height: 24)
        _ = appendText(
            "Better Finder Metal Shell",
            in: titleRect,
            clipRect: currentLayout.toolbar,
            color: primary,
            atlas: titleAtlas,
            to: &titleVertices
        )

        if !currentDirectory.isEmpty {
            let pathRect = CGRect(
                x: 300,
                y: 14,
                width: max(180, currentLayout.toolbar.width - 520),
                height: 18
            )
            _ = appendText(currentDirectory, in: pathRect, clipRect: currentLayout.toolbar, color: secondary, atlas: labelAtlas, to: &labelVertices)
        }

        _ = appendText(
            "SIDEBAR",
            in: CGRect(x: currentLayout.sidebar.minX + 14, y: currentLayout.sidebar.minY + 10, width: currentLayout.sidebar.width - 28, height: 16),
            clipRect: currentLayout.sidebar,
            color: secondary,
            atlas: labelAtlas,
            to: &labelVertices
        )

        let sidebarStartY = currentLayout.sidebar.minY + 34
        let sidebarRowHeight: CGFloat = 30
        for (index, row) in sidebarRows.enumerated() {
            let rect = CGRect(
                x: currentLayout.sidebar.minX + 8,
                y: sidebarStartY + CGFloat(index) * sidebarRowHeight,
                width: currentLayout.sidebar.width - 16,
                height: sidebarRowHeight
            )
            if index == selectedSidebarIndex {
                appendRoundedRect(rect.insetBy(dx: 2, dy: 2), radius: 6, color: selection, clipRect: currentLayout.sidebar, to: &bgVertices)
            } else if index == hoveredSidebarIndex {
                appendRoundedRect(rect.insetBy(dx: 2, dy: 2), radius: 6, color: hover, clipRect: currentLayout.sidebar, to: &bgVertices)
            }

            let textColor = index == selectedSidebarIndex ? primary : secondary
            _ = appendText(
                row.title,
                in: rect.insetBy(dx: 10, dy: 6),
                clipRect: currentLayout.sidebar,
                color: textColor,
                atlas: labelAtlas,
                to: &labelVertices
            )
        }

        _ = appendText(
            "INSPECTOR",
            in: CGRect(x: currentLayout.inspector.minX + 14, y: currentLayout.inspector.minY + 10, width: currentLayout.inspector.width - 28, height: 16),
            clipRect: currentLayout.inspector,
            color: secondary,
            atlas: labelAtlas,
            to: &labelVertices
        )

        let cardStartY = currentLayout.inspector.minY + 34
        let cardHeight: CGFloat = 72
        let cardSpacing: CGFloat = 10
        for (index, card) in inspectorCards.prefix(5).enumerated() {
            let cardRect = CGRect(
                x: currentLayout.inspector.minX + 10,
                y: cardStartY + CGFloat(index) * (cardHeight + cardSpacing),
                width: currentLayout.inspector.width - 20,
                height: cardHeight
            )
            appendRoundedRect(cardRect, radius: 8, color: hover, clipRect: currentLayout.inspector, to: &bgVertices)
            _ = appendText(
                card.title,
                in: CGRect(x: cardRect.minX + 10, y: cardRect.minY + 8, width: cardRect.width - 20, height: 16),
                clipRect: currentLayout.inspector,
                color: secondary,
                atlas: labelAtlas,
                to: &labelVertices
            )
            _ = appendText(
                card.value,
                in: CGRect(x: cardRect.minX + 10, y: cardRect.minY + 28, width: cardRect.width - 20, height: 32),
                clipRect: currentLayout.inspector,
                color: primary,
                atlas: labelAtlas,
                to: &labelVertices
            )
        }

        shellVertices.append(contentsOf: bgVertices)
        let bgCount = bgVertices.count
        shellVertices.append(contentsOf: titleVertices)
        let titleCount = titleVertices.count
        shellVertices.append(contentsOf: labelVertices)
        let labelCount = labelVertices.count

        batchCounts = BatchCounts(background: bgCount, titleText: titleCount, labelText: labelCount)

        if !shellVertices.isEmpty {
            let count = min(shellVertices.count, shellVertexBuffer.length / MemoryLayout<Vertex>.stride)
            shellVertexBuffer.contents().copyMemory(from: shellVertices, byteCount: count * MemoryLayout<Vertex>.stride)
        }
    }

    private func encodeShell(in encoder: MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(shellVertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(shellUniformBuffer, offset: 0, index: 1)
        encoder.setFragmentSamplerState(samplerState, index: 0)

        var cursor = 0
        if batchCounts.background > 0 {
            encoder.setFragmentTexture(whiteTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: batchCounts.background)
            cursor += batchCounts.background
        }
        if batchCounts.titleText > 0 {
            encoder.setFragmentTexture(titleAtlas.texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: batchCounts.titleText)
            cursor += batchCounts.titleText
        }
        if batchCounts.labelText > 0 {
            encoder.setFragmentTexture(labelAtlas.texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: batchCounts.labelText)
        }
    }

    private let fullTexRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    private func appendText(_ text: String, in rect: CGRect, clipRect: CGRect, color: SIMD4<Float>, atlas: MetalGlyphAtlas, to vertices: inout [Vertex]) -> Int {
        guard !text.isEmpty else { return 0 }
        let glyphs = atlas.glyphs(for: text)
        let ellipsisGlyphs = atlas.getEllipsisGlyphs()
        let ellipsisWidth = atlas.getEllipsisWidth()
        let needsEllipsis = atlas.measureWidth(text) > rect.width
        let lineHeight = atlas.lineHeight
        let baseline = rect.minY + (rect.height - lineHeight) / 2 + atlas.ascent
        var x = rect.minX
        var count = 0

        for glyph in glyphs {
            let info = atlas.glyphInfo(for: glyph)
            let bbox = info.bbox
            let glyphX = x + bbox.origin.x
            let glyphY = baseline - bbox.maxY
            let glyphRect = CGRect(x: glyphX, y: glyphY, width: bbox.width, height: bbox.height)

            if bbox.isEmpty {
                x += info.advance
                continue
            }
            if glyphRect.maxX < rect.minX {
                x += info.advance
                continue
            }
            if needsEllipsis && glyphRect.maxX + ellipsisWidth > rect.maxX {
                for eg in ellipsisGlyphs {
                    let eInfo = atlas.glyphInfo(for: eg)
                    let eBBox = eInfo.bbox
                    if eBBox.isEmpty {
                        x += eInfo.advance
                        continue
                    }
                    let eX = x + eBBox.origin.x
                    let eY = baseline - eBBox.maxY
                    let eRect = CGRect(x: eX, y: eY, width: eBBox.width, height: eBBox.height)
                    appendQuad(rect: eRect, texRect: eInfo.texRect, color: color, clipRect: clipRect, to: &vertices)
                    count += 6
                    x += eInfo.advance
                }
                break
            }
            appendQuad(rect: glyphRect, texRect: info.texRect, color: color, clipRect: clipRect, to: &vertices)
            count += 6
            x += info.advance
        }
        return count
    }

    private func appendRoundedRect(_ rect: CGRect, radius _: CGFloat, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        appendQuad(rect: rect, texRect: fullTexRect, color: color, clipRect: clipRect, to: &vertices)
    }

    private func appendQuad(rect: CGRect, texRect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let x = Float(rect.minX)
        let y = Float(rect.minY)
        let w = Float(rect.width)
        let h = Float(rect.height)
        let u0 = Float(texRect.minX)
        let v0 = Float(texRect.minY)
        let u1 = Float(texRect.maxX)
        let v1 = Float(texRect.maxY)

        let clip = SIMD4<Float>(Float(clipRect.minX), Float(clipRect.minY), Float(clipRect.width), Float(clipRect.height))

        vertices.append(Vertex(position: [x, y], texCoord: [u0, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y + h], texCoord: [u1, v1], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))
    }

    private static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState {
        let library = try? device.makeLibrary(source: shaderSource, options: nil)
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = library?.makeFunction(name: "vertex_main")
        pipeline.fragmentFunction = library?.makeFunction(name: "fragment_main")
        pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline.colorAttachments[0].isBlendingEnabled = true
        pipeline.colorAttachments[0].rgbBlendOperation = .add
        pipeline.colorAttachments[0].alphaBlendOperation = .add
        pipeline.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        pipeline.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        pipeline.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipeline.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try! device.makeRenderPipelineState(descriptor: pipeline)
    }

    private static func makeSampler(device: MTLDevice) -> MTLSamplerState {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        return device.makeSamplerState(descriptor: descriptor)!
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float2 position;
        float2 texCoord;
        float4 color;
        float4 clipRect;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 texCoord;
        float4 color;
        float2 screenPos;
        float4 clipRect;
    };

    struct Uniforms {
        float2 viewportSize;
    };

    vertex VertexOut vertex_main(const device VertexIn* vertices [[buffer(0)]],
                                 constant Uniforms& uniforms [[buffer(1)]],
                                 uint vid [[vertex_id]]) {
        VertexOut out;
        float2 pos = vertices[vid].position;
        float2 ndc;
        ndc.x = (pos.x / uniforms.viewportSize.x) * 2.0 - 1.0;
        ndc.y = 1.0 - (pos.y / uniforms.viewportSize.y) * 2.0;
        out.position = float4(ndc, 0.0, 1.0);
        out.texCoord = vertices[vid].texCoord;
        out.color = vertices[vid].color;
        out.screenPos = vertices[vid].position;
        out.clipRect = vertices[vid].clipRect;
        return out;
    }

    fragment float4 fragment_main(VertexOut in [[stage_in]],
                                  texture2d<float> tex [[texture(0)]],
                                  sampler smp [[sampler(0)]]) {
        float2 p = in.screenPos;
        float4 clip = in.clipRect;
        if (p.x < clip.x || p.x > (clip.x + clip.z) || p.y < clip.y || p.y > (clip.y + clip.w)) {
            discard_fragment();
        }
        float4 sample = tex.sample(smp, in.texCoord);
        return sample * in.color;
    }
    """
}



</file>

<file path="Sources/BetterFinderCore/Views/MetalShell/MetalShellView 2.swift">
import AppKit
import MetalKit

final class MetalShellView: NSView {
    private let mtkView: MTKView
    private let renderer: MetalShellRenderer

    override init(frame frameRect: NSRect) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            self.mtkView = MTKView(frame: .zero, device: nil)
            self.renderer = MetalShellRenderer(device: MTLCreateSystemDefaultDevice()!)
            super.init(frame: frameRect)
            return
        }

        self.mtkView = MTKView(frame: .zero, device: device)
        self.renderer = MetalShellRenderer(device: device)
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor

        mtkView.translatesAutoresizingMaskIntoConstraints = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.delegate = renderer
        addSubview(mtkView)

        NSLayoutConstraint.activate([
            mtkView.topAnchor.constraint(equalTo: topAnchor),
            mtkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mtkView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/MetalShell/MetalShellView.swift">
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

</file>

<file path="Sources/BetterFinderCore/Views/MetalShell/MetalShellWindowController.swift">
import AppKit

final class MetalShellWindowController: NSWindowController {
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.minSize = NSSize(width: 800, height: 500)
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.backgroundColor = DesignSystem.Colors.background.nsColor

        self.init(window: window)
        let shellView = MetalShellView(frame: window.contentView?.bounds ?? .zero)
        window.contentView = shellView
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/ColumnViewFileListView.swift">
import AppKit

/// Column view (browser-style) file list similar to Finder's column view
final class ColumnViewFileListView: NSView, FileListViewProtocol {
    weak var delegate: ModernFileListDelegate?
    
    private let scrollView = NSScrollView()
    private let browser = NSBrowser()
    private var rootDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    private var columnData: [[FileMetadata]] = []
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor
        
        browser.translatesAutoresizingMaskIntoConstraints = false
        browser.delegate = self
        browser.cellPrototype = BrowserCell(textCell: "")
        browser.reusesColumns = true
        browser.hasHorizontalScroller = true
        browser.columnResizingType = .autoColumnResizing
        browser.minColumnWidth = 180
        browser.maxVisibleColumns = 6
        browser.target = self
        browser.action = #selector(browserClicked(_:))
        browser.doubleAction = #selector(browserDoubleClicked(_:))
        addSubview(browser)
        
        NSLayoutConstraint.activate([
            browser.leadingAnchor.constraint(equalTo: leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: trailingAnchor),
            browser.topAnchor.constraint(equalTo: topAnchor),
            browser.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
    
    // MARK: - FileListViewProtocol
    func setFiles(_ files: [FileMetadata]) {
        columnData = [files]
        browser.reloadColumn(0)
    }
    
    func appendFiles(_ newFiles: [FileMetadata]) {
        if columnData.isEmpty {
            columnData = [newFiles]
        } else {
            columnData[0].append(contentsOf: newFiles)
        }
        browser.reloadColumn(0)
    }
    
    func resetFiles() {
        columnData.removeAll()
        browser.loadColumnZero()
    }
    
    func setFlattened(_ enabled: Bool, baseDirectory: URL) {
        self.rootDirectory = baseDirectory
    }
    
    func setDisplayMode(_ mode: FileListDisplayMode) {
        // Column view only supports list style
    }
    
    func selectedFile() -> FileMetadata? {
        guard let indexPath = browser.selectionIndexPath else { return nil }
        let col = indexPath.section
        let row = indexPath.item
        guard col >= 0 && col < columnData.count,
              row >= 0 && row < columnData[col].count else { return nil }
        return columnData[col][row]
    }
    
    func selectedFiles() -> [FileMetadata] {
        if let file = selectedFile() {
            return [file]
        }
        return []
    }
    
    // MARK: - Actions
    @objc private func browserClicked(_ sender: NSBrowser) {
        guard let indexPath = browser.selectionIndexPath else { return }
        let col = indexPath.section
        let row = indexPath.item
        
        guard col >= 0 && col < columnData.count,
              row >= 0 && row < columnData[col].count else { return }
        
        let file = columnData[col][row]
        
        // If directory, load next column
        if file.isDirectory {
            loadColumn(col + 1, for: file.url)
        } else {
            // Clear columns after current
            while columnData.count > col + 1 {
                columnData.removeLast()
            }
        }
        
        delegate?.fileListDidChangeSelection(self)
    }
    
    @objc private func browserDoubleClicked(_ sender: NSBrowser) {
        guard let file = selectedFile() else { return }
        delegate?.fileList(self, didDoubleClickFile: file)
    }
    
    private func loadColumn(_ column: Int, for directory: URL) {
        Task {
            var files: [FileMetadata] = []
            let showHidden = SettingsManager.shared.showHiddenFiles
            let stream = await AsyncFileManager.shared.contentsOfDirectory(
                at: directory,
                sort: .name,
                showHidden: showHidden
            )
            for try await batch in stream {
                files.append(contentsOf: batch)
            }
            
            await MainActor.run {
                // Trim extra columns
                while columnData.count > column {
                    columnData.removeLast()
                }
                columnData.append(files)
                browser.reloadColumn(column)
            }
        }
    }
}

// MARK: - NSBrowserDelegate
extension ColumnViewFileListView: NSBrowserDelegate {
    func browser(_ browser: NSBrowser, numberOfRowsInColumn column: Int) -> Int {
        guard column >= 0 && column < columnData.count else { return 0 }
        return columnData[column].count
    }
    
    func browser(_ sender: NSBrowser, willDisplayCell cell: Any, atRow row: Int, column: Int) {
        guard let browserCell = cell as? BrowserCell,
              column >= 0 && column < columnData.count,
              row >= 0 && row < columnData[column].count else { return }
        
        let file = columnData[column][row]
        browserCell.stringValue = file.name
        browserCell.isLeaf = !file.isDirectory
        browserCell.image = IconManager.shared.icon(for: file.url, isDirectory: file.isDirectory)
    }
    
    func browser(_ browser: NSBrowser, isColumnValid column: Int) -> Bool {
        return column >= 0 && column < columnData.count
    }
}

// MARK: - Browser Cell
private class BrowserCell: NSBrowserCell {
    override init(textCell string: String) {
        super.init(textCell: string)
    }
    
    required init(coder: NSCoder) { fatalError() }
    
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: cellFrame, in: controlView)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/EmptyStateView.swift">
import AppKit

class EmptyStateView: NSView {
    
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        // Icon
        iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        iconView.contentTintColor = DesignSystem.Colors.textTertiary.nsColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
        addSubview(iconView)
        
        // Title
        titleLabel.stringValue = "No Files"
        titleLabel.font = DesignSystem.Typography.headingMedium.nsFont
        titleLabel.textColor = DesignSystem.Colors.textPrimary.nsColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        
        // Subtitle
        subtitleLabel.stringValue = "This folder is empty"
        subtitleLabel.font = DesignSystem.Typography.bodyMedium.nsFont
        subtitleLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        subtitleLabel.alignment = .center
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)
        
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.topAnchor.constraint(equalTo: topAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64),
            
            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: DesignSystem.Spacing.md),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: DesignSystem.Spacing.xs),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    func configure(title: String, subtitle: String, iconSystemName: String = "folder") {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        iconView.image = NSImage(systemSymbolName: iconSystemName, accessibilityDescription: nil)
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/FileListDisplayMode.swift">
import Foundation

enum FileListDisplayMode {
    case list
    case grid
    case columns
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/FileListViewProtocol.swift">
import Foundation

protocol FileListViewProtocol: AnyObject {
    var delegate: ModernFileListDelegate? { get set }
    func setFiles(_ files: [FileMetadata])
    func appendFiles(_ newFiles: [FileMetadata])
    func resetFiles()
    func setFlattened(_ enabled: Bool, baseDirectory: URL)
    func setDisplayMode(_ mode: FileListDisplayMode)
    func selectedFile() -> FileMetadata?
    func selectedFiles() -> [FileMetadata]
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/LoadingOverlay.swift">
import AppKit

class LoadingOverlay: NSView {
    
    private let blurView = NSVisualEffectView()
    private let progressIndicator = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "Loading...")
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        alphaValue = 0
        
        // Blur background
        blurView.material = .hudWindow
        blurView.state = .active
        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)
        
        // Progress
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .regular
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(progressIndicator)
        
        // Label
        label.font = DesignSystem.Typography.bodyMedium.nsFont
        label.textColor = DesignSystem.Colors.textSecondary.nsColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(label)
        
        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            progressIndicator.centerXAnchor.constraint(equalTo: centerXAnchor),
            progressIndicator.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            
            label.topAnchor.constraint(equalTo: progressIndicator.bottomAnchor, constant: DesignSystem.Spacing.md),
            label.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }
    
    func show() {
        if !isHidden && alphaValue >= 1.0 { return }
        isHidden = false
        alphaValue = 1.0
        progressIndicator.startAnimation(nil)
    }
    
    func hide() {
        alphaValue = 0.0
        isHidden = true
        progressIndicator.stopAnimation(nil)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/Metal/MetalGlyphAtlas.swift">
import AppKit
import Metal
import CoreText

final class MetalGlyphAtlas {
    struct GlyphInfo {
        let texRect: CGRect
        let bbox: CGRect
        let advance: CGFloat
    }

    let texture: MTLTexture
    let ascent: CGFloat
    let descent: CGFloat
    let lineHeight: CGFloat

    private let device: MTLDevice
    private let atlasSize: Int
    private let scale: CGFloat
    private let layoutFont: CTFont
    private let atlasFont: CTFont
    private var glyphs: [CGGlyph: GlyphInfo] = [:]
    private var glyphCache: [String: [CGGlyph]] = [:]
    private var widthCache: [String: CGFloat] = [:]

    private var data: Data
    private let context: CGContext
    private var cursorX: Int = 0
    private var cursorY: Int = 0
    private var rowHeight: Int = 0
    private let padding: Int = 2

    private var ellipsisGlyphs: [CGGlyph]
    private var ellipsisWidth: CGFloat

    init(device: MTLDevice, font: NSFont, atlasSize: Int = 2048, scale: CGFloat = 2.0) {
        self.device = device
        self.atlasSize = atlasSize
        self.scale = scale
        self.layoutFont = CTFontCreateWithName(font.fontName as CFString, font.pointSize, nil)
        self.atlasFont = CTFontCreateWithName(font.fontName as CFString, font.pointSize * scale, nil)
        self.ascent = CTFontGetAscent(layoutFont)
        self.descent = CTFontGetDescent(layoutFont)
        self.lineHeight = ascent + descent

        let bytesPerRow = atlasSize * 4
        self.data = Data(count: bytesPerRow * atlasSize)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        self.context = CGContext(
            data: data.withUnsafeMutableBytes { $0.baseAddress },
            width: atlasSize,
            height: atlasSize,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        // Flip to top-left origin.
        context.translateBy(x: 0, y: CGFloat(atlasSize))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))

        let textureDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: atlasSize,
            height: atlasSize,
            mipmapped: false
        )
        textureDesc.usage = [.shaderRead]
        textureDesc.storageMode = .shared
        self.texture = device.makeTexture(descriptor: textureDesc)!
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )

        self.ellipsisGlyphs = []
        self.ellipsisWidth = 0
        let glyphs = self.glyphs(for: "…")
        var width: CGFloat = 0
        for glyph in glyphs {
            width += self.glyphInfo(for: glyph).advance
        }
        self.ellipsisGlyphs = glyphs
        self.ellipsisWidth = width
    }

    func glyphInfo(for glyph: CGGlyph) -> GlyphInfo {
        if let info = glyphs[glyph] {
            return info
        }

        var g = glyph
        let bbox = CTFontGetBoundingRectsForGlyphs(layoutFont, .default, &g, nil, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(layoutFont, .default, &g, &advance, 1)

        if bbox.isNull || bbox.isEmpty {
            let info = GlyphInfo(texRect: .zero, bbox: .zero, advance: advance.width)
            glyphs[glyph] = info
            return info
        }

        let pixelWidth = Int(ceil(bbox.width * scale)) + padding * 2
        let pixelHeight = Int(ceil(bbox.height * scale)) + padding * 2

        if cursorX + pixelWidth >= atlasSize {
            cursorX = 0
            cursorY += rowHeight + padding
            rowHeight = 0
        }
        if cursorY + pixelHeight >= atlasSize {
            resetAtlas()
        }

        let atlasX = cursorX + padding
        let atlasY = cursorY + padding
        cursorX += pixelWidth + padding
        rowHeight = max(rowHeight, pixelHeight)

        let baselineX = CGFloat(atlasX) - bbox.origin.x * scale
        let baselineY = CGFloat(atlasY) + bbox.maxY * scale

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: atlasX, y: atlasY, width: pixelWidth, height: pixelHeight))
        context.setFillColor(NSColor.white.cgColor)
        CTFontDrawGlyphs(atlasFont, &g, [CGPoint(x: baselineX, y: baselineY)], 1, context)
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        let offset = (atlasY * bytesPerRow) + atlasX * 4
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            let region = MTLRegionMake2D(atlasX, atlasY, pixelWidth, pixelHeight)
            texture.replace(region: region, mipmapLevel: 0, withBytes: base.advanced(by: offset), bytesPerRow: bytesPerRow)
        }

        let texRect = CGRect(
            x: CGFloat(atlasX) / CGFloat(atlasSize),
            y: CGFloat(atlasY) / CGFloat(atlasSize),
            width: CGFloat(pixelWidth) / CGFloat(atlasSize),
            height: CGFloat(pixelHeight) / CGFloat(atlasSize)
        )

        let info = GlyphInfo(texRect: texRect, bbox: bbox, advance: advance.width)
        glyphs[glyph] = info
        return info
    }

    func glyphs(for text: String) -> [CGGlyph] {
        if let cached = glyphCache[text] {
            return cached
        }
        let utf16 = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
        CTFontGetGlyphsForCharacters(layoutFont, utf16, &glyphs, utf16.count)
        glyphCache[text] = glyphs
        return glyphs
    }

    func measureWidth(_ text: String) -> CGFloat {
        if let cached = widthCache[text] {
            return cached
        }
        let glyphs = glyphs(for: text)
        var width: CGFloat = 0
        for glyph in glyphs {
            width += glyphInfo(for: glyph).advance
        }
        widthCache[text] = width
        return width
    }

    func getEllipsisGlyphs() -> [CGGlyph] {
        return ellipsisGlyphs
    }

    func getEllipsisWidth() -> CGFloat {
        return ellipsisWidth
    }

    private func resetAtlas() {
        glyphs.removeAll()
        glyphCache.removeAll()
        widthCache.removeAll()
        cursorX = 0
        cursorY = 0
        rowHeight = 0

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/Metal/MetalIconAtlas.swift">
import AppKit
import Metal

final class MetalIconAtlas {
    struct IconInfo {
        let texRect: CGRect
        let size: CGSize
    }

    let texture: MTLTexture

    private let atlasSize: Int
    private let scale: CGFloat
    private var data: Data
    private let context: CGContext
    private var cursorX: Int = 0
    private var cursorY: Int = 0
    private var rowHeight: Int = 0
    private let padding: Int = 4

    private var cache: [String: IconInfo] = [:]

    init(device: MTLDevice, atlasSize: Int = 2048, scale: CGFloat = 2.0) {
        self.atlasSize = atlasSize
        self.scale = scale

        let bytesPerRow = atlasSize * 4
        self.data = Data(count: bytesPerRow * atlasSize)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        self.context = CGContext(
            data: data.withUnsafeMutableBytes { $0.baseAddress },
            width: atlasSize,
            height: atlasSize,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        context.translateBy(x: 0, y: CGFloat(atlasSize))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))

        let textureDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: atlasSize,
            height: atlasSize,
            mipmapped: false
        )
        textureDesc.usage = [.shaderRead]
        textureDesc.storageMode = .shared
        self.texture = device.makeTexture(descriptor: textureDesc)!
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )
    }

    func iconInfo(for key: String, image: NSImage, size: CGSize) -> IconInfo {
        if let cached = cache[key] {
            return cached
        }

        let pixelWidth = Int(ceil(size.width * scale)) + padding * 2
        let pixelHeight = Int(ceil(size.height * scale)) + padding * 2

        if cursorX + pixelWidth >= atlasSize {
            cursorX = 0
            cursorY += rowHeight + padding
            rowHeight = 0
        }
        if cursorY + pixelHeight >= atlasSize {
            resetAtlas()
        }

        let atlasX = cursorX + padding
        let atlasY = cursorY + padding
        cursorX += pixelWidth + padding
        rowHeight = max(rowHeight, pixelHeight)

        let drawRect = CGRect(
            x: CGFloat(atlasX),
            y: CGFloat(atlasY),
            width: size.width * scale,
            height: size.height * scale
        )

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: atlasX, y: atlasY, width: pixelWidth, height: pixelHeight))
        let nsGraphics = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsGraphics
        image.draw(in: drawRect)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        let offset = (atlasY * bytesPerRow) + atlasX * 4
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            let region = MTLRegionMake2D(atlasX, atlasY, pixelWidth, pixelHeight)
            texture.replace(region: region, mipmapLevel: 0, withBytes: base.advanced(by: offset), bytesPerRow: bytesPerRow)
        }

        let texRect = CGRect(
            x: CGFloat(atlasX) / CGFloat(atlasSize),
            y: CGFloat(atlasY) / CGFloat(atlasSize),
            width: CGFloat(pixelWidth) / CGFloat(atlasSize),
            height: CGFloat(pixelHeight) / CGFloat(atlasSize)
        )

        let info = IconInfo(texRect: texRect, size: size)
        cache[key] = info
        return info
    }

    private func resetAtlas() {
        cache.removeAll()
        cursorX = 0
        cursorY = 0
        rowHeight = 0

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/Metal/MetalListInteraction.swift">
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
    private(set) var marqueeRect: CGRect?
    private var dragSelectionBase = IndexSet()
    private var dragModifiers: NSEvent.ModifierFlags = []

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
        case .list, .columns:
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

</file>

<file path="Sources/BetterFinderCore/Views/Modern/Metal/MetalListRenderer.swift">
import AppKit
import MetalKit

final class MetalListRenderer: NSObject, MTKViewDelegate {
    struct Vertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
        var color: SIMD4<Float>
        var clipRect: SIMD4<Float>
    }

    struct Uniforms {
        var viewportSize: SIMD2<Float>
    }

    var files: [FileMetadata] = []
    var selectedIndices = IndexSet()
    var hoverIndex: Int?
    var marqueeRect: CGRect?
    var scrollOffset: CGFloat = 0
    var viewportSize: CGSize = .zero
    var contentHeight: CGFloat = 0
    var isFlattened: Bool = false
    var baseDirectory: URL?
    var hoverBreadcrumb: String?
    var displayMode: FileListDisplayMode = .list
    var renderOrigin: CGPoint = .zero

    var selectionTriggered: Bool = false

    var onSelectionTriggered: (() -> Void)?
    var onFrame: ((CFTimeInterval) -> Void)?

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState?
    private let samplerState: MTLSamplerState
    private let whiteTexture: MTLTexture

    private let nameAtlas: MetalGlyphAtlas
    private let secondaryAtlas: MetalGlyphAtlas
    private let iconAtlas: MetalIconAtlas
    private let thumbnailAtlas: MetalThumbnailAtlas
    private let thumbnailSize = CGSize(width: 24, height: 24)
    private let gridThumbnailSize = CGSize(width: 96, height: 96)

    private let thumbnailQueue = DispatchQueue(label: "BetterFinder.MetalThumbs")
    private var pendingThumbnails: [(String, NSImage, CGSize)] = []
    private var thumbnailInfos: [String: MetalThumbnailAtlas.ThumbnailInfo] = [:]
    private var requestedThumbnails: Set<String> = []

    private var vertexBuffer: MTLBuffer
    private var uniformBuffer: MTLBuffer
    private var vertices: [Vertex] = []
    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()
    private var accumulator: CFTimeInterval = 0
    private var hoverSprings: [Int: Spring] = [:]
    private var selectionSprings: [Int: Spring] = [:]
    private var pulseStartTimes: [Int: CFTimeInterval] = [:]
    private var breadcrumbAlpha: Float = 0
    private var lastBreadcrumb: String?
    private var frameDelta: CFTimeInterval = 1.0 / 60.0
    private var lastPrefetchAnchor: Int = -1
    private var lastPrefetchTime: CFTimeInterval = 0
    private var directoryEntryStartTime: CFTimeInterval = 0
    private var isEnteringDirectory: Bool = false


    private struct BatchCounts {
        var background: Int = 0
        var thumbnails: Int = 0
        var icons: Int = 0
        var text: Int = 0
        var secondaryText: Int = 0
    }

    private var batchCounts = BatchCounts()

    // MARK: - Frame Metrics
    struct FrameMetrics {
        var lastFrameDuration: TimeInterval = 0
        var droppedFrameCount: Int = 0
        var totalFrameCount: Int = 0
        var recentFrameTimes: [TimeInterval] = []
        private let maxRecent = 60
        
        mutating func recordFrame(duration: TimeInterval) {
            lastFrameDuration = duration
            totalFrameCount += 1
            if duration > 0.016 { // > 16ms (below 60fps)
                droppedFrameCount += 1
            }
            recentFrameTimes.append(duration)
            if recentFrameTimes.count > maxRecent {
                recentFrameTimes.removeFirst()
            }
        }
        
        var averageFrameTime: TimeInterval {
            guard !recentFrameTimes.isEmpty else { return 0 }
            return recentFrameTimes.reduce(0, +) / Double(recentFrameTimes.count)
        }
        
        var currentFPS: Double {
            guard averageFrameTime > 0 else { return 0 }
            return 1.0 / averageFrameTime
        }
    }
    
    private(set) var frameMetrics = FrameMetrics()

    func triggerPulse(for row: Int) {
        pulseStartTimes[row] = CACurrentMediaTime()
    }

    func resetThumbnailCache() {
        requestedThumbnails.removeAll()
        thumbnailInfos.removeAll()
        thumbnailAtlas.reset()
        directoryEntryStartTime = CACurrentMediaTime()
        isEnteringDirectory = true
    }



    init(device: MTLDevice) {
        self.device = device
        self.commandQueue = device.makeCommandQueue()!
        self.pipelineState = Self.makePipeline(device: device)
        if self.pipelineState == nil {
            let msg = "MetalListRenderer: Warning - Pipeline state is nil. Rendering will be disabled. Shaders missing from bundle?"
            DebugLogger.shared.log(msg)
            print(msg)
        } else {
             DebugLogger.shared.log("MetalListRenderer: Pipeline created successfully")
        }
        self.samplerState = Self.makeSampler(device: device)

        let whiteDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        whiteDesc.usage = [.shaderRead]
        whiteDesc.storageMode = .shared
        self.whiteTexture = device.makeTexture(descriptor: whiteDesc)!
        var whitePixel: UInt32 = 0xFFFFFFFF
        whiteTexture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whitePixel, bytesPerRow: 4)

        self.nameAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodyMedium.nsFont)
        self.secondaryAtlas = MetalGlyphAtlas(device: device, font: DesignSystem.Typography.bodySmall.nsFont)
        self.iconAtlas = MetalIconAtlas(device: device)
        self.thumbnailAtlas = MetalThumbnailAtlas(device: device)

        self.vertexBuffer = device.makeBuffer(length: MemoryLayout<Vertex>.stride * 80000, options: [])!
        self.uniformBuffer = device.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: [])!
        super.init()
        vertices.reserveCapacity(60000)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        viewportSize = view.bounds.size
    }

    func draw(in view: MTKView) {
        let frameStart = CACurrentMediaTime()
        
        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor else { return }

        let now = CACurrentMediaTime()
        let delta = now - lastFrameTime
        lastFrameTime = now
        prepareFrame(delta: delta)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }

        encodePrepared(in: encoder)

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()

        if selectionTriggered {
            selectionTriggered = false
            onSelectionTriggered?()
        }
        
        // Record frame metrics
        let frameDuration = CACurrentMediaTime() - frameStart
        frameMetrics.recordFrame(duration: frameDuration)
        
        // Log stalls in debug builds
        #if DEBUG
        if frameDuration > 0.016 {
            print("[MetalListRenderer] Stall: \(String(format: "%.2f", frameDuration * 1000))ms (dropped frame)")
        }
        #endif
    }

    func prepareFrame(delta: CFTimeInterval) {
        frameDelta = delta
        accumulator += delta
        let fixedStep = 1.0 / 60.0
        if accumulator >= fixedStep {
            accumulator -= fixedStep
        }
        onFrame?(delta)
        buildVertices()
        updateUniforms()
    }

    func encodePrepared(in encoder: MTLRenderCommandEncoder) {
        guard let pipelineState = pipelineState else { return }
        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(uniformBuffer, offset: 0, index: 1)
        encoder.setFragmentSamplerState(samplerState, index: 0)

        let totalVertices = vertices.count
        var cursor = 0

        if totalVertices > 0 {
            let bgCount = batchCounts.background
            if bgCount > 0 {
                encoder.setFragmentTexture(whiteTexture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: bgCount)
                cursor += bgCount
            }
            let thumbCount = batchCounts.thumbnails
            if thumbCount > 0 {
                encoder.setFragmentTexture(thumbnailAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: thumbCount)
                cursor += thumbCount
            }
            let iconCount = batchCounts.icons
            if iconCount > 0 {
                encoder.setFragmentTexture(iconAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: iconCount)
                cursor += iconCount
            }
            let textCount = batchCounts.text
            if textCount > 0 {
                encoder.setFragmentTexture(nameAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: textCount)
                cursor += textCount
            }
            let secondaryCount = batchCounts.secondaryText
            if secondaryCount > 0 {
                encoder.setFragmentTexture(secondaryAtlas.texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: cursor, vertexCount: secondaryCount)
            }
        }
    }

    private func updateUniforms() {
        let uniforms = Uniforms(viewportSize: SIMD2<Float>(Float(viewportSize.width), Float(viewportSize.height)))
        uniformBuffer.contents().copyMemory(from: [uniforms], byteCount: MemoryLayout<Uniforms>.stride)
    }

    private func buildVertices() {
        vertices.removeAll(keepingCapacity: true)
        var backgroundVertices: [Vertex] = []
        var thumbnailVertices: [Vertex] = []
        var iconVertices: [Vertex] = []
        var textVertices: [Vertex] = []
        var secondaryVertices: [Vertex] = []

        processPendingThumbnails()

        let visibleWidth = viewportSize.width
        let visibleHeight = viewportSize.height
        guard visibleWidth > 0, visibleHeight > 0 else { return }

        let viewportClip = CGRect(x: 0, y: 0, width: visibleWidth, height: visibleHeight)
        let backgroundColor = DesignSystem.Colors.background.nsColor.toFloat4()
        appendQuad(
            rect: CGRect(x: 0, y: 0, width: visibleWidth, height: visibleHeight),
            texRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            color: backgroundColor,
            clipRect: viewportClip,
            to: &backgroundVertices
        )

        let selectionColor = DesignSystem.Colors.selection.nsColor.toFloat4()
        let hoverColor = DesignSystem.Colors.surfaceHover.nsColor.toFloat4()
        let textPrimary = DesignSystem.Colors.textPrimary.nsColor.toFloat4()
        let textSecondary = DesignSystem.Colors.textSecondary.nsColor.toFloat4()
        let textTertiary = DesignSystem.Colors.textTertiary.nsColor.toFloat4()

        var visibleMinIndex = 0
        var visibleMaxIndex = max(0, files.count - 1)

        if displayMode == .grid {
            let grid = gridLayout(for: visibleWidth)
            let rowStride = grid.itemSize.height + grid.spacing
            let visibleStartRow = max(0, Int((scrollOffset - grid.inset) / rowStride))
            let visibleEndRow = max(visibleStartRow, Int((scrollOffset + visibleHeight - grid.inset) / rowStride) + 1)
            let overscanRows = 2
            let startRow = max(0, visibleStartRow - overscanRows)
            let endRow = max(startRow, visibleEndRow + overscanRows)
            let startIndex = startRow * grid.columns
            let endIndex = min(files.count - 1, (endRow + 1) * grid.columns - 1)
            if files.isEmpty || endIndex < startIndex { return }
            visibleMinIndex = startIndex
            visibleMaxIndex = endIndex

            for index in startIndex...endIndex {
                let file = files[index]
                let row = index / grid.columns
                let col = index % grid.columns
                let x = grid.inset + CGFloat(col) * (grid.itemSize.width + grid.spacing)
                let y = grid.inset + CGFloat(row) * (grid.itemSize.height + grid.spacing) - scrollOffset
                let itemRect = CGRect(x: x, y: y, width: grid.itemSize.width, height: grid.itemSize.height)
                let itemClip = itemRect
                let hoverAlpha = hoverAlpha(for: index)
                let selectionAlpha = selectionAlpha(for: index)
                let pulseAlpha = pulse(for: index)

                if selectionAlpha > 0.01 {
                    let animatedSelection = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, selectionColor.w * selectionAlpha)
                    appendRoundedRect(itemRect.insetBy(dx: 4, dy: 4), radius: 10, color: animatedSelection, clipRect: itemClip, to: &backgroundVertices)
                } else if hoverIndex == index {
                    let animatedHover = SIMD4<Float>(hoverColor.x, hoverColor.y, hoverColor.z, hoverColor.w * hoverAlpha)
                    appendRoundedRect(itemRect.insetBy(dx: 4, dy: 4), radius: 10, color: animatedHover, clipRect: itemClip, to: &backgroundVertices)
                }

                if pulseAlpha > 0.01 {
                    let pulseColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.35 * pulseAlpha)
                    let pulseRect = itemRect.insetBy(dx: 2, dy: 2).insetBy(dx: -2 * CGFloat(pulseAlpha), dy: -2 * CGFloat(pulseAlpha))
                    appendRoundedRect(pulseRect, radius: 12, color: pulseColor, clipRect: itemClip, to: &backgroundVertices)
                }

                let thumbRect = CGRect(
                    x: itemRect.midX - gridThumbnailSize.width / 2,
                    y: itemRect.minY + 12,
                    width: gridThumbnailSize.width,
                    height: gridThumbnailSize.height
                )
                if let thumbInfo = thumbnailInfo(for: file, size: gridThumbnailSize) {
                    appendQuad(rect: thumbRect, texRect: thumbInfo.texRect, color: SIMD4<Float>(1, 1, 1, 1), clipRect: itemClip, to: &thumbnailVertices)
                } else {
                    let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
                    var icon = IconSystem.icon(for: file, style: iconStyle)
                    if iconStyle == .monotone {
                        let config = NSImage.SymbolConfiguration(pointSize: DesignSystem.Layout.iconSizeMedium, weight: .regular)
                        icon = icon.withSymbolConfiguration(config) ?? icon
                        icon = icon.tinted(with: DesignSystem.Colors.textSecondary.nsColor)
                    }
                    let iconKey = iconCacheKey(for: file, style: iconStyle)
                    let iconInfo = iconAtlas.iconInfo(for: iconKey, image: icon, size: gridThumbnailSize)
                    appendQuad(rect: thumbRect, texRect: iconInfo.texRect, color: SIMD4<Float>(1, 1, 1, 1), clipRect: itemClip, to: &iconVertices)
                }

                let nameRect = CGRect(x: itemRect.minX + 6, y: itemRect.maxY - 30, width: itemRect.width - 12, height: 20)
                _ = appendText(file.name, in: nameRect, clipRect: itemRect, color: textPrimary, atlas: nameAtlas, to: &textVertices)
            }
            prefetchThumbnailsAround(visibleMin: visibleMinIndex, visibleMax: visibleMaxIndex, prefetchSize: gridThumbnailSize, aheadCount: grid.columns * 6)
        } else {
            let rowHeight = DesignSystem.Layout.rowHeight
            guard rowHeight > 0 else { return }
            let visibleStartRow = max(0, Int(scrollOffset / rowHeight))
            let visibleEndRow = min(files.count - 1, Int((scrollOffset + visibleHeight) / rowHeight))
            let overscanRows = 12
            let startRow = max(0, visibleStartRow - overscanRows)
            let endRow = min(files.count - 1, visibleEndRow + overscanRows)
            if files.isEmpty || endRow < startRow { return }
            visibleMinIndex = startRow
            visibleMaxIndex = endRow

            let metrics = FileListLayoutMetrics(
                bounds: CGRect(x: 0, y: 0, width: visibleWidth, height: rowHeight),
                showsPath: isFlattened,
                includeActions: false
            )

            for row in startRow...endRow {
                let file = files[row]
                var y = CGFloat(row) * rowHeight - scrollOffset
                let rowRect = CGRect(x: 0, y: y, width: visibleWidth, height: rowHeight)
                let rowClip = rowRect
                
                // Entry animation
                var entryAlpha: Float = 1.0
                if isEnteringDirectory {
                    let elapsed = CACurrentMediaTime() - directoryEntryStartTime
                    let stagger: Double = 0.03
                    let delay = Double(row - visibleStartRow) * stagger
                    let duration: Double = 0.4
                    
                    let progress = max(0, min(1.0, (elapsed - delay) / duration))
                    if progress < 1.0 {
                        let eased = Float(1.0 - pow(1.0 - progress, 3.0)) // cubic ease out
                        entryAlpha = eased
                        y += CGFloat((1.0 - eased) * 15.0) // Slide up from 15px down
                    } else if row == endRow && elapsed > (Double(endRow - visibleStartRow) * stagger + duration) {
                        // All visible items finished
                        // isEnteringDirectory = false // We'll clear it when everything's done
                    }
                }

                let hoverAlpha = hoverAlpha(for: row)
                let selectionAlpha = selectionAlpha(for: row)
                let pulseAlpha = pulse(for: row)
                
                let renderColor: (SIMD4<Float>) -> SIMD4<Float> = { color in
                    return SIMD4<Float>(color.x, color.y, color.z, color.w * entryAlpha)
                }

                if selectionAlpha > 0.01 {
                    let animatedSelection = renderColor(SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, selectionColor.w * selectionAlpha))
                    appendRoundedRect(CGRect(x: 6, y: y + 2, width: visibleWidth - 12, height: rowHeight - 4), radius: 6, color: animatedSelection, clipRect: rowClip, to: &backgroundVertices)
                } else if hoverIndex == row {
                    let animatedHover = renderColor(SIMD4<Float>(hoverColor.x, hoverColor.y, hoverColor.z, hoverColor.w * hoverAlpha))
                    appendRoundedRect(CGRect(x: 6, y: y + 2, width: visibleWidth - 12, height: rowHeight - 4), radius: 6, color: animatedHover, clipRect: rowClip, to: &backgroundVertices)
                }

                let iconHighlightAlpha = max(selectionAlpha * 0.5, hoverAlpha * 0.35)
                if iconHighlightAlpha > 0.01 {
                    let iconHighlightColor = renderColor(SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, iconHighlightAlpha))
                    let highlightRect = metrics.iconFrame.insetBy(dx: -4, dy: -3).offsetBy(dx: 0, dy: y)
                    appendRoundedRect(highlightRect, radius: 6, color: iconHighlightColor, clipRect: rowClip, to: &backgroundVertices)
                }

                if pulseAlpha > 0.01 {
                    let pulseColor = renderColor(SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.35 * pulseAlpha))
                    let pulseRect = rowRect.insetBy(dx: 4, dy: 1).insetBy(dx: -2 * CGFloat(pulseAlpha), dy: -1 * CGFloat(pulseAlpha))
                    appendRoundedRect(pulseRect, radius: 8, color: pulseColor, clipRect: rowClip, to: &backgroundVertices)
                }

                let iconRect = metrics.iconFrame.offsetBy(dx: 0, dy: y)
                if let thumbInfo = thumbnailInfo(for: file, size: thumbnailSize) {
                    appendQuad(rect: iconRect, texRect: thumbInfo.texRect, color: SIMD4<Float>(1, 1, 1, entryAlpha), clipRect: rowClip, to: &thumbnailVertices)
                } else {
                    let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
                    var icon = IconSystem.icon(for: file, style: iconStyle)
                    if iconStyle == .monotone {
                        let config = NSImage.SymbolConfiguration(pointSize: DesignSystem.Layout.iconSizeMedium, weight: .regular)
                        icon = icon.withSymbolConfiguration(config) ?? icon
                        icon = icon.tinted(with: DesignSystem.Colors.textSecondary.nsColor)
                    }

                    let iconKey = iconCacheKey(for: file, style: iconStyle)
                    let iconInfo = iconAtlas.iconInfo(for: iconKey, image: icon, size: metrics.iconFrame.size)
                    appendQuad(rect: iconRect, texRect: iconInfo.texRect, color: SIMD4<Float>(1, 1, 1, entryAlpha), clipRect: rowClip, to: &iconVertices)
                }

                let nameRect = metrics.nameFrame.offsetBy(dx: 0, dy: y)
                let nameClip = CGRect(x: nameRect.minX, y: rowRect.minY, width: nameRect.width, height: rowRect.height)
                _ = appendText(file.name, in: nameRect, clipRect: nameClip, color: renderColor(textPrimary), atlas: nameAtlas, to: &textVertices)

                let dateRect = metrics.dateFrame.offsetBy(dx: 0, dy: y)
                let dateClip = CGRect(x: dateRect.minX, y: rowRect.minY, width: dateRect.width, height: rowRect.height)
                _ = appendText(file.relativeDateString, in: dateRect, clipRect: dateClip, color: renderColor(textTertiary), atlas: secondaryAtlas, to: &secondaryVertices)

                let sizeRect = metrics.sizeFrame.offsetBy(dx: 0, dy: y)
                let sizeText = file.isDirectory ? "--" : file.humanSize
                let sizeClip = CGRect(x: sizeRect.minX, y: rowRect.minY, width: sizeRect.width, height: rowRect.height)
                _ = appendText(sizeText, in: sizeRect, clipRect: sizeClip, color: renderColor(textSecondary), atlas: secondaryAtlas, to: &secondaryVertices)

                if isFlattened {
                    let pathRect = metrics.pathFrame.offsetBy(dx: 0, dy: y)
                    let parent = file.url.deletingLastPathComponent().path
                    let base = baseDirectory?.path ?? ""
                    var relative = parent
                    if !base.isEmpty, parent.hasPrefix(base) {
                        relative = String(parent.dropFirst(base.count))
                        if relative.hasPrefix("/") { relative.removeFirst() }
                    }
                    let pathText = relative.isEmpty ? "—" : relative
                    let pathClip = CGRect(x: pathRect.minX, y: rowRect.minY, width: pathRect.width, height: rowRect.height)
                    _ = appendText(pathText, in: pathRect, clipRect: pathClip, color: renderColor(textTertiary), atlas: secondaryAtlas, to: &secondaryVertices)
                }
            }

            prefetchThumbnailsAround(visibleMin: visibleMinIndex, visibleMax: visibleMaxIndex, prefetchSize: thumbnailSize, aheadCount: 80)
        }

        // Drop hover entries for rows outside the viewport to keep map bounded.
        if !hoverSprings.isEmpty {
            for key in hoverSprings.keys where key < visibleMinIndex - 10 || key > visibleMaxIndex + 10 {
                hoverSprings.removeValue(forKey: key)
            }
        }
        if !selectionSprings.isEmpty {
            for key in selectionSprings.keys where key < visibleMinIndex - 10 || key > visibleMaxIndex + 10 {
                selectionSprings.removeValue(forKey: key)
            }
        }

        if let marquee = marqueeRect {
            let marqueeColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.18)
            appendQuad(rect: marquee, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: marqueeColor, clipRect: viewportClip, to: &backgroundVertices)
            let borderColor = SIMD4<Float>(selectionColor.x, selectionColor.y, selectionColor.z, 0.5)
            appendMarqueeBorder(marquee, color: borderColor, clipRect: viewportClip, to: &backgroundVertices)
        }

        if let crumb = hoverBreadcrumb, !crumb.isEmpty {
            lastBreadcrumb = crumb
            breadcrumbAlpha = approach(current: breadcrumbAlpha, target: 1.0, speed: 10.0)
        } else {
            breadcrumbAlpha = approach(current: breadcrumbAlpha, target: 0.0, speed: 8.0)
        }

        if let crumb = lastBreadcrumb, breadcrumbAlpha > 0.01 {
            appendBreadcrumb(crumb, alpha: breadcrumbAlpha, viewportClip: viewportClip, toBackground: &backgroundVertices, toText: &secondaryVertices)
        }

        if contentHeight > viewportClip.height + 1 {
            appendScrollbar(viewport: viewportClip, to: &backgroundVertices)
        }

        vertices.append(contentsOf: backgroundVertices)
        let backgroundCount = backgroundVertices.count
        vertices.append(contentsOf: thumbnailVertices)
        let thumbnailCount = thumbnailVertices.count
        vertices.append(contentsOf: iconVertices)
        let iconCount = iconVertices.count
        vertices.append(contentsOf: textVertices)
        let textCount = textVertices.count
        vertices.append(contentsOf: secondaryVertices)
        let secondaryCount = secondaryVertices.count

        batchCounts = BatchCounts(
            background: backgroundCount,
            thumbnails: thumbnailCount,
            icons: iconCount,
            text: textCount,
            secondaryText: secondaryCount
        )

        if !vertices.isEmpty {
            let count = min(vertices.count, vertexBuffer.length / MemoryLayout<Vertex>.stride)
            vertexBuffer.contents().copyMemory(from: vertices, byteCount: count * MemoryLayout<Vertex>.stride)
        }
    }

    private func appendText(_ text: String, in rect: CGRect, clipRect: CGRect, color: SIMD4<Float>, atlas: MetalGlyphAtlas, to vertices: inout [Vertex]) -> Int {
        guard !text.isEmpty else { return 0 }

        let glyphs = atlas.glyphs(for: text)
        let ellipsisGlyphs = atlas.getEllipsisGlyphs()
        let ellipsisWidth = atlas.getEllipsisWidth()
        let needsEllipsis = atlas.measureWidth(text) > rect.width
        let lineHeight = atlas.lineHeight
        let baseline = rect.minY + (rect.height - lineHeight) / 2 + atlas.ascent
        var x = rect.minX
        var count = 0

        for glyph in glyphs {
            let info = atlas.glyphInfo(for: glyph)
            let bbox = info.bbox
            let glyphX = x + bbox.origin.x
            let glyphY = baseline - bbox.maxY
            let glyphRect = CGRect(x: glyphX, y: glyphY, width: bbox.width, height: bbox.height)

            if bbox.isEmpty {
                x += info.advance
                continue
            }
            if glyphRect.maxX < rect.minX {
                x += info.advance
                continue
            }
            if needsEllipsis && glyphRect.maxX + ellipsisWidth > rect.maxX {
                // draw ellipsis and bail
                for eg in ellipsisGlyphs {
                    let eInfo = atlas.glyphInfo(for: eg)
                    let eBBox = eInfo.bbox
                    if eBBox.isEmpty {
                        x += eInfo.advance
                        continue
                    }
                    let eX = x + eBBox.origin.x
                    let eY = baseline - eBBox.maxY
                    let eRect = CGRect(x: eX, y: eY, width: eBBox.width, height: eBBox.height)
                    appendQuad(rect: eRect, texRect: eInfo.texRect, color: color, clipRect: clipRect, to: &vertices)
                    count += 6
                    x += eInfo.advance
                }
                break
            }

            appendQuad(rect: glyphRect, texRect: info.texRect, color: color, clipRect: clipRect, to: &vertices)
            count += 6
            x += info.advance
        }
        return count
    }

    private func appendQuad(rect: CGRect, texRect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let x = Float(rect.minX + renderOrigin.x)
        let y = Float(rect.minY + renderOrigin.y)
        let w = Float(rect.width)
        let h = Float(rect.height)

        let u0 = Float(texRect.minX)
        let v0 = Float(texRect.minY)
        let u1 = Float(texRect.maxX)
        let v1 = Float(texRect.maxY)

        let clip = SIMD4<Float>(
            Float(clipRect.minX + renderOrigin.x),
            Float(clipRect.minY + renderOrigin.y),
            Float(clipRect.width),
            Float(clipRect.height)
        )

        vertices.append(Vertex(position: [x, y], texCoord: [u0, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))

        vertices.append(Vertex(position: [x + w, y], texCoord: [u1, v0], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x + w, y + h], texCoord: [u1, v1], color: color, clipRect: clip))
        vertices.append(Vertex(position: [x, y + h], texCoord: [u0, v1], color: color, clipRect: clip))
    }

    private func appendRoundedRect(_ rect: CGRect, radius: CGFloat, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        appendQuad(rect: rect, texRect: CGRect(x: 0, y: 0, width: 1, height: 1), color: color, clipRect: clipRect, to: &vertices)
    }

    private func hoverAlpha(for row: Int) -> Float {
        let target: Float = (hoverIndex == row) ? 1.0 : 0.0
        var spring = hoverSprings[row] ?? Spring(value: 0, target: target, config: .snappy)
        spring.target = target
        spring.update(delta: Float(frameDelta))
        hoverSprings[row] = spring
        return spring.value
    }

    private func selectionAlpha(for row: Int) -> Float {
        let isSelected = selectedIndices.contains(row)
        let target: Float = isSelected ? 1.0 : 0.0
        
        // Use a slightly gentler spring for selection to feel more "weighty"
        var spring = selectionSprings[row] ?? Spring(value: target, target: target, config: .gentle)
        spring.target = target
        spring.update(delta: Float(frameDelta))
        selectionSprings[row] = spring
        return spring.value
    }

    private func pulse(for row: Int) -> Float {
        guard let start = pulseStartTimes[row] else { return 0 }
        let elapsed = CACurrentMediaTime() - start
        let duration: CFTimeInterval = 0.35
        if elapsed >= duration {
            pulseStartTimes.removeValue(forKey: row)
            return 0
        }
        let t = Float(elapsed / duration)
        let eased = pow(1.0 - t, 2.0)
        return eased
    }
    
    // Missing helper functions
    
    private func iconCacheKey(for file: FileMetadata, style: IconSystem.IconStyle) -> String {
        return "\(file.url.path)_\(style == .colored ? "c" : "m")"
    }

    private func thumbnailInfo(for file: FileMetadata, size: CGSize) -> MetalThumbnailAtlas.ThumbnailInfo? {
        let key = file.url.path
        if let info = thumbnailInfos[key] {
            return info
        }
        
        if !requestedThumbnails.contains(key) {
            requestedThumbnails.insert(key)
            // Request thumbnail generation...
             ThumbnailManager.shared.requestThumbnail(for: file.url, size: size) { [weak self] image in
                guard let self = self, let img = image else { return }
                self.thumbnailQueue.async {
                    self.pendingThumbnails.append((key, img, size))
                }
            }
        }
        return nil
    }

    private func processPendingThumbnails() {
        var items: [(String, NSImage, CGSize)] = []
        thumbnailQueue.sync {
            items = pendingThumbnails
            pendingThumbnails.removeAll()
        }
        
        for (key, image, size) in items {
            if let info = Optional(thumbnailAtlas.thumbnailInfo(for: key, image: image, size: size)) {
                thumbnailInfos[key] = info
            }
        }
    }

    // Prefetching logic...
    private func prefetchThumbnailsAround(visibleMin: Int, visibleMax: Int, prefetchSize: CGSize, aheadCount: Int) {
        let now = CACurrentMediaTime()
        if now - lastPrefetchTime < 0.1 { return }
        lastPrefetchTime = now
        
        let center = (visibleMin + visibleMax) / 2
        if abs(center - lastPrefetchAnchor) < 10 { return }
        lastPrefetchAnchor = center
        
        // Simple prefetch logic
        let start = max(0, visibleMin - aheadCount)
        let end = min(files.count - 1, visibleMax + aheadCount)
        
        for i in start...end {
            if i >= visibleMin && i <= visibleMax { continue } // Skip visible
            let file = files[i]
            _ = thumbnailInfo(for: file, size: prefetchSize)
        }
    }

    private func appendMarqueeBorder(_ rect: CGRect, color: SIMD4<Float>, clipRect: CGRect, to vertices: inout [Vertex]) {
        let t = CGFloat(1)
        let top = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: t)
        let bottom = CGRect(x: rect.minX, y: rect.maxY - t, width: rect.width, height: t)
        let left = CGRect(x: rect.minX, y: rect.minY, width: t, height: rect.height)
        let right = CGRect(x: rect.maxX - t, y: rect.minY, width: t, height: rect.height)
        
        appendQuad(rect: top, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: bottom, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: left, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
        appendQuad(rect: right, texRect: .zero, color: color, clipRect: clipRect, to: &vertices)
    }

    private func approach(current: Float, target: Float, speed: Float) -> Float {
        let dt = Float(frameDelta)
        let diff = target - current
        if abs(diff) < 0.001 { return target }
        return current + diff * min(1.0, dt * speed)
    }

    private func appendBreadcrumb(_ text: String, alpha: Float, viewportClip: CGRect, toBackground: inout [Vertex], toText: inout [Vertex]) {
        let padding: CGFloat = 8
        let height: CGFloat = 26
        let width = nameAtlas.measureWidth(text) + padding * 2
        
        // Center top
        let x = (viewportSize.width - width) / 2
        let y: CGFloat = 40
        let rect = CGRect(x: x, y: y, width: width, height: height)
        
        let bg = SIMD4<Float>(0.2, 0.2, 0.2, 0.9 * alpha)
        appendRoundedRect(rect, radius: 13, color: bg, clipRect: viewportClip, to: &toBackground)
        
        let textRect = CGRect(x: x + padding, y: y + 4, width: width - padding * 2, height: height - 8)
        let textColor = SIMD4<Float>(1, 1, 1, alpha)
        _ = appendText(text, in: textRect, clipRect: viewportClip, color: textColor, atlas: nameAtlas, to: &toText)
    }

    private func appendScrollbar(viewport: CGRect, to vertices: inout [Vertex]) {
        let trackHeight = viewport.height
        let thumbHeight = max(30, trackHeight * (viewport.height / contentHeight))
        let progress = scrollOffset / (contentHeight - viewport.height)
        let travel = trackHeight - thumbHeight - 8 // 4px padding top/bottom
        let y = 4 + travel * progress
        
        let rect = CGRect(x: viewport.width - 10, y: y, width: 6, height: thumbHeight)
        let color = SIMD4<Float>(0.5, 0.5, 0.5, 0.5)
        appendRoundedRect(rect, radius: 3, color: color, clipRect: viewport, to: &vertices)
    }
    
    private func gridLayout(for width: CGFloat) -> MetalListInteraction.GridLayout {
        let itemWidth: CGFloat = 140
        let itemHeight: CGFloat = 168
        let spacing: CGFloat = 16
        let available = width - spacing // at least one spacing
        let columns = max(1, Int(available / (itemWidth + spacing)))
        
        // Center the grid
        let totalWidth = CGFloat(columns) * itemWidth + CGFloat(columns - 1) * spacing
        let inset = max(spacing, (width - totalWidth) / 2)
        
        return MetalListInteraction.GridLayout(
            columns: columns,
            itemSize: CGSize(width: itemWidth, height: itemHeight),
            spacing: spacing,
            inset: inset
        )
    }
    
    // Helper to get static shader methods
    static func makePipeline(device: MTLDevice) -> MTLRenderPipelineState? {
        // Load from the module bundle (required for SwiftPM packages)
        guard let library = try? device.makeDefaultLibrary(bundle: Bundle.module) else {
            let msg = "MetalListRenderer: Failed to load Metal library from module bundle. Check Package.swift resources."
            DebugLogger.shared.log(msg)
            print("MetalListRenderer: Failed to load Metal library from module bundle.")
            print("MetalListRenderer: Shaders.metal must be in BetterFinderCore module resources.")
            return nil
        }
        
        guard let vertexFunction = library.makeFunction(name: "list_vertex"),
              let fragmentFunction = library.makeFunction(name: "list_fragment") else {
            DebugLogger.shared.log("MetalListRenderer: Failed to find shader functions 'list_vertex' or 'list_fragment'.")
            print("MetalListRenderer: Failed to find shader functions 'list_vertex' or 'list_fragment'.")
            return nil
        }
        
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertexFunction
        desc.fragmentFunction = fragmentFunction
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        
        do {
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            print("MetalListRenderer: Pipeline creation failed: \(error)")
            return nil
        }
    }

    
    static func makeSampler(device: MTLDevice) -> MTLSamplerState {
        let desc = MTLSamplerDescriptor()
        desc.minFilter = .linear
        desc.magFilter = .linear
        return device.makeSamplerState(descriptor: desc)!
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/Metal/MetalListScrollController.swift">
import AppKit

final class MetalListScrollController {
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var rowHeightProvider: (() -> CGFloat)?
    var onOffsetChanged: ((CGFloat) -> Void)?

    private(set) var offset: CGFloat = 0
    private var velocity: CGFloat = 0
    private var lastInputTime: CFTimeInterval = 0
    private var isUserInteracting = false

    func handleScrollWheel(_ event: NSEvent) {
        // Trackpads and Magic Mouse use precise deltas and handle their own momentum (phases)
        if event.hasPreciseScrollingDeltas {
            let delta = event.scrollingDeltaY
            applyDelta(-delta)
            
            // Check phases to know when user interaction actually ends
            if event.phase == .began || event.phase == .changed {
                isUserInteracting = true
            } else if event.phase == .ended || event.phase == .cancelled {
                isUserInteracting = false
            }
            // If in momentumPhase, system is driving. We set velocity to 0 to avoid interference.
            velocity = 0
        } else {
            // Traditional Mouse Wheel (discrete clicks)
            // Apply immediate movement for responsivness
            let scale: CGFloat = 10.0 // Multiplier for mouse wheel
            let delta = event.scrollingDeltaY * scale
            applyDelta(-delta)
            
            // Add custom momentum for "fling" effect
            // We use a simpler impulse model here
            let impulse = -delta * 50.0 
            // Blend new impulse with existing velocity (with some decay)
            velocity = (velocity * 0.5) + impulse
            
            isUserInteracting = false // Mice don't have "active" states like trackpads
        }
        
        lastInputTime = CACurrentMediaTime()
    }

    func step(_ dt: CFTimeInterval) {
        // If system is driving precise scrolling, we don't apply our physics
        if isUserInteracting {
            velocity = 0
            return
        }

        // Apply friction/decay to velocity
        if abs(velocity) < 0.1 {
            velocity = 0
            snapToRow(dt: dt)
            return
        }

        let deltaOffset = velocity * CGFloat(dt)
        applyDelta(deltaOffset)

        let decay: CGFloat = 0.92 // Slipperiness factor
        let decayFactor = pow(decay, CGFloat(dt * 60.0))
        velocity *= decayFactor

        // Snap when slow enough
        if abs(velocity) < 20 {
             // Stronger snap when stopping
             snapToRow(dt: dt)
        }
    }

    func clampOffset() {
        let maxOffset = max(0, contentHeight - viewportHeight)
        if offset > maxOffset {
            offset = maxOffset
            onOffsetChanged?(offset)
        } else if offset < 0 {
            offset = 0
            onOffsetChanged?(offset)
        }
    }

    private func applyDelta(_ delta: CGFloat) {
        let maxOffset = max(0, contentHeight - viewportHeight)
        
        // Rubber banding could be added here (allowing < 0 or > maxOffset with resistance)
        // For now, rigid clamping
        let next = min(max(offset + delta, 0), maxOffset)
        offset = next
        onOffsetChanged?(next)
    }

    private func snapToRow(dt: CFTimeInterval) {
        guard let rowHeight = rowHeightProvider?(), rowHeight > 0 else { return }
        let target = (offset / rowHeight).rounded() * rowHeight
        let diff = target - offset
        if abs(diff) < 0.5 { return }
        
        // Gentle snap
        let snapSpeed: CGFloat = 8.0
        let step = diff * min(1.0, CGFloat(dt) * snapSpeed)
        applyDelta(step)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/Metal/MetalThumbnailAtlas.swift">
import AppKit
import Metal

final class MetalThumbnailAtlas {
    struct ThumbnailInfo {
        let texRect: CGRect
        let size: CGSize
    }

    let texture: MTLTexture

    private enum BandKind {
        case small
        case large
    }

    private struct BandState {
        let originY: Int
        let cellSize: Int
        let columns: Int
        let rows: Int
        var nextSlot: Int = 0

        var capacity: Int { columns * rows }
    }

    private let atlasSize: Int
    private let scale: CGFloat
    private let padding: Int = 6
    private var data: Data
    private let context: CGContext
    private var cache: [String: ThumbnailInfo] = [:]
    private var smallBand: BandState
    private var largeBand: BandState

    init(device: MTLDevice, atlasSize: Int = 4096, scale: CGFloat = 2.0) {
        self.atlasSize = atlasSize
        self.scale = scale

        let bands = MetalThumbnailAtlas.makeBands(atlasSize: atlasSize, scale: scale)
        self.smallBand = bands.small
        self.largeBand = bands.large

        let bytesPerRow = atlasSize * 4
        self.data = Data(count: bytesPerRow * atlasSize)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        self.context = CGContext(
            data: data.withUnsafeMutableBytes { $0.baseAddress },
            width: atlasSize,
            height: atlasSize,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        context.translateBy(x: 0, y: CGFloat(atlasSize))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))

        let textureDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: atlasSize,
            height: atlasSize,
            mipmapped: false
        )
        textureDesc.usage = [.shaderRead]
        textureDesc.storageMode = .shared
        self.texture = device.makeTexture(descriptor: textureDesc)!
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )
    }

    func thumbnailInfo(for key: String, image: NSImage, size: CGSize) -> ThumbnailInfo {
        if let cached = cache[key] {
            return cached
        }

        let pixelWidth = max(1, Int(ceil(size.width * scale)))
        let pixelHeight = max(1, Int(ceil(size.height * scale)))
        let minSlotWidth = pixelWidth + padding * 2
        let minSlotHeight = pixelHeight + padding * 2

        let preferredBand = bandKind(for: pixelWidth, pixelHeight: pixelHeight)
        guard let slot = reserveSlot(preferred: preferredBand, minWidth: minSlotWidth, minHeight: minSlotHeight) else {
            resetAtlas()
            guard let resetSlot = reserveSlot(preferred: preferredBand, minWidth: minSlotWidth, minHeight: minSlotHeight) else {
                // Atlas too small for this thumbnail size class. Keep rendering path alive.
                let fallback = ThumbnailInfo(
                    texRect: CGRect(x: 0, y: 0, width: 1.0 / CGFloat(atlasSize), height: 1.0 / CGFloat(atlasSize)),
                    size: size
                )
                cache[key] = fallback
                return fallback
            }
            let info = drawAndUpload(image: image, size: size, pixelWidth: pixelWidth, pixelHeight: pixelHeight, slot: resetSlot)
            cache[key] = info
            return info
        }

        let info = drawAndUpload(image: image, size: size, pixelWidth: pixelWidth, pixelHeight: pixelHeight, slot: slot)
        cache[key] = info
        return info
    }

    func reset() {
        resetAtlas()
    }

    private func drawAndUpload(
        image: NSImage,
        size: CGSize,
        pixelWidth: Int,
        pixelHeight: Int,
        slot: CGRect
    ) -> ThumbnailInfo {
        let cellX = Int(slot.minX)
        let cellY = Int(slot.minY)
        let cellW = Int(slot.width)
        let cellH = Int(slot.height)

        let drawX = cellX + max(0, (cellW - pixelWidth) / 2)
        let drawY = cellY + max(0, (cellH - pixelHeight) / 2)
        let drawRect = CGRect(
            x: CGFloat(drawX),
            y: CGFloat(drawY),
            width: CGFloat(pixelWidth),
            height: CGFloat(pixelHeight)
        )

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: cellX, y: cellY, width: cellW, height: cellH))
        let nsGraphics = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsGraphics
        image.draw(in: drawRect)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        let offset = (cellY * bytesPerRow) + cellX * 4
        data.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            let region = MTLRegionMake2D(cellX, cellY, cellW, cellH)
            texture.replace(region: region, mipmapLevel: 0, withBytes: base.advanced(by: offset), bytesPerRow: bytesPerRow)
        }

        let texRect = CGRect(
            x: CGFloat(drawX) / CGFloat(atlasSize),
            y: CGFloat(drawY) / CGFloat(atlasSize),
            width: CGFloat(pixelWidth) / CGFloat(atlasSize),
            height: CGFloat(pixelHeight) / CGFloat(atlasSize)
        )
        return ThumbnailInfo(texRect: texRect, size: size)
    }

    private func bandKind(for pixelWidth: Int, pixelHeight: Int) -> BandKind {
        let longestEdge = max(pixelWidth, pixelHeight)
        return longestEdge <= smallBand.cellSize - padding * 2 ? .small : .large
    }

    private func reserveSlot(preferred: BandKind, minWidth: Int, minHeight: Int) -> CGRect? {
        if let slot = reserveSlot(in: preferred, minWidth: minWidth, minHeight: minHeight) {
            return slot
        }
        let fallback: BandKind = preferred == .small ? .large : .small
        return reserveSlot(in: fallback, minWidth: minWidth, minHeight: minHeight)
    }

    private func reserveSlot(in kind: BandKind, minWidth: Int, minHeight: Int) -> CGRect? {
        var band = (kind == .small) ? smallBand : largeBand
        guard minWidth <= band.cellSize, minHeight <= band.cellSize else { return nil }
        guard band.nextSlot < band.capacity else { return nil }

        let slot = band.nextSlot
        band.nextSlot += 1
        if kind == .small {
            smallBand = band
        } else {
            largeBand = band
        }

        let row = slot / band.columns
        let col = slot % band.columns
        let x = col * band.cellSize
        let y = band.originY + row * band.cellSize
        return CGRect(x: x, y: y, width: band.cellSize, height: band.cellSize)
    }

    private func resetAtlas() {
        cache.removeAll()
        smallBand.nextSlot = 0
        largeBand.nextSlot = 0

        context.saveGState()
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: atlasSize, height: atlasSize))
        context.restoreGState()

        let bytesPerRow = atlasSize * 4
        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasSize, atlasSize),
            mipmapLevel: 0,
            withBytes: data.withUnsafeBytes { $0.baseAddress! },
            bytesPerRow: bytesPerRow
        )
    }

    private static func makeBands(atlasSize: Int, scale: CGFloat) -> (small: BandState, large: BandState) {
        let smallCell = max(72, Int(ceil(32 * scale)) + 12)
        let largeCell = max(208, Int(ceil(96 * scale)) + 28)

        let reservedLargeHeight = max(largeCell, atlasSize / 3)
        let initialLargeRows = max(1, reservedLargeHeight / largeCell)
        let largeHeight = max(largeCell, initialLargeRows * largeCell)

        let smallHeight = max(smallCell, atlasSize - largeHeight)
        let smallRows = max(1, smallHeight / smallCell)
        let normalizedSmallHeight = smallRows * smallCell

        let largeOrigin = normalizedSmallHeight
        let remaining = max(largeCell, atlasSize - largeOrigin)
        let largeRows = max(1, remaining / largeCell)

        let smallColumns = max(1, atlasSize / smallCell)
        let largeColumns = max(1, atlasSize / largeCell)

        let smallBand = BandState(
            originY: 0,
            cellSize: smallCell,
            columns: smallColumns,
            rows: smallRows
        )
        let largeBand = BandState(
            originY: largeOrigin,
            cellSize: largeCell,
            columns: largeColumns,
            rows: largeRows
        )
        return (smallBand, largeBand)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/MetalFileListView.swift">
import AppKit
import MetalKit

final class MetalFileListView: NSView, FileListViewProtocol {
    weak var delegate: ModernFileListDelegate?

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

    override init(frame frameRect: NSRect) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            // Metal not available - this should never happen in practice,
            // but if it does, we need to fail gracefully
            fatalError("MetalFileListView requires Metal support. Use ModernFileListView instead.")
        }

        self.mtkView = MetalListMTKView(frame: .zero, device: device)
        self.renderer = MetalListRenderer(device: device)
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor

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
            case .list, .columns:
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
        case .list, .columns:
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
            delegate?.fileListDidChangeSelection(self)
        }
        if let doubleIndex = result.doubleClickIndex, doubleIndex >= 0, doubleIndex < files.count {
            renderer.triggerPulse(for: doubleIndex)
            delegate?.fileList(self, didDoubleClickFile: files[doubleIndex])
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
            delegate?.fileListDidChangeSelection(self)
        }
        renderer.marqueeRect = result.marqueeRect
    }

    private func handleMouseUp() {
        let result = interaction.handleMouseUp()
        if result.shouldOpenSelection {
            triggerPulseForSelection()
            delegate?.fileListDidRequestOpenSelection(self)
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
            delegate?.fileListDidRequestOpenSelection(self)
            return true
        }
        // ⌘⌫ — Move to Trash
        if event.keyCode == 51 && event.modifierFlags.contains(.command) {
            moveSelectionToTrash()
            return true
        }
        if event.keyCode == 51 { // Delete/Backspace
            delegate?.fileListDidRequestGoUp(self)
            return true
        }
        if event.keyCode == 49 { // Space
            // Quick Look
            if let file = selectedFile() {
                delegate?.fileList(self, didTriggerPreview: file)
                return true
            }
        }
        if event.keyCode == 34 && event.modifierFlags.contains(.command) { // ⌘I
            if let file = selectedFile() {
                delegate?.fileList(self, didRequestGetInfo: file)
                return true
            }
        }
        return false
    }

    @objc private func contextOpen() {
        delegate?.fileListDidRequestOpenSelection(self)
    }

    @objc private func contextReveal() {
        guard let file = selectedFile() else { return }
        delegate?.fileList(self, revealFile: file)
    }

    @objc private func contextCopyPath() {
        guard let file = selectedFile() else { return }
        delegate?.fileList(self, copyPathFor: file)
    }

    @objc private func contextSearch() {
        guard let file = selectedFile() else { return }
        delegate?.fileList(self, searchInFolder: file)
    }

    @objc private func contextPin() {
        guard let file = selectedFile() else { return }
        delegate?.fileList(self, pinFavorite: file)
    }

    @objc private func contextPinFlattened() {
        guard let file = selectedFile() else { return }
        delegate?.fileList(self, pinFlattenedRoot: file)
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
                // Remove trashed files from the list
                await MainActor.run {
                    let trashedPaths = Set(urls.map { $0.path })
                    let remaining = files.filter { !trashedPaths.contains($0.url.path) }
                    setFiles(remaining)
                    interaction.reset()
                    renderer.selectedIndices = []
                    delegate?.fileListDidChangeSelection(self)
                }
            }
        }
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

</file>

<file path="Sources/BetterFinderCore/Views/Modern/ModernFileListView.swift">
import AppKit

final class ModernFileListView: NSView {

    // MARK: - UI Components
    private let headerView = FileListHeaderView()
    private let scrollView = NSScrollView()
    private let collectionView = FileListCollectionView()
    private let collectionLayout = NSCollectionViewFlowLayout()

    // MARK: - Data
    private var files: [FileMetadata] = []
    weak var delegate: ModernFileListDelegate?
    private var contextIndex: Int = -1
    private var mouseSelectionTriggered = false
    private var isFlattened = false
    private var baseDirectory: URL?
    private var displayMode: FileListDisplayMode = .list
    private var headerHeightConstraint: NSLayoutConstraint?
    private var isApplyingLayout = false
    private var pendingLayoutInvalidation = false
    private var lastLayoutWidth: CGFloat = -1
    private var lastLayoutMode: FileListDisplayMode = .list

    private var sortDescriptor: NSSortDescriptor? = NSSortDescriptor(
        key: "name",
        ascending: true,
        selector: #selector(NSString.localizedStandardCompare(_:))
    )

    // MARK: - Init
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.setShowsPath(isFlattened)
        addSubview(headerView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        addSubview(scrollView)

        collectionLayout.scrollDirection = .vertical
        collectionLayout.minimumLineSpacing = 2
        collectionLayout.minimumInteritemSpacing = 0
        collectionLayout.sectionInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        collectionView.collectionViewLayout = collectionLayout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [DesignSystem.Colors.background.nsColor]
        collectionView.frame = scrollView.bounds
        collectionView.autoresizingMask = [.width, .height]
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(FileListItem.self, forItemWithIdentifier: FileListItem.identifier)
        collectionView.registerForDraggedTypes([.fileURL])
        collectionView.keyHandler = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        collectionView.mouseDownHandler = { [weak self] event in
            self?.handleMouseDown(event)
        }

        scrollView.documentView = collectionView

        headerHeightConstraint = headerView.heightAnchor.constraint(equalToConstant: 24)
        headerHeightConstraint?.isActive = true

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    override func layout() {
        super.layout()
        guard !isApplyingLayout else { return }
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        let width = sanitizedDimension(
            bounds.width,
            fallback: scrollView.contentSize.width,
            upperBound: 16_384
        )
        let widthChanged = abs(width - lastLayoutWidth) >= 1
        let modeChanged = displayMode != lastLayoutMode
        guard widthChanged || modeChanged else { return }
        lastLayoutWidth = width
        lastLayoutMode = displayMode

        var didChangeItemSize = false
        switch displayMode {
        case .list, .columns:
            let itemHeight = sanitizedDimension(
                DesignSystem.Layout.rowHeight,
                fallback: 44,
                upperBound: 1_024
            )
            collectionLayout.minimumLineSpacing = 2
            collectionLayout.minimumInteritemSpacing = 0
            collectionLayout.sectionInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            didChangeItemSize = applyLayoutItemSize(width: width, height: itemHeight)
        case .grid:
            let inset: CGFloat = 16
            let spacing: CGFloat = 16
            let targetWidth = min(
                512,
                max(
                    48,
                    sanitizedDimension(
                        SettingsManager.shared.gridIconSize,
                        fallback: 140,
                        upperBound: 512
                    )
                )
            )
            let available = sanitizedDimension(
                width - inset * 2,
                fallback: width,
                upperBound: 16_384
            )
            let columns = max(1, Int((available + spacing) / (targetWidth + spacing)))
            let usedSpacing = CGFloat(columns - 1) * spacing
            let actualWidth = sanitizedDimension(
                (available - usedSpacing) / CGFloat(columns),
                fallback: targetWidth,
                upperBound: 1_024
            )
            let itemHeight = sanitizedDimension(
                actualWidth + 28,
                fallback: 64,
                upperBound: 2_048
            )
            collectionLayout.minimumLineSpacing = spacing
            collectionLayout.minimumInteritemSpacing = spacing
            collectionLayout.sectionInset = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
            didChangeItemSize = applyLayoutItemSize(width: actualWidth, height: itemHeight)
        }
        if didChangeItemSize {
            requestLayoutInvalidation()
        }
    }

    // MARK: - Public API
    func setFiles(_ files: [FileMetadata]) {
        self.files = sort(files: files, descriptor: sortDescriptor)
        collectionView.reloadData()
    }

    func setFlattened(_ enabled: Bool, baseDirectory: URL) {
        isFlattened = enabled
        self.baseDirectory = baseDirectory
        headerView.setShowsPath(enabled)
        collectionView.reloadData()
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        headerView.isHidden = (mode == .grid)
        headerHeightConstraint?.constant = (mode == .grid) ? 0 : 24
        needsLayout = true
        requestLayoutInvalidation()
    }

    func selectedFile() -> FileMetadata? {
        guard let index = collectionView.selectionIndexPaths.first?.item,
              index >= 0, index < files.count else { return nil }
        return files[index]
    }

    func selectedFiles() -> [FileMetadata] {
        let indices = collectionView.selectionIndexPaths.map { $0.item }
        return indices.compactMap { idx in
            guard idx >= 0 && idx < files.count else { return nil }
            return files[idx]
        }
    }

    func resetFiles() {
        files.removeAll()
        collectionView.reloadData()
    }

    func appendFiles(_ newFiles: [FileMetadata]) {
        guard !newFiles.isEmpty else { return }
        let sortedNew = sort(files: newFiles, descriptor: sortDescriptor)

        guard !files.isEmpty else {
            files = sortedNew
            collectionView.reloadData()
            return
        }

        var merged: [FileMetadata] = []
        merged.reserveCapacity(files.count + sortedNew.count)
        var inserted = IndexSet()

        var i = 0
        var j = 0

        while i < files.count || j < sortedNew.count {
            if j >= sortedNew.count {
                merged.append(files[i])
                i += 1
                continue
            }
            if i >= files.count {
                inserted.insert(merged.count)
                merged.append(sortedNew[j])
                j += 1
                continue
            }

            if isOrderedBefore(sortedNew[j], files[i], descriptor: sortDescriptor) {
                inserted.insert(merged.count)
                merged.append(sortedNew[j])
                j += 1
            } else {
                merged.append(files[i])
                i += 1
            }
        }

        files = merged
        let indexPaths = inserted.map { IndexPath(item: $0, section: 0) }
        collectionView.performBatchUpdates {
            collectionView.insertItems(at: Set(indexPaths))
        }
    }

    // MARK: - Sorting
    private func sort(files: [FileMetadata], descriptor: NSSortDescriptor?) -> [FileMetadata] {
        guard let descriptor else {
            return files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return files.sorted { isOrderedBefore($0, $1, descriptor: descriptor) }
    }

    private func isOrderedBefore(_ a: FileMetadata, _ b: FileMetadata, descriptor: NSSortDescriptor?) -> Bool {
        guard let descriptor else {
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        let ascending = descriptor.ascending
        switch descriptor.key {
        case "name":
            let res = a.name.localizedStandardCompare(b.name)
            return ascending ? (res == .orderedAscending) : (res == .orderedDescending)
        case "size":
            if a.size == b.size {
                let res = a.name.localizedStandardCompare(b.name)
                return res == .orderedAscending
            }
            return ascending ? (a.size < b.size) : (a.size > b.size)
        case "modificationDate":
            if a.modificationDate == b.modificationDate {
                let res = a.name.localizedStandardCompare(b.name)
                return res == .orderedAscending
            }
            return ascending ? (a.modificationDate < b.modificationDate) : (a.modificationDate > b.modificationDate)
        default:
            let res = a.name.localizedStandardCompare(b.name)
            return res == .orderedAscending
        }
    }

    // MARK: - Input Handling
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
            delegate?.fileListDidRequestOpenSelection(self)
            return true
        }
        if event.keyCode == 51 { // Delete/Backspace
            delegate?.fileListDidRequestGoUp(self)
            return true
        }
        if event.keyCode == 49 { // Space
            if let file = selectedFile() {
                delegate?.fileList(self, didTriggerPreview: file)
                return true
            }
        }
        if event.keyCode == 34 && event.modifierFlags.contains(.command) { // ⌘I
            if let file = selectedFile() {
                delegate?.fileList(self, didRequestGetInfo: file)
                return true
            }
        }
        return false
    }

    private func handleMouseDown(_ event: NSEvent) {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift) {
            mouseSelectionTriggered = false
        } else {
            mouseSelectionTriggered = true
        }
    }

    // MARK: - Context Menu
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let collectionPoint = collectionView.convert(point, from: self)
        guard let indexPath = collectionView.indexPathForItem(at: collectionPoint) else { return nil }
        contextIndex = indexPath.item
        collectionView.selectItems(at: [indexPath], scrollPosition: [])

        let file = files[indexPath.item]
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(contextOpen), keyEquivalent: "")
        menu.addItem(withTitle: "Reveal in Finder", action: #selector(contextReveal), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Path", action: #selector(contextCopyPath), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Tags...", action: #selector(contextEditTags), keyEquivalent: "")
        if file.isDirectory {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Search in Folder", action: #selector(contextSearch), keyEquivalent: "")
            menu.addItem(withTitle: "Pin to Favorites", action: #selector(contextPin), keyEquivalent: "")
            menu.addItem(withTitle: "Pin as Flattened Root", action: #selector(contextPinFlattened), keyEquivalent: "")
        }
        menu.items.forEach { $0.target = self }
        return menu
    }

    @objc private func contextOpen() {
        delegate?.fileListDidRequestOpenSelection(self)
    }

    @objc private func contextReveal() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, revealFile: files[contextIndex])
    }

    @objc private func contextCopyPath() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, copyPathFor: files[contextIndex])
    }

    @objc private func contextSearch() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, searchInFolder: files[contextIndex])
    }

    @objc private func contextPin() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, pinFavorite: files[contextIndex])
    }

    @objc private func contextPinFlattened() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, pinFlattenedRoot: files[contextIndex])
    }
    
    private var tagPopover: TagEditorPopover?
    
    @objc private func contextEditTags() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        let file = files[contextIndex]
        
        let indexPath = IndexPath(item: contextIndex, section: 0)
        guard let itemView = collectionView.item(at: indexPath)?.view else { return }
        
        tagPopover = TagEditorPopover()
        tagPopover?.show(for: [file.url], relativeTo: itemView.bounds, of: itemView)
    }
}

extension ModernFileListView: FileListViewProtocol {}

// MARK: - CollectionView DataSource & Delegate
extension ModernFileListView: NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        files.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: FileListItem.identifier, for: indexPath)
        guard let fileItem = item as? FileListItem else { return item }

        let file = files[indexPath.item]
        fileItem.configure(
            file: file,
            showsPath: isFlattened,
            baseDirectory: baseDirectory,
            onReveal: { [weak self] in
                guard let self else { return }
                self.delegate?.fileList(self, revealFile: file)
            },
            onCopy: { [weak self] in
                guard let self else { return }
                self.delegate?.fileList(self, copyPathFor: file)
            },
            onOpenInRightPane: { [weak self] in
                guard let self else { return }
                self.delegate?.fileList(self, openInSecondaryPane: file)
            },
            onDoubleClick: { [weak self] in
                guard let self else { return }
                self.delegate?.fileList(self, didDoubleClickFile: file)
            }
        )
        fileItem.view.toolTip = tooltip(for: file)
        return fileItem
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        delegate?.fileListDidChangeSelection(self)
        if mouseSelectionTriggered && SettingsManager.shared.openOnSingleClick {
            delegate?.fileListDidRequestOpenSelection(self)
        }
        mouseSelectionTriggered = false
    }

    func collectionView(_ collectionView: NSCollectionView,
                        layout collectionViewLayout: NSCollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> NSSize {
        switch displayMode {
        case .grid:
            let itemSize = collectionLayout.itemSize
            let width = sanitizedDimension(itemSize.width, fallback: 120, upperBound: 1_024)
            let height = sanitizedDimension(itemSize.height, fallback: 148, upperBound: 2_048)
            return NSSize(width: width, height: height)
        case .list, .columns:
            let itemSize = collectionLayout.itemSize
            let width = sanitizedDimension(
                itemSize.width,
                fallback: collectionView.bounds.width,
                upperBound: 16_384
            )
            let height = sanitizedDimension(
                itemSize.height,
                fallback: DesignSystem.Layout.rowHeight,
                upperBound: 1_024
            )
            return NSSize(width: width, height: height)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let fileURL = files[indexPath.item].url
        return fileURL as NSURL
    }

    func collectionView(_ collectionView: NSCollectionView,
                        validateDrop draggingInfo: NSDraggingInfo,
                        proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let allowed = delegate?.fileList(self, validateDrop: draggingInfo) ?? []
        if allowed.isEmpty { return [] }
        proposedDropOperation.pointee = .on
        return allowed
    }

    func collectionView(_ collectionView: NSCollectionView,
                        acceptDrop draggingInfo: NSDraggingInfo,
                        indexPath: IndexPath,
                        dropOperation: NSCollectionView.DropOperation) -> Bool {
        delegate?.fileList(self, acceptDrop: draggingInfo) ?? false
    }

    private func tooltip(for file: FileMetadata) -> String {
        let sizeString = file.isDirectory ? "--" : FileListItemView.tooltipSizeFormatter.string(fromByteCount: file.size)
        let dateString = FileListItemView.tooltipDateFormatter.localizedString(for: file.modificationDate, relativeTo: Date())

        return [
            "Name: \(file.name)",
            "Kind: \(file.type)",
            "Size: \(sizeString)",
            "Modified: \(dateString)",
            "Path: \(file.url.path)"
        ].joined(separator: "\n")
    }
}

private extension ModernFileListView {
    func sanitizedDimension(_ value: CGFloat, fallback: CGFloat = 1, upperBound: CGFloat = 16_384) -> CGFloat {
        let safeFallback = fallback.isFinite ? fallback : 1
        let raw = value.isFinite ? value : safeFallback
        let safe = raw.isFinite ? raw : 1
        return min(upperBound, max(1, floor(safe)))
    }

    @discardableResult
    func applyLayoutItemSize(width: CGFloat, height: CGFloat) -> Bool {
        let safeWidth = sanitizedDimension(width, fallback: 1, upperBound: 16_384)
        let safeHeight = sanitizedDimension(height, fallback: 1, upperBound: 2_048)
        let safeSize = NSSize(width: safeWidth, height: safeHeight)
        
        let current = collectionLayout.itemSize
        if abs(current.width - safeSize.width) > 0.1 || abs(current.height - safeSize.height) > 0.1 {
            collectionLayout.itemSize = safeSize
            return true
        }
        return false
    }

    func requestLayoutInvalidation() {
        guard !pendingLayoutInvalidation else { return }
        pendingLayoutInvalidation = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLayoutInvalidation = false
            self.collectionView.collectionViewLayout?.invalidateLayout()
        }
    }
}

// MARK: - Support Views
final class FileListCollectionView: NSCollectionView {
    var keyHandler: ((NSEvent) -> Bool)?
    var mouseDownHandler: ((NSEvent) -> Void)?

    override func keyDown(with event: NSEvent) {
        if let handled = keyHandler?(event), handled {
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownHandler?(event)
        super.mouseDown(with: event)
    }
}

final class FileListItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("FileListItem")

    private var rowView: FileListItemView { view as! FileListItemView }

    override func loadView() {
        view = FileListItemView()
    }

    func configure(file: FileMetadata,
                   showsPath: Bool,
                   baseDirectory: URL?,
                   onReveal: @escaping () -> Void,
                   onCopy: @escaping () -> Void,
                   onOpenInRightPane: @escaping () -> Void,
                   onDoubleClick: @escaping () -> Void) {
        rowView.configure(file: file, showsPath: showsPath, baseDirectory: baseDirectory)
        rowView.onReveal = onReveal
        rowView.onCopy = onCopy
        rowView.onOpenInRightPane = onOpenInRightPane
        rowView.onDoubleClick = onDoubleClick
    }

    override var isSelected: Bool {
        didSet { rowView.isSelectedRow = isSelected }
    }
}

final class FileListItemView: NSView {
    static let tooltipDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
    static let tooltipSizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var onReveal: (() -> Void)?
    var onCopy: (() -> Void)?
    var onOpenInRightPane: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let actionsStack = NSStackView()

    private var showsPath = false
    private var baseDirectory: URL?
    private var tracking: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet { updateHoverState() }
    }

    var isSelectedRow: Bool = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        wantsLayer = true

        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        nameLabel.font = DesignSystem.Typography.bodyMedium.nsFont
        nameLabel.textColor = DesignSystem.Colors.textPrimary.nsColor
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        dateLabel.font = DesignSystem.Typography.bodySmall.nsFont
        dateLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        dateLabel.lineBreakMode = .byTruncatingTail
        addSubview(dateLabel)

        sizeLabel.font = DesignSystem.Typography.bodySmall.nsFont
        sizeLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        sizeLabel.lineBreakMode = .byTruncatingTail
        addSubview(sizeLabel)

        pathLabel.font = DesignSystem.Typography.bodySmall.nsFont
        pathLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        pathLabel.lineBreakMode = .byTruncatingTail
        addSubview(pathLabel)

        actionsStack.orientation = .horizontal
        actionsStack.spacing = 6
        actionsStack.addArrangedSubview(iconButton(systemName: "arrow.up.forward.app", action: #selector(revealFile)))
        actionsStack.addArrangedSubview(iconButton(systemName: "doc.on.doc", action: #selector(copyPath)))
        actionsStack.addArrangedSubview(iconButton(systemName: "rectangle.split.2x1", action: #selector(openInRightPane)))
        actionsStack.isHidden = true
        addSubview(actionsStack)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        tracking = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        if let tracking { addTrackingArea(tracking) }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isSelectedRow {
            DesignSystem.Colors.selection.nsColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
        } else if isHovered {
            DesignSystem.Colors.surfaceHover.nsColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
        }
    }

    override func layout() {
        super.layout()
        let metrics = FileListLayoutMetrics(bounds: bounds, showsPath: showsPath, includeActions: true)

        iconView.frame = metrics.iconFrame
        nameLabel.frame = metrics.nameFrame
        dateLabel.frame = metrics.dateFrame
        sizeLabel.frame = metrics.sizeFrame
        actionsStack.frame = metrics.actionsFrame
        pathLabel.frame = metrics.pathFrame
        pathLabel.isHidden = !showsPath
    }

    func configure(file: FileMetadata, showsPath: Bool, baseDirectory: URL?) {
        self.showsPath = showsPath
        self.baseDirectory = baseDirectory

        let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
        iconView.image = IconSystem.icon(for: file, style: iconStyle)
        if iconStyle == .monotone {
            iconView.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        } else {
            iconView.contentTintColor = nil
        }

        nameLabel.stringValue = file.name
        dateLabel.stringValue = file.relativeDateString
        sizeLabel.stringValue = file.isDirectory ? "--" : file.humanSize

        if showsPath {
            let parent = file.url.deletingLastPathComponent().path
            let base = baseDirectory?.path ?? ""
            var relative = parent
            if !base.isEmpty, parent.hasPrefix(base) {
                relative = String(parent.dropFirst(base.count))
                if relative.hasPrefix("/") { relative.removeFirst() }
            }
            pathLabel.stringValue = relative.isEmpty ? "—" : relative
        }
        needsLayout = true
    }

    private func updateHoverState() {
        actionsStack.isHidden = !isHovered
        needsDisplay = true
    }

    private func iconButton(systemName: String, action: Selector) -> NSButton {
        let button = NSButton()
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.image = NSImage(systemSymbolName: systemName, accessibilityDescription: nil)
        button.contentTintColor = DesignSystem.Colors.textTertiary.nsColor
        button.target = self
        button.action = action
        return button
    }

    @objc private func revealFile() { onReveal?() }
    @objc private func copyPath() { onCopy?() }
    @objc private func openInRightPane() { onOpenInRightPane?() }
}

final class FileListHeaderView: NSView {
    private let nameLabel = NSTextField(labelWithString: "NAME")
    private let dateLabel = NSTextField(labelWithString: "DATE MODIFIED")
    private let sizeLabel = NSTextField(labelWithString: "SIZE")
    private let pathLabel = NSTextField(labelWithString: "PATH")
    private var showsPath = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor

        let labels = [nameLabel, dateLabel, sizeLabel, pathLabel]
        for label in labels {
            label.font = DesignSystem.Typography.labelSmall.nsFont
            label.textColor = DesignSystem.Colors.textTertiary.nsColor
            addSubview(label)
        }
        pathLabel.isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        DesignSystem.Colors.surfaceBase.nsColor.setFill()
        dirtyRect.fill()

        let lineColor = DesignSystem.Colors.separator.nsColor
        lineColor.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        path.move(to: NSPoint(x: 0, y: 0.5))
        path.line(to: NSPoint(x: bounds.width, y: 0.5))
        path.stroke()
    }

    override func layout() {
        super.layout()
        let metrics = FileListLayoutMetrics(bounds: bounds, showsPath: showsPath, includeActions: false)
        nameLabel.frame = metrics.nameFrame
        dateLabel.frame = metrics.dateFrame
        sizeLabel.frame = metrics.sizeFrame
        pathLabel.frame = metrics.pathFrame
        pathLabel.isHidden = !showsPath
    }

    func setShowsPath(_ show: Bool) {
        showsPath = show
        needsLayout = true
        needsDisplay = true
    }
}

struct FileListLayoutMetrics {
    let bounds: CGRect
    let showsPath: Bool
    let includeActions: Bool

    let iconFrame: CGRect
    let nameFrame: CGRect
    let dateFrame: CGRect
    let sizeFrame: CGRect
    let pathFrame: CGRect
    let actionsFrame: CGRect

    init(bounds: CGRect, showsPath: Bool, includeActions: Bool) {
        self.bounds = bounds
        self.showsPath = showsPath
        self.includeActions = includeActions

        let leftPadding: CGFloat = 10
        let rightPadding: CGFloat = 10
        let iconSize: CGFloat = DesignSystem.Layout.iconSizeMedium
        let iconSpacing: CGFloat = 8
        let columnSpacing: CGFloat = 12
        let dateWidth: CGFloat = 140
        let sizeWidth: CGFloat = 90
        let pathWidth: CGFloat = showsPath ? 220 : 0
        let actionsWidth: CGFloat = includeActions ? 60 : 0

        var rightX = bounds.width - rightPadding
        if showsPath {
            let x = rightX - pathWidth
            pathFrame = CGRect(x: x, y: 0, width: pathWidth, height: bounds.height)
            rightX = x - columnSpacing
        } else {
            pathFrame = .zero
        }

        let sizeX = rightX - sizeWidth
        sizeFrame = CGRect(x: sizeX, y: 0, width: sizeWidth, height: bounds.height)
        rightX = sizeX - columnSpacing

        let dateX = rightX - dateWidth
        dateFrame = CGRect(x: dateX, y: 0, width: dateWidth, height: bounds.height)
        rightX = dateX - columnSpacing

        let actionsX = rightX - actionsWidth
        actionsFrame = CGRect(x: actionsX, y: 0, width: actionsWidth, height: bounds.height)
        rightX = actionsX - columnSpacing

        let iconX = leftPadding
        iconFrame = CGRect(x: iconX, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)

        let nameX = iconX + iconSize + iconSpacing
        let nameWidth = max(80, rightX - nameX)
        nameFrame = CGRect(x: nameX, y: 0, width: nameWidth, height: bounds.height)
    }
}

// MARK: - Delegate Protocol
protocol ModernFileListDelegate: AnyObject {
    func fileListDidChangeSelection(_ fileList: FileListViewProtocol)
    func fileList(_ fileList: FileListViewProtocol, didDoubleClickFile file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, didTriggerPreview file: FileMetadata)
    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol)
    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol)
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, didToggleFlattened enabled: Bool)
    func fileList(_ fileList: FileListViewProtocol, saveFlattenedSearch query: String, root: URL)
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata)
    // Drag & Drop
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool
}

extension ModernFileListDelegate {
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation { return [] }
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool { return false }
    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol) {}
    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol) {}
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, didToggleFlattened enabled: Bool) {}
    func fileList(_ fileList: FileListViewProtocol, saveFlattenedSearch query: String, root: URL) {}
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata) {}
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/ModernPathBar.swift">
import AppKit

class ModernPathBar: NSView {
    
    private let stackView = NSStackView()
    private let scrollView = NSScrollView()
    private let controlsStack = NSStackView()
    private let flattenButton = NSButton()
    
    private var currentURL: URL?
    weak var delegate: ModernPathBarDelegate?
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
        
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = DesignSystem.Spacing.xxs
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        scrollView.documentView = stackView
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        
        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = DesignSystem.Spacing.xs
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        
        flattenButton.setButtonType(.toggle)
        flattenButton.isBordered = false
        flattenButton.image = NSImage(systemSymbolName: "square.stack.3d.down.right", accessibilityDescription: "Flattened")
        flattenButton.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        flattenButton.target = self
        flattenButton.action = #selector(flattenToggled)
        flattenButton.toolTip = "Flattened Folder Mode"
        controlsStack.addArrangedSubview(flattenButton)
        
        addSubview(scrollView)
        addSubview(controlsStack)
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.md),
            scrollView.trailingAnchor.constraint(equalTo: controlsStack.leadingAnchor, constant: -DesignSystem.Spacing.sm),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            controlsStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            controlsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.md),
            
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor)
        ])
    }
    
    func setURL(_ url: URL) {
        currentURL = url
        rebuildPath()
    }

    func setFlattenedEnabled(_ enabled: Bool) {
        flattenButton.state = enabled ? .on : .off
        flattenButton.contentTintColor = enabled
            ? DesignSystem.Colors.primary.nsColor
            : DesignSystem.Colors.textSecondary.nsColor
    }
    
    private func rebuildPath() {
        guard let url = currentURL else { return }
        
        // Clear existing
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        // Build path components
        var components: [URL] = []
        var current = url
        
        while current.path != "/" {
            components.insert(current, at: 0)
            current = current.deletingLastPathComponent()
        }
        components.insert(URL(fileURLWithPath: "/"), at: 0)
        
        for (index, componentURL) in components.enumerated() {
            let isLast = index == components.count - 1
            
            let segment = PathSegmentView(
                name: componentURL.path == "/" ? "Macintosh HD" : componentURL.lastPathComponent,
                url: componentURL,
                isLast: isLast
            )
            
            segment.onTap = { [weak self] in
                guard let self = self else { return }
                self.delegate?.pathBar(self, didSelectURL: componentURL)
            }
            
            stackView.addArrangedSubview(segment)
            
            if !isLast {
                let chevron = NSImageView()
                chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
                chevron.contentTintColor = DesignSystem.Colors.textTertiary.nsColor
                stackView.addArrangedSubview(chevron)
            }
        }
    }

    @objc private func flattenToggled() {
        let enabled = flattenButton.state == .on
        setFlattenedEnabled(enabled)
        delegate?.pathBarDidToggleFlattened(self, enabled: enabled)
    }
}

class PathSegmentView: NSView {
    
    private let label = NSTextField(labelWithString: "")
    private let url: URL
    var onTap: (() -> Void)?
    
    private var isHovered = false
    private let isLast: Bool
    
    init(name: String, url: URL, isLast: Bool) {
        self.url = url
        self.isLast = isLast
        super.init(frame: .zero)
        
        label.stringValue = name
        label.font = isLast
            ? DesignSystem.Typography.bodyMedium.nsFont.withWeight(.semibold)
            : DesignSystem.Typography.bodySmall.nsFont
        label.textColor = isLast
            ? DesignSystem.Colors.textPrimary.nsColor
            : DesignSystem.Colors.textSecondary.nsColor
        label.translatesAutoresizingMaskIntoConstraints = false
        
        addSubview(label)
        
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.sm
        
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: DesignSystem.Spacing.xxs),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.xs),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.xs),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -DesignSystem.Spacing.xxs)
        ])
        
        setupTracking()
        setupGesture()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupTracking() {
        guard !isLast else { return }
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
    }
    
    private func setupGesture() {
        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
    }
    
    @objc private func handleClick() {
        onTap?()
    }
    
    override func mouseEntered(with event: NSEvent) {
        guard !isLast else { return }
        isHovered = true
        updateAppearance(animated: false)
    }
    
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance(animated: false)
    }
    
    private func updateAppearance(animated: Bool) {
        if isLast {
            layer?.backgroundColor = NSColor.clear.cgColor
            return
        }
        layer?.backgroundColor = isHovered
            ? DesignSystem.Colors.surfaceHover.nsColor.cgColor
            : NSColor.clear.cgColor
    }
}

protocol ModernPathBarDelegate: AnyObject {
    func pathBar(_ pathBar: ModernPathBar, didSelectURL url: URL)
    func pathBarDidToggleFlattened(_ pathBar: ModernPathBar, enabled: Bool)
}

extension ModernPathBarDelegate {
    func pathBarDidToggleFlattened(_ pathBar: ModernPathBar, enabled: Bool) {}
}

extension NSFont {
    func withWeight(_ weight: NSFont.Weight) -> NSFont {
        return NSFont.systemFont(ofSize: pointSize, weight: weight)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/Modern/ModernSidebarView.swift">
import AppKit

class ModernSidebarView: NSView {
    
    private let scrollView = NSScrollView()
    private let stackView = NSStackView()
    private let headerView = NSView()
    private let headerLabel = NSTextField(labelWithString: "BROWSE")
    private let headerToggle = NSButton()
    private weak var selectedItemView: SidebarItemView?
    
    private var favoritesSection: SidebarSection!
    private var recentsSection: SidebarSection!
    private var flattenedSection: SidebarSection!
    private var flattenedSearchesSection: SidebarSection!
    private var placesSection: SidebarSection!
    
    weak var delegate: ModernSidebarDelegate?
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
        loadSections()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
        
        // Header
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.font = DesignSystem.Typography.labelSmall.nsFont
        headerLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        headerLabel.alignment = .left
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        
        headerToggle.setButtonType(.toggle)
        headerToggle.isBordered = false
        headerToggle.image = NSImage(systemSymbolName: "square.stack.3d.down.right", accessibilityDescription: "Flattened")
        headerToggle.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        headerToggle.translatesAutoresizingMaskIntoConstraints = false
        headerToggle.target = self
        headerToggle.action = #selector(toggleFlattened)
        headerToggle.toolTip = "Flattened Folder Mode"
        
        headerView.addSubview(headerLabel)
        headerView.addSubview(headerToggle)
        addSubview(headerView)
        
        // Stack for sections
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = DesignSystem.Spacing.lg
        stackView.edgeInsets = NSEdgeInsets(
            top: DesignSystem.Spacing.md,
            left: DesignSystem.Spacing.sm,
            bottom: DesignSystem.Spacing.md,
            right: DesignSystem.Spacing.sm
        )
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        scrollView.documentView = stackView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        
        addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 32),
            
            headerLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: DesignSystem.Spacing.md),
            headerLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            
            headerToggle.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -DesignSystem.Spacing.md),
            headerToggle.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            headerToggle.widthAnchor.constraint(equalToConstant: 18),
            headerToggle.heightAnchor.constraint(equalToConstant: 18),
            
            scrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.widthAnchor)
        ])
    }
    
    private func loadSections() {
        // Favorites
        favoritesSection = SidebarSection(title: "FAVORITES")
        favoritesSection.delegate = self
        stackView.addArrangedSubview(favoritesSection)
        
        // Recents - shows recently visited folders
        recentsSection = SidebarSection(title: "RECENTS")
        recentsSection.delegate = self
        stackView.addArrangedSubview(recentsSection)

        // Flattened Roots
        flattenedSection = SidebarSection(title: "FLATTENED")
        flattenedSection.delegate = self
        stackView.addArrangedSubview(flattenedSection)

        // Flattened Searches
        flattenedSearchesSection = SidebarSection(title: "FLATTENED SEARCHES")
        flattenedSearchesSection.delegate = self
        stackView.addArrangedSubview(flattenedSearchesSection)
        
        // Places
        placesSection = SidebarSection(title: "PLACES")
        placesSection.delegate = self
        
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let rootURL = URL(fileURLWithPath: "/")
        let rootName = (try? rootURL.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
        
        let places: [(String, URL, String)] = [
            (rootName, rootURL, "internaldrive.fill"),
            ("Desktop", home.appendingPathComponent("Desktop"), "desktopcomputer"),
            ("Documents", home.appendingPathComponent("Documents"), "doc.text.fill"),
            ("Downloads", home.appendingPathComponent("Downloads"), "arrow.down.circle.fill"),
            ("Applications", URL(fileURLWithPath: "/Applications"), "app.fill"),
            ("Trash", TrashManager.shared.trashURL, "trash")
        ]
        
        for (name, url, icon) in places {
            let item = SidebarItem(name: name, url: url, iconName: icon, opensFlattened: false, searchQuery: nil, isTrash: name == "Trash")
            placesSection.addItem(item)
        }
        
        stackView.addArrangedSubview(placesSection)
        
        // Load saved items
        loadFavorites()
        loadRecents()
        loadFlattenedRoots()
        loadFlattenedSearches()
        
        // Observe recents changes
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRecents), name: .recentLocationsDidChange, object: nil)
    }
    
    private func loadFavorites() {
        if let data = UserDefaults.standard.array(forKey: "Favorites") as? [String] {
            for path in data {
                let url = URL(fileURLWithPath: path)
                let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
                favoritesSection.addItem(item)
            }
        }
    }
    
    private func loadRecents() {
        recentsSection.clearItems()
        for url in RecentLocationsManager.shared.recentLocations {
            let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "clock", opensFlattened: false, searchQuery: nil)
            recentsSection.addItem(item)
        }
    }
    
    @objc private func reloadRecents() {
        loadRecents()
    }

    private func loadFlattenedRoots() {
        if let data = UserDefaults.standard.array(forKey: "FlattenedRoots") as? [String] {
            for path in data {
                let url = URL(fileURLWithPath: path)
                let item = SidebarItem(
                    name: url.lastPathComponent,
                    url: url,
                    iconName: "square.stack.3d.down.right",
                    opensFlattened: true,
                    searchQuery: nil
                )
                flattenedSection.addItem(item)
            }
        }
    }

    private func loadFlattenedSearches() {
        if let data = UserDefaults.standard.array(forKey: "FlattenedSearches") as? [[String: String]] {
            for entry in data {
                guard let root = entry["root"], let query = entry["query"] else { continue }
                let url = URL(fileURLWithPath: root)
                let item = SidebarItem(
                    name: query,
                    url: url,
                    iconName: "magnifyingglass",
                    opensFlattened: true,
                    searchQuery: query
                )
                flattenedSearchesSection.addItem(item)
            }
        }
    }
    
    func addFavorite(url: URL) {
        let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
        favoritesSection.addItem(item)
        saveFavorites()
    }

    func addFlattenedRoot(url: URL) {
        if flattenedSection.items.contains(where: { $0.url.path == url.path }) {
            return
        }
        let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "square.stack.3d.down.right", opensFlattened: true, searchQuery: nil)
        flattenedSection.addItem(item)
        saveFlattenedRoots()
    }

    func addFlattenedSearch(root: URL, query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if flattenedSearchesSection.items.contains(where: { $0.searchQuery == trimmed && $0.url.path == root.path }) {
            return
        }
        let item = SidebarItem(
            name: trimmed,
            url: root,
            iconName: "magnifyingglass",
            opensFlattened: true,
            searchQuery: trimmed
        )
        flattenedSearchesSection.addItem(item)
        saveFlattenedSearches()
    }

    func setFlattenedEnabled(_ enabled: Bool) {
        headerToggle.state = enabled ? .on : .off
        headerToggle.contentTintColor = enabled
            ? DesignSystem.Colors.primary.nsColor
            : DesignSystem.Colors.textSecondary.nsColor
    }
    
    private func saveFavorites() {
        let paths = favoritesSection.items.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: "Favorites")
        NotificationCenter.default.post(name: .favoritesDidChange, object: nil)
    }
    
    private func saveFlattenedRoots() {
        let paths = flattenedSection.items.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: "FlattenedRoots")
        NotificationCenter.default.post(name: .flattenedRootsDidChange, object: nil)
    }
    
    private func saveFlattenedSearches() {
        let entries: [[String: String]] = flattenedSearchesSection.items.compactMap { item in
            guard let query = item.searchQuery else { return nil }
            return [
                "root": item.url.path,
                "query": query
            ]
        }
        UserDefaults.standard.set(entries, forKey: "FlattenedSearches")
        NotificationCenter.default.post(name: .flattenedRootsDidChange, object: nil)
    }
    
    @objc private func toggleFlattened() {
        let enabled = headerToggle.state == .on
        setFlattenedEnabled(enabled)
        delegate?.sidebarDidToggleFlattened(self, enabled: enabled)
    }
}

// MARK: - Sidebar Section
class SidebarSection: NSView {
    
    let title: String
    private let headerLabel = NSTextField(labelWithString: "")
    private let stackView = NSStackView()
    
    var items: [SidebarItem] = []
    weak var delegate: SidebarSectionDelegate?
    
    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false
        
        // Header
        let headerAttributes: [NSAttributedString.Key: Any] = [
            .font: DesignSystem.Typography.labelSmall.nsFont,
            .foregroundColor: DesignSystem.Colors.textTertiary.nsColor,
            .kern: 0.4
        ]
        headerLabel.attributedStringValue = NSAttributedString(
            string: title.uppercased(),
            attributes: headerAttributes
        )
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerLabel)
        
        // Stack
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = DesignSystem.Spacing.xxs
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)
        
        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: topAnchor),
            headerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.md),
            headerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.md),
            
            stackView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: DesignSystem.Spacing.xs),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
    
    func addItem(_ item: SidebarItem) {
        items.append(item)
        
        let itemView = SidebarItemView(item: item)
        itemView.onTap = { [weak self, weak itemView] in
            guard let self = self, let itemView = itemView else { return }
            self.delegate?.sidebarSection(self, didSelectItem: item, view: itemView)
        }
        
        stackView.addArrangedSubview(itemView)
        itemView.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
    }
    
    func clearItems() {
        items.removeAll()
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }
}

// MARK: - Sidebar Item
struct SidebarItem {
    let name: String
    let url: URL
    let iconName: String
    let opensFlattened: Bool
    let searchQuery: String?
    var isTrash: Bool = false
}

class SidebarItemView: NSView {
    
    private let item: SidebarItem
    private let iconView = NSImageView()
    private let labelView = NSTextField(labelWithString: "")
    
    var onTap: (() -> Void)?
    private var isHovered = false
    var isSelected: Bool = false {
        didSet { updateAppearance(animated: false) }
    }
    
    init(item: SidebarItem) {
        self.item = item
        super.init(frame: .zero)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.md
        layer?.masksToBounds = true
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        
        // Icon
        iconView.image = NSImage(systemSymbolName: item.iconName, accessibilityDescription: nil)
        iconView.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        
        // Label
        labelView.stringValue = item.name
        labelView.font = DesignSystem.Typography.bodyMedium.nsFont
        labelView.textColor = DesignSystem.Colors.textPrimary.nsColor
        labelView.lineBreakMode = .byTruncatingTail
        labelView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labelView)
        
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: DesignSystem.Layout.sidebarRowHeight),
            
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.sm),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: DesignSystem.Layout.iconSizeSmall),
            iconView.heightAnchor.constraint(equalToConstant: DesignSystem.Layout.iconSizeSmall),
            
            labelView.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: DesignSystem.Spacing.xs),
            labelView.centerYAnchor.constraint(equalTo: centerYAnchor),
            labelView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.sm)
        ])
        
        setupTracking()
        setupGesture()
        updateAppearance(animated: false)
    }
    
    private func setupTracking() {
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
    }
    
    private func setupGesture() {
        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
    }
    
    @objc private func handleClick() {
        onTap?()
    }
    
    override func rightMouseDown(with event: NSEvent) {
        guard item.isTrash else {
            super.rightMouseDown(with: event)
            return
        }
        
        let menu = NSMenu()
        let emptyItem = NSMenuItem(title: "Empty Trash", action: #selector(emptyTrash), keyEquivalent: "")
        emptyItem.target = self
        menu.addItem(emptyItem)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    
    @objc private func emptyTrash() {
        TrashManager.shared.emptyTrash()
    }
    
    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance(animated: false)
    }
    
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance(animated: false)
    }
    
    private func updateAppearance(animated: Bool) {
        if isSelected {
            layer?.backgroundColor = DesignSystem.Colors.selection.nsColor.cgColor
        } else if isHovered {
            layer?.backgroundColor = DesignSystem.Colors.surfaceHover.nsColor.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        
        if isSelected {
            labelView.textColor = DesignSystem.Colors.textPrimary.nsColor
            iconView.contentTintColor = DesignSystem.Colors.primary.nsColor
        } else {
            labelView.textColor = DesignSystem.Colors.textPrimary.nsColor
            iconView.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        }
    }
}

// MARK: - Delegates
protocol ModernSidebarDelegate: AnyObject {
    func sidebar(_ sidebar: ModernSidebarView, didSelectURL url: URL, flattened: Bool, searchQuery: String?)
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool)
}

extension ModernSidebarDelegate {
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool) {}
}

protocol SidebarSectionDelegate: AnyObject {
    func sidebarSection(_ section: SidebarSection, didSelectItem item: SidebarItem, view: SidebarItemView)
}

extension ModernSidebarView: SidebarSectionDelegate {
    func sidebarSection(_ section: SidebarSection, didSelectItem item: SidebarItem, view: SidebarItemView) {
        if selectedItemView !== view {
            selectedItemView?.isSelected = false
            view.isSelected = true
            selectedItemView = view
        }
        delegate?.sidebar(self, didSelectURL: item.url, flattened: item.opensFlattened, searchQuery: item.searchQuery)
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/PaneContainerController.swift">
import AppKit

final class PaneContainerController: NSViewController {
    
    enum LayoutMode: String {
        case single
        case dual
    }
    
    enum Orientation: String {
        case vertical
        case horizontal
    }
    
    private let splitController = NSSplitViewController()
    private let leadingPane: PaneController
    private let trailingPane: PaneController
    
    private enum ActivePane {
        case leading
        case trailing
    }
    private var activePane: ActivePane = .leading
    
    private var trailingItem: NSSplitViewItem?
    private var layoutMode: LayoutMode = .single
    private var orientation: Orientation = .vertical
    private var flattenedMode: Bool = false
    private var displayMode: FileListDisplayMode = .list
    private var hasRegisteredSplitResizeObserver = false
    
    init(initialDirectory: URL, delegate: FileListControllerDelegate?) {
        self.leadingPane = PaneController(position: .leading, initialDirectory: initialDirectory, delegate: delegate)
        self.trailingPane = PaneController(position: .trailing, initialDirectory: initialDirectory, delegate: delegate)
        super.init(nibName: nil, bundle: nil)
        loadSavedLayout()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor
        
        addChild(splitController)
        splitController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(splitController.view)
        
        NSLayoutConstraint.activate([
            splitController.view.topAnchor.constraint(equalTo: view.topAnchor),
            splitController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        configureSplit()
        wirePaneFocus()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        registerSplitResizeObserverIfNeeded()
    }
    
    private func configureSplit() {
        splitController.splitView.isVertical = (orientation == .vertical)
        splitController.splitView.dividerStyle = .thin
        
        let leadingItem = NSSplitViewItem(viewController: leadingPane)
        leadingItem.minimumThickness = 360
        splitController.addSplitViewItem(leadingItem)
        
        if layoutMode == .dual {
            let trailing = NSSplitViewItem(viewController: trailingPane)
            trailing.minimumThickness = 360
            splitController.addSplitViewItem(trailing)
            trailingItem = trailing
        }
        
        applySavedSplit()
    }
    
    func activeFileListController() -> FileListController? {
        switch activePane {
        case .leading:
            return leadingPane.activeFileListController()
        case .trailing:
            return trailingPane.activeFileListController()
        }
    }

    func setFileDelegate(_ delegate: FileListControllerDelegate?) {
        leadingPane.setFileDelegate(delegate)
        trailingPane.setFileDelegate(delegate)
    }
    
    func openDirectory(_ url: URL, inNewTab: Bool) {
        if inNewTab {
            leadingPane.openDirectory(url, inNewTab: true)
        } else {
            activeFileListController()?.loadDirectory(url)
            if activePane == .leading {
                leadingPane.updateActiveTabLabel(for: url)
            } else {
                trailingPane.updateActiveTabLabel(for: url)
            }
        }
    }
    
    func openDirectoryInNewTab(_ url: URL) {
        leadingPane.openDirectory(url, inNewTab: true)
    }
    
    func openDirectoryInTrailingPane(_ url: URL) {
        ensureDualMode()
        setActive(.trailing)
        trailingPane.openDirectory(url, inNewTab: false)
    }

    func setFlattenedMode(_ enabled: Bool) {
        flattenedMode = enabled
        leadingPane.setFlattenedMode(enabled)
        trailingPane.setFlattenedMode(enabled)
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        leadingPane.setDisplayMode(mode)
        trailingPane.setDisplayMode(mode)
    }
    
    func newTab() {
        leadingPane.newTab()
    }
    
    func closeTab() {
        leadingPane.closeTab()
    }
    
    func toggleSecondPane() {
        layoutMode = (layoutMode == .single) ? .dual : .single
        rebuildSplit()
    }
    
    func setOrientation(_ orientation: Orientation) {
        self.orientation = orientation
        rebuildSplit()
    }
    
    func currentLayoutMode() -> LayoutMode {
        layoutMode
    }
    
    func currentOrientation() -> Orientation {
        orientation
    }
    
    private func rebuildSplit() {
        splitController.splitViewItems.forEach { splitController.removeSplitViewItem($0) }
        trailingItem = nil
        configureSplit()
        wirePaneFocus()
        saveLayout()
    }
    
    private func ensureDualMode() {
        if layoutMode != .dual {
            layoutMode = .dual
            rebuildSplit()
        }
    }

    private func wirePaneFocus() {
        leadingPane.onActivate = { [weak self] in
            self?.setActive(.leading)
        }
        trailingPane.onActivate = { [weak self] in
            self?.setActive(.trailing)
        }
        setActive(activePane)
    }
    
    private func setActive(_ pane: ActivePane) {
        activePane = pane
        leadingPane.setActive(pane == .leading)
        trailingPane.setActive(pane == .trailing && layoutMode == .dual)
    }
    
    private func loadSavedLayout() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "PaneLayoutMode"),
           let mode = LayoutMode(rawValue: raw) {
            layoutMode = mode
        }
        if let raw = defaults.string(forKey: "PaneOrientation"),
           let orient = Orientation(rawValue: raw) {
            orientation = orient
        }
    }
    
    private func applySavedSplit() {
        let defaults = UserDefaults.standard
        let ratio = defaults.double(forKey: "PaneSplitRatio")
        guard ratio > 0, ratio < 1 else { return }
        let total = splitController.splitView.bounds.width
        let pos = total * ratio
        if splitController.splitView.isVertical {
            splitController.splitView.setPosition(pos, ofDividerAt: 0)
        } else {
            let totalHeight = splitController.splitView.bounds.height
            splitController.splitView.setPosition(totalHeight * ratio, ofDividerAt: 0)
        }
    }
    
    private func saveLayout() {
        let defaults = UserDefaults.standard
        defaults.set(layoutMode.rawValue, forKey: "PaneLayoutMode")
        defaults.set(orientation.rawValue, forKey: "PaneOrientation")
        
        if splitController.splitViewItems.count > 1 {
            let total = splitController.splitView.isVertical ? splitController.splitView.bounds.width : splitController.splitView.bounds.height
            guard total > 0 else { return }
            let pos: CGFloat
            if splitController.splitView.isVertical {
                pos = splitController.splitView.subviews.first?.frame.width ?? 0
            } else {
                pos = splitController.splitView.subviews.first?.frame.height ?? 0
            }
            defaults.set(pos / total, forKey: "PaneSplitRatio")
        }
    }

    private func registerSplitResizeObserverIfNeeded() {
        guard !hasRegisteredSplitResizeObserver else { return }
        hasRegisteredSplitResizeObserver = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSplitResize),
            name: NSSplitView.didResizeSubviewsNotification,
            object: splitController.splitView
        )
    }

    @objc private func handleSplitResize(_ notification: Notification) {
        saveLayout()
    }

    deinit {
        NotificationCenter.default.removeObserver(
            self,
            name: NSSplitView.didResizeSubviewsNotification,
            object: splitController.splitView
        )
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/PaneController.swift">
import AppKit

final class PaneController: NSViewController {
    
    enum Position {
        case leading
        case trailing
    }
    
    private let tabController = NSTabViewController()
    private let position: Position
    private weak var fileDelegate: FileListControllerDelegate?
    private var flattenedMode: Bool = false
    private var displayMode: FileListDisplayMode = .list
    var onActivate: (() -> Void)?
    
    private let borderView = NSView()

    var debugTabViewType: NSTabView.TabType {
        tabController.tabView.tabViewType
    }

    var debugTabCount: Int {
        tabController.tabViewItems.count
    }
    
    init(position: Position, initialDirectory: URL, delegate: FileListControllerDelegate?) {
        self.position = position
        self.fileDelegate = delegate
        super.init(nibName: nil, bundle: nil)
        setupTabs(initialDirectory: initialDirectory)
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor
        
        borderView.translatesAutoresizingMaskIntoConstraints = false
        borderView.wantsLayer = true
        borderView.layer?.cornerRadius = 8
        borderView.layer?.borderWidth = 0
        borderView.layer?.borderColor = DesignSystem.Colors.separator.nsColor.cgColor
        view.addSubview(borderView)
        
        addChild(tabController)
        tabController.view.translatesAutoresizingMaskIntoConstraints = false
        borderView.addSubview(tabController.view)
        
        NSLayoutConstraint.activate([
            borderView.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            borderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            borderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            borderView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
            
            tabController.view.topAnchor.constraint(equalTo: borderView.topAnchor),
            tabController.view.leadingAnchor.constraint(equalTo: borderView.leadingAnchor),
            tabController.view.trailingAnchor.constraint(equalTo: borderView.trailingAnchor),
            tabController.view.bottomAnchor.constraint(equalTo: borderView.bottomAnchor)
        ])
        
        let click = NSClickGestureRecognizer(target: self, action: #selector(didClickPane))
        view.addGestureRecognizer(click)
    }
    
    private func setupTabs(initialDirectory: URL) {
        // Stability mode: prefer classic tab rendering and hide tabs when a single tab is open.
        tabController.tabStyle = .unspecified
        tabController.canPropagateSelectedChildViewControllerTitle = false
        tabController.tabView.drawsBackground = false
        updateTabPresentation()
        openDirectory(initialDirectory, inNewTab: true)
    }
    
    func activeFileListController() -> FileListController? {
        let index = tabController.selectedTabViewItemIndex
        guard tabController.tabViewItems.indices.contains(index) else { return nil }
        return tabController.tabViewItems[index].viewController as? FileListController
    }

    func setFileDelegate(_ delegate: FileListControllerDelegate?) {
        fileDelegate = delegate
        for item in tabController.tabViewItems {
            if let controller = item.viewController as? FileListController {
                controller.delegate = delegate
                controller.onDirectoryChanged = { [weak self] newURL in
                    self?.updateActiveTabLabel(for: newURL)
                }
            }
        }
    }
    
    func setActive(_ active: Bool) {
        borderView.layer?.borderWidth = active ? 1 : 0
        borderView.layer?.borderColor = (active ? DesignSystem.Colors.separator.nsColor : NSColor.clear).cgColor
    }

    func setFlattenedMode(_ enabled: Bool) {
        flattenedMode = enabled
        for item in tabController.tabViewItems {
            if let controller = item.viewController as? FileListController {
                controller.setFlattenedMode(enabled)
            }
        }
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        for item in tabController.tabViewItems {
            if let controller = item.viewController as? FileListController {
                controller.setDisplayMode(mode)
            }
        }
    }
    
    @objc private func didClickPane() {
        onActivate?()
    }
    
    func openDirectory(_ url: URL, inNewTab: Bool) {
        if inNewTab || tabController.tabViewItems.isEmpty {
            let controller = FileListController(directory: url)
            controller.setFlattenedMode(flattenedMode)
            controller.setDisplayMode(displayMode)
            controller.delegate = fileDelegate
            controller.onDirectoryChanged = { [weak self] newURL in
                self?.updateActiveTabLabel(for: newURL)
            }
            let tab = NSTabViewItem(viewController: controller)
            tab.label = tabLabel(for: url)
            tabController.addTabViewItem(tab)
            tabController.selectedTabViewItemIndex = tabController.tabViewItems.count - 1
            updateTabPresentation()
        } else {
            activeFileListController()?.loadDirectory(url)
            updateActiveTabLabel(for: url)
        }
    }
    
    func newTab() {
        if let active = activeFileListController()?.currentDirectoryURL() {
            openDirectory(active, inNewTab: true)
        }
    }
    
    func closeTab() {
        guard tabController.tabViewItems.count > 1 else { return }
        let index = tabController.selectedTabViewItemIndex
        guard tabController.tabViewItems.indices.contains(index) else { return }
        tabController.removeTabViewItem(tabController.tabViewItems[index])
        updateTabPresentation()
    }
    
    func updateActiveTabLabel(for url: URL) {
        let index = tabController.selectedTabViewItemIndex
        guard tabController.tabViewItems.indices.contains(index) else { return }
        tabController.tabViewItems[index].label = tabLabel(for: url)
    }
    
    private func tabLabel(for url: URL) -> String {
        let name = url.lastPathComponent
        return name.isEmpty ? url.path : name
    }

    private func updateTabPresentation() {
        let tabCount = tabController.tabViewItems.count
        tabController.tabView.tabViewType = tabCount <= 1 ? .noTabsNoBorder : .topTabsBezelBorder
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/PreviewPanel.swift">
import AppKit
import Quartz
import AVKit
import UniformTypeIdentifiers

class PreviewPanel: NSView {
    
    private let titleLabel = NSTextField(labelWithString: "No Selection")
    private let detailLabel = NSTextField(labelWithString: "")
    
    private let qlView = QLPreviewView()
    private let playerView = AVPlayerView()
    private let thumbnailView = NSImageView()
    
    private var currentPlayer: AVPlayer?
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        
        // Setup QL
        qlView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(qlView)
        
        // Setup AV (Hidden by default)
        playerView.translatesAutoresizingMaskIntoConstraints = false
        playerView.controlsStyle = .inline
        playerView.isHidden = true
        addSubview(playerView)
        
        // Thumbnail overlay (for instant preview)
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.imageScaling = .scaleProportionallyUpOrDown
        thumbnailView.isHidden = true
        addSubview(thumbnailView)
        
        // Labels
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .boldSystemFont(ofSize: 16)
        titleLabel.alignment = .center
        addSubview(titleLabel)
        
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        addSubview(detailLabel)
        
        NSLayoutConstraint.activate([
            // QL
            qlView.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            qlView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            qlView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            qlView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -20),
            
            // AV (Same frame as QL)
            playerView.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            playerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            playerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            playerView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -20),
            
            // Thumbnail (same frame)
            thumbnailView.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            thumbnailView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            thumbnailView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            thumbnailView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -20),
            
            // Labels
            titleLabel.bottomAnchor.constraint(equalTo: detailLabel.topAnchor, constant: -8),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            
            detailLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            detailLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            detailLabel.heightAnchor.constraint(equalToConstant: 16)
        ])
    }
    
    func update(with item: FileMetadata) {
        titleLabel.stringValue = item.name
        detailLabel.stringValue = item.humanSize
        thumbnailView.isHidden = true
        thumbnailView.image = nil
        
        let targetSize = CGSize(
            width: max(200, bounds.width - 40),
            height: max(200, bounds.height - 140)
        )
        if ThumbnailManager.shared.supportsThumbnail(for: item.url) {
            ThumbnailManager.shared.requestThumbnail(for: item.url, size: targetSize) { [weak self] image in
                guard let self, let image else { return }
                self.thumbnailView.image = image
                self.thumbnailView.isHidden = false
            }
        }
        
        let extensionsForAV = ["mp4", "mov", "m4v", "mp3", "wav", "m4a"]
        let ext = item.url.pathExtension.lowercased()
        
        if extensionsForAV.contains(ext) {
            // SHOW AV PLAYER
            qlView.isHidden = true
            qlView.previewItem = nil // Unload QL
            
            playerView.isHidden = false
            
            // Stop previous
            currentPlayer?.pause()
            currentPlayer = nil
            
            let player = AVPlayer(url: item.url)
            player.pause() // ENSURE PAUSED at start
            playerView.player = player
            currentPlayer = player
            
        } else {
            // SHOW QUICK LOOK
            playerView.isHidden = true
            currentPlayer?.pause()
            currentPlayer = nil
            playerView.player = nil
            
            qlView.isHidden = false
            qlView.previewItem = item.url as QLPreviewItem
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/PreviewViewController.swift">
import AppKit

class PreviewViewController: NSViewController {
    
    // The view is our existing PreviewPanel class
    private let previewPanel = PreviewPanel()
    
    override func loadView() {
        self.view = previewPanel
    }
    
    func update(with item: FileMetadata?) {
        if let item = item {
            previewPanel.isHidden = false
            previewPanel.update(with: item)
        } else {
            // Optional: hide or clear
            // previewPanel.isHidden = true 
        }
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/ProgressPanelController.swift">
import AppKit
import Combine

/// Window controller for displaying file operation progress
public final class ProgressPanelController: NSWindowController {
    
    private let progressIndicator = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let fileLabel = NSTextField(labelWithString: "")
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    
    private var progress: FileOperationProgress?
    private var updateTimer: Timer?
    
    public init() {
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "File Operation"
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.center()
        
        super.init(window: window)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        guard let contentView = window?.contentView else { return }
        
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        
        statusLabel.font = .boldSystemFont(ofSize: 13)
        statusLabel.textColor = .labelColor
        stack.addArrangedSubview(statusLabel)
        
        fileLabel.font = .systemFont(ofSize: 11)
        fileLabel.textColor = .secondaryLabelColor
        fileLabel.lineBreakMode = .byTruncatingMiddle
        stack.addArrangedSubview(fileLabel)
        
        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(progressIndicator)
        
        cancelButton.target = self
        cancelButton.action = #selector(cancelButtonTapped)
        stack.addArrangedSubview(cancelButton)
        
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -20),
            progressIndicator.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }
    
    public func show(progress: FileOperationProgress) {
        self.progress = progress
        window?.title = progress.operationType.rawValue
        
        updateUI()
        
        // Poll for updates
        updateTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updateUI()
        }
        
        showWindow(nil)
    }
    
    private func updateUI() {
        guard let progress = progress else { return }
        
        progressIndicator.doubleValue = progress.overallProgress
        statusLabel.stringValue = progress.statusText
        fileLabel.stringValue = progress.currentFileName
        
        if progress.isComplete || progress.isCancelled {
            updateTimer?.invalidate()
            updateTimer = nil
            close()
        }
    }
    
    @objc private func cancelButtonTapped() {
        progress?.cancel()
        updateTimer?.invalidate()
        updateTimer = nil
        close()
    }
}

</file>

<file path="Sources/BetterFinderCore/Views/SettingsWindowController.swift">
import AppKit
import Combine

class SettingsWindowController: NSWindowController {
    
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 550, height: 450),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.center()
        self.init(window: window)
        self.contentViewController = SettingsTabViewController()
    }
}

// MARK: - Tab View Controller

class SettingsTabViewController: NSViewController {
    
    private let tabView = NSTabView()
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 550, height: 450))
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        tabView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabView)
        
        NSLayoutConstraint.activate([
            tabView.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            tabView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            tabView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        
        // General tab
        let generalTab = NSTabViewItem(identifier: "general")
        generalTab.label = "General"
        generalTab.view = GeneralSettingsView()
        tabView.addTabViewItem(generalTab)
        
        // Hotkeys tab
        let hotkeysTab = NSTabViewItem(identifier: "hotkeys")
        hotkeysTab.label = "Hotkeys"
        hotkeysTab.view = HotkeysSettingsView()
        tabView.addTabViewItem(hotkeysTab)
    }
}

// MARK: - General Settings

class GeneralSettingsView: NSView {
    
    private let manager = SettingsManager.shared
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupUI() {
        let grid = NSGridView(views: [])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        addSubview(grid)
        
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: centerXAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 20)
        ])
        
        // --- Appearance ---
        let themeLabel = NSTextField(labelWithString: "Appearance:")
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        themePopup.addItems(withTitles: SettingsManager.AppTheme.allCases.map { $0.rawValue })
        if let index = SettingsManager.AppTheme.allCases.firstIndex(of: manager.appTheme) {
            themePopup.selectItem(at: index)
        }
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))
        grid.addRow(with: [themeLabel, themePopup])
        
        // --- Grid Icon Size ---
        let iconSizeLabel = NSTextField(labelWithString: "Grid Icon Size:")
        let iconSizeSlider = NSSlider(value: Double(manager.gridIconSize), minValue: 64, maxValue: 256, target: self, action: #selector(iconSizeChanged(_:)))
        iconSizeSlider.isContinuous = true
        grid.addRow(with: [iconSizeLabel, iconSizeSlider])
        
        // --- Separator ---
        grid.addRow(with: [NSGridCell.emptyContentView])
        
        // --- Hidden Files ---
        let hiddenLabel = NSTextField(labelWithString: "Show Hidden Files:")
        let hiddenSwitch = NSSwitch()
        hiddenSwitch.state = manager.showHiddenFiles ? .on : .off
        hiddenSwitch.target = self
        hiddenSwitch.action = #selector(hiddenChanged(_:))
        grid.addRow(with: [hiddenLabel, hiddenSwitch])
        
        // --- Folder Sizes ---
        let sizesLabel = NSTextField(labelWithString: "Calculate Folder Sizes:")
        let sizesSwitch = NSSwitch()
        sizesSwitch.state = manager.calculateFolderSizes ? .on : .off
        sizesSwitch.target = self
        sizesSwitch.action = #selector(sizesChanged(_:))
        grid.addRow(with: [sizesLabel, sizesSwitch])
        
        // --- Single Click Open ---
        let singleClickLabel = NSTextField(labelWithString: "Open on Single Click:")
        let singleClickSwitch = NSSwitch()
        singleClickSwitch.state = manager.openOnSingleClick ? .on : .off
        singleClickSwitch.target = self
        singleClickSwitch.action = #selector(singleClickChanged(_:))
        grid.addRow(with: [singleClickLabel, singleClickSwitch])
        
        // --- Animations ---
        let animationsLabel = NSTextField(labelWithString: "Enable Animations:")
        let animationsSwitch = NSSwitch()
        animationsSwitch.state = manager.animationsEnabled ? .on : .off
        animationsSwitch.target = self
        animationsSwitch.action = #selector(animationsChanged(_:))
        grid.addRow(with: [animationsLabel, animationsSwitch])

        // --- Metal List ---
        let metalLabel = NSTextField(labelWithString: "Use Metal List:")
        let metalSwitch = NSSwitch()
        metalSwitch.state = manager.useMetalList ? .on : .off
        metalSwitch.target = self
        metalSwitch.action = #selector(metalListChanged(_:))
        grid.addRow(with: [metalLabel, metalSwitch])
        
        // --- Separator ---
        grid.addRow(with: [NSGridCell.emptyContentView])
        
        // --- Version ---
        let versionLabel = NSTextField(labelWithString: "Version:")
        let versionString = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildString = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let versionValue = NSTextField(labelWithString: "v\(versionString) (\(buildString))")
        versionValue.textColor = .secondaryLabelColor
        grid.addRow(with: [versionLabel, versionValue])
        
        // Align labels right
        grid.column(at: 0).xPlacement = .trailing
    }
    
    @objc func animationsChanged(_ sender: NSSwitch) {
        manager.animationsEnabled = (sender.state == .on)
    }
    
    @objc func themeChanged(_ sender: NSPopUpButton) {
        let selectedIndex = sender.indexOfSelectedItem
        let theme = SettingsManager.AppTheme.allCases[selectedIndex]
        manager.appTheme = theme
    }
    
    @objc func iconSizeChanged(_ sender: NSSlider) {
        manager.gridIconSize = CGFloat(sender.doubleValue)
    }
    
    @objc func hiddenChanged(_ sender: NSSwitch) {
        manager.showHiddenFiles = (sender.state == .on)
    }
    
    @objc func sizesChanged(_ sender: NSSwitch) {
        manager.calculateFolderSizes = (sender.state == .on)
    }
    
    @objc func singleClickChanged(_ sender: NSSwitch) {
        manager.openOnSingleClick = (sender.state == .on)
    }
    
    @objc func metalListChanged(_ sender: NSSwitch) {
        manager.useMetalList = (sender.state == .on)
    }
}

// MARK: - Hotkeys Settings

class HotkeysSettingsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    
    private let hotkeyManager = HotkeyManager.shared
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private var actions: [HotkeyManager.Action] = []
    private var recordingRow: Int = -1
    private var eventMonitor: Any?
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        actions = HotkeyManager.Action.allCases
        setupUI()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        addSubview(scrollView)
        
        // Reset button
        let resetButton = NSButton(title: "Reset All to Defaults", target: self, action: #selector(resetAllHotkeys))
        resetButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resetButton)
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: resetButton.topAnchor, constant: -12),
            
            resetButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            resetButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
        
        // Action column
        let actionColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("action"))
        actionColumn.title = "Action"
        actionColumn.width = 200
        tableView.addTableColumn(actionColumn)
        
        // Shortcut column
        let shortcutColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shortcut"))
        shortcutColumn.title = "Shortcut"
        shortcutColumn.width = 120
        tableView.addTableColumn(shortcutColumn)
        
        // Edit column
        let editColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("edit"))
        editColumn.title = ""
        editColumn.width = 80
        tableView.addTableColumn(editColumn)
        
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 28
    }
    
    // MARK: - NSTableViewDataSource
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        actions.count
    }
    
    // MARK: - NSTableViewDelegate
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let action = actions[row]
        
        switch tableColumn?.identifier.rawValue {
        case "action":
            let text = NSTextField(labelWithString: action.rawValue)
            text.font = .systemFont(ofSize: 13)
            return text
            
        case "shortcut":
            if row == recordingRow {
                let text = NSTextField(labelWithString: "Press keys...")
                text.font = .systemFont(ofSize: 13, weight: .medium)
                text.textColor = .systemBlue
                return text
            } else {
                let shortcut = hotkeyManager.shortcut(for: action)
                let text = NSTextField(labelWithString: shortcut?.displayString ?? "—")
                text.font = .systemFont(ofSize: 13)
                text.textColor = .secondaryLabelColor
                return text
            }
            
        case "edit":
            let button = NSButton(title: row == recordingRow ? "Cancel" : "Record", target: self, action: #selector(recordButtonClicked(_:)))
            button.tag = row
            button.bezelStyle = .rounded
            button.controlSize = .small
            return button
            
        default:
            return nil
        }
    }
    
    @objc func recordButtonClicked(_ sender: NSButton) {
        let row = sender.tag
        
        if recordingRow == row {
            // Cancel recording
            stopRecording()
        } else {
            // Start recording for this row
            startRecording(row: row)
        }
    }
    
    private func startRecording(row: Int) {
        recordingRow = row
        tableView.reloadData()
        
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self, self.recordingRow >= 0 else { return event }
            
            let action = self.actions[self.recordingRow]
            var key = ""
            
            // Handle special keys
            switch event.keyCode {
            case 51: key = "Backspace"
            case 36: key = "Return"
            case 48: key = "Tab"
            case 49: key = " "
            case 53: key = "Escape"
            case 123: key = "LeftArrow"
            case 124: key = "RightArrow"
            case 125: key = "DownArrow"
            case 126: key = "UpArrow"
            default:
                if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
                    key = String(chars.first!).lowercased()
                }
            }
            
            guard !key.isEmpty else { return nil }
            
            // Build modifier flags (without function key modifiers)
            var modifiers: NSEvent.ModifierFlags = []
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
            if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
            
            let shortcut = HotkeyManager.Shortcut(key: key, modifiers: modifiers)
            self.hotkeyManager.setShortcut(shortcut, for: action)
            
            self.stopRecording()
            return nil
        }
    }
    
    private func stopRecording() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        recordingRow = -1
        tableView.reloadData()
    }
    
    @objc func resetAllHotkeys() {
        hotkeyManager.resetAllToDefaults()
        tableView.reloadData()
    }
}

</file>

<file path="Sources/BetterFinderIndexer/main.swift">
import Foundation
import Dispatch
import AppKit
import BetterFinderCore

final class IndexingDebouncer {
    private let queue = DispatchQueue(label: "BetterFinder.IndexerDebounce")
    private var workItems: [String: DispatchWorkItem] = [:]
    
    func schedule(key: String, delay: TimeInterval, action: @escaping () -> Void) {
        queue.async {
            if let existing = self.workItems[key] {
                existing.cancel()
            }
            let item = DispatchWorkItem(block: action)
            self.workItems[key] = item
            self.queue.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }
}

let args = Set(CommandLine.arguments)
let runDeep = args.contains("--deep")
let includeHidden = args.contains("--include-hidden")

func currentConfig() -> (paths: [String], roots: [URL]) {
    let defaults = UserDefaults(suiteName: "com.betterfinder.app") ?? .standard
    return IndexingPaths.current(defaults: defaults)
}

var config = currentConfig()

let env = ProcessInfo.processInfo.environment
let useCppDaemon = env["BF_CPP_DAEMON"] == "1" || env["BF_CPP_DAEMON"]?.lowercased() == "true"
let interval = Int(env["BF_CPP_INTERVAL"] ?? "") ?? 300
let waitForApp = env["BF_INDEXER_WAIT_FOR_APP"] == "1" || env["BF_INDEXER_WAIT_FOR_APP"]?.lowercased() == "true"
let postLaunchDelay = Double(env["BF_INDEXER_POST_LAUNCH_DELAY"] ?? "") ?? 1.5

if runDeep {
    IndexingManager.shared.runGlobalIndexingSync(roots: config.roots, includeHidden: includeHidden)
    exit(0)
}

if waitForApp {
    let timeout = Double(env["BF_INDEXER_WAIT_TIMEOUT"] ?? "") ?? 600
    let start = Date()
    while Date().timeIntervalSince(start) < timeout {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.betterfinder.app")
        if !running.isEmpty {
            break
        }
        Thread.sleep(forTimeInterval: 1.0)
    }
    if postLaunchDelay > 0 {
        Thread.sleep(forTimeInterval: postLaunchDelay)
    }
}

if useCppDaemon {
    _ = NativeIndexer.shared.startDaemon(roots: config.roots, includeHidden: includeHidden, interval: interval)
}

let debouncer = IndexingDebouncer()
FileSystemEventsMonitor.shared.onEvent = { path in
    let url = URL(fileURLWithPath: path)
    let parent = url.deletingLastPathComponent()
    debouncer.schedule(key: parent.path, delay: 0.6) {
        IndexingManager.shared.warmDirectories([parent], depth: 0, includeHidden: includeHidden)
    }
}

FileSystemEventsMonitor.shared.updateWatchedPaths(config.paths)
IndexingManager.shared.warmDirectories(config.roots, depth: 2, includeHidden: includeHidden)

let refreshTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
refreshTimer.schedule(deadline: .now() + 60, repeating: 300)
refreshTimer.setEventHandler {
    let updated = currentConfig()
    config = updated
    FileSystemEventsMonitor.shared.updateWatchedPaths(updated.paths)
}
refreshTimer.resume()
dispatchMain()

</file>

<file path="Sources/BetterFinderIndexerCPP/main.cpp">
#include <sqlite3.h>
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include <string>
#include <vector>
#include <iostream>
#include <unordered_map>
#include <algorithm>
#include <cmath>

#ifndef SQLITE_TRANSIENT
#define SQLITE_TRANSIENT ((sqlite3_destructor_type)-1)
#endif

struct Entry {
    std::string path;
    std::string parent;
    std::string name;
    std::string extension;
    bool is_dir;
    bool is_hidden;
    int64_t size;
    double mtime;
};

struct Options {
    std::vector<std::string> roots;
    std::vector<std::string> exclude_prefixes;
    std::string db_path;
    std::string map_path;
    std::string delta_path;
    std::string heartbeat_path;
    bool include_hidden = false;
    int depth = -1; // -1 means unlimited
    bool daemon = false;
    int interval = 300;
};

static double now_seconds() {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return static_cast<double>(ts.tv_sec) + (static_cast<double>(ts.tv_nsec) / 1e9);
}

static void write_heartbeat(const std::string &path) {
    if (path.empty()) return;
    FILE *fp = std::fopen(path.c_str(), "w");
    if (fp) {
        double ts = now_seconds();
        std::fprintf(fp, "%.3f\n", ts);
        std::fclose(fp);
    }
}

static double dir_mtime(const std::string &path) {
    struct stat st;
    if (stat(path.c_str(), &st) != 0) {
        return 0.0;
    }
    return static_cast<double>(st.st_mtimespec.tv_sec) + (static_cast<double>(st.st_mtimespec.tv_nsec) / 1e9);
}

static bool is_hidden_name(const char *name) {
    return name && name[0] == '.' && std::strcmp(name, ".") != 0 && std::strcmp(name, "..") != 0;
}

static std::string join_path(const std::string &dir, const std::string &name) {
    if (dir.empty() || dir == "/") {
        return "/" + name;
    }
    if (dir.back() == '/') {
        return dir + name;
    }
    return dir + "/" + name;
}

static std::string normalize_path(std::string path) {
    if (path.empty()) return path;
    while (path.size() > 1 && path.back() == '/') {
        path.pop_back();
    }
    return path;
}

static bool should_exclude(const std::string &path, const std::vector<std::string> &exclude_prefixes) {
    std::string normalized = normalize_path(path);
    for (const auto &prefix_raw : exclude_prefixes) {
        std::string prefix = normalize_path(prefix_raw);
        if (prefix.empty()) continue;
        if (normalized == prefix) return true;
        if (normalized.size() > prefix.size() &&
            normalized.compare(0, prefix.size(), prefix) == 0 &&
            normalized[prefix.size()] == '/') {
            return true;
        }
    }
    return false;
}

static void ensure_tables(sqlite3 *db) {
    const char *pragmas =
        "PRAGMA journal_mode = WAL;"
        "PRAGMA synchronous = NORMAL;"
        "PRAGMA temp_store = MEMORY;";
    sqlite3_exec(db, pragmas, nullptr, nullptr, nullptr);

    const char *dirs_sql =
        "CREATE TABLE IF NOT EXISTS directories ("
        "path TEXT PRIMARY KEY,"
        "mtime REAL NOT NULL,"
        "last_scan REAL NOT NULL"
        ");";

    const char *files_sql =
        "CREATE TABLE IF NOT EXISTS files ("
        "path TEXT PRIMARY KEY,"
        "parent TEXT NOT NULL,"
        "name TEXT NOT NULL,"
        "extension TEXT NOT NULL DEFAULT '',"
        "is_dir INTEGER NOT NULL,"
        "is_hidden INTEGER NOT NULL,"
        "size INTEGER NOT NULL DEFAULT 0,"
        "mtime REAL NOT NULL DEFAULT 0"
        ");";

    // FTS5 for instant search
    const char *fts_sql =
        "CREATE VIRTUAL TABLE IF NOT EXISTS files_fts USING fts5("
        "name, extension, path, content='files', content_rowid='rowid'"
        ");";

    // Triggers to keep FTS in sync
    const char *trigger_insert =
        "CREATE TRIGGER IF NOT EXISTS files_ai AFTER INSERT ON files BEGIN "
        "INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path); END;";
    const char *trigger_delete =
        "CREATE TRIGGER IF NOT EXISTS files_ad AFTER DELETE ON files BEGIN "
        "INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path); END;";
    const char *trigger_update =
        "CREATE TRIGGER IF NOT EXISTS files_au AFTER UPDATE ON files BEGIN "
        "INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path); "
        "INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path); END;";

    sqlite3_exec(db, dirs_sql, nullptr, nullptr, nullptr);
    sqlite3_exec(db, files_sql, nullptr, nullptr, nullptr);
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_files_parent ON files(parent);", nullptr, nullptr, nullptr);
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_files_name ON files(name);", nullptr, nullptr, nullptr);
    sqlite3_exec(db, fts_sql, nullptr, nullptr, nullptr);
    sqlite3_exec(db, trigger_insert, nullptr, nullptr, nullptr);
    sqlite3_exec(db, trigger_delete, nullptr, nullptr, nullptr);
    sqlite3_exec(db, trigger_update, nullptr, nullptr, nullptr);
}

static bool read_directory(const std::string &dir,
                           bool include_hidden,
                           const std::vector<std::string> &exclude_prefixes,
                           std::vector<Entry> &out,
                           std::vector<std::string> &subdirs) {
    if (should_exclude(dir, exclude_prefixes)) {
        return false;
    }
    DIR *dp = opendir(dir.c_str());
    if (!dp) {
        return false;
    }

    struct dirent *dent;
    while ((dent = readdir(dp)) != nullptr) {
        const char *name = dent->d_name;
        if (std::strcmp(name, ".") == 0 || std::strcmp(name, "..") == 0) {
            continue;
        }
        bool hidden = is_hidden_name(name);
        if (!include_hidden && hidden) {
            continue;
        }

        std::string full = join_path(dir, name);
        if (should_exclude(full, exclude_prefixes)) {
            continue;
        }
        bool is_dir = false;
        int64_t size = 0;
        double mtime = 0.0;

        if (dent->d_type == DT_DIR) {
            is_dir = true;
        } else if (dent->d_type == DT_LNK || dent->d_type == DT_REG || dent->d_type == DT_UNKNOWN) {
            struct stat st;
            if (lstat(full.c_str(), &st) == 0) {
                is_dir = S_ISDIR(st.st_mode);
                size = static_cast<int64_t>(st.st_size);
                mtime = static_cast<double>(st.st_mtimespec.tv_sec) + (static_cast<double>(st.st_mtimespec.tv_nsec) / 1e9);
            }
        }
        if (mtime == 0.0) {
            mtime = dir_mtime(full);
        }

        // Extract extension from filename
        std::string ext;
        const char *dot = std::strrchr(name, '.');
        if (dot && dot != name && !is_dir) {
            ext = dot + 1;
        }

        Entry entry;
        entry.path = full;
        entry.parent = dir;
        entry.name = name;
        entry.extension = ext;
        entry.is_dir = is_dir;
        entry.is_hidden = hidden;
        entry.size = size;
        entry.mtime = mtime;
        out.push_back(entry);

        if (is_dir) {
            subdirs.push_back(full);
        }
    }

    closedir(dp);
    return true;
}

static void index_directory(sqlite3 *db,
                            sqlite3_stmt *delete_stmt,
                            sqlite3_stmt *insert_stmt,
                            sqlite3_stmt *dir_stmt,
                            const std::string &dir,
                            bool include_hidden,
                            const std::vector<std::string> &exclude_prefixes) {
    if (should_exclude(dir, exclude_prefixes)) {
        return;
    }
    std::vector<Entry> entries;
    std::vector<std::string> ignored;
    read_directory(dir, include_hidden, exclude_prefixes, entries, ignored);

    sqlite3_exec(db, "BEGIN TRANSACTION;", nullptr, nullptr, nullptr);

    sqlite3_bind_text(delete_stmt, 1, dir.c_str(), -1, SQLITE_TRANSIENT);
    sqlite3_step(delete_stmt);
    sqlite3_reset(delete_stmt);

    for (const auto &entry : entries) {
        sqlite3_bind_text(insert_stmt, 1, entry.path.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(insert_stmt, 2, entry.parent.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(insert_stmt, 3, entry.name.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(insert_stmt, 4, entry.extension.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_int(insert_stmt, 5, entry.is_dir ? 1 : 0);
        sqlite3_bind_int(insert_stmt, 6, entry.is_hidden ? 1 : 0);
        sqlite3_bind_int64(insert_stmt, 7, entry.size);
        sqlite3_bind_double(insert_stmt, 8, entry.mtime);
        sqlite3_step(insert_stmt);
        sqlite3_reset(insert_stmt);
    }

    double mtime = dir_mtime(dir);
    sqlite3_bind_text(dir_stmt, 1, dir.c_str(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_double(dir_stmt, 2, mtime);
    sqlite3_bind_double(dir_stmt, 3, now_seconds());
    sqlite3_step(dir_stmt);
    sqlite3_reset(dir_stmt);

    sqlite3_exec(db, "COMMIT;", nullptr, nullptr, nullptr);
}

static void index_tree(sqlite3 *db,
                       sqlite3_stmt *delete_stmt,
                       sqlite3_stmt *insert_stmt,
                       sqlite3_stmt *dir_stmt,
                       const std::string &root,
                       int depth,
                       bool include_hidden,
                       const std::vector<std::string> &exclude_prefixes,
                       std::vector<Entry> &all_entries) {
    struct Task { std::string path; int depth; };
    std::vector<Task> stack;
    stack.push_back({root, depth});

    while (!stack.empty()) {
        Task task = stack.back();
        stack.pop_back();
        if (should_exclude(task.path, exclude_prefixes)) {
            continue;
        }

        std::vector<Entry> entries;
        std::vector<std::string> subdirs;
        read_directory(task.path, include_hidden, exclude_prefixes, entries, subdirs);
        for (const auto &entry : entries) {
            all_entries.push_back(entry);
        }

        sqlite3_exec(db, "BEGIN TRANSACTION;", nullptr, nullptr, nullptr);

        sqlite3_bind_text(delete_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_step(delete_stmt);
        sqlite3_reset(delete_stmt);

        for (const auto &entry : entries) {
            sqlite3_bind_text(insert_stmt, 1, entry.path.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(insert_stmt, 2, entry.parent.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(insert_stmt, 3, entry.name.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(insert_stmt, 4, entry.extension.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_int(insert_stmt, 5, entry.is_dir ? 1 : 0);
            sqlite3_bind_int(insert_stmt, 6, entry.is_hidden ? 1 : 0);
            sqlite3_bind_int64(insert_stmt, 7, entry.size);
            sqlite3_bind_double(insert_stmt, 8, entry.mtime);
            sqlite3_step(insert_stmt);
            sqlite3_reset(insert_stmt);
        }

        double mtime = dir_mtime(task.path);
        sqlite3_bind_text(dir_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_double(dir_stmt, 2, mtime);
        sqlite3_bind_double(dir_stmt, 3, now_seconds());
        sqlite3_step(dir_stmt);
        sqlite3_reset(dir_stmt);

        sqlite3_exec(db, "COMMIT;", nullptr, nullptr, nullptr);

        if (task.depth == 0) {
            continue;
        }
        int next_depth = task.depth > 0 ? task.depth - 1 : -1;
        for (const auto &subdir : subdirs) {
            stack.push_back({subdir, next_depth});
        }
    }
}

static std::string default_db_path() {
    const char *home = std::getenv("HOME");
    if (!home) {
        return "/tmp/BetterFinder/metadata-index.sqlite";
    }
    std::string path = std::string(home) + "/Library/Application Support/BetterFinder/metadata-index.sqlite";
    return path;
}

static std::string default_map_path() {
    const char *home = std::getenv("HOME");
    if (!home) {
        return "/tmp/BetterFinder/index-map.bin";
    }
    std::string path = std::string(home) + "/Library/Application Support/BetterFinder/index-map.bin";
    return path;
}

static std::string default_delta_path() {
    const char *home = std::getenv("HOME");
    if (!home) {
        return "/tmp/BetterFinder/index-map.delta";
    }
    std::string path = std::string(home) + "/Library/Application Support/BetterFinder/index-map.delta";
    return path;
}

static Options parse_args(int argc, char **argv) {
    Options opt;
    opt.db_path = default_db_path();
    opt.map_path = default_map_path();
    opt.delta_path = default_delta_path();

    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg == "--root" && i + 1 < argc) {
            opt.roots.push_back(argv[++i]);
        } else if (arg == "--db" && i + 1 < argc) {
            opt.db_path = argv[++i];
        } else if (arg == "--map" && i + 1 < argc) {
            opt.map_path = argv[++i];
        } else if (arg == "--delta" && i + 1 < argc) {
            opt.delta_path = argv[++i];
        } else if (arg == "--exclude" && i + 1 < argc) {
            opt.exclude_prefixes.push_back(argv[++i]);
        } else if (arg == "--include-hidden") {
            opt.include_hidden = true;
        } else if (arg == "--depth" && i + 1 < argc) {
            opt.depth = std::atoi(argv[++i]);
        } else if (arg == "--daemon") {
            opt.daemon = true;
        } else if (arg == "--interval" && i + 1 < argc) {
            opt.interval = std::atoi(argv[++i]);
        } else if (arg == "--heartbeat" && i + 1 < argc) {
            opt.heartbeat_path = argv[++i];
        }
    }

    const char *map_env = std::getenv("BF_INDEX_MAP_PATH");
    if (map_env && std::strlen(map_env) > 0) {
        opt.map_path = map_env;
    }
    const char *delta_env = std::getenv("BF_INDEX_DELTA_PATH");
    if (delta_env && std::strlen(delta_env) > 0) {
        opt.delta_path = delta_env;
    }
    const char *interval_env = std::getenv("BF_INDEX_INTERVAL");
    if (interval_env && std::strlen(interval_env) > 0) {
        opt.interval = std::atoi(interval_env);
    }
    const char *exclude_env = std::getenv("BF_INDEX_EXCLUDES");
    if (exclude_env && std::strlen(exclude_env) > 0) {
        std::string joined = exclude_env;
        size_t start = 0;
        while (start <= joined.size()) {
            size_t end = joined.find(';', start);
            std::string token = (end == std::string::npos)
                ? joined.substr(start)
                : joined.substr(start, end - start);
            if (!token.empty()) {
                opt.exclude_prefixes.push_back(token);
            }
            if (end == std::string::npos) break;
            start = end + 1;
        }
    }
    for (auto &prefix : opt.exclude_prefixes) {
        prefix = normalize_path(prefix);
    }
    std::sort(opt.exclude_prefixes.begin(), opt.exclude_prefixes.end());
    opt.exclude_prefixes.erase(std::unique(opt.exclude_prefixes.begin(), opt.exclude_prefixes.end()), opt.exclude_prefixes.end());
    if (opt.interval <= 5) {
        opt.interval = 5;
    }

    return opt;
}

static uint64_t hash_string(const std::string &s) {
    // FNV-1a 64-bit hash
    uint64_t hash = 14695981039346656037ULL;
    for (char c : s) {
        hash ^= static_cast<uint64_t>(static_cast<unsigned char>(c));
        hash *= 1099511628211ULL;
    }
    return hash;
}

struct ParentBlock {
    uint64_t parent_hash;
    uint64_t offset;
    uint32_t count;
    uint32_t reserved;
};

// Stream writer to handle direct file output
class IndexWriter {
public:
    IndexWriter(const std::string &path) : path_(path) {
        // Ensure parent directory exists
        std::string dir = path;
        auto pos = dir.find_last_of('/');
        if (pos != std::string::npos) {
            dir = dir.substr(0, pos);
            if (!dir.empty()) {
                std::string cmd = "mkdir -p \"" + dir + "\"";
                std::system(cmd.c_str());
            }
        }
    }

    bool open() {
        tmp_path_ = path_ + ".tmp";
        fp_ = std::fopen(tmp_path_.c_str(), "wb");
        if (!fp_) return false;

        // Write Header placeholder
        char magic[8] = {'B','F','I','M','A','P','0','2'};
        uint32_t version = 2;
        uint32_t count_placeholder = 0;
        uint64_t offset_placeholder = 0;
        
        std::fwrite(magic, 1, sizeof(magic), fp_);
        std::fwrite(&version, sizeof(version), 1, fp_);
        std::fwrite(&count_placeholder, sizeof(count_placeholder), 1, fp_);
        header_offset_pos_ = std::ftell(fp_);
        std::fwrite(&offset_placeholder, sizeof(offset_placeholder), 1, fp_);
        
        return true;
    }

    void write_directory_entries(const std::string &parent, std::vector<Entry> &entries) {
        if (entries.empty()) return;

        // 1. Sort entries by name
        std::sort(entries.begin(), entries.end(), [](const Entry &a, const Entry &b) {
            return a.name < b.name;
        });

        // 2. Record parent block start
        uint64_t block_start = static_cast<uint64_t>(std::ftell(fp_));
        
        // 3. Write entries
        for (const auto &entry : entries) {
            write_entry(entry);
        }
        
        // 4. Save block info
        parent_blocks_.push_back({
            hash_string(parent),
            block_start,
            static_cast<uint32_t>(entries.size()),
            0
        });
        
        total_entries_ += entries.size();
    }

    void close() {
        if (!fp_) return;

        // Write Parent Table
        uint64_t parent_table_offset = static_cast<uint64_t>(std::ftell(fp_));
        uint32_t parent_block_count = static_cast<uint32_t>(parent_blocks_.size());
        
        std::fwrite(&parent_block_count, sizeof(parent_block_count), 1, fp_);
        for (const auto &block : parent_blocks_) {
            std::fwrite(&block.parent_hash, sizeof(block.parent_hash), 1, fp_);
            std::fwrite(&block.offset, sizeof(block.offset), 1, fp_);
            std::fwrite(&block.count, sizeof(block.count), 1, fp_);
            std::fwrite(&block.reserved, sizeof(block.reserved), 1, fp_);
        }

        // Update Header
        std::fseek(fp_, 8, SEEK_SET); // Skip magic (8)
        // Write version (4 - skipped), count (4), offset (8)
        // Actually structure is: Magic(8) Version(4) Count(4) Offset(8)
        // Pos 8 is Version. Pos 12 is Count.
        std::fseek(fp_, 12, SEEK_SET);
        std::fwrite(&total_entries_, sizeof(total_entries_), 1, fp_);
        // Pos 16 is Offset (header_offset_pos_ points here)
        std::fseek(fp_, header_offset_pos_, SEEK_SET);
        std::fwrite(&parent_table_offset, sizeof(parent_table_offset), 1, fp_);

        std::fflush(fp_);
        std::fclose(fp_);
        fp_ = nullptr;

        std::rename(tmp_path_.c_str(), path_.c_str());
    }

private:
    std::string path_;
    std::string tmp_path_;
    FILE *fp_ = nullptr;
    long header_offset_pos_ = 0;
    uint32_t total_entries_ = 0;
    std::vector<ParentBlock> parent_blocks_;

    void write_entry(const Entry &entry) {
        uint32_t pathLen = static_cast<uint32_t>(entry.path.size());
        uint32_t parentLen = static_cast<uint32_t>(entry.parent.size());
        uint32_t nameLen = static_cast<uint32_t>(entry.name.size());
        uint8_t flags = 0;
        if (entry.is_dir) flags |= 0x1;
        if (entry.is_hidden) flags |= 0x2;
        uint8_t padding[7] = {0};
        
        std::fwrite(&pathLen, sizeof(pathLen), 1, fp_);
        std::fwrite(&parentLen, sizeof(parentLen), 1, fp_);
        std::fwrite(&nameLen, sizeof(nameLen), 1, fp_);
        std::fwrite(&flags, sizeof(flags), 1, fp_);
        std::fwrite(padding, sizeof(padding), 1, fp_);
        std::fwrite(&entry.size, sizeof(entry.size), 1, fp_);
        std::fwrite(&entry.mtime, sizeof(entry.mtime), 1, fp_);
        std::fwrite(entry.path.data(), 1, pathLen, fp_);
        std::fwrite(entry.parent.data(), 1, parentLen, fp_);
        std::fwrite(entry.name.data(), 1, nameLen, fp_);
    }
};




static void index_tree_streaming(sqlite3 *db,
                                 sqlite3_stmt *delete_stmt,
                                 sqlite3_stmt *insert_stmt,
                                 sqlite3_stmt *dir_stmt,
                                 const std::string &root,
                                 int depth,
                                 bool include_hidden,
                                 const std::vector<std::string> &exclude_prefixes,
                                 IndexWriter &writer) {
    struct Task { std::string path; int depth; };
    std::vector<Task> stack;
    stack.push_back({root, depth});

    while (!stack.empty()) {
        Task task = stack.back();
        stack.pop_back();
        if (should_exclude(task.path, exclude_prefixes)) {
            continue;
        }

        std::vector<Entry> entries;
        std::vector<std::string> subdirs;
        read_directory(task.path, include_hidden, exclude_prefixes, entries, subdirs);
        
        // STREAMING WRITE: Write entries immediately
        // No need to accumulate in a giant vector
        writer.write_directory_entries(task.path, entries);

        bool success = false;
        int retries = 0;
        while (!success && retries < 5) {
            if (sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nullptr, nullptr, nullptr) == SQLITE_OK) {
                sqlite3_bind_text(delete_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
                if (sqlite3_step(delete_stmt) != SQLITE_DONE) {
                    // Error handling?
                }
                sqlite3_reset(delete_stmt);

                for (const auto &entry : entries) {
                    sqlite3_bind_text(insert_stmt, 1, entry.path.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_text(insert_stmt, 2, entry.parent.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_text(insert_stmt, 3, entry.name.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_text(insert_stmt, 4, entry.extension.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_int(insert_stmt, 5, entry.is_dir ? 1 : 0);
                    sqlite3_bind_int(insert_stmt, 6, entry.is_hidden ? 1 : 0);
                    sqlite3_bind_int64(insert_stmt, 7, entry.size);
                    sqlite3_bind_double(insert_stmt, 8, entry.mtime);
                    sqlite3_step(insert_stmt);
                    sqlite3_reset(insert_stmt);
                }

                double mtime = dir_mtime(task.path);
                sqlite3_bind_text(dir_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
                sqlite3_bind_double(dir_stmt, 2, mtime);
                sqlite3_bind_double(dir_stmt, 3, now_seconds());
                sqlite3_step(dir_stmt);
                sqlite3_reset(dir_stmt);

                if (sqlite3_exec(db, "COMMIT;", nullptr, nullptr, nullptr) == SQLITE_OK) {
                    success = true;
                } else {
                    // unexpected commit fail, rollback
                    sqlite3_exec(db, "ROLLBACK;", nullptr, nullptr, nullptr);
                }
            } else {
                // BEGIN failed, wait and retry
                usleep(100000 * (retries + 1)); // 100ms * retry
            }
            retries++;
        }

        if (task.depth == 0) {
            continue;
        }
        int next_depth = task.depth > 0 ? task.depth - 1 : -1;
        for (const auto &subdir : subdirs) {
            stack.push_back({subdir, next_depth});
        }
    }
}

static bool equivalent_entry(const Entry &lhs, const Entry &rhs) {
    return lhs.parent == rhs.parent &&
           lhs.name == rhs.name &&
           lhs.is_dir == rhs.is_dir &&
           lhs.is_hidden == rhs.is_hidden &&
           lhs.size == rhs.size &&
           std::fabs(lhs.mtime - rhs.mtime) < 0.0001;
}

static void write_delta_map(const std::string &path, const std::vector<Entry> &upserts, const std::vector<std::string> &deletes) {
    std::string dir = path;
    auto pos = dir.find_last_of('/');
    if (pos != std::string::npos) {
        dir = dir.substr(0, pos);
        if (!dir.empty()) {
            std::string cmd = "mkdir -p \"" + dir + "\"";
            std::system(cmd.c_str());
        }
    }

    std::string tmp = path + ".tmp";
    FILE *fp = std::fopen(tmp.c_str(), "wb");
    if (!fp) {
        return;
    }

    char magic[8] = {'B','F','I','D','E','L','T','A'};
    uint32_t version = 1;
    uint32_t upsertCount = static_cast<uint32_t>(upserts.size());
    uint32_t deleteCount = static_cast<uint32_t>(deletes.size());
    std::fwrite(magic, 1, sizeof(magic), fp);
    std::fwrite(&version, sizeof(version), 1, fp);
    std::fwrite(&upsertCount, sizeof(upsertCount), 1, fp);
    std::fwrite(&deleteCount, sizeof(deleteCount), 1, fp);

    for (const auto &entry : upserts) {
        uint32_t pathLen = static_cast<uint32_t>(entry.path.size());
        uint32_t parentLen = static_cast<uint32_t>(entry.parent.size());
        uint32_t nameLen = static_cast<uint32_t>(entry.name.size());
        uint8_t flags = 0;
        if (entry.is_dir) flags |= 0x1;
        if (entry.is_hidden) flags |= 0x2;
        uint8_t padding[7] = {0};
        std::fwrite(&pathLen, sizeof(pathLen), 1, fp);
        std::fwrite(&parentLen, sizeof(parentLen), 1, fp);
        std::fwrite(&nameLen, sizeof(nameLen), 1, fp);
        std::fwrite(&flags, sizeof(flags), 1, fp);
        std::fwrite(padding, sizeof(padding), 1, fp);
        std::fwrite(&entry.size, sizeof(entry.size), 1, fp);
        std::fwrite(&entry.mtime, sizeof(entry.mtime), 1, fp);
        std::fwrite(entry.path.data(), 1, pathLen, fp);
        std::fwrite(entry.parent.data(), 1, parentLen, fp);
        std::fwrite(entry.name.data(), 1, nameLen, fp);
    }

    for (const auto &deletedPath : deletes) {
        uint32_t pathLen = static_cast<uint32_t>(deletedPath.size());
        std::fwrite(&pathLen, sizeof(pathLen), 1, fp);
        std::fwrite(deletedPath.data(), 1, pathLen, fp);
    }

    std::fflush(fp);
    std::fclose(fp);
    std::rename(tmp.c_str(), path.c_str());
}

int main(int argc, char **argv) {
    Options opt = parse_args(argc, argv);
    if (opt.roots.empty()) {
        std::fprintf(stderr, "No roots provided. Use --root <path>...\n");
        return 1;
    }

    sqlite3 *db = nullptr;
    if (sqlite3_open(opt.db_path.c_str(), &db) != SQLITE_OK) {
        std::fprintf(stderr, "Failed to open DB: %s\n", opt.db_path.c_str());
        return 2;
    }

    ensure_tables(db);
    sqlite3_busy_timeout(db, 2000);

    sqlite3_stmt *delete_stmt = nullptr;
    sqlite3_stmt *insert_stmt = nullptr;
    sqlite3_stmt *dir_stmt = nullptr;

    const char *delete_sql = "DELETE FROM files WHERE parent = ?;";
    const char *insert_sql =
        "INSERT INTO files (path, parent, name, extension, is_dir, is_hidden, size, mtime) VALUES (?, ?, ?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(path) DO UPDATE SET parent=excluded.parent, name=excluded.name, extension=excluded.extension, is_dir=excluded.is_dir, is_hidden=excluded.is_hidden, size=excluded.size, mtime=excluded.mtime;";
    const char *dir_sql =
        "INSERT INTO directories (path, mtime, last_scan) VALUES (?, ?, ?) "
        "ON CONFLICT(path) DO UPDATE SET mtime=excluded.mtime, last_scan=excluded.last_scan;";

    sqlite3_prepare_v2(db, delete_sql, -1, &delete_stmt, nullptr);
    sqlite3_prepare_v2(db, insert_sql, -1, &insert_stmt, nullptr);
    sqlite3_prepare_v2(db, dir_sql, -1, &dir_stmt, nullptr);

    // Legacy Delta logic removed for memory optimization
    // We now always write a full fresh map for simplicity and speed
    // Ideally, delta logic would also be streaming, but for now we focus on the initial index memory usage.

    auto run_pass = [&](void) {
        sqlite3_exec(db, "PRAGMA optimize;", nullptr, nullptr, nullptr);
        
        IndexWriter writer(opt.map_path);
        if (!writer.open()) {
             std::fprintf(stderr, "Failed to open map file: %s\n", opt.map_path.c_str());
             return;
        }

        for (const auto &root : opt.roots) {
            index_tree_streaming(db,
                                 delete_stmt,
                                 insert_stmt,
                                 dir_stmt,
                                 root,
                                 opt.depth,
                                 opt.include_hidden,
                                 opt.exclude_prefixes,
                                 writer);
        }
        
        writer.close();
        write_heartbeat(opt.heartbeat_path);
    };

    if (opt.daemon) {
        while (true) {
            run_pass();
            sleep(opt.interval);
        }
    } else {
        run_pass();
    }

    sqlite3_finalize(delete_stmt);
    sqlite3_finalize(insert_stmt);
    sqlite3_finalize(dir_stmt);
    sqlite3_close(db);

    return 0;
}


</file>

<file path="TESTING.md">
# Better Finder Testing Runbook

Use this exact flow before packaging/installing.

## 1) Fast quality gate

```bash
cd "/Users/harshabalakrishnan/Documents/Better Finder/Better Finder"
./scripts/quality_gate.sh
```

This validates:
- app build
- test bundle compilation
- deterministic core tests (fuzzy matching, spring design physics, indexing)

## 2) Launch smoke test (auto-exit)

```bash
cd "/Users/harshabalakrishnan/Documents/Better Finder/Better Finder"
./scripts/quality_gate.sh --smoke-launch
```

This starts the app binary with:
- `BF_SKIP_ONBOARDING=1`
- `BF_SMOKE_TEST_SECONDS=5`

and writes output to:
- `/tmp/betterfinder-smoke.log`

## 3) Full manual sanity (required before DMG)

1. Start app normally.
2. Confirm a window appears within 3 seconds.
3. Open at least 3 directories (Desktop/Documents/Downloads).
4. Use search, switch view mode list/grid/columns.
5. Open Settings and toggle:
   - `Use Metal List`
   - `Grid Icon Size`
6. Close and relaunch app, verify it still opens.

## 4) If anything fails, send these artifacts

1. `/tmp/betterfinder-smoke.log`
2. Last 200 lines of terminal output from the failed command
3. Exact command you ran
4. macOS version and whether it failed on first launch or relaunch

</file>

<file path="Tests/BetterFinderTests/AsyncFileManagerTests.swift">
import XCTest
@testable import BetterFinderCore

final class AsyncFileManagerTests: XCTestCase {
    
    private var tempDir: URL!
    
    override func setUp() {
        super.setUp()
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString).standardizedFileURL
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }
    
    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }
    
    func testContentsOfDirectory() async throws {
        // Create 10 files
        for i in 0..<10 {
            let file = tempDir.appendingPathComponent("file_\(i).txt")
            try "content".write(to: file, atomically: true, encoding: .utf8)
        }
        
        // Fetch
        var files: [FileMetadata] = []
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        for try await batch in stream {
            files.append(contentsOf: batch)
        }
        
        XCTAssertEqual(files.count, 10)
    }
    
    func testCacheInvalidation() async throws {
        // 1. Initial fetch to populate cache
        let file1 = tempDir.appendingPathComponent("file1.txt")
        try "content".write(to: file1, atomically: true, encoding: .utf8)
        
        var files: [FileMetadata] = []
        let stream1 = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        for try await batch in stream1 {
            files.append(contentsOf: batch)
        }
        MetadataIndex.shared.wait()
        XCTAssertEqual(files.count, 1)

        
        // 2. Add new file
        let file2 = tempDir.appendingPathComponent("file2.txt")
        try "content".write(to: file2, atomically: true, encoding: .utf8)
        
        // 3. Invalidate cache
        await AsyncFileManager.shared.invalidateCache(for: tempDir.path)
        MetadataIndex.shared.wait()
        
        // 4. Fetch again
        var newFiles: [FileMetadata] = []
        let stream2 = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        for try await batch in stream2 {
            newFiles.append(contentsOf: batch)
        }

        // Regression: cache invalidation must not leave stale/partial directory state.
        let fileNames = Set(newFiles.map(\.name))
        XCTAssertEqual(fileNames, Set(["file1.txt", "file2.txt"]))
        XCTAssertEqual(newFiles.count, 2)
    }

    func testContentsOfDirectoryStreamsFirstBatchBeforeCompletion() async throws {
        for i in 0..<240 {
            let file = tempDir.appendingPathComponent("file_\(i).txt")
            try "content".write(to: file, atomically: true, encoding: .utf8)
        }

        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        var firstBatch: [FileMetadata] = []
        for try await batch in stream {
            firstBatch = batch
            break
        }

        // Regression: launch flow relies on an early batch to unblock the list view.
        XCTAssertEqual(firstBatch.count, 20)
    }
}

</file>

<file path="Tests/BetterFinderTests/BetterFinderTests.swift">
import XCTest
import BetterFinderCore

final class BetterFinderTests: XCTestCase {
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xAB, count: bytes)
        try data.write(to: url, options: .atomic)
    }
    
    // MARK: - Icon Manager Tests
    
    func testIconManagerFiles() {
        let manager = IconManager.shared
        
        let swiftFile = URL(fileURLWithPath: "/tmp/test.swift")
        let icon = manager.icon(for: swiftFile, isDirectory: false)
        XCTAssertTrue(icon.isTemplate, "Icon should be a template (monochrome)")
        XCTAssertNotNil(icon.accessibilityDescription, "SF Symbols usually have descriptions or names")
        // We can't easily check the systemName string, but we can check if it returns valid image
        XCTAssertTrue(icon.isValid)
    }
    
    func testIconManagerDirectories() {
        let manager = IconManager.shared
        let folder = URL(fileURLWithPath: "/Users/me/Downloads")
        let icon = manager.icon(for: folder, isDirectory: true)
        
        XCTAssertTrue(icon.isTemplate)
        XCTAssertTrue(icon.isValid)
    }
    
    // MARK: - App State Tests
    
    func testPrivateModeToggle() {
        let state = AppState.shared
        let original = state.isPrivateMode
        
        state.togglePrivateMode()
        XCTAssertNotEqual(state.isPrivateMode, original, "Private mode should toggle")
        
        state.togglePrivateMode()
        XCTAssertEqual(state.isPrivateMode, original, "Private mode should toggle back")
    }
    
    // MARK: - Design System Tests
    
    func testDesignSystemTokens() {
        XCTAssertGreaterThan(DesignSystem.Layout.rowHeight, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarMinWidth, 0)
        XCTAssertNotNil(DesignSystem.Colors.background.nsColor)
        XCTAssertNotNil(DesignSystem.Colors.textPrimary.nsColor)
        XCTAssertNotNil(DesignSystem.Typography.bodyMedium.nsFont)
    }
    
    // MARK: - File Metadata Tests
    
    func testFileMetadataReadsValues() throws {
        let dir = try makeTempDir()
        let fileURL = dir.appendingPathComponent("sample.txt")
        try writeFile(fileURL, bytes: 128)
        
        let metadata = try FileMetadata(url: fileURL)
        XCTAssertEqual(metadata.name, "sample.txt")
        XCTAssertEqual(metadata.isDirectory, false)
        XCTAssertEqual(metadata.size, 128)
        XCTAssertFalse(metadata.humanSize.isEmpty)
        XCTAssertFalse(metadata.relativeDateString.isEmpty)
    }
    
    // MARK: - Async File Manager Tests
    
    func testContentsOfDirectoryShallowOnly() async throws {
        let dir = try makeTempDir()
        let childFile = dir.appendingPathComponent("a.txt")
        let subDir = dir.appendingPathComponent("Subfolder")
        let deepFile = subDir.appendingPathComponent("deep.txt")
        
        try writeFile(childFile, bytes: 10)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try writeFile(deepFile, bytes: 10)
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: true)
        
        var files: [FileMetadata] = []
        for try await batch in stream {
            files.append(contentsOf: batch)
        }
        
        let names = Set(files.map { $0.name })
        XCTAssertTrue(names.contains("a.txt"))
        XCTAssertTrue(names.contains("Subfolder"))
        XCTAssertFalse(names.contains("deep.txt"))
    }
}

</file>

<file path="Tests/BetterFinderTests/DesignTests.swift">
import XCTest
@testable import BetterFinderCore


final class DesignTests: XCTestCase {
    
    func testSpringPhysicsSubCriticallyDamped() {
        // Underdamped spring should overshoot
        var spring = Spring(value: 0, target: 1, config: Spring.Config(stiffness: 100, damping: 5))
        
        var reachedTarget = false
        var overshot = false
        
        for _ in 0..<100 {
            spring.update(delta: 0.016) // ~60fps
            if spring.value >= 1.0 {
                reachedTarget = true
            }
            if spring.value > 1.05 {
                overshot = true
            }
        }
        
        XCTAssertTrue(reachedTarget, "Spring should eventually reach target")
        XCTAssertTrue(overshot, "Underdamped spring should overshoot")
    }
    
    func testSpringCriticallyDamped() {
        // High damping should not overshoot
        var spring = Spring(value: 0, target: 1, config: Spring.Config(stiffness: 100, damping: 20))
        
        var reachedTarget = false
        var overshot = false
        
        for _ in 0..<200 {
            spring.update(delta: 0.016)
            if spring.value >= 0.99 {
                reachedTarget = true
            }
            if spring.value > 1.001 {
                overshot = true
            }
        }
        
        XCTAssertTrue(reachedTarget, "Spring should reach target")
        XCTAssertFalse(overshot, "Critically damped spring should not overshoot")
        XCTAssertEqual(spring.value, 1.0, accuracy: 0.001)
    }
    
    func testSpringSnapping() {
        var spring = Spring(value: 0.9995, target: 1.0, config: .defaultSpring)
        spring.velocity = 0.005
        
        spring.update(delta: 0.016)
        
        // Should snap to 1.0 because velocity is low and value is close
        XCTAssertEqual(spring.value, 1.0)
        XCTAssertEqual(spring.velocity, 0)
    }
    
    func testSpringConfigurations() {
        XCTAssertGreaterThan(Spring.Config.snappy.stiffness, Spring.Config.gentle.stiffness)
        XCTAssertGreaterThan(Spring.Config.snappy.damping, Spring.Config.gentle.damping)
    }
}

</file>

<file path="Tests/BetterFinderTests/FuzzyMatcherTests.swift">
import XCTest
@testable import BetterFinderCore

final class FuzzyMatcherTests: XCTestCase {
    
    func testExactMatch() {
        let result = FuzzyMatcher.match(query: "document", target: "document")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 9000) // Expect high score for exact match
        XCTAssertEqual(result.matchedRanges.count, 1)
    }
    
    func testPrefixMatch() {
        let result = FuzzyMatcher.match(query: "doc", target: "Documents")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 4000)
        XCTAssertLessThan(result.score, 9000)
    }
    
    func testSubstringMatch() {
        let result = FuzzyMatcher.match(query: "ment", target: "Documents")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 2000)
        XCTAssertLessThan(result.score, 5000)
    }
    
    func testFuzzyMatch() {
        // "dmn" -> "Documents"
        let result = FuzzyMatcher.match(query: "dmn", target: "Documents")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 0)
    }
    
    func testNoMatch() {
        let result = FuzzyMatcher.match(query: "xyz", target: "Documents")
        XCTAssertFalse(result.isMatch)
        XCTAssertEqual(result.score, 0)
    }
    
    func testRanking() {
        let exact = FuzzyMatcher.match(query: "test", target: "test").score
        let prefix = FuzzyMatcher.match(query: "test", target: "testFile").score
        let substring = FuzzyMatcher.match(query: "test", target: "myTest").score
        let fuzzy = FuzzyMatcher.match(query: "tst", target: "test").score
        
        XCTAssertGreaterThan(exact, prefix, "Exact match should beat prefix match")
        XCTAssertGreaterThan(prefix, substring, "Prefix match should beat substring match")
        XCTAssertGreaterThan(substring, fuzzy, "Substring match should beat scattered fuzzy match")
    }
    
    func testEmptyQuery() {
        let result = FuzzyMatcher.match(query: "", target: "Anything")
        XCTAssertTrue(result.isMatch, "Empty query should match everything (or be handled by caller)")
        XCTAssertEqual(result.score, 1000)
    }
    
    func testSmartCase() {
        // "doc" should match "Documents" (case insensitive)
        let result = FuzzyMatcher.match(query: "doc", target: "Documents")
        XCTAssertTrue(result.isMatch)
    }
    
    func testCamelCaseBonus() {
        // "bf" matching "BetterFinder"
        let result = FuzzyMatcher.match(query: "bf", target: "BetterFinder")
        XCTAssertTrue(result.isMatch)
        
        // "bf" matching "buffer"
        let bufferResult = FuzzyMatcher.match(query: "bf", target: "buffer")
        
        XCTAssertGreaterThan(result.score, bufferResult.score, "CamelCase boundary matches should score higher")
    }
    
    func testFilterAndSort() {
        let items = ["buffer", "BetterFinder", "beef", "other"]
        let results = FuzzyMatcher.filter(items: items, query: "bf", keyPath: \.self)
        
        XCTAssertEqual(results.count, 3)
        // BetterFinder (CamelCase/Boundary) should beat buffer (consecutive) and beef (scattered)
        XCTAssertEqual(results.first?.item, "BetterFinder", "BetterFinder should score highest due to CamelCase/Boundary")
    }
}

</file>

<file path="Tests/BetterFinderTests/IndexingTests.swift">
import XCTest
@testable import BetterFinderCore

final class IndexingTests: XCTestCase {
    
    private var tempDir: URL!
    
    override func setUp() {
        super.setUp()
        setenv("BF_NO_NATIVE_INDEXER", "1", 1)
        setenv("BF_TEST_DB_IN_MEMORY", "1", 1)
        
        // Use a local directory in the project for testing to avoid NSTemporaryDirectory issues
        let currentDir = FileManager.default.currentDirectoryPath
        tempDir = URL(fileURLWithPath: currentDir).appendingPathComponent("TestTemp-\(UUID().uuidString)").standardizedFileURL
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        MetadataIndex.shared.reopen()
        MetadataIndex.shared.reset()
        SharedIndexMap.shared.reset()
    }



    
    override func tearDown() {
        MetadataIndex.shared.reset()
        SharedIndexMap.shared.reset()
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }


    
    // Helper to create dummy files
    private func createFiles() throws {
        let sub1 = tempDir.appendingPathComponent("Sub1")
        try FileManager.default.createDirectory(at: sub1, withIntermediateDirectories: true)
        
        try "content".write(to: tempDir.appendingPathComponent("root.txt"), atomically: true, encoding: .utf8)
        try "content".write(to: sub1.appendingPathComponent("nested.txt"), atomically: true, encoding: .utf8)
    }
    
    func testIndexingWarmUp() {
        // Arrange
        try? createFiles()
        let expectation = expectation(description: "Indexing complete")
        
        // Act
        // We use the sync version or wait for the async one
        // Since `warmDirectories` is async, we might need a way to wait.
        // For testing, we can simulate calls or use `runGlobalIndexingSync` if available, 
        // but `warmDirectories` is what we want to test.
        
        // However, `IndexingManager.warmDirectories` runs on a private queue.
        // We can't easily wait for it without internals.
        // Instead, let's test `runGlobalIndexingSync` which is exposed for testing/scripting.
        
        IndexingManager.shared.runGlobalIndexingSync(roots: [tempDir], includeHidden: false)
        MetadataIndex.shared.wait()
        
        // Assert via MetadataIndex
        let allFiles = MetadataIndex.shared.searchAllByName(query: "root.txt")
        XCTAssertFalse(allFiles.isEmpty, "root.txt not found in DB")

        
        let rootChildren = MetadataIndex.shared.listChildren(parentPath: tempDir.path, includeHidden: false)
        XCTAssertFalse(rootChildren.isEmpty, "rootChildren is empty for path: \(tempDir.path)")

        XCTAssertTrue(rootChildren.contains { $0.name == "root.txt" }, "root.txt not found in \(rootChildren.map { $0.name })")
        XCTAssertTrue(rootChildren.contains { $0.name == "Sub1" }, "Sub1 not found in \(rootChildren.map { $0.name })")
        
        let subPath = tempDir.appendingPathComponent("Sub1").path
        let subChildren = MetadataIndex.shared.listChildren(parentPath: subPath, includeHidden: false)
        XCTAssertFalse(subChildren.isEmpty, "subChildren is empty for path: \(subPath)")
        XCTAssertTrue(subChildren.contains { $0.name == "nested.txt" }, "nested.txt not found in \(subChildren.map { $0.name })")

        
        expectation.fulfill()
        wait(for: [expectation], timeout: 5.0)
    }
    
    func testHiddenFileExclusion() {
        try? createFiles()
        let hidden = tempDir.appendingPathComponent(".hidden")
        try? "secret".write(to: hidden, atomically: true, encoding: .utf8)
        
        IndexingManager.shared.runGlobalIndexingSync(roots: [tempDir], includeHidden: false)
        
        let children = MetadataIndex.shared.listChildren(parentPath: tempDir.path, includeHidden: true) // Ask DB for all
        // The indexer should NOT have indexed .hidden if includeHidden was false during indexing
        // However, `listChildren` logic queries the DB. If it wasn't inserted, it won't be there.
        
        // Note: The `listChildren` method has an `includeHidden` param that filters the SELECT or results.
        // We want to verify it's not in the DB at all if possible, or at least respected.
        
        // If we index with includeHidden: false, it shouldn't be in the DB even if we ask for it?
        // Let's verify standard behavior:
        XCTAssertFalse(children.contains { $0.name == ".hidden" })
    }
}

</file>

<file path="Tests/BetterFinderTests/IntegrationTests.swift">
import XCTest
import BetterFinderCore

/// Integration tests for end-to-end workflows
final class IntegrationTests: XCTestCase {
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("BetterFinderIntegration_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xEF, count: bytes)
        try data.write(to: url, options: .atomic)
    }
    
    override func tearDown() {
        super.tearDown()
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("BetterFinderIntegration_") {
                try? fm.removeItem(at: url)
            }
        }
    }
    
    // MARK: - File Operation Flow Tests
    
    func testTrashAndUndoFlow() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("integration_test.txt")
        try writeFile(file, bytes: 100)
        
        // Step 1: Verify file exists
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        
        // Step 2: Move to trash
        let trashedURL = await TrashManager.shared.moveToTrash(file)
        XCTAssertNotNil(trashedURL)
        
        // Step 3: Record operation for undo
        FileOperationHistory.shared.record(.trash(original: file, trashedURL: trashedURL!))
        
        // Step 4: Verify original is gone
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        
        // Step 5: Undo the trash operation
        XCTAssertTrue(FileOperationHistory.shared.canUndo)
        let undoSuccess = await FileOperationHistory.shared.undo()
        XCTAssertTrue(undoSuccess)
        
        // Step 6: Verify file is restored
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    
    func testCopyAndUndoFlow() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source_copy.txt")
        let dest = dir.appendingPathComponent("dest_copy.txt")
        try writeFile(source, bytes: 256)
        
        // Step 1: Copy file
        try FileManager.default.copyItem(at: source, to: dest)
        FileOperationHistory.shared.record(.copy(source: source, destination: dest))
        
        // Step 2: Verify copy exists
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
        
        // Step 3: Undo should delete the copy
        let undoSuccess = await FileOperationHistory.shared.undo()
        XCTAssertTrue(undoSuccess)
        
        // Step 4: Verify copy is gone, source remains
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
    }
    
    func testRenameAndUndoFlow() async throws {
        let dir = try makeTempDir()
        let original = dir.appendingPathComponent("original_name.txt")
        let renamed = dir.appendingPathComponent("new_name.txt")
        try writeFile(original, bytes: 50)
        
        // Step 1: Rename
        try FileManager.default.moveItem(at: original, to: renamed)
        FileOperationHistory.shared.record(.rename(original: original, renamed: renamed))
        
        // Step 2: Verify rename
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        
        // Step 3: Undo
        let undoSuccess = await FileOperationHistory.shared.undo()
        XCTAssertTrue(undoSuccess)
        
        // Step 4: Verify original name restored
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
    }
    
    // MARK: - Search Integration Tests
    
    func testSearchAcrossNestedDirectories() async throws {
        let dir = try makeTempDir()
        
        // Create nested structure
        let sub1 = dir.appendingPathComponent("folder1")
        let sub2 = dir.appendingPathComponent("folder2")
        let deep = sub1.appendingPathComponent("deep")
        
        try FileManager.default.createDirectory(at: sub1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sub2, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        
        // Create files at various levels
        try writeFile(dir.appendingPathComponent("target_root.txt"), bytes: 10)
        try writeFile(sub1.appendingPathComponent("target_level1.txt"), bytes: 10)
        try writeFile(sub2.appendingPathComponent("other.txt"), bytes: 10)
        try writeFile(deep.appendingPathComponent("target_deep.txt"), bytes: 10)
        
        // Search for "target"
        let results = try await AsyncFileManager.shared.search(in: dir, query: "target")
        
        let names = Set(results.map { $0.name })
        
        XCTAssertTrue(names.contains("target_root.txt"))
        XCTAssertTrue(names.contains("target_level1.txt"))
        XCTAssertTrue(names.contains("target_deep.txt"))
        XCTAssertFalse(names.contains("other.txt"))
    }
    
    // MARK: - Progress Tracking Integration Tests
    
    func testProgressTrackingMultipleFiles() {
        let items = (0..<5).map {
            FileOperationProgress.Item(
                source: URL(fileURLWithPath: "/tmp/file\($0).txt"),
                destination: URL(fileURLWithPath: "/tmp/dest/file\($0).txt"),
                totalBytes: Int64(($0 + 1) * 100)
            )
        }
        
        let progress = FileOperationProgress(operationType: .copy, items: items)
        
        // Total should be 100 + 200 + 300 + 400 + 500 = 1500
        XCTAssertEqual(progress.totalBytes, 1500)
        XCTAssertEqual(progress.overallProgress, 0)
        
        // Simulate copying first file
        progress.updateProgress(itemIndex: 0, bytesCompleted: 50)
        XCTAssertEqual(progress.overallProgress, 50.0 / 1500.0, accuracy: 0.01)
        
        progress.updateProgress(itemIndex: 0, bytesCompleted: 100)
        progress.markItemComplete(at: 0)
        
        XCTAssertEqual(progress.currentIndex, 1)
        XCTAssertFalse(progress.isComplete)
        
        // Complete all remaining
        for i in 1..<5 {
            progress.updateProgress(itemIndex: i, bytesCompleted: Int64((i + 1) * 100))
            progress.markItemComplete(at: i)
        }
        
        XCTAssertTrue(progress.isComplete)
        XCTAssertEqual(progress.overallProgress, 1.0, accuracy: 0.01)
    }
    
    // MARK: - AppState Integration Tests
    
    func testAppStatePrivateMode() {
        let state = AppState.shared
        
        // Store original state
        let originalPrivateMode = state.isPrivateMode
        
        // Toggle and verify
        state.togglePrivateMode()
        XCTAssertNotEqual(state.isPrivateMode, originalPrivateMode)
        
        // Toggle back
        state.togglePrivateMode()
        XCTAssertEqual(state.isPrivateMode, originalPrivateMode)
    }
    
    // MARK: - FileMetadata Batch Processing Tests
    
    func testBatchFileMetadataCreation() async throws {
        let dir = try makeTempDir()
        
        // Create 20 files
        for i in 0..<20 {
            try writeFile(dir.appendingPathComponent("batch_\(i).txt"), bytes: i * 10 + 10)
        }
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: false)
        
        var allMetadata: [FileMetadata] = []
        for try await batch in stream {
            allMetadata.append(contentsOf: batch)
        }
        
        XCTAssertEqual(allMetadata.count, 20)
        
        // Verify all have valid properties
        for metadata in allMetadata {
            XCTAssertFalse(metadata.name.isEmpty)
            XCTAssertGreaterThan(metadata.size, 0)
            XCTAssertFalse(metadata.humanSize.isEmpty)
        }
    }
}

</file>

<file path="Tests/BetterFinderTests/LaunchFlowTests.swift">
import XCTest
import AppKit
@testable import BetterFinderCore

final class LaunchFlowTests: XCTestCase {

    private var originalUseMetalShell = false

    override func setUp() {
        super.setUp()
        originalUseMetalShell = SettingsManager.shared.useMetalShell
        SettingsManager.shared.useMetalShell = false
    }

    override func tearDown() {
        SettingsManager.shared.useMetalShell = originalUseMetalShell
        super.tearDown()
    }

    private func drainMainRunLoop() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    private func closeWindows(for delegate: AppDelegate) {
        for controller in delegate.mainWindowControllers {
            controller.close()
        }
        for controller in delegate.metalShellWindowControllers {
            controller.close()
        }
    }

    func testShowMainWindowBuildsConfiguredStandardWindow() {
        let delegate = AppDelegate()
        defer { closeWindows(for: delegate) }

        delegate.showMainWindow()
        drainMainRunLoop()

        XCTAssertEqual(delegate.mainWindowControllers.count, 1)
        XCTAssertEqual(delegate.metalShellWindowControllers.count, 0)

        guard let controller = delegate.mainWindowControllers.first else {
            XCTFail("Expected a main window controller after launch path")
            return
        }
        guard let window = controller.window else {
            XCTFail("Expected launched controller to own a window")
            return
        }

        // Regression guard: launch must attach a concrete content tree, not a blank window shell.
        XCTAssertNotNil(window.contentViewController)
        XCTAssertFalse(window.isRestorable)
        XCTAssertNil(window.restorationClass)
    }

    func testReopenWithoutVisibleWindowsRecreatesMainWindow() {
        let delegate = AppDelegate()
        defer { closeWindows(for: delegate) }

        XCTAssertTrue(delegate.mainWindowControllers.isEmpty)

        let handled = delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false)
        drainMainRunLoop()

        XCTAssertTrue(handled)
        XCTAssertEqual(delegate.mainWindowControllers.count, 1)
    }

    func testStateRestorationPolicyIsDisabledAtAppLevel() {
        let delegate = AppDelegate()

        XCTAssertFalse(delegate.applicationShouldRestoreApplicationState(NSApplication.shared))
        XCTAssertFalse(delegate.applicationShouldSaveApplicationState(NSApplication.shared))
        XCTAssertTrue(delegate.applicationSupportsSecureRestorableState(NSApplication.shared))
    }

    func testPaneControllerHidesTabChromeWhenSingleTab() {
        let pane = PaneController(
            position: .leading,
            initialDirectory: FileManager.default.homeDirectoryForCurrentUser,
            delegate: nil
        )
        _ = pane.view

        XCTAssertEqual(pane.debugTabCount, 1)
        XCTAssertEqual(pane.debugTabViewType, .noTabsNoBorder)
    }

    func testPaneControllerUsesClassicTabsWhenMultipleTabs() {
        let pane = PaneController(
            position: .leading,
            initialDirectory: FileManager.default.homeDirectoryForCurrentUser,
            delegate: nil
        )
        _ = pane.view
        pane.newTab()

        XCTAssertEqual(pane.debugTabCount, 2)
        XCTAssertEqual(pane.debugTabViewType, .topTabsBezelBorder)
    }
}

</file>

<file path="Tests/BetterFinderTests/ManagerTests.swift">
import XCTest
import BetterFinderCore

/// Tests for manager classes
final class ManagerTests: XCTestCase {
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("BetterFinderTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xAB, count: bytes)
        try data.write(to: url, options: .atomic)
    }
    
    override func tearDown() {
        super.tearDown()
        // Clean up temp directories
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("BetterFinderTests_") {
                try? fm.removeItem(at: url)
            }
        }
    }
    
    // MARK: - TrashManager Tests
    
    func testTrashManagerMoveToTrash() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("trash_test.txt")
        try writeFile(file, bytes: 100)
        
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        
        let trashedURL = await TrashManager.shared.moveToTrash(file)
        
        XCTAssertNotNil(trashedURL, "File should be moved to trash")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "Original file should be gone")
        XCTAssertTrue(TrashManager.shared.isInTrash(trashedURL!), "Trashed file should be in trash")
    }
    
    func testTrashManagerMoveMultipleToTrash() async throws {
        let dir = try makeTempDir()
        let files = (0..<3).map { dir.appendingPathComponent("file_\($0).txt") }
        for file in files {
            try writeFile(file, bytes: 50)
        }
        
        let trashedURLs = await TrashManager.shared.moveToTrash(files)
        
        XCTAssertNotNil(trashedURLs)
        XCTAssertEqual(trashedURLs?.count, 3)
        
        for file in files {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }
    
    func testTrashManagerTrashURL() {
        let trashURL = TrashManager.shared.trashURL
        XCTAssertTrue(trashURL.path.contains(".Trash"))
    }
    
    func testTrashManagerIsInTrash() {
        let normalFile = URL(fileURLWithPath: "/Users/test/Documents/file.txt")
        let trashFile = URL(fileURLWithPath: "/Users/test/.Trash/file.txt")
        
        XCTAssertFalse(TrashManager.shared.isInTrash(normalFile))
        XCTAssertTrue(TrashManager.shared.isInTrash(trashFile))
    }
    
    // MARK: - FileOperationHistory Tests
    
    func testFileOperationHistoryRecordAndUndo() async throws {
        let history = FileOperationHistory.shared
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        try writeFile(source, bytes: 100)
        
        // Simulate a move operation
        try FileManager.default.moveItem(at: source, to: dest)
        history.record(.move(source: source, destination: dest))
        
        XCTAssertTrue(history.canUndo, "Should be able to undo")
        XCTAssertEqual(history.undoActionName, "Undo Move")
        
        // Undo the move
        let success = await history.undo()
        XCTAssertTrue(success, "Undo should succeed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "Source should exist after undo")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "Dest should not exist after undo")
    }
    
    func testFileOperationHistoryRecordAndRedo() async throws {
        let history = FileOperationHistory.shared
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("redo_source.txt")
        let dest = dir.appendingPathComponent("redo_dest.txt")
        
        try writeFile(source, bytes: 100)
        
        // Move and record
        try FileManager.default.moveItem(at: source, to: dest)
        history.record(.move(source: source, destination: dest))
        
        // Undo
        _ = await history.undo()
        XCTAssertTrue(history.canRedo, "Should be able to redo after undo")
        XCTAssertEqual(history.redoActionName, "Redo Move")
        
        // Redo
        let success = await history.redo()
        XCTAssertTrue(success, "Redo should succeed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "Source should not exist after redo")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path), "Dest should exist after redo")
    }
    
    func testFileOperationHistoryCopyUndo() async throws {
        let history = FileOperationHistory.shared
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("copy_source.txt")
        let dest = dir.appendingPathComponent("copy_dest.txt")
        
        try writeFile(source, bytes: 100)
        try FileManager.default.copyItem(at: source, to: dest)
        history.record(.copy(source: source, destination: dest))
        
        XCTAssertEqual(history.undoActionName, "Undo Copy")
        
        let success = await history.undo()
        XCTAssertTrue(success)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "Source should still exist")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "Copy should be deleted on undo")
    }
    
    // MARK: - FileOperationProgress Tests
    
    func testFileOperationProgressInitialization() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/a.txt"), destination: nil, totalBytes: 1000),
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/b.txt"), destination: nil, totalBytes: 2000)
        ]
        
        let progress = FileOperationProgress(operationType: .delete, items: items)
        
        XCTAssertEqual(progress.operationType, .delete)
        XCTAssertEqual(progress.items.count, 2)
        XCTAssertEqual(progress.totalBytes, 3000)
        XCTAssertEqual(progress.overallProgress, 0)
        XCTAssertFalse(progress.isComplete)
        XCTAssertFalse(progress.isCancelled)
    }
    
    func testFileOperationProgressUpdate() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/a.txt"), destination: nil, totalBytes: 1000),
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/b.txt"), destination: nil, totalBytes: 1000)
        ]
        
        let progress = FileOperationProgress(operationType: .copy, items: items)
        
        progress.updateProgress(itemIndex: 0, bytesCompleted: 500)
        XCTAssertEqual(progress.overallProgress, 0.25, accuracy: 0.01)
        
        progress.updateProgress(itemIndex: 0, bytesCompleted: 1000)
        XCTAssertEqual(progress.overallProgress, 0.5, accuracy: 0.01)
        
        progress.markItemComplete(at: 0)
        XCTAssertEqual(progress.currentIndex, 1)
        
        progress.markItemComplete(at: 1)
        XCTAssertTrue(progress.isComplete)
    }
    
    func testFileOperationProgressCancel() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/a.txt"), destination: nil, totalBytes: 1000)
        ]
        
        let progress = FileOperationProgress(operationType: .move, items: items)
        XCTAssertFalse(progress.isCancelled)
        
        progress.cancel()
        XCTAssertTrue(progress.isCancelled)
    }
    
    func testFileOperationProgressStatusText() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/file1.txt"), destination: nil, totalBytes: 100),
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/file2.txt"), destination: nil, totalBytes: 100)
        ]
        
        let progress = FileOperationProgress(operationType: .copy, items: items)
        XCTAssertEqual(progress.statusText, "Copying 1 of 2")
        XCTAssertEqual(progress.currentFileName, "file1.txt")
        
        progress.markItemComplete(at: 0)
        XCTAssertEqual(progress.statusText, "Copying 2 of 2")
        XCTAssertEqual(progress.currentFileName, "file2.txt")
    }
    
    // MARK: - AsyncFileManager Tests
    
    func testAsyncFileManagerSearchContainsQuery() async throws {
        let dir = try makeTempDir()
        
        // Create files with different names
        let matches = ["findme.txt", "also_findme.log", "findme_too.swift"]
        let nonMatches = ["other.txt", "random.log"]
        
        for name in matches + nonMatches {
            try writeFile(dir.appendingPathComponent(name), bytes: 10)
        }
        
        let results = try await AsyncFileManager.shared.search(in: dir, query: "findme")
        
        let names = Set(results.map { $0.name })
        
        for match in matches {
            XCTAssertTrue(names.contains(match), "Should find \(match)")
        }
        for nonMatch in nonMatches {
            XCTAssertFalse(names.contains(nonMatch), "Should not find \(nonMatch)")
        }
    }
    
    func testAsyncFileManagerDirectoryListing() async throws {
        let dir = try makeTempDir()
        
        // Create some files
        try writeFile(dir.appendingPathComponent("file1.txt"), bytes: 100)
        try writeFile(dir.appendingPathComponent("file2.txt"), bytes: 200)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("subdir"), withIntermediateDirectories: true)
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: false)
        
        var results: [FileMetadata] = []
        for try await batch in stream {
            results.append(contentsOf: batch)
        }
        
        XCTAssertEqual(results.count, 3)
        let names = results.map { $0.name }
        XCTAssertTrue(names.contains("file1.txt"))
        XCTAssertTrue(names.contains("file2.txt"))
        XCTAssertTrue(names.contains("subdir"))
    }
    
    func testAsyncFileManagerSortBySize() async throws {
        let dir = try makeTempDir()
        
        try writeFile(dir.appendingPathComponent("small.txt"), bytes: 10)
        try writeFile(dir.appendingPathComponent("medium.txt"), bytes: 100)
        try writeFile(dir.appendingPathComponent("large.txt"), bytes: 1000)
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .size, showHidden: false)
        
        var results: [FileMetadata] = []
        for try await batch in stream {
            results.append(contentsOf: batch)
        }
        
        XCTAssertEqual(results.count, 3)
        // Size sort is descending by default
        XCTAssertEqual(results[0].name, "large.txt")
        XCTAssertEqual(results[2].name, "small.txt")
    }
    
    // MARK: - Icon Manager Extended Tests
    
    func testIconManagerVariousFileTypes() {
        let manager = IconManager.shared
        
        let testCases: [(String, Bool)] = [
            ("/tmp/test.pdf", false),
            ("/tmp/test.swift", false),
            ("/tmp/test.py", false),
            ("/tmp/test.js", false),
            ("/tmp/test.png", false),
            ("/tmp/test.mp4", false),
            ("/Applications", true),
            ("/Users", true),
            ("/tmp/test.zip", false),
        ]
        
        for (path, isDir) in testCases {
            let url = URL(fileURLWithPath: path)
            let icon = manager.icon(for: url, isDirectory: isDir)
            XCTAssertTrue(icon.isValid, "Icon for \(path) should be valid")
        }
    }
}

</file>

<file path="Tests/BetterFinderTests/PermissionsManagerTests.swift">
import XCTest
@testable import BetterFinderCore

final class PermissionsManagerTests: XCTestCase {

    func testEvaluateFullDiskAccessReturnsTrueWhenAnyProbeGranted() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.notFound, .granted]
        )
        XCTAssertTrue(result)
    }

    func testEvaluateFullDiskAccessReturnsFalseWhenMixedGrantedAndDenied() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.granted, .denied]
        )
        XCTAssertFalse(result)
    }

    func testEvaluateFullDiskAccessReturnsFalseWhenDeniedAndNoGranted() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.notFound, .denied, .notFound]
        )
        XCTAssertFalse(result)
    }

    func testEvaluateFullDiskAccessReturnsFalseWhenAllProbesUnknown() {
        let result = PermissionsManager.evaluateFullDiskAccess(
            from: [.notFound, .notFound]
        )
        XCTAssertFalse(result)
    }
}

</file>

<file path="Tests/BetterFinderTests/StateTests.swift">
import XCTest
@testable import BetterFinderCore

final class StateTests: XCTestCase {
    
    // MARK: - RecentLocationsManager Tests
    
    func testRecentLocationsRecording() {
        let manager = RecentLocationsManager.shared
        manager.clearRecents()
        
        let url1 = URL(fileURLWithPath: "/tmp/folder1", isDirectory: true)
        let url2 = URL(fileURLWithPath: "/tmp/folder2", isDirectory: true)
        
        // 1. Record first visit
        manager.recordVisit(to: url1)
        XCTAssertEqual(manager.recentLocations.count, 1)
        XCTAssertEqual(manager.recentLocations.first?.path, url1.path)
        
        // 2. Record second visit (should be prepended)
        manager.recordVisit(to: url2)
        XCTAssertEqual(manager.recentLocations.count, 2)
        XCTAssertEqual(manager.recentLocations.first?.path, url2.path)
        XCTAssertEqual(manager.recentLocations.last?.path, url1.path)
        
        // 3. Re-visit first (should move to front)
        manager.recordVisit(to: url1)
        XCTAssertEqual(manager.recentLocations.count, 2)
        XCTAssertEqual(manager.recentLocations.first?.path, url1.path)
        XCTAssertEqual(manager.recentLocations.last?.path, url2.path)
    }
    
    func testRecentLocationsCapacity() {
        let manager = RecentLocationsManager.shared
        manager.clearRecents()
        
        // Fill capacity (suppose max is 10)
        for i in 0..<15 {
            let url = URL(fileURLWithPath: "/tmp/folder_\(i)", isDirectory: true)
            manager.recordVisit(to: url)
        }
        
        XCTAssertLessThanOrEqual(manager.recentLocations.count, 10, "Should not exceed max capacity")
        XCTAssertEqual(manager.recentLocations.first?.path, "/tmp/folder_14")
    }
    
    // MARK: - TagsManager Tests
    
    func testTagsManager() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test_tags.txt")
        try "test".write(to: fileURL, atomically: true, encoding: .utf8)
        
        let manager = TagsManager.shared
        
        // 1. Initial state (empty)
        XCTAssertTrue(manager.tags(for: fileURL).isEmpty)
        
        // 2. Add tag
        let tag1 = TagsManager.Tag(name: "Project", colorIndex: 4) // Blue
        manager.addTag(tag1, to: fileURL)
        
        let tagsAfterAdd = manager.tags(for: fileURL)
        XCTAssertEqual(tagsAfterAdd.count, 1)
        XCTAssertEqual(tagsAfterAdd.first?.name, "Project")
        XCTAssertEqual(tagsAfterAdd.first?.color, .blue)
        
        // 3. Add another tag
        let tag2 = TagsManager.Tag(name: "Important", colorIndex: 6) // Red
        manager.addTag(tag2, to: fileURL)
        
        let tagsAfterSecond = manager.tags(for: fileURL)
        XCTAssertEqual(tagsAfterSecond.count, 2)
        XCTAssertTrue(tagsAfterSecond.contains { $0.name == "Important" })
        
        // 4. Remove tag
        manager.removeTag(tag1, from: fileURL)
        let tagsAfterRemove = manager.tags(for: fileURL)
        XCTAssertEqual(tagsAfterRemove.count, 1)
        XCTAssertEqual(tagsAfterRemove.first?.name, "Important")
        
        // 5. Clear tags
        manager.clearTags(for: fileURL)
        XCTAssertTrue(manager.tags(for: fileURL).isEmpty)
    }
}

</file>

<file path="Tests/BetterFinderTests/ViewTests.swift">
import XCTest
import AppKit
@testable import BetterFinderCore

/// Tests for view-related functionality
final class ViewTests: XCTestCase {
    
    // MARK: - FileMetadata Tests
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("BetterFinderViewTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xCD, count: bytes)
        try data.write(to: url, options: .atomic)
    }

    private func currentCollectionItemSize(
        in view: ModernFileListView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> NSSize {
        guard let scrollView = view.subviews.compactMap({ $0 as? NSScrollView }).first,
              let collectionView = scrollView.documentView as? NSCollectionView,
              let layout = collectionView.collectionViewLayout as? NSCollectionViewFlowLayout else {
            XCTFail("Unable to inspect ModernFileListView collection layout", file: file, line: line)
            return .zero
        }
        return layout.itemSize
    }
    
    override func tearDown() {
        super.tearDown()
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("BetterFinderViewTests_") {
                try? fm.removeItem(at: url)
            }
        }
    }
    
    func testFileMetadataDirectory() throws {
        let dir = try makeTempDir()
        let subDir = dir.appendingPathComponent("TestFolder")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        
        let metadata = try FileMetadata(url: subDir)
        
        XCTAssertEqual(metadata.name, "TestFolder")
        XCTAssertTrue(metadata.isDirectory)
    }
    
    func testFileMetadataFileExtension() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("document.pdf")
        try writeFile(file, bytes: 1024)
        
        let metadata = try FileMetadata(url: file)
        
        // Verify it's a PDF file
        XCTAssertTrue(metadata.name.hasSuffix(".pdf"))
        XCTAssertFalse(metadata.isDirectory)
    }
    
    func testFileMetadataHiddenFile() throws {
        let dir = try makeTempDir()
        let hiddenFile = dir.appendingPathComponent(".hidden")
        try writeFile(hiddenFile, bytes: 10)
        
        let metadata = try FileMetadata(url: hiddenFile)
        
        XCTAssertEqual(metadata.name, ".hidden")
        XCTAssertTrue(metadata.isHidden)
    }
    
    func testFileMetadataHumanSize() throws {
        let dir = try makeTempDir()
        
        let smallFile = dir.appendingPathComponent("small.txt")
        try writeFile(smallFile, bytes: 512)
        let smallMeta = try FileMetadata(url: smallFile)
        XCTAssertFalse(smallMeta.humanSize.isEmpty)
        XCTAssertTrue(smallMeta.humanSize.contains("bytes") || smallMeta.humanSize.contains("KB"))
        
        let largeFile = dir.appendingPathComponent("large.bin")
        try writeFile(largeFile, bytes: 1024 * 1024)
        let largeMeta = try FileMetadata(url: largeFile)
        XCTAssertTrue(largeMeta.humanSize.contains("MB") || largeMeta.humanSize.contains("KB"))
    }
    
    func testFileMetadataDateStrings() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("dated.txt")
        try writeFile(file, bytes: 100)
        
        let metadata = try FileMetadata(url: file)
        
        XCTAssertFalse(metadata.relativeDateString.isEmpty)
    }
    
    // MARK: - DesignSystem Tests
    
    func testDesignSystemColors() {
        // Ensure all colors can be created without crashing
        _ = DesignSystem.Colors.background.nsColor
        _ = DesignSystem.Colors.surfaceBase.nsColor
        _ = DesignSystem.Colors.surfaceHover.nsColor
        _ = DesignSystem.Colors.textPrimary.nsColor
        _ = DesignSystem.Colors.textSecondary.nsColor
        _ = DesignSystem.Colors.textTertiary.nsColor
        _ = DesignSystem.Colors.primary.nsColor
        _ = DesignSystem.Colors.selection.nsColor
        _ = DesignSystem.Colors.separator.nsColor
        
        XCTAssertTrue(true, "All colors created successfully")
    }
    
    func testDesignSystemTypography() {
        let fonts = [
            DesignSystem.Typography.bodyMedium.nsFont,
            DesignSystem.Typography.bodySmall.nsFont,
            DesignSystem.Typography.labelSmall.nsFont,
            DesignSystem.Typography.captionMedium.nsFont
        ]
        
        for font in fonts {
            XCTAssertGreaterThan(font.pointSize, 0)
        }
    }
    
    func testDesignSystemLayout() {
        XCTAssertGreaterThan(DesignSystem.Layout.rowHeight, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarMinWidth, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarMaxWidth, DesignSystem.Layout.sidebarMinWidth)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarRowHeight, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.iconSizeSmall, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.iconSizeMedium, DesignSystem.Layout.iconSizeSmall)
    }
    
    func testDesignSystemSpacing() {
        XCTAssertGreaterThan(DesignSystem.Spacing.xxs, 0)
        XCTAssertGreaterThan(DesignSystem.Spacing.xs, DesignSystem.Spacing.xxs)
        XCTAssertGreaterThan(DesignSystem.Spacing.sm, DesignSystem.Spacing.xs)
        XCTAssertGreaterThan(DesignSystem.Spacing.md, DesignSystem.Spacing.sm)
        XCTAssertGreaterThan(DesignSystem.Spacing.lg, DesignSystem.Spacing.md)
        XCTAssertGreaterThan(DesignSystem.Spacing.xl, DesignSystem.Spacing.lg)
    }
    
    func testDesignSystemAnimation() {
        XCTAssertGreaterThan(DesignSystem.Animation.fast, 0)
        XCTAssertGreaterThan(DesignSystem.Animation.medium, DesignSystem.Animation.fast)
        XCTAssertGreaterThan(DesignSystem.Animation.slow, DesignSystem.Animation.medium)
    }
    
    func testDesignSystemRadius() {
        XCTAssertGreaterThanOrEqual(DesignSystem.Radius.sm, 0)
        XCTAssertGreaterThanOrEqual(DesignSystem.Radius.md, DesignSystem.Radius.sm)
        XCTAssertGreaterThanOrEqual(DesignSystem.Radius.lg, DesignSystem.Radius.md)
    }

    func testModernFileListViewGridLayoutClampsInvalidDimensions() {
        let originalGridIconSize = SettingsManager.shared.gridIconSize
        defer { SettingsManager.shared.gridIconSize = originalGridIconSize }

        let view = ModernFileListView(frame: NSRect(x: 0, y: 0, width: 0, height: 300))
        view.setDisplayMode(.grid)

        // Regression: invalid sizes from slider/settings must not propagate to flow layout.
        SettingsManager.shared.gridIconSize = -500
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()

        let negativeSize = currentCollectionItemSize(in: view)
        XCTAssertTrue(negativeSize.width.isFinite)
        XCTAssertTrue(negativeSize.height.isFinite)
        XCTAssertGreaterThan(negativeSize.width, 0)
        XCTAssertGreaterThan(negativeSize.height, 0)

        SettingsManager.shared.gridIconSize = .greatestFiniteMagnitude
        view.frame = NSRect(x: 0, y: 0, width: 1, height: 300)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()

        let hugeSize = currentCollectionItemSize(in: view)
        XCTAssertTrue(hugeSize.width.isFinite)
        XCTAssertTrue(hugeSize.height.isFinite)
        XCTAssertGreaterThan(hugeSize.width, 0)
        XCTAssertGreaterThan(hugeSize.height, 0)
    }
}

</file>

<file path="create_dmg.sh">
#!/bin/bash
set -e

APP_NAME="Better Finder"
DMG_NAME="/Users/harshabalakrishnan/Downloads/BetterFinder_Installer.dmg"
VOL_NAME="Better Finder"

# 1. Build the App Bundle
echo "🏗️  Running packaging script..."
./package_app.sh

# 2. Prepare for DMG creation
echo "💿 Preparing DMG contents..."
rm -f "$DMG_NAME"
rm -rf "dmg_staging"
mkdir -p "dmg_staging"

cp -R "$APP_NAME.app" "dmg_staging/"

# Create symlink to Applications
ln -s /Applications "dmg_staging/Applications"

# 3. Create DMG
echo "📦 Creating DMG..."
hdiutil create \
  -volname "$VOL_NAME" \
  -srcfolder "dmg_staging" \
  -ov -format UDZO \
  "$DMG_NAME"

# 4. Cleanup
echo "🧹 Cleaning up..."
rm -rf "dmg_staging"

echo "✅ DMG Created at: $DMG_NAME"
open "/Users/harshabalakrishnan/Downloads"

</file>

<file path="fix_build_hang.sh">
#!/bin/bash
echo "🛑 Checking for stuck swift processes..."
# Kill any processes matching swift-build, swift-driver, swift-frontend
pkill -f swift-build
pkill -f swift-driver
pkill -f swift-frontend
pkill -f swift

echo "🧹 Cleaning .build directory..."
rm -rf .build

echo "🔄 Starting validtion build (VERBOSE mode)..."
# Use debug build first to verify
swift build -v

</file>

<file path="generate_context.sh">
#!/bin/bash
OUTPUT="Project_Context.md"

cat > "$OUTPUT" <<EOF
# Better Finder Project Context

## Mission
To build the fastest, most premium file manager for macOS, superior to Finder.
- **Engine**: C++ Indexing + SQLite + WAL Mode.
- **Rendering**: Metal-accelerated UI (120fps).
- **UX**: Instant navigation, indeterminate progress feedback, polished onboarding.

## Recent Changes (Feb 2026)
1. **Storage Optimization**: Implemented WAL Checkpointing (\`maybeCheckpointWal\`) to prevent DB bloat (50GB+ -> Optimized).
2. **Stability**: Fixed Layout Loop in \`ModernFileListView\` (epsilon check) and Zombie Indexer processes (\`stopDaemon\` on generic termination).
3. **UI Polish**: 
    - Updated Onboarding with SF Symbols and "Metal/Speed" branding.
    - Added "Enable Animations" toggle in Settings.
    - Added Dock Menu ("Open New Window").
4. **Build System**:
    - Created \`create_dmg.sh\` for one-click release building.
    - Fixed build errors in \`OnboardingWindowController\` and \`MetadataIndex\`.

## Usage
- **Build Release**: Run \`./create_dmg.sh\`. Artifact is in \`~/Downloads\`.
- **Restart Context**: Use this file to ground future agents.

# Source Code
EOF

find . -type f \( -name "*.swift" -o -name "*.cpp" -o -name "*.h" -o -name "*.sh" -o -name "*.md" \) \
    -not -path "./.build/*" \
    -not -path "./.swiftpm/*" \
    -not -name "Project_Context.md" \
    -not -name "full_source_code.md" \
    -print0 | sort -z | while IFS= read -r -d '' file; do
    
    echo "Processing: $file"
    echo "" >> "$OUTPUT"
    echo "<file path=\"${file#./}\">" >> "$OUTPUT"
    cat "$file" >> "$OUTPUT"
    echo "" >> "$OUTPUT"
    echo "</file>" >> "$OUTPUT"
done

echo "✅ Generated $OUTPUT"

</file>

<file path="generate_context.swift">
import Foundation

let outputPath = "Project_Context.md"
let fileManager = FileManager.default
let currentDir = FileManager.default.currentDirectoryPath
let rootURL = URL(fileURLWithPath: currentDir)

let header = """
# Better Finder Project Context

## Mission
To build the fastest, most premium file manager for macOS, superior to Finder.
- **Engine**: C++ Indexing + SQLite + WAL Mode.
- **Rendering**: Metal-accelerated UI (120fps).
- **UX**: Instant navigation, indeterminate progress feedback, polished onboarding.

## Recent Changes (Feb 2026)
1. **Storage Optimization**: Implemented WAL Checkpointing (`maybeCheckpointWal`) to prevent DB bloat (50GB+ -> Optimized).
2. **Stability**: Fixed Layout Loop in `ModernFileListView` (epsilon check) and Zombie Indexer processes (`stopDaemon` on generic termination).
3. **UI Polish**: 
    - Updated Onboarding with SF Symbols and "Metal/Speed" branding.
    - Added "Enable Animations" toggle in Settings.
    - Added Dock Menu ("Open New Window").
4. **Build System**:
    - Created `create_dmg.sh` for one-click release building.
    - Fixed build errors in `OnboardingWindowController` and `MetadataIndex`.

## Usage
- **Build Release**: Run `./create_dmg.sh`. Artifact is in `~/Downloads`.
- **Restart Context**: Use this file to ground future agents.

# Source Code

"""

do {
    try header.write(toFile: outputPath, atomically: true, encoding: .utf8)
    
    // Find files
    let resourceKeys: [URLResourceKey] = [.isDirectoryKey]
    let enumerator = fileManager.enumerator(at: rootURL, includingPropertiesForKeys: resourceKeys, options: [.skipsHiddenFiles])!
    
    var filePaths: [URL] = []
    
    for case let fileURL as URL in enumerator {
        let ext = fileURL.pathExtension
        let path = fileURL.path
        
        // Filter
        if [ "swift", "cpp", "h", "sh", "md" ].contains(ext) {
            // Exclude self and large docs (except README)
            if fileURL.lastPathComponent == "Project_Context.md" { continue }
            if fileURL.lastPathComponent == "full_source_code.md" { continue }
            if path.contains(".build") { continue }
            
            filePaths.append(fileURL)
        }
    }
    
    // Sort
    filePaths.sort { $0.path < $1.path }
    
    // Append
    if let fileHandle = FileHandle(forWritingAtPath: outputPath) {
        fileHandle.seekToEndOfFile()
        
        for url in filePaths {
            // Relative path
            let relativePath = url.path.replacingOccurrences(of: currentDir + "/", with: "")
            
            print("Processing: \(relativePath)")
            
            let fileHeader = "\n\n<file path=\"\(relativePath)\">\n"
            if let data = fileHeader.data(using: .utf8) {
                fileHandle.write(data)
            }
            
            if let content = try? String(contentsOf: url, encoding: .utf8) {
                if let data = content.data(using: .utf8) {
                    fileHandle.write(data)
                }
            }
            
            let fileFooter = "\n</file>\n"
            if let data = fileFooter.data(using: .utf8) {
                fileHandle.write(data)
            }
        }
        
        fileHandle.closeFile()
    }
    
    print("✅ Project_Context.md generated successfully.")
    
} catch {
    print("Error: \(error)")
}

</file>

<file path="package_app.sh">
#!/bin/bash
set -e
set -x

APP_NAME="Better Finder"
ICON_SOURCE="Sources/BetterFinderCore/App/AppIcon.png"
STAGING_DIR="$(mktemp -d /tmp/betterfinder-package.XXXXXX)"
APP_BUNDLE="$STAGING_DIR/$APP_NAME.app"

cleanup() {
  rm -rf "$STAGING_DIR" "BetterFinder.iconset"
}
trap cleanup EXIT
export COPYFILE_DISABLE=1

echo "🚀 Building $APP_NAME for Release (optimized for Apple Silicon)..."

build_env() {
  "$@"
}

BUILD_DIR="$(build_env swift build -c release -Xswiftc -O --disable-sandbox --show-bin-path)"
build_env swift build -c release --product BetterFinder >/dev/null
build_env swift build -c release --product BetterFinderIndexer >/dev/null
build_env swift build -c release --product BetterFinderIndexerCPP >/dev/null

BIN_CANDIDATES=(
  "$BUILD_DIR"
  "$PWD/.build/arm64-apple-macosx/release"
  "$PWD/.build/x86_64-apple-macosx/release"
)

# Debug: Print where we are looking
echo "🔎 Looking for binaries in:"
for dir in "${BIN_CANDIDATES[@]}"; do
    echo "   - $dir"
done

APP_BIN=""
INDEXER_BIN=""
CPP_BIN=""
for dir in "${BIN_CANDIDATES[@]}"; do
  if [ -z "$APP_BIN" ] && [ -f "$dir/BetterFinder" ]; then
    APP_BIN="$dir/BetterFinder"
  fi
  if [ -z "$INDEXER_BIN" ] && [ -f "$dir/BetterFinderIndexer" ]; then
    INDEXER_BIN="$dir/BetterFinderIndexer"
  fi
  if [ -z "$CPP_BIN" ] && [ -f "$dir/BetterFinderIndexerCPP" ]; then
    CPP_BIN="$dir/BetterFinderIndexerCPP"
  fi
done

if [ -z "$APP_BIN" ]; then
  echo "❌ BetterFinder binary not found. Searched:"
  printf '   - %s\n' "${BIN_CANDIDATES[@]}"
  exit 1
fi

echo "📦 Creating App Bundle Structure..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

echo "📄 Creating Info.plist..."
cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>BetterFinder</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleIdentifier</key>
    <string>com.betterfinder.app</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.3</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "📥 Copying Executable..."
cp "$APP_BIN" "$APP_BUNDLE/Contents/MacOS/"
if [ -n "$INDEXER_BIN" ] && [ -f "$INDEXER_BIN" ]; then
    cp "$INDEXER_BIN" "$APP_BUNDLE/Contents/MacOS/"
fi
if [ -n "$CPP_BIN" ] && [ -f "$CPP_BIN" ]; then
    cp "$CPP_BIN" "$APP_BUNDLE/Contents/MacOS/"
fi

# ------------------------------------------------------------------
# CRITICAL FIX: Application Resource Copying (Simulating SwiftPM Bundle)
# ------------------------------------------------------------------
# SwiftPM builds static executables but puts resources (like Metal libraries)
# in separate .bundle directories next to the executable.
# We MUST copy these into the App Bundle for Bundle.module to find them.

echo "📦 Copying SwiftPM Resource Bundles..."
# Get the directory where the binary was found
BIN_DIR=$(dirname "$APP_BIN")
echo "   Source: $BIN_DIR"

# 1. Copy all .bundle directories (e.g. BetterFinder_BetterFinderCore.bundle)
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -print0 | while IFS= read -r -d '' bundle; do
    echo "   - Found resource bundle: $(basename "$bundle")"
    ditto --noextattr --norsrc "$bundle" "$APP_BUNDLE/Contents/Resources/$(basename "$bundle")"
done

# 2. ALSO copy the Shaders.metal manually if needed? 
# No, SwiftPM compiles them into default.metallib inside the bundle.
# But we should double check if a loose .metallib exists.
find "$BIN_DIR" -maxdepth 1 -name "*.metallib" -print0 | while IFS= read -r -d '' lib; do
    echo "   - Found metal lib: $(basename "$lib")"
    cp "$lib" "$APP_BUNDLE/Contents/Resources/"
done

echo "🎨 Processing Icon..."

# Validate if source is a real image (PNG/JPEG)
if file "$ICON_SOURCE" | grep -qE 'PNG|JPEG|image'; then
    echo "   (Source is valid image)"
    mkdir -p BetterFinder.iconset
    sips -z 16 16     "$ICON_SOURCE" --out BetterFinder.iconset/icon_16x16.png > /dev/null 2>&1
    sips -z 32 32     "$ICON_SOURCE" --out BetterFinder.iconset/icon_16x16@2x.png > /dev/null 2>&1
    sips -z 32 32     "$ICON_SOURCE" --out BetterFinder.iconset/icon_32x32.png > /dev/null 2>&1
    sips -z 64 64     "$ICON_SOURCE" --out BetterFinder.iconset/icon_32x32@2x.png > /dev/null 2>&1
    sips -z 128 128   "$ICON_SOURCE" --out BetterFinder.iconset/icon_128x128.png > /dev/null 2>&1
    sips -z 256 256   "$ICON_SOURCE" --out BetterFinder.iconset/icon_128x128@2x.png > /dev/null 2>&1
    sips -z 256 256   "$ICON_SOURCE" --out BetterFinder.iconset/icon_256x256.png > /dev/null 2>&1
    sips -z 512 512   "$ICON_SOURCE" --out BetterFinder.iconset/icon_256x256@2x.png > /dev/null 2>&1
    sips -z 512 512   "$ICON_SOURCE" --out BetterFinder.iconset/icon_512x512.png > /dev/null 2>&1
    sips -z 1024 1024 "$ICON_SOURCE" --out BetterFinder.iconset/icon_512x512@2x.png > /dev/null 2>&1
    
    # Try to clean up iconset images before converting to icns
    xattr -cr BetterFinder.iconset

    if iconutil -c icns BetterFinder.iconset -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"; then
        echo "✅ Generated AppIcon.icns"
    else
        echo "⚠️ Failed to generate icns, using png fallback"
        cp "$ICON_SOURCE" "$APP_BUNDLE/Contents/Resources/AppIcon.png"
    fi
    rm -rf BetterFinder.iconset
else
    echo "⚠️ Icon source is NOT a valid image (likely the WebM video you uploaded)."
    touch "$APP_BUNDLE/Contents/Resources/AppIcon.png"
fi

echo "🧹 Sanitizing Bundle..."
find "$APP_BUNDLE" -name ".DS_Store" -delete
xattr -cr "$APP_BUNDLE" || true
xattr -r -d com.apple.FinderInfo "$APP_BUNDLE" 2>/dev/null || true
xattr -r -d com.apple.fileprovider.fpfs#P "$APP_BUNDLE" 2>/dev/null || true

echo "🔐 Signing App Bundle..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "📤 Exporting Bundle..."
rm -rf "$APP_NAME.app"
ditto "$APP_BUNDLE" "$APP_NAME.app"
xattr -cr "$APP_NAME.app" || true

echo "✅ Optimization & Packaging Complete!"
echo "✨ Open '$APP_NAME.app'."

</file>

<file path="scripts/install_indexer.sh">
#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "🔧 Building BetterFinderIndexer..."

build_env() {
  SWIFTPM_DISABLE_SANDBOX=1 \
  SWIFTPM_CACHE_PATH=/tmp/swiftpm-cache \
  SWIFTPM_CONFIG_PATH=/tmp/swiftpm-config \
  CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
  SWIFT_BUILD_PATH=/tmp/betterfinder-build \
  "$@"
}

BIN_DIR="$(build_env swift build -c release --show-bin-path)"
build_env swift build -c release --product BetterFinderIndexer >/dev/null
build_env swift build -c release --product BetterFinderIndexerCPP >/dev/null

BIN_CANDIDATES=(
  "$BIN_DIR"
  "/tmp/betterfinder-build/release"
  "$ROOT_DIR/.build/arm64-apple-macosx/release"
  "$ROOT_DIR/.build/release"
)

INDEXER_BIN=""
CPP_BIN=""
for dir in "${BIN_CANDIDATES[@]}"; do
  if [ -z "$INDEXER_BIN" ] && [ -f "$dir/BetterFinderIndexer" ]; then
    INDEXER_BIN="$dir/BetterFinderIndexer"
  fi
  if [ -z "$CPP_BIN" ] && [ -f "$dir/BetterFinderIndexerCPP" ]; then
    CPP_BIN="$dir/BetterFinderIndexerCPP"
  fi
done

if [ -z "$INDEXER_BIN" ]; then
  echo "❌ BetterFinderIndexer not found. Searched:"
  printf '   - %s\n' "${BIN_CANDIDATES[@]}"
  exit 1
fi

DEST_DIR="$HOME/Library/Application Support/BetterFinder"
LOG_DIR="$DEST_DIR/Logs"
LAUNCH_DIR="$HOME/Library/LaunchAgents"

mkdir -p "$DEST_DIR" "$LOG_DIR" "$LAUNCH_DIR"
cp "$INDEXER_BIN" "$DEST_DIR/BetterFinderIndexer"
chmod +x "$DEST_DIR/BetterFinderIndexer"
if [ -n "$CPP_BIN" ] && [ -f "$CPP_BIN" ]; then
  cp "$CPP_BIN" "$DEST_DIR/BetterFinderIndexerCPP"
  chmod +x "$DEST_DIR/BetterFinderIndexerCPP"
fi

echo "🧩 Installing LaunchAgents..."
CPP_PATH="$DEST_DIR/BetterFinderIndexerCPP"
sed "s|__INDEXER_PATH__|$DEST_DIR/BetterFinderIndexer|g; s|__LOG_DIR__|$LOG_DIR|g; s|__CPP_INDEXER_PATH__|$CPP_PATH|g" \
  "$ROOT_DIR/launchd/com.betterfinder.indexer.watch.plist" \
  > "$LAUNCH_DIR/com.betterfinder.indexer.watch.plist"

sed "s|__INDEXER_PATH__|$DEST_DIR/BetterFinderIndexer|g; s|__LOG_DIR__|$LOG_DIR|g; s|__CPP_INDEXER_PATH__|$CPP_PATH|g" \
  "$ROOT_DIR/launchd/com.betterfinder.indexer.deep.plist" \
  > "$LAUNCH_DIR/com.betterfinder.indexer.deep.plist"

echo "🚀 Loading LaunchAgents..."
launchctl bootout "gui/$(id -u)/com.betterfinder.indexer.watch" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/com.betterfinder.indexer.deep" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$LAUNCH_DIR/com.betterfinder.indexer.watch.plist"
launchctl bootstrap "gui/$(id -u)" "$LAUNCH_DIR/com.betterfinder.indexer.deep.plist"
launchctl enable "gui/$(id -u)/com.betterfinder.indexer.watch"
launchctl enable "gui/$(id -u)/com.betterfinder.indexer.deep"

echo "✅ Indexer installed."
echo "   Watcher: com.betterfinder.indexer.watch"
echo "   Deep index: com.betterfinder.indexer.deep (daily at 03:30)"

</file>

<file path="scripts/quality_gate.sh">
#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SMOKE_LAUNCH=0

for arg in "$@"; do
  case "$arg" in
    --smoke-launch)
      SMOKE_LAUNCH=1
      ;;
    *)
      echo "Unknown argument: $arg"
      echo "Usage: $0 [--smoke-launch]"
      exit 1
      ;;
  esac
done

run_swift() {
  env \
    SWIFTPM_DISABLE_SANDBOX=1 \
    SWIFT_BUILD_PATH=/tmp/betterfinder-build \
    SWIFTPM_CACHE_PATH=/tmp/swiftpm-cache \
    SWIFTPM_CONFIG_PATH=/tmp/swiftpm-config \
    CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
    "$@"
}

cd "$ROOT_DIR"

echo "[1/4] Building app targets"
run_swift swift build --disable-sandbox

echo "[2/4] Compiling test bundles"
run_swift swift build --disable-sandbox --build-tests

echo "[3/4] Running fast deterministic test suites"
run_swift swift test --disable-sandbox --skip-build --filter BetterFinderTests.FuzzyMatcherTests
run_swift swift test --disable-sandbox --skip-build --filter BetterFinderTests.DesignTests
run_swift swift test --disable-sandbox --skip-build --filter BetterFinderTests.IndexingTests

if [[ "$SMOKE_LAUNCH" -eq 1 ]]; then
  echo "[4/4] Running launch smoke test (auto-exit after 5s)"
  BIN_DIR="$(run_swift swift build --disable-sandbox --show-bin-path)"
  BF_SKIP_ONBOARDING=1 BF_SMOKE_TEST_SECONDS=5 "$BIN_DIR/BetterFinder" >/tmp/betterfinder-smoke.log 2>&1
  echo "Launch smoke log: /tmp/betterfinder-smoke.log"
else
  echo "[4/4] Skipped launch smoke test (pass --smoke-launch to enable)"
fi

echo "Quality gate passed."

</file>
