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
        
        if let data = UserDefaults.standard.data(forKey: userDefaultsKey) {
            do {
                let saved = try JSONDecoder().decode([String: Shortcut].self, from: data)
                for (actionRaw, shortcut) in saved {
                    if let action = Action(rawValue: actionRaw) {
                        hotkeys[action] = shortcut
                    }
                }
            } catch {
                AppLogger.shared.warning(
                    "Failed to decode custom hotkeys; using defaults",
                    category: .app,
                    metadata: ["error": error.localizedDescription]
                )
            }
        }
    }
    
    /// Save hotkeys to UserDefaults
    private func saveHotkeys() {
        let dict = Dictionary(uniqueKeysWithValues: hotkeys.map { ($0.key.rawValue, $0.value) })
        do {
            let data = try JSONEncoder().encode(dict)
            UserDefaults.standard.set(data, forKey: userDefaultsKey)
        } catch {
            AppLogger.shared.error(
                "Failed to encode custom hotkeys",
                category: .app,
                metadata: ["error": error.localizedDescription]
            )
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
