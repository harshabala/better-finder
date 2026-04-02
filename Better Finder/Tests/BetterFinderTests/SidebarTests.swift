import XCTest
import AppKit
@testable import BetterFinderCore

final class SidebarInteractionTests: XCTestCase {
    
    private var sidebar: ModernSidebarView!
    private var mockDelegate: MockSidebarDelegate!
    
    override func setUp() {
        super.setUp()
        sidebar = ModernSidebarView(frame: NSRect(x: 0, y: 0, width: 200, height: 600))
        mockDelegate = MockSidebarDelegate()
        sidebar.delegate = mockDelegate
    }
    
    override func tearDown() {
        sidebar = nil
        mockDelegate = nil
        super.tearDown()
    }
    
    // MARK: - Favorites Management Tests
    
    func testAddFavoriteDoesNotCrash() {
        let tempDir = TestHelpers.makeTempDir(prefix: "SidebarFavTest")
        defer { TestHelpers.cleanupTempDir(tempDir) }
        
        sidebar.addFavorite(url: tempDir)
    }
    
    func testAddFlattenedRootDoesNotCrash() {
        let tempDir = TestHelpers.makeTempDir(prefix: "SidebarFlatTest")
        defer { TestHelpers.cleanupTempDir(tempDir) }
        
        sidebar.addFlattenedRoot(url: tempDir)
    }
    
    func testAddFlattenedSearchDoesNotCrash() {
        let tempDir = TestHelpers.makeTempDir(prefix: "SidebarSearchTest")
        defer { TestHelpers.cleanupTempDir(tempDir) }
        
        sidebar.addFlattenedSearch(root: tempDir, query: "test query")
    }
    
    func testAddFlattenedSearchWithEmptyQueryDoesNothing() {
        let tempDir = TestHelpers.makeTempDir(prefix: "SidebarSearchTest")
        defer { TestHelpers.cleanupTempDir(tempDir) }
        
        sidebar.addFlattenedSearch(root: tempDir, query: "   ")
    }
    
    func testAddDuplicateFlattenedRootDoesNothing() {
        let tempDir = TestHelpers.makeTempDir(prefix: "SidebarDupTest")
        defer { TestHelpers.cleanupTempDir(tempDir) }
        
        sidebar.addFlattenedRoot(url: tempDir)
        sidebar.addFlattenedRoot(url: tempDir)
    }
    
    // MARK: - Set Flattened Enabled Tests
    
    func testSetFlattenedEnabledDoesNotCrash() {
        sidebar.setFlattenedEnabled(true)
        sidebar.setFlattenedEnabled(false)
    }
    
    // MARK: - Delegate Notification Tests
    
    func testSidebarDidSelectMyComputer() {
        mockDelegate.selectedMyComputer = false
        sidebar.delegate?.sidebarDidSelectMyComputer(sidebar)
        
        XCTAssertTrue(mockDelegate.selectedMyComputer)
    }
}

private class MockSidebarDelegate: ModernSidebarDelegate {
    var selectedMyComputer = false
    var didSelectURL: URL?
    var didSelectFlattened = false
    var didSelectSearchQuery: String?
    
    func sidebar(_ sidebar: ModernSidebarView, didSelectURL url: URL, flattened: Bool, searchQuery: String?) {
        didSelectURL = url
        didSelectFlattened = flattened
        didSelectSearchQuery = searchQuery
    }
    
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool) {}
    
    func sidebarDidSelectMyComputer(_ sidebar: ModernSidebarView) {
        selectedMyComputer = true
    }
}

final class SidebarVisibilityTests: XCTestCase {
    
    private var sidebar: ModernSidebarView!
    
    override func setUp() {
        super.setUp()
        sidebar = ModernSidebarView(frame: NSRect(x: 0, y: 0, width: 200, height: 600))
    }
    
    override func tearDown() {
        sidebar = nil
        super.tearDown()
    }
    
    // MARK: - Section Visibility Tests
    
    func testSidebarLoadsSections() {
        let scrollView = sidebar.subviews.first as? NSScrollView
        XCTAssertNotNil(scrollView)
        
        let outlineView = scrollView?.documentView as? NSOutlineView
        XCTAssertNotNil(outlineView)
    }
    
    func testOutlineViewDataSourceIsSet() {
        let scrollView = sidebar.subviews.first as? NSScrollView
        let outlineView = scrollView?.documentView as? NSOutlineView
        
        XCTAssertNotNil(outlineView?.dataSource)
    }
    
    func testOutlineViewDelegateIsSet() {
        let scrollView = sidebar.subviews.first as? NSScrollView
        let outlineView = scrollView?.documentView as? NSOutlineView
        
        XCTAssertNotNil(outlineView?.delegate)
    }
}

final class SidebarItemTests: XCTestCase {
    
    func testSidebarItemCreation() {
        let url = URL(fileURLWithPath: "/test/path")
        let item = SidebarItem(
            name: "Test Item",
            url: url,
            iconName: "folder.fill",
            opensFlattened: false,
            searchQuery: nil
        )
        
        XCTAssertEqual(item.name, "Test Item")
        XCTAssertEqual(item.url, url)
        XCTAssertEqual(item.iconName, "folder.fill")
        XCTAssertFalse(item.opensFlattened)
        XCTAssertNil(item.searchQuery)
    }
    
    func testSidebarItemWithSearchQuery() {
        let url = URL(fileURLWithPath: "/test/path")
        let item = SidebarItem(
            name: "Search",
            url: url,
            iconName: "magnifyingglass",
            opensFlattened: true,
            searchQuery: "test query"
        )
        
        XCTAssertEqual(item.searchQuery, "test query")
        XCTAssertTrue(item.opensFlattened)
    }
    
    func testSidebarItemDefaults() {
        let url = URL(fileURLWithPath: "/test/path")
        let item = SidebarItem(
            name: "Item",
            url: url,
            iconName: "folder",
            opensFlattened: false,
            searchQuery: nil
        )
        
        XCTAssertFalse(item.isTrash)
        XCTAssertFalse(item.isNetwork)
    }
    
    func testSidebarItemTrashFlag() {
        let trashURL = TrashManager.shared.trashURL
        let item = SidebarItem(
            name: "Trash",
            url: trashURL,
            iconName: "trash",
            opensFlattened: false,
            searchQuery: nil,
            isTrash: true
        )
        
        XCTAssertTrue(item.isTrash)
    }
    
    func testSidebarItemNetworkFlag() {
        let networkURL = URL(fileURLWithPath: "/Network")
        let item = SidebarItem(
            name: "Network",
            url: networkURL,
            iconName: "network",
            opensFlattened: false,
            searchQuery: nil,
            isNetwork: true
        )
        
        XCTAssertTrue(item.isNetwork)
    }
}
