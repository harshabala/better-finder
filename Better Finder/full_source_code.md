# Better Finder Source Code

## Package.swift
```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BetterFinder",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "BetterFinder", targets: ["BetterFinder"]),
        .library(name: "BetterFinderCore", targets: ["BetterFinderCore"])
    ],
    targets: [
        .target(
            name: "BetterFinderCore",
            path: "Sources/BetterFinderCore",
            exclude: [
                "App/AppIcon.png"
            ],
            resources: [
                .process("App/AppIcon.png")
            ],
            linkerSettings: [
                .linkedFramework("Quartz"),
                .linkedFramework("AVKit"),
                .linkedFramework("CoreMedia")
            ]
        ),
        .executableTarget(
            name: "BetterFinder",
            dependencies: ["BetterFinderCore"],
            path: "Sources/BetterFinder",
            sources: ["main.swift"]
        ),
        .executableTarget(
            name: "TestRunner",
            dependencies: ["BetterFinderCore"],
            path: "Sources/TestRunner"
        )
    ]
)

```

## Sources/BetterFinder/main.swift
```swift
import AppKit

import BetterFinderCore

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

```

## Sources/BetterFinderCore/App/AppDelegate.swift
```swift
import AppKit

public class AppDelegate: NSObject, NSApplicationDelegate {
    var mainWindowController: MainWindowController?
    var settingsWindowController: SettingsWindowController?
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Apply Theme
        SettingsManager.shared.applyTheme()
        
        // Setup Menu
        setupMenu()
        
        // Correct resource lookup for Swift PM executables
        // Try Bundle.module if available (requires generated code), else Bundle.main
        // Since 'module' isn't generated for pure executable target sometimes without specific config,
        // we'll try a safer standard approach.
        
        let bundle = Bundle.main
        if let iconPath = bundle.path(forResource: "AppIcon", ofType: "png"),
           let image = NSImage(contentsOfFile: iconPath) {
            NSApp.applicationIconImage = image
        } else {
             // Fallback: look in subdirectories if SPM nested it
             if let resourcePath = bundle.resourcePath {
                 let path = resourcePath + "/BetterFinder_BetterFinder.bundle/AppIcon.png"
                 if let image = NSImage(contentsOfFile: path) {
                     NSApp.applicationIconImage = image
                 }
             }
        }
        
        mainWindowController = MainWindowController()
        mainWindowController?.showWindow(nil)
        
        NSApp.activate(ignoringOtherApps: true)
    }
    
    func setupMenu() {
        let menubar = NSMenu()
        
        let appMenuItem = NSMenuItem()
        menubar.addItem(appMenuItem)
        
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        
        appMenu.addItem(withTitle: "About Better Finder", action: nil, keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Preferences...", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        
        NSApp.mainMenu = menubar
    }
    
    @objc func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController()
        }
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

```

## Sources/BetterFinderCore/App/Theme.swift
```swift
import AppKit

public struct Theme {
    // MARK: - Colors
    
    public struct Color {
        public static let background = NSColor(name: "Background") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.11, alpha: 1.0) : NSColor.white
        }
        
        static let sidebarBackground = NSColor(name: "SidebarBackground") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.14, alpha: 1.0) : NSColor(white: 0.97, alpha: 1.0)
        }
        
        static let separator = NSColor(name: "Separator") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.2, alpha: 1.0) : NSColor(white: 0.9, alpha: 1.0)
        }
        
        public static let text = NSColor.labelColor
        public static let secondaryText = NSColor.secondaryLabelColor
        public static let tint = NSColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1.0) // Cursor Blue
        
        public static let selection = NSColor(name: "Selection") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.2, alpha: 1.0) : NSColor(white: 0.92, alpha: 1.0)
        }
    }
    
    // MARK: - Metrics
    
    public struct Metric {
        public static let sidebarWidth: CGFloat = 220
        public static let rowHeight: CGFloat = 28
        public static let cornerRadius: CGFloat = 6
        public static let padding: CGFloat = 12
        public static let iconSize: CGFloat = 16
    }
    
    // MARK: - Font
    
    public static func font(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        return NSFont.systemFont(ofSize: size, weight: weight)
    }
}

```

## Sources/BetterFinderCore/Managers/AppState.swift
```swift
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

```

## Sources/BetterFinderCore/Managers/FileManagerBackend.swift
```swift
import Foundation

struct FileMetadata: Identifiable, Hashable {
    let id: URL
    let name: String
    let isDirectory: Bool
    let size: Int64
    let modificationDate: Date
    let type: String // UTI, useful for icon lookup
    
    var url: URL { id }
    
    var humanSize: String {
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

class FileManagerBackend {
    static let shared = FileManagerBackend()
    private let fileManager = FileManager.default
    
    // Performance: pre-define the keys we need to avoid recreating the set every time if possible,
    // though the API takes a Set<URLResourceKey>.
    private let resourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .isDirectoryKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .typeIdentifierKey
    ]
    
    func contentsOfDirectory(at url: URL, sort: SortOption = .name) throws -> [FileMetadata] {
        let showHidden = SettingsManager.shared.showHiddenFiles
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        
        let fileURLs = try fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options
        )
        
        // Map to struct.
        var items = fileURLs.compactMap { url -> FileMetadata? in
            do {
                let resources = try url.resourceValues(forKeys: resourceKeys)
                
                // Safety defaults
                let name = resources.name ?? url.lastPathComponent
                let isDirectory = resources.isDirectory ?? false
                var size = Int64(resources.fileSize ?? 0) 
                let date = resources.contentModificationDate ?? Date.distantPast
                let type = resources.typeIdentifier ?? "public.data"
                
                // Deep calculation for folders if enabled
                if isDirectory && SettingsManager.shared.calculateFolderSizes {
                    size = calculateDeepFolderSize(at: url)
                }
                
                return FileMetadata(
                    id: url,
                    name: name,
                    isDirectory: isDirectory,
                    size: size,
                    modificationDate: date,
                    type: type
                )
            } catch {
                return nil
            }
        }
        
        // Sort
        items.sort { lhs, rhs in
            switch sort {
            case .name:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .date:
                return lhs.modificationDate > rhs.modificationDate
            case .size:
                return lhs.size > rhs.size
            case .type:
                return lhs.type.localizedStandardCompare(rhs.type) == .orderedAscending
            }
        }
        
        return items
    }
    
    private func calculateDeepFolderSize(at url: URL) -> Int64 {
        // Basic recursive size calc (fast enough for small folders, slow for huge ones)
        // Ideally this runs async, but for "Cool Feature" demo we do it sync carefully
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}

enum SortOption {
    case name
    case date
    case size
    case type
}

```

