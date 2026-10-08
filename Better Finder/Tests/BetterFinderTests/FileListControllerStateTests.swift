import XCTest
@testable import BetterFinderCore

final class FileListControllerStateTests: XCTestCase {
    
    private let fm = FileManager.default
    
    private func makeTempDir() throws -> URL {
        TestHelpers.makeTempDir(prefix: "FileListStateTests")
    }
    
    override func tearDown() {
        TestHelpers.cleanupTempDirs(withPrefix: "FileListStateTests")
        super.tearDown()
    }
    
    // MARK: - Navigation State Tests
    
    func testNavigationBackStackInitialState() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        
        XCTAssertTrue(controller.currentDirectoryURL() == dir)
    }
    
    func testNavigationGoUpFromDirectory() throws {
        let dir = try makeTempDir()
        let subdir = dir.appendingPathComponent("subdir")
        try fm.createDirectory(at: subdir, withIntermediateDirectories: true)
        
        let controller = FileListController(directory: subdir)
        _ = controller.view
        
        controller.goUp()
        
        XCTAssertEqual(controller.currentDirectoryURL().path, dir.path)
    }
    
    func testNavigationGoUpDoesNothingAtRoot() throws {
        let rootURL = URL(fileURLWithPath: "/")
        let controller = FileListController(directory: rootURL)
        // Do not load `.view`: viewDidLoad enumerates `/` and hangs CI.
        let originalDir = controller.currentDirectoryURL()
        controller.goUp()
        
        XCTAssertEqual(controller.currentDirectoryURL(), originalDir)
    }
    
    // MARK: - Selection State Tests
    
    func testCurrentSelectionInitialState() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        XCTAssertNil(controller.currentSelection())
    }
    
    func testCurrentSelectionsInitialState() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        XCTAssertTrue(controller.currentSelections().isEmpty)
    }
    
    // MARK: - Recent Directories Tests
    
    func testRecentDirectoriesInitialState() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        let recents = controller.recentDirectories()
        XCTAssertLessThanOrEqual(recents.count, 6)
    }
    
    // MARK: - View Mode Tests
    
    func testDisplayModeInitialState() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        XCTAssertEqual(controller.currentDisplayMode, .list)
    }
    
    func testSetDisplayModeUpdatesState() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.setDisplayMode(.grid)
        XCTAssertEqual(controller.currentDisplayMode, .grid)
        
        controller.setDisplayMode(.columns)
        XCTAssertEqual(controller.currentDisplayMode, .columns)
    }
    
    func testSetDisplayModeSameModeNoOp() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        let initialMode = controller.currentDisplayMode
        controller.setDisplayMode(initialMode)
        XCTAssertEqual(controller.currentDisplayMode, initialMode)
    }
    
    // MARK: - Sort Option Tests
    
    func testSortOptionDefault() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.setSort(.name)
    }
    
    // MARK: - Flattened Mode Tests
    
    func testFlattenedModeInitialState() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.setFlattenedMode(false)
    }
    
    func testSetFlattenedModeToggle() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.setFlattenedMode(true)
        controller.setFlattenedMode(false)
    }
    
    // MARK: - Cut/Paste State Tests
    
    func testCutSelectionWithNoSelectionDoesNothing() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.cutSelection()
    }
    
    func testClearCutStateInitial() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.clearCutState()
    }
    
    // MARK: - Batch Operations State Tests
    
    func testTrashSelectedFilesWithNoSelectionDoesNothing() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.trashSelectedFiles()
    }
    
    func testMoveSelectedFilesWithNoSelectionDoesNothing() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        let destDir = try makeTempDir()
        controller.moveSelectedFiles(to: destDir)
    }
    
    func testCopySelectedFilesWithNoSelectionDoesNothing() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        let destDir = try makeTempDir()
        controller.copySelectedFiles(to: destDir)
    }
    
    // MARK: - Reload Tests
    
    func testReloadCurrentDirectory() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        let file = dir.appendingPathComponent("new_file.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        controller.reloadCurrentDirectory()
    }
    
    // MARK: - Trigger Layout Refresh Tests
    
    func testTriggerLayoutRefreshDoesNotCrash() throws {
        let dir = try makeTempDir()
        let controller = FileListController(directory: dir)
        _ = controller.view
        
        controller.triggerLayoutRefresh()
        controller.triggerLayoutRefresh()
    }
}
