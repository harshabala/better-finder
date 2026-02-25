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