## Sources/BetterFinderCore/Managers/IconManager.swift
```swift
import AppKit

public class IconManager {
    public static let shared = IconManager()
    
    private init() {}
    
    public func icon(for url: URL, isDirectory: Bool) -> NSImage {

        var symbolName = "doc"
        
        if isDirectory {
            symbolName = "folder.fill"
            // Special folder logic
            let name = url.lastPathComponent
            if name == "Desktop" { symbolName = "desktopcomputer" }
            if name == "Downloads" { symbolName = "arrow.down.circle" }
            if name == "Documents" { symbolName = "doc.text.fill" }
            if name == "Applications" { symbolName = "app.fill" }
        } else {
            let ext = url.pathExtension.lowercased()
            switch ext {
            case "swift", "js", "py", "c", "cpp", "h": symbolName = "chevron.left.forwardslash.chevron.right"
            case "md", "txt", "rtf": symbolName = "doc.text"
            case "png", "jpg", "jpeg", "gif": symbolName = "photo"
            case "pdf": symbolName = "doc.text.fill"
            case "zip", "dmg", "tar": symbolName = "archivebox"
            case "mp3", "wav", "m4a": symbolName = "music.note"
            case "mp4", "mov": symbolName = "film"
            default: symbolName = "doc"
            }
        }
        
        // Notion/Cursor Style: Monochrome, Template Image
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            image.isTemplate = true 
            return image
        }
        
        return NSWorkspace.shared.icon(forFile: url.path) // Fallback
    }
}

```

## Sources/BetterFinderCore/Managers/SecurityManager.swift
```swift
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

```

## Sources/BetterFinderCore/Managers/SettingsManager.swift
```swift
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
    
    enum AppTheme: String, CaseIterable {
        case system = "System"
        case light = "Light"
        case dark = "Dark"
    }
    
    private init() {
        self.showHiddenFiles = UserDefaults.standard.bool(forKey: "ShowHiddenFiles")
        self.calculateFolderSizes = UserDefaults.standard.bool(forKey: "CalculateFolderSizes")
        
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

```

## Sources/BetterFinderCore/Views/BrowserContainerViewController.swift
```swift
import AppKit

protocol BrowserContainerDelegate: AnyObject {
    func container(_ container: BrowserContainerViewController, didSelectFile file: FileMetadata)
    func container(_ container: BrowserContainerViewController, didTriggerPreview file: FileMetadata)
}

class BrowserContainerViewController: NSViewController, FileListDelegate {
    
    weak var delegate: BrowserContainerDelegate?
    
    private let splitViewController = NSSplitViewController()
    
    // Panes
    let primaryVC = FileListViewController()
    let secondaryVC = FileListViewController()
    
    private var secondaryItem: NSSplitViewItem?
    
    var activeVC: FileListViewController {
        // Simple logic: return primary unless secondary is main. 
        // Real tracking requires click detection. For now, assume Primary is default.
        return primaryVC 
    }

    override func loadView() {
        self.view = NSView()
        self.view.wantsLayer = true
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Setup Split
        addChild(splitViewController)
        splitViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(splitViewController.view)
        
        NSLayoutConstraint.activate([
            splitViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitViewController.view.topAnchor.constraint(equalTo: view.topAnchor),
            splitViewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        // Horizontal Split (Left | Right)
        splitViewController.splitView.isVertical = true
        splitViewController.splitView.dividerStyle = .thin
        
        // Add Primary
        let item1 = NSSplitViewItem(viewController: primaryVC)
        item1.minimumThickness = 150
        item1.holdingPriority = NSLayoutConstraint.Priority(100) // Flexible
        splitViewController.addSplitViewItem(item1)
        
        // Setup Secondary (Hidden by default)
        let item2 = NSSplitViewItem(viewController: secondaryVC)
        item2.minimumThickness = 150
        item2.isCollapsed = true
        item2.holdingPriority = NSLayoutConstraint.Priority(100) // Flexible
        splitViewController.addSplitViewItem(item2)
        secondaryItem = item2
        
        // Wire Delegates
        primaryVC.delegate = self
        secondaryVC.delegate = self
    }
    
    // MARK: - API
    
    func navigate(to url: URL) {
        // Always navigate primary for sidebar clicks
        primaryVC.navigate(to: url)
    }
    
    func toggleDualPane() {
        guard let item = secondaryItem else { return }
        
        item.animator().isCollapsed.toggle()
        
        if !item.isCollapsed {
            // Load same directory if empty
            // secondaryVC.navigate(to: primaryVC.currentDirectory) 
            // Since we don't expose currentDirectory yet, let's just default to Home
             secondaryVC.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
        }
    }
    
    func activeFileViewController() -> FileListViewController {
        // Ideally returns the one with focus.
        // For MVP, if Dual Pane is open, we need a way to know which one was last clicked.
        // For now, return primary.
        return primaryVC
    }
    
    // MARK: - FileListDelegate
    
    func didSelectFile(_ file: FileMetadata) {
        delegate?.container(self, didSelectFile: file)
    }
    
    func didTriggerPreview(_ file: FileMetadata) {
        delegate?.container(self, didTriggerPreview: file)
    }
}

```

