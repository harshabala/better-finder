import XCTest
import Foundation
@testable import BetterFinderCore

final class SettingsManagerTests: XCTestCase {
    
    private let testKeys: [String] = [
        "ShowHiddenFiles",
        "CalculateFolderSizes",
        "OpenOnSingleClick",
        "UseMetalList",
        "UseMetalShell",
        "GridIconSize",
        "AnimationsEnabled",
        "ShowFavoritesSection",
        "ShowRecentSection",
        "ShowApplicationsSection",
        "ShowDocumentsSection",
        "SidebarIconSize",
        "ColumnNameVisible",
        "ColumnDateModifiedVisible",
        "ColumnSizeVisible",
        "ColumnKindVisible",
        "ColumnDateCreatedVisible",
        "ColumnPathVisible",
        "DefaultSortOption",
        "SortAscending",
        "ShowFoldersFirst",
        "CaseSensitiveSort"
    ]
    
    override func tearDown() {
        super.tearDown()
        for key in testKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
    
    func testDefaultValuesAreSet() {
        for key in testKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        
        _ = SettingsManager.shared
        
        XCTAssertTrue(SettingsManager.shared.showHiddenFiles, "showHiddenFiles should default to true")
        XCTAssertFalse(SettingsManager.shared.calculateFolderSizes, "calculateFolderSizes should default to false")
        XCTAssertTrue(SettingsManager.shared.openOnSingleClick, "openOnSingleClick should default to true")
        XCTAssertFalse(SettingsManager.shared.useMetalList, "useMetalList should default to false")
        XCTAssertFalse(SettingsManager.shared.useMetalShell, "useMetalShell should default to false")
        XCTAssertEqual(SettingsManager.shared.gridIconSize, CGFloat(140), "gridIconSize should default to 140")
        XCTAssertTrue(SettingsManager.shared.animationsEnabled, "animationsEnabled should default to true")
        XCTAssertTrue(SettingsManager.shared.showFavoritesSection, "showFavoritesSection should default to true")
        XCTAssertTrue(SettingsManager.shared.showRecentSection, "showRecentSection should default to true")
        XCTAssertTrue(SettingsManager.shared.showApplicationsSection, "showApplicationsSection should default to true")
        XCTAssertTrue(SettingsManager.shared.showDocumentsSection, "showDocumentsSection should default to true")
        XCTAssertEqual(SettingsManager.shared.sidebarIconSize, SettingsManager.SidebarIconSize.medium, "sidebarIconSize should default to medium")
        XCTAssertTrue(SettingsManager.shared.columnNameVisible, "columnNameVisible should default to true")
        XCTAssertTrue(SettingsManager.shared.columnDateModifiedVisible, "columnDateModifiedVisible should default to true")
        XCTAssertTrue(SettingsManager.shared.columnSizeVisible, "columnSizeVisible should default to true")
        XCTAssertTrue(SettingsManager.shared.columnKindVisible, "columnKindVisible should default to true")
        XCTAssertEqual(SettingsManager.shared.defaultSortOption, SortOption.name, "defaultSortOption should default to name")
        XCTAssertTrue(SettingsManager.shared.sortAscending, "sortAscending should default to true")
        XCTAssertTrue(SettingsManager.shared.showFoldersFirst, "showFoldersFirst should default to true")
    }
    
    func testSettingPersistsAcrossLaunches() {
        SettingsManager.shared.showHiddenFiles = true
        SettingsManager.shared.calculateFolderSizes = true
        SettingsManager.shared.gridIconSize = 200
        SettingsManager.shared.animationsEnabled = false
        SettingsManager.shared.showFavoritesSection = false
        SettingsManager.shared.sortAscending = false
        SettingsManager.shared.defaultSortOption = .date
        SettingsManager.shared.sidebarIconSize = .large
        
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "ShowHiddenFiles"))
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "CalculateFolderSizes"))
        XCTAssertEqual(UserDefaults.standard.double(forKey: "GridIconSize"), 200)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "AnimationsEnabled"))
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "ShowFavoritesSection"))
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "SortAscending"))
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "DefaultSortOption"), 1)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "SidebarIconSize"), 2)
    }
    
    func testIconSizeChangesAffectDisplay() {
        SettingsManager.shared.gridIconSize = 100
        XCTAssertEqual(SettingsManager.shared.gridIconSize, 100)
        
        SettingsManager.shared.gridIconSize = 200
        XCTAssertEqual(SettingsManager.shared.gridIconSize, 200)
        
        XCTAssertEqual(UserDefaults.standard.double(forKey: "GridIconSize"), 200)
    }
    
    func testShowHiddenFilesToggle() {
        XCTAssertNil(UserDefaults.standard.object(forKey: "ShowHiddenFiles"), "Key should not exist initially")
        
        SettingsManager.shared.showHiddenFiles = true
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "ShowHiddenFiles"))
        
        SettingsManager.shared.showHiddenFiles = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "ShowHiddenFiles"))
    }
}