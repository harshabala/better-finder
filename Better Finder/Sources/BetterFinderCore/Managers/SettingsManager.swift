import AppKit
import Combine

class SettingsManager: ObservableObject {
    static let shared = SettingsManager()

    enum AppTheme: String, CaseIterable {
        case system = "System"
        case light = "Light"
        case dark = "Dark"
    }

    enum SidebarIconSize: Int, CaseIterable {
        case small = 0
        case medium = 1
        case large = 2
    }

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

    @Published var showFavoritesSection: Bool {
        didSet { UserDefaults.standard.set(showFavoritesSection, forKey: "ShowFavoritesSection") }
    }

    @Published var showRecentSection: Bool {
        didSet { UserDefaults.standard.set(showRecentSection, forKey: "ShowRecentSection") }
    }

    @Published var showApplicationsSection: Bool {
        didSet { UserDefaults.standard.set(showApplicationsSection, forKey: "ShowApplicationsSection") }
    }

    @Published var showDocumentsSection: Bool {
        didSet { UserDefaults.standard.set(showDocumentsSection, forKey: "ShowDocumentsSection") }
    }

    @Published var sidebarIconSize: SidebarIconSize {
        didSet { UserDefaults.standard.set(sidebarIconSize.rawValue, forKey: "SidebarIconSize") }
    }

    @Published var columnNameVisible: Bool {
        didSet { UserDefaults.standard.set(columnNameVisible, forKey: "ColumnNameVisible") }
    }

    @Published var columnDateModifiedVisible: Bool {
        didSet { UserDefaults.standard.set(columnDateModifiedVisible, forKey: "ColumnDateModifiedVisible") }
    }

    @Published var columnSizeVisible: Bool {
        didSet { UserDefaults.standard.set(columnSizeVisible, forKey: "ColumnSizeVisible") }
    }

    @Published var columnKindVisible: Bool {
        didSet { UserDefaults.standard.set(columnKindVisible, forKey: "ColumnKindVisible") }
    }

    @Published var columnDateCreatedVisible: Bool {
        didSet { UserDefaults.standard.set(columnDateCreatedVisible, forKey: "ColumnDateCreatedVisible") }
    }

    @Published var columnPathVisible: Bool {
        didSet { UserDefaults.standard.set(columnPathVisible, forKey: "ColumnPathVisible") }
    }

    @Published var defaultSortOption: SortOption {
        didSet {
            let index: Int
            switch defaultSortOption {
            case .name: index = 0
            case .date: index = 1
            case .size: index = 2
            case .type: index = 3
            }
            UserDefaults.standard.set(index, forKey: "DefaultSortOption")
        }
    }

    @Published var sortAscending: Bool {
        didSet { UserDefaults.standard.set(sortAscending, forKey: "SortAscending") }
    }

    @Published var showFoldersFirst: Bool {
        didSet { UserDefaults.standard.set(showFoldersFirst, forKey: "ShowFoldersFirst") }
    }

    @Published var caseSensitiveSort: Bool {
        didSet { UserDefaults.standard.set(caseSensitiveSort, forKey: "CaseSensitiveSort") }
    }

    private init() {
        if UserDefaults.standard.object(forKey: "ShowHiddenFiles") == nil {
            self.showHiddenFiles = true
            UserDefaults.standard.set(true, forKey: "ShowHiddenFiles")
        } else {
            self.showHiddenFiles = UserDefaults.standard.bool(forKey: "ShowHiddenFiles")
        }
        
        if UserDefaults.standard.object(forKey: "CalculateFolderSizes") == nil {
            self.calculateFolderSizes = false
            UserDefaults.standard.set(false, forKey: "CalculateFolderSizes")
        } else {
            self.calculateFolderSizes = UserDefaults.standard.bool(forKey: "CalculateFolderSizes")
        }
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

        self.showFavoritesSection = UserDefaults.standard.object(forKey: "ShowFavoritesSection") == nil ? true : UserDefaults.standard.bool(forKey: "ShowFavoritesSection")
        self.showRecentSection = UserDefaults.standard.object(forKey: "ShowRecentSection") == nil ? true : UserDefaults.standard.bool(forKey: "ShowRecentSection")
        self.showApplicationsSection = UserDefaults.standard.object(forKey: "ShowApplicationsSection") == nil ? true : UserDefaults.standard.bool(forKey: "ShowApplicationsSection")
        self.showDocumentsSection = UserDefaults.standard.object(forKey: "ShowDocumentsSection") == nil ? true : UserDefaults.standard.bool(forKey: "ShowDocumentsSection")

        if UserDefaults.standard.object(forKey: "SidebarIconSize") == nil {
            self.sidebarIconSize = .medium
        } else {
            self.sidebarIconSize = SidebarIconSize(rawValue: UserDefaults.standard.integer(forKey: "SidebarIconSize")) ?? .medium
        }

        self.columnNameVisible = UserDefaults.standard.object(forKey: "ColumnNameVisible") == nil ? true : UserDefaults.standard.bool(forKey: "ColumnNameVisible")
        self.columnDateModifiedVisible = UserDefaults.standard.object(forKey: "ColumnDateModifiedVisible") == nil ? true : UserDefaults.standard.bool(forKey: "ColumnDateModifiedVisible")
        self.columnSizeVisible = UserDefaults.standard.object(forKey: "ColumnSizeVisible") == nil ? true : UserDefaults.standard.bool(forKey: "ColumnSizeVisible")
        self.columnKindVisible = UserDefaults.standard.object(forKey: "ColumnKindVisible") == nil ? true : UserDefaults.standard.bool(forKey: "ColumnKindVisible")
        self.columnDateCreatedVisible = UserDefaults.standard.bool(forKey: "ColumnDateCreatedVisible")
        self.columnPathVisible = UserDefaults.standard.bool(forKey: "ColumnPathVisible")

        let sortIndex = UserDefaults.standard.integer(forKey: "DefaultSortOption")
        self.defaultSortOption = sortIndex >= 0 && sortIndex <= 3 ? [SortOption.name, SortOption.date, SortOption.size, SortOption.type][sortIndex] : .name
        self.sortAscending = UserDefaults.standard.object(forKey: "SortAscending") == nil ? true : UserDefaults.standard.bool(forKey: "SortAscending")
        self.showFoldersFirst = UserDefaults.standard.object(forKey: "ShowFoldersFirst") == nil ? true : UserDefaults.standard.bool(forKey: "ShowFoldersFirst")
        self.caseSensitiveSort = UserDefaults.standard.bool(forKey: "CaseSensitiveSort")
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