## Sources/BetterFinderCore/Views/FileListViewController.swift
```swift
import AppKit
import UniformTypeIdentifiers
import Quartz // For CATransition

protocol FileListDelegate: AnyObject {
    func didSelectFile(_ file: FileMetadata)
    func didTriggerPreview(_ file: FileMetadata)
}

// ...



class FileListViewController: NSViewController, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
    
    weak var delegate: FileListDelegate?
    
    private let pathControl = NSPathControl()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    
    private var files: [FileMetadata] = []
    
    // Feature: Cut/Copy/Move
    private var cutFileURL: URL?
    private var copyFileURLs: [URL] = []
    
    init() {
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var currentSort: SortOption = .name
    private var iconSize: CGFloat = 16 

    // ... (existing code)


    private var rowHeight: CGFloat = 24
    
    // Animation State
    private enum NavDirection {
        case forward
        case backward
        case none
    }
    
    override func loadView() {
        self.view = NSView()
        self.view.wantsLayer = true
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        loadDirectory(url: currentURL, direction: .none)
    }
    
    // MARK: - Setup
    
    private func setupUI() {
        // TableView
        tableView.delegate = self
        tableView.dataSource = self
        tableView.headerView = nil 
        tableView.target = self
        tableView.doubleAction = #selector(onDoubleClick)
        tableView.style = .fullWidth
        tableView.usesAlternatingRowBackgroundColors = false // Cleaner look
        tableView.rowHeight = Theme.Metric.rowHeight
        tableView.gridStyleMask = .solidHorizontalGridLineMask
        tableView.gridColor = Theme.Color.separator
        
        // Drag Source
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.registerForDraggedTypes([.fileURL])
        
        // Context Menu
        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu
        
        // Column
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Name"))
        col.title = "Name"
        col.minWidth = 50
        col.resizingMask = .autoresizingMask // Let it fill
        tableView.addTableColumn(col)
        
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        
        // Path Control
        pathControl.translatesAutoresizingMaskIntoConstraints = false
        pathControl.pathStyle = .popUp
        pathControl.backgroundColor = .clear
        pathControl.focusRingType = .none
        pathControl.target = self
        pathControl.action = #selector(pathControlClicked(_:))
        
        view.addSubview(pathControl)
        view.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            pathControl.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            pathControl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            pathControl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            pathControl.heightAnchor.constraint(equalToConstant: 24),
            
            scrollView.topAnchor.constraint(equalTo: pathControl.bottomAnchor, constant: 4),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        
        // Mouse Tracking
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        tableView.addTrackingArea(trackingArea)
    }

    
    // MARK: - Logic & Animation
    
    private func loadDirectory(url: URL, direction: NavDirection = .none) {
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let items = try FileManagerBackend.shared.contentsOfDirectory(at: url, sort: self.currentSort)
                
                DispatchQueue.main.async {
                    // Animation removed for speed
                    // self.tableView.layer?.removeAllAnimations()
                    
                    self.currentURL = url
                    self.pathControl.url = url
                    self.allItems = items // Store all
                    self.filterFiles(with: self.currentFilter) // Apply current filter
                    
                    self.view.window?.title = url.lastPathComponent
                }
            } catch {
                print("Error: \(error)")
            }
        }
    }
    
    // MARK: - Public API
    
    func goUp() {
        let parent = currentURL.deletingLastPathComponent()
        loadDirectory(url: parent, direction: .backward)
    }

    // MARK: - Filter State
    private var allItems: [FileMetadata] = []
    private var currentFilter: String = ""
    
    func applyFilter(_ text: String) {
        self.currentFilter = text
        filterFiles(with: text)
    }
    
    private func filterFiles(with text: String) {
        if text.isEmpty {
            self.files = allItems
        } else {
            self.files = allItems.filter { $0.name.localizedCaseInsensitiveContains(text) }
        }
        self.tableView.reloadData()
        // No animation for filter changes, instant update
    }
    
    func navigate(to url: URL) {
        let isForward = url.path.hasPrefix(currentURL.path) && url.path != currentURL.path
        let direction: NavDirection = isForward ? .forward : .none
        
        // Clear filter on nav? Usually yes.
        self.currentFilter = "" 
        // Need to clear searchField in Main? 
        // We'll leave it for now, user might want to persist search across folders? 
        // Standard finder behavior: scope changes.
        
        loadDirectory(url: url, direction: direction)
    }
    
    func applySort(_ option: SortOption) {
        self.currentSort = option
        loadDirectory(url: currentURL) 
    }
    
    func setIconSize(index: Int) {
        switch index {
        case 0: iconSize = 16; rowHeight = 24
        case 1: iconSize = 32; rowHeight = 40
        case 2: iconSize = 64; rowHeight = 72
        default: break
        }
        tableView.rowHeight = rowHeight
        tableView.reloadData()
    }
    
    // MARK: - Actions
    
    @objc private func onDoubleClick() {
        let row = tableView.clickedRow
        guard row >= 0 && row < files.count else { return }
        let item = files[row]
        
        if item.isDirectory {
            loadDirectory(url: item.url, direction: .forward)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }
    

    
    override func keyDown(with event: NSEvent) {
        // Backspace -> Up
        if event.keyCode == 51 && !event.modifierFlags.contains(.command) {
            loadDirectory(url: currentURL.deletingLastPathComponent(), direction: .backward)
            return
        }
        
        // Command + X (Cut)
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "x" {
            let row = tableView.selectedRow
            if row >= 0 && row < files.count {
                cutFileURL = files[row].url
                tableView.reloadData() // Update UI to dim
            }
            return
        }
        
        // Command + V (Paste/Move)
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "v" {
            pasteToCurrent()
            return
        }
        
        // Command + C (Copy)
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "c" {
            copySelection()
            return
        }
        
        // Command + Backspace (Delete)
        if event.modifierFlags.contains(.command) && event.keyCode == 51 {
            deleteSelection()
            return
        }
        
        // Space (Preview) handled via delegate
        if event.keyCode == 49 { // Space
            let row = tableView.selectedRow
            if row >= 0 {
                delegate?.didTriggerPreview(files[row])
            }
            return
        }
        
        super.keyDown(with: event)
    }
    
    // MARK: - Menu Delegate (Correct Way)
    
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        
        let row = tableView.clickedRow
        guard row >= 0 && row < files.count else {
            // Empty area right click
            menu.addItem(NSMenuItem(title: "New Text File", action: #selector(createNewFile), keyEquivalent: ""))
            menu.addItem(NSMenuItem(title: "Paste", action: #selector(pasteAction), keyEquivalent: "v"))
            return
        }
        
        // Ensure selection follows click
        if tableView.selectedRow != row {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        
        let item = files[row]
        
        menu.addItem(NSMenuItem(title: "Open", action: #selector(onDoubleClick), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Copy", action: #selector(copyAction), keyEquivalent: "c"))
        menu.addItem(NSMenuItem(title: "Cut", action: #selector(cutAction), keyEquivalent: "x"))
        menu.addItem(NSMenuItem(title: "Paste", action: #selector(pasteAction), keyEquivalent: "v"))
        menu.addItem(NSMenuItem(title: "Duplicate", action: #selector(duplicateAction), keyEquivalent: "d"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Move to Trash", action: #selector(deleteAction), keyEquivalent: "⌫"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Open in Terminal", action: #selector(openInTerminal), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "New Secure Folder...", action: #selector(newSecureFolderAction), keyEquivalent: ""))
        
        if item.type == "com.apple.disk-image-sparse" || item.name.hasSuffix(".dmg") || item.name.hasSuffix(".sparseimage") {
            menu.addItem(NSMenuItem(title: "Secure Unlock (Touch ID)", action: #selector(secureUnlockAction), keyEquivalent: ""))
        }
        
        if item.isDirectory {
            menu.addItem(withTitle: "Pin to Favorites", action: #selector(pinToFavorites), keyEquivalent: "")
        }
    }
    
    // MARK: - Operations
    
    @objc func copyAction() { copySelection() }
    @objc func cutAction() {
        let row = tableView.selectedRow // Use selectedRow for keyboard, clickedRow for menu
        guard row >= 0 && row < files.count else { return }
        cutFileURL = files[row].url
        tableView.reloadData()
    }
    @objc func pasteAction() { pasteToCurrent() }
    @objc func deleteAction() { deleteSelection() }
    @objc func duplicateAction() {
        let row = tableView.selectedRow // Use selectedRow for keyboard, clickedRow for menu
        guard row >= 0 && row < files.count else { return }
        let url = files[row].url
        let newURL = url.deletingPathExtension().appendingPathExtension("copy").appendingPathExtension(url.pathExtension)
        try? FileManager.default.copyItem(at: url, to: newURL)
        loadDirectory(url: currentURL)
    }

    private func copySelection() {
        let row = tableView.selectedRow
        if row >= 0 && row < files.count {
            copyFileURLs = [files[row].url]
            cutFileURL = nil
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([files[row].url as NSPasteboardWriting])
        }
    }
    
    private func pasteToCurrent() {
        if let src = cutFileURL {
             let dest = currentURL.appendingPathComponent(src.lastPathComponent)
             try? FileManager.default.moveItem(at: src, to: dest)
             cutFileURL = nil
             loadDirectory(url: currentURL)
        } else if !copyFileURLs.isEmpty {
             for src in copyFileURLs {
                 let dest = currentURL.appendingPathComponent(src.lastPathComponent)
                 try? FileManager.default.copyItem(at: src, to: dest)
             }
             loadDirectory(url: currentURL)
        }
    }
    
    private func deleteSelection() {
        let row = tableView.selectedRow
        guard row >= 0 && row < files.count else { return }
        try? FileManager.default.trashItem(at: files[row].url, resultingItemURL: nil)
        loadDirectory(url: currentURL)
    }
    
    @objc func createNewFile() {
        let fileName = "untitled.txt"
        var fileURL = currentURL.appendingPathComponent(fileName)
        var counter = 2
        
        // Handle collisions
        while FileManager.default.fileExists(atPath: fileURL.path) {
            fileURL = currentURL.appendingPathComponent("untitled \(counter).txt")
            counter += 1
        }
        
        do {
            try "".write(to: fileURL, atomically: true, encoding: .utf8)
            loadDirectory(url: currentURL) // Refresh
        } catch {
            print("Failed to create file: \(error)")
        }
    }
    
    @objc func openInTerminal() {
        let url = currentURL
        if let terminalApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.open([url], withApplicationAt: terminalApp, configuration: NSWorkspace.OpenConfiguration())
        } else {
            // Fallback if Terminal.app is not found, open in Finder
            NSWorkspace.shared.open(url)
        }
    }
    
    @objc func pinToFavorites() {
        let row = tableView.selectedRow
        guard row >= 0 && row < files.count else { return }
        let item = files[row]
        
        NotificationCenter.default.post(name: Notification.Name("AddFavorite"), object: item.url)
    }
    
    // MARK: - Security Features
    
    @objc func secureUnlockAction() {
        let row = tableView.clickedRow
        guard row >= 0 else { return }
        let url = files[row].url
        SecurityManager.shared.secureUnlock(dmgURL: url)
    }
    
    @objc func newSecureFolderAction() {
        let alert = NSAlert()
        alert.messageText = "Create Secure Folder"
        alert.informativeText = "Enter a name and password for the encrypted volume."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        
        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        nameField.placeholderString = "Folder Name"
        
        let passField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        passField.placeholderString = "Password"
        
        let touchIDCheck = NSButton(checkboxWithTitle: "Protect with Touch ID", target: nil, action: nil)
        touchIDCheck.state = .on
        
        stack.addArrangedSubview(nameField)
        stack.addArrangedSubview(passField)
        stack.addArrangedSubview(touchIDCheck)
        
        alert.accessoryView = stack
        
        if alert.runModal() == .alertFirstButtonReturn {
            let name = nameField.stringValue
            let pass = passField.stringValue
            let useTouch = (touchIDCheck.state == .on)
            
            if !name.isEmpty && !pass.isEmpty {
                SecurityManager.shared.createEncryptedFolder(at: currentURL, name: name, password: pass, useTouchID: useTouch) { success in
                    if success {
                        self.loadDirectory(url: self.currentURL)
                    }
                }
            }
        }
    }

    // MARK: - DataSource / Delegate
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        return files.count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("Cell")
        var cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView
        
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = id
            
            let tf = NSTextField(labelWithString: "")
            tf.translatesAutoresizingMaskIntoConstraints = false
            tf.lineBreakMode = .byTruncatingMiddle
            cell?.addSubview(tf)
            cell?.textField = tf
            
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.imageScaling = .scaleProportionallyUpOrDown
            cell?.addSubview(iv)
            cell?.imageView = iv
            
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 4),
                iv.centerYAnchor.constraint(equalTo: cell!.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: iconSize),
                iv.heightAnchor.constraint(equalToConstant: iconSize),
                
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 8),
                tf.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell!.centerYAnchor)
            ])
        }
        
        let item = files[row]
        cell?.textField?.stringValue = item.name
        
        // Update Icon constraints
        if let constraints = cell?.imageView?.constraints {
            for c in constraints {
                 if (c.firstAttribute == .width || c.firstAttribute == .height) && c.relation == .equal {
                    c.constant = iconSize
                }
            }
        }
        
        // Notion Style: Custom Icons
        let icon = IconManager.shared.icon(for: item.url, isDirectory: item.isDirectory)
        cell?.imageView?.image = icon
        cell?.imageView?.contentTintColor = Theme.Color.text
        
        // Tooltip (Hover)
        
        // Tooltip (Hover)
        cell?.toolTip = "Size: \(item.humanSize)\nDate: \(item.modificationDate.description)"
        
        return cell
    }
    
    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0 && row < files.count else { return }
        delegate?.didSelectFile(files[row])
    }
    
    // Mouse Moved: No longer updates preview, purely for tracking if needed later
    override func mouseMoved(with event: NSEvent) {
        // user requested to disable hover preview
    }
    
    // MARK: - Path Control
    
    @objc private func pathControlClicked(_ sender: NSPathControl) {
        if let clickedURL = sender.clickedPathItem?.url {
            loadDirectory(url: clickedURL)
        }
    }
}

```

## Sources/BetterFinderCore/Views/MainWindowController.swift
```swift
import AppKit
import Combine

class MainWindowController: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate, BrowserContainerDelegate {
    
    private let splitViewController = NSSplitViewController()
    private let sidebar = SidebarViewController()
    private let browserContainer = BrowserContainerViewController() // Replaces fileList
    private let previewVC = PreviewViewController()
    
    private var searchField: NSSearchField?
    
    // Toolbar Identifiers
    private let upID = NSToolbarItem.Identifier("Up")
    private let sortID = NSToolbarItem.Identifier("Sort")
    private let iconSizeID = NSToolbarItem.Identifier("IconSize")
    private let searchID = NSToolbarItem.Identifier("Search")
    private let inspectorID = NSToolbarItem.Identifier("Inspector")
    private let dualPaneID = NSToolbarItem.Identifier("DualPane")
    private let privateID = NSToolbarItem.Identifier("Private")
    
    private var cancellables = Set<AnyCancellable>()
    
    override init(window: NSWindow?) {
        super.init(window: window)
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // Standard Window
        window.center()
        
        // Enforce Minimum Size
        window.minSize = NSSize(width: 500, height: 350)
        window.setFrame(NSRect(x: 0, y: 0, width: 800, height: 600), display: true)
        
        // Modern Style
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.styleMask.insert(.unifiedTitleAndToolbar)
        window.toolbarStyle = .unified
        
        self.init(window: window)
        
        // Setup Toolbar
        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        
        // Setup SplitView (Sidebar | BrowserContainer | Inspector)
        splitViewController.splitView.isVertical = true // Columns: Left | Right
        splitViewController.splitView.dividerStyle = .thin
        
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 120
        sidebarItem.maximumThickness = 400
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = NSLayoutConstraint.Priority(200)
        
        let contentItem = NSSplitViewItem(viewController: browserContainer)
        contentItem.minimumThickness = 200 // Keep content substantial
        contentItem.holdingPriority = NSLayoutConstraint.Priority(100)
        
        let previewItem = NSSplitViewItem(viewController: previewVC)
        previewItem.minimumThickness = 150
        previewItem.maximumThickness = 600
        previewItem.canCollapse = true
        previewItem.isCollapsed = false
        previewItem.holdingPriority = NSLayoutConstraint.Priority(200)
        
        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(contentItem)
        splitViewController.addSplitViewItem(previewItem)
        
        self.contentViewController = splitViewController
        
        // Wire up Delegates
        browserContainer.delegate = self
        
        sidebar.onSelection = { [weak self] url in
            self?.browserContainer.navigate(to: url)
        }
        
        // Global Command Monitor for Cmd+K
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "k" {
                self?.window?.makeFirstResponder(self?.searchField)
                return nil
            }
            return event
        }

        
        // Bind Title to Private Mode
        AppState.shared.$isPrivateMode
            .sink { [weak self] isPrivate in
                self?.window?.title = isPrivate ? "Better Finder (Private Active)" : "Better Finder"
                // Optional: Change window appearance?
                // self?.window?.appearance = isPrivate ? NSAppearance(named: .vibrantDark) : NSAppearance(named: .aqua)
            }
            .store(in: &cancellables)
    }
    // MARK: - BrowserContainerDelegate
    func container(_ container: BrowserContainerViewController, didSelectFile file: FileMetadata) {
        previewVC.update(with: file)
    }
    
    func container(_ container: BrowserContainerViewController, didTriggerPreview file: FileMetadata) {
        // Ensure inspector is open
        if splitViewController.splitViewItems.count >= 3 {
             if splitViewController.splitViewItems[2].isCollapsed {
                 splitViewController.splitViewItems[2].animator().isCollapsed = false
             }
        }
        previewVC.update(with: file)
    }
    
    @objc func toggleDualPaneAction() {
        browserContainer.toggleDualPane()
    }
    
    // MARK: - Toolbar Delegate
    
    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return [
            .toggleSidebar,
            upID,
            dualPaneID, // New
            upID,
            dualPaneID,
            privateID,
            .flexibleSpace,
            sortID,
            iconSizeID,
            .flexibleSpace,
            inspectorID,
            searchID
        ]
    }
    
    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return [
            upID,
            dualPaneID,
            upID,
            dualPaneID,
            privateID,
            .toggleSidebar,
            .flexibleSpace,
            sortID,
            iconSizeID,
            searchID,
            inspectorID
        ]
    }
    
    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        
        if itemIdentifier == privateID {
            let item = NSToolbarItem(itemIdentifier: privateID)
            item.label = "Private"
            item.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: "Toggle Private Mode")
            item.target = self
            item.action = #selector(togglePrivateMode)
            return item
        }
        
        if itemIdentifier == dualPaneID {
            let item = NSToolbarItem(itemIdentifier: dualPaneID)
            item.label = "Dual Pane"
            item.image = NSImage(systemSymbolName: "square.split.2x1", accessibilityDescription: "Toggle Dual Pane")
            item.target = self
            item.action = #selector(toggleDualPaneAction)
            return item
        }
        
        if itemIdentifier == inspectorID {
            let item = NSToolbarItem(itemIdentifier: inspectorID)
            item.label = "Inspector"
            item.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Toggle Inspector")
            item.target = self
            item.action = #selector(toggleInspector)
            return item
        }
        
        if itemIdentifier == upID {
            // ... (rest is same)
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Up"
            item.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "Up")
            item.target = self
            item.action = #selector(goUpAction)
            return item
        }
        
        if itemIdentifier == sortID {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Sort"
            
            // Icon Based Sorting
            let images = [
                NSImage(systemSymbolName: "text.format", accessibilityDescription: "Name") ?? NSImage(),
                NSImage(systemSymbolName: "calendar", accessibilityDescription: "Date") ?? NSImage(),
                NSImage(systemSymbolName: "scalemass", accessibilityDescription: "Size") ?? NSImage(),
                NSImage(systemSymbolName: "doc.text", accessibilityDescription: "Type") ?? NSImage()
            ]
            
            let segmented = NSSegmentedControl(images: images, trackingMode: .selectOne, target: self, action: #selector(sortChanged(_:)))
            segmented.selectedSegment = 0
            segmented.segmentStyle = .texturedRounded
            item.view = segmented
            return item
        }
        
        if itemIdentifier == NSToolbarItem.Identifier("IconSize") {
             let item = NSToolbarItem(itemIdentifier: itemIdentifier)
             item.label = "View"
             
             let segmented = NSSegmentedControl(labels: ["Small", "Med", "Large"], trackingMode: .selectOne, target: self, action: #selector(toggleViewSize(_:)))
             segmented.selectedSegment = 0
             item.view = segmented
             return item
        }
        
        if itemIdentifier == NSToolbarItem.Identifier("Search") {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Search"
            
            let search = NSSearchField()
            search.delegate = self
            search.placeholderString = "Search (Cmd+K)"
            search.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
            item.view = search
            self.searchField = search
            return item
        }
        
        return nil
    }
    
    // MARK: - Actions
    @objc func sortChanged(_ sender: NSSegmentedControl) {
        let active = browserContainer.activeFileViewController()
        switch sender.selectedSegment {
        case 0: active.applySort(.name)
        case 1: active.applySort(.date)
        case 2: active.applySort(.size)
        case 3: active.applySort(.type)
        default: break
        }
    }
    
    @objc func toggleViewSize(_ sender: NSSegmentedControl) {
        let active = browserContainer.activeFileViewController()
        active.setIconSize(index: sender.selectedSegment)
    }
    
    // MARK: - Search Delegate
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField else { return }
        let active = browserContainer.activeFileViewController()
        active.applyFilter(field.stringValue)
    }
    
    @objc func goUpAction() {
        // ... (existing)
    }
    
    @objc func toggleInspector() {
        splitViewController.toggleSidebar(nil) // Toggles the last sidebar? No, toggleSidebar typically toggles first/last if identified as sidebar
        // Standard NSSplitViewController toggleSidebar action targets the item with sidebar behavior.
        // But for the right sidebar (Inspector), we usually need to toggle the item specifically.
        
        if splitViewController.splitViewItems.count >= 3 {
             splitViewController.splitViewItems[2].animator().isCollapsed.toggle()
        }
    }
    
    @objc func togglePrivateMode() {
        AppState.shared.togglePrivateMode()
    }
}

```

## Sources/BetterFinderCore/Views/PreviewPanel.swift
```swift
import AppKit
import Quartz
import AVKit
import UniformTypeIdentifiers

class PreviewPanel: NSView {
    
    private let titleLabel = NSTextField(labelWithString: "No Selection")
    private let detailLabel = NSTextField(labelWithString: "")
    
    private let qlView = QLPreviewView()
    private let playerView = AVPlayerView()
    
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

```

## Sources/BetterFinderCore/Views/PreviewViewController.swift
```swift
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

```

## Sources/BetterFinderCore/Views/SettingsWindowController.swift
```swift
import AppKit
import Combine

class SettingsWindowController: NSWindowController {
    
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 350, height: 200),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.center()
        self.init(window: window)
        self.contentViewController = SettingsViewController()
    }
}

class SettingsViewController: NSViewController {
    
    private let manager = SettingsManager.shared
    private var cancellables = Set<AnyCancellable>()
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 200))
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }
    
    private func setupUI() {
        let grid = NSGridView(views: [])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        view.addSubview(grid)
        
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        
        // --- Appearance ---
        let themeLabel = NSTextField(labelWithString: "Appearance:")
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        themePopup.addItems(withTitles: SettingsManager.AppTheme.allCases.map { $0.rawValue })
        
        // Select current
        if let index = SettingsManager.AppTheme.allCases.firstIndex(of: manager.appTheme) {
            themePopup.selectItem(at: index)
        }
        
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))
        
        grid.addRow(with: [themeLabel, themePopup])
        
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
        
        // Align labels right
        grid.column(at: 0).xPlacement = .trailing
    }
    
    @objc func themeChanged(_ sender: NSPopUpButton) {
        let selectedIndex = sender.indexOfSelectedItem
        let theme = SettingsManager.AppTheme.allCases[selectedIndex]
        manager.appTheme = theme
    }
    
    @objc func hiddenChanged(_ sender: NSSwitch) {
        manager.showHiddenFiles = (sender.state == .on)
    }
    
    @objc func sizesChanged(_ sender: NSSwitch) {
        manager.calculateFolderSizes = (sender.state == .on)
    }
}

```

## Sources/BetterFinderCore/Views/SidebarRowView.swift
```swift
import AppKit

class SidebarRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        
        // Cursor/Notion Style: Rounded Pill
        let selectionRect = self.bounds.insetBy(dx: 8, dy: 2)
        let path = NSBezierPath(roundedRect: selectionRect, xRadius: 6, yRadius: 6)
        
        Theme.Color.selection.setFill()
        path.fill()
    }
    
    override var isEmphasized: Bool {
        set {}
        get { return false } // Always draw active style
    }
}

```

## Sources/BetterFinderCore/Views/SidebarViewController.swift
```swift
import AppKit

class SidebarViewController: NSViewController, NSOutlineViewDelegate, NSOutlineViewDataSource, NSMenuDelegate {
    
    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    
    // Icon Cache (retaining previous optimization)
    private let iconCache = NSCache<NSString, NSImage>()
    private let processingQueue = DispatchQueue(label: "com.betterfinder.iconQueue", qos: .userInteractive)
    
    // Model for Sidebar: Groups
    enum SidebarItem {
        case header(String)
        case favorite(URL)
        case browseNode(Node)
    }
    
    private var favorites: [URL] = []
    
    class Node {
        let url: URL
        let name: String
        var children: [Node]? = nil
        var isDirectory: Bool
        
        init(url: URL, isDirectory: Bool) {
            self.url = url
            // Pretty name for root
            self.name = (url.path == "/") ? "Macintosh HD" : url.lastPathComponent
            self.isDirectory = isDirectory
        }
    }
    
    private var rootNode: Node!
    
    var onSelection: ((URL) -> Void)?
    
    override func loadView() {
        self.view = NSView()
        self.view.wantsLayer = true
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupData()
        
        // Drag & Drop Registration
        outlineView.registerForDraggedTypes([.fileURL])
        
        // Notification
        NotificationCenter.default.addObserver(self, selector: #selector(handleAddFavorite(_:)), name: Notification.Name("AddFavorite"), object: nil)
    }
    
    @objc func handleAddFavorite(_ notification: Notification) {
        if let url = notification.object as? URL {
            addReference(url: url)
        }
    }
    
    func setupData() {
        if let data = UserDefaults.standard.array(forKey: "Favorites") as? [String] {
             favorites = data.map { URL(fileURLWithPath: $0) }
        }
        
        if favorites.isEmpty {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            favorites = [
                home.appendingPathComponent("Desktop"),
                home.appendingPathComponent("Documents"),
                home.appendingPathComponent("Downloads"),
                home
            ]
        }
        
        // Browse Root
        self.rootNode = Node(url: URL(fileURLWithPath: "/"), isDirectory: true)
        
        outlineView.reloadData()
        // Only expand Favorites by default
        outlineView.expandItem("Favorites")
    }
    
    func saveFavorites() {
        let paths = favorites.map { $0.path }
        UserDefaults.standard.set(paths, forKey: "Favorites")
    }
    
    func setupUI() {
        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        
        outlineView.delegate = self
        outlineView.dataSource = self
        outlineView.headerView = nil
        outlineView.backgroundColor = .clear
        outlineView.rowHeight = Theme.Metric.rowHeight
        outlineView.style = .sourceList // Keep source list behavior but override drawing
        
        // Context Menu
        let menu = NSMenu()
        menu.delegate = self
        outlineView.menu = menu
        
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Col"))
        outlineView.addTableColumn(col)
        outlineView.outlineTableColumn = col
        
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }
    
    // MARK: - Menu Delegate
    
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = outlineView.clickedRow
        guard row >= 0 else { return }
        
        // Ensure selection
        if outlineView.selectedRow != row {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        
        let item = outlineView.item(atRow: row)
        
        if item is Node {
            menu.addItem(withTitle: "Pin to Favorites", action: #selector(pinNodeToFavorites), keyEquivalent: "")
        }
    }
    
    @objc func pinNodeToFavorites() {
        let row = outlineView.selectedRow
        guard row >= 0 else { return }
        let item = outlineView.item(atRow: row)
        
        if let node = item as? Node {
            addReference(url: node.url)
        }
    }
    
    // MARK: - API
    
    func addReference(url: URL) {
        if !favorites.contains(where: { $0.path == url.path }) {
            favorites.append(url)
            saveFavorites()
            outlineView.reloadData()
            outlineView.expandItem("Favorites") // Ensure header is open
        }
    }
    
    // MARK: - Drag & Drop Destination
    
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        if let header = item as? String, header == "Favorites" {
            return .copy
        }
        return .generic 
    }
    
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let pasteboardItems = info.draggingPasteboard.pasteboardItems else { return false }
        var added = false
        for item in pasteboardItems {
            if let string = item.string(forType: .fileURL), let url = URL(string: string) {
                addReference(url: url)
                added = true
            }
        }
        return added
    }
    
    // MARK: - DataSource
    
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return 2 }
        
        if let header = item as? String {
            if header == "Favorites" { return favorites.count }
            if header == "Browse" { return 1 }
        }
        
        if let node = item as? Node {
            if node.children == nil {
                loadChildren(for: node)
            }
            return node.children?.count ?? 0
        }
        
        return 0
    }
    
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return index == 0 ? "Favorites" : "Browse"
        }
        
        if let header = item as? String {
            if header == "Favorites" { return favorites[index] }
            if header == "Browse" { return rootNode! }
        }
        
        if let node = item as? Node {
             return node.children![index]
        }
        
        return "Unknown"
    }
    
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if item is String { return true } 
        if let node = item as? Node { return node.isDirectory }
        return false 
    }
    
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        if item is String { return true }
        return false
    }
    
    // MARK: - Delegate
    
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        
        if let header = item as? String {
            let id = NSUserInterfaceItemIdentifier("HeaderCell")
            var view = outlineView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView
            if view == nil {
                view = NSTableCellView()
                view?.identifier = id
                let tf = NSTextField(labelWithString: "")
                tf.font = Theme.font(size: 11, weight: .bold) // Theme Font
                tf.textColor = Theme.Color.secondaryText
                tf.translatesAutoresizingMaskIntoConstraints = false
                view?.addSubview(tf)
                view?.textField = tf
                
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: view!.leadingAnchor, constant: 8),
                    tf.centerYAnchor.constraint(equalTo: view!.centerYAnchor)
                ])
            }
            view?.textField?.stringValue = header.uppercased()
            return view
        }
        
        let id = NSUserInterfaceItemIdentifier("Cell")
        var view = outlineView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView
            
        if view == nil {
            view = NSTableCellView()
            view?.identifier = id
            
            let tf = NSTextField(labelWithString: "")
            tf.font = Theme.font(size: 13, weight: .medium) // Theme Font
            tf.textColor = Theme.Color.text
            tf.translatesAutoresizingMaskIntoConstraints = false
            view?.addSubview(tf)
            view?.textField = tf
            
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            view?.addSubview(iv)
            view?.imageView = iv
            
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: view!.leadingAnchor, constant: 4),
                iv.centerYAnchor.constraint(equalTo: view!.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16),
                
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: view!.trailingAnchor),
                tf.centerYAnchor.constraint(equalTo: view!.centerYAnchor)
            ])
        }
        
        var path: String? = nil
        var name: String = ""
        
        if let url = item as? URL {
            name = url.lastPathComponent
            path = url.path
        } else if let node = item as? Node {
            name = node.name
            path = node.url.path
        }
        
        view?.textField?.stringValue = name
        view?.imageView?.image = nil
        
        if let filePath = path {
            if let cached = iconCache.object(forKey: filePath as NSString) {
                view?.imageView?.image = cached
            } else {
                processingQueue.async { [weak self, weak view] in
                    // Notion Style Icons (Fast, Vector)
                    let icon = IconManager.shared.icon(for: URL(fileURLWithPath: filePath), isDirectory: true) // Sidebar items are usually dirs
                    self?.iconCache.setObject(icon, forKey: filePath as NSString)
                    
                    DispatchQueue.main.async {
                        view?.imageView?.image = icon
                        view?.imageView?.contentTintColor = Theme.Color.text // Ensure monochrome
                    }
                }
            }
        }
        
        return view
    }
    
    // MARK: - Row View (Custom Selection)
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        return SidebarRowView()
    }
    
    func outlineViewSelectionDidChange(_ notification: Notification) {
        let item = outlineView.item(atRow: outlineView.selectedRow)
        
        if let url = item as? URL {
             onSelection?(url)
        } else if let node = item as? Node {
            onSelection?(node.url)
        }
    }
    
    private func loadChildren(for node: Node) {
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: node.url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            
            var children: [Node] = []
            for url in urls {
                let res = try url.resourceValues(forKeys: [.isDirectoryKey])
                if res.isDirectory == true {
                    children.append(Node(url: url, isDirectory: true))
                }
            }
            children.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            node.children = children
        } catch {
            node.children = []
        }
    }
}

```
