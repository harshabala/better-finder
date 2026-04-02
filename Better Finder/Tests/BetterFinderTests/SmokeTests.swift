import XCTest
import AppKit
@testable import BetterFinderCore

final class SmokeTests: XCTestCase {

    private var tempDir: URL!
    private var originalUseMetalShell = false

    override func setUp() {
        super.setUp()
        tempDir = TestHelpers.makeTempDir(prefix: "SmokeTests")
        originalUseMetalShell = SettingsManager.shared.useMetalShell
        SettingsManager.shared.useMetalShell = false
    }

    override func tearDown() {
        TestHelpers.cleanupTempDir(tempDir)
        SettingsManager.shared.useMetalShell = originalUseMetalShell
        super.tearDown()
    }

    private func drainMainRunLoop() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    private func createTestFile(named name: String, size: Int = 1024) -> URL {
        let url = tempDir.appendingPathComponent(name)
        TestHelpers.writeFile(at: url, bytes: size)
        return url
    }

    private func createTestDirectory(named name: String) -> URL {
        let url = tempDir.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Launch Tests

    func testLaunchDoesNotCrash() {
        let delegate = AppDelegate()
        defer {
            for controller in delegate.mainWindowControllers {
                controller.close()
            }
        }

        delegate.showMainWindow()
        drainMainRunLoop()

        XCTAssertEqual(delegate.mainWindowControllers.count, 1)
        guard let controller = delegate.mainWindowControllers.first else {
            XCTFail("Expected main window controller")
            return
        }
        XCTAssertNotNil(controller.window, "Window should exist")
        XCTAssertNotNil(controller.window?.contentViewController, "Content view should not be nil")
    }

    // MARK: - Directory Loading Tests

    func testDirectoryLoadsWithoutCrash() throws {
        let testDir = createTestDirectory(named: "TestDir")
        _ = createTestFile(named: "file1.txt", size: 100)
        _ = createTestFile(named: "file2.txt", size: 200)

        let pane = PaneController(
            position: .leading,
            initialDirectory: testDir,
            delegate: nil
        )
        _ = pane.view
        drainMainRunLoop()

        guard let fileListController = pane.activeFileListController() else {
            XCTFail("Expected file list controller")
            return
        }

        let directory = fileListController.currentDirectoryURL()
        XCTAssertEqual(directory.path, testDir.path, "Should load correct directory")
    }

    func testDirectoryLoadsEmptyDirectory() throws {
        let emptyDir = createTestDirectory(named: "EmptyDir")

        let pane = PaneController(
            position: .leading,
            initialDirectory: emptyDir,
            delegate: nil
        )
        _ = pane.view
        drainMainRunLoop()

        XCTAssertNotNil(pane, "Pane should exist")
    }

    // MARK: - File Operations Tests

    func testCopyFile() throws {
        let source = createTestFile(named: "source.txt")
        let dest = tempDir.appendingPathComponent("copied.txt")

        try FileManager.default.copyItem(at: source, to: dest)

        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path), "Destination should exist")
        let attrs = try FileManager.default.attributesOfItem(atPath: dest.path)
        XCTAssertEqual(attrs[.size] as? Int, 1024)
    }

    func testMoveFile() throws {
        let source = createTestFile(named: "tomove.txt")
        let dest = tempDir.appendingPathComponent("moved.txt")

        try FileManager.default.moveItem(at: source, to: dest)

        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path), "Destination should exist")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "Source should be gone")
    }

    func testRenameFileViaMove() throws {
        let source = createTestFile(named: "oldname.txt")
        let dest = tempDir.appendingPathComponent("newname.txt")

        try FileManager.default.moveItem(at: source, to: dest)

        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path), "Renamed file should exist")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "Old name should be gone")
    }

    func testTrashFile() async throws {
        let file = createTestFile(named: "trashme.txt")

        if let trashedURL = await TrashManager.shared.moveToTrash(file) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "Original should be gone")
            XCTAssertTrue(FileManager.default.fileExists(atPath: trashedURL.path), "Trashed file should exist")
        } else {
            XCTFail("Trash operation should return URL")
        }
    }

    // MARK: - Undo Tests

    func testUndoCopy() async throws {
        let history = FileOperationHistory.shared
        let source = createTestFile(named: "undocopy_src.txt")
        let dest = tempDir.appendingPathComponent("undocopy_dest.txt")

        try FileManager.default.copyItem(at: source, to: dest)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))

        history.record(.copy(source: source, destination: dest))
        let undoSuccess = await history.undo()

        XCTAssertTrue(undoSuccess, "Undo should succeed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "File should be removed after undo")
    }

    func testUndoMove() async throws {
        let history = FileOperationHistory.shared
        let source = createTestFile(named: "undomove_src.txt")
        let dest = tempDir.appendingPathComponent("undomove_dest.txt")

        try FileManager.default.moveItem(at: source, to: dest)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))

        history.record(.move(source: source, destination: dest))
        let undoSuccess = await history.undo()

        XCTAssertTrue(undoSuccess, "Undo should succeed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "Source should be restored")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "Dest should be gone")
    }

    func testUndoTrash() async throws {
        let history = FileOperationHistory.shared
        let file = createTestFile(named: "undotrash.txt")

        if let trashedURL = await TrashManager.shared.moveToTrash(file) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

            history.record(.trash(original: file, trashedURL: trashedURL))
            let undoSuccess = await history.undo()

            XCTAssertTrue(undoSuccess, "Undo trash should succeed")
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "Original location should be restored")
        } else {
            XCTFail("Trash operation should succeed")
        }
    }

    // MARK: - Inline Rename Tests

    func testInlineRenameDoesNotCrash() throws {
        let testDir = createTestDirectory(named: "RenameDir")
        _ = createTestFile(named: "original.txt")

        let pane = PaneController(
            position: .leading,
            initialDirectory: testDir,
            delegate: nil
        )
        _ = pane.view
        drainMainRunLoop()

        guard let controller = pane.activeFileListController() else {
            XCTFail("Expected file list controller")
            return
        }

        controller.reloadCurrentDirectory()
        drainMainRunLoop()

        XCTAssertNotNil(controller, "Reload should not crash")
    }

    // MARK: - View Mode Tests

    func testViewModeGrid() {
        let pane = PaneController(
            position: .leading,
            initialDirectory: tempDir,
            delegate: nil
        )
        _ = pane.view

        pane.setDisplayMode(.grid)
        drainMainRunLoop()

        guard let controller = pane.activeFileListController() else {
            XCTFail("Expected file list controller")
            return
        }
        XCTAssertEqual(controller.currentDisplayMode, .grid, "Display mode should be grid")
    }

    func testViewModeList() {
        let pane = PaneController(
            position: .leading,
            initialDirectory: tempDir,
            delegate: nil
        )
        _ = pane.view

        pane.setDisplayMode(.list)
        drainMainRunLoop()

        guard let controller = pane.activeFileListController() else {
            XCTFail("Expected file list controller")
            return
        }
        XCTAssertEqual(controller.currentDisplayMode, .list, "Display mode should be list")
    }

    func testViewModeSwitching() {
        let pane = PaneController(
            position: .leading,
            initialDirectory: tempDir,
            delegate: nil
        )
        _ = pane.view

        guard let controller = pane.activeFileListController() else {
            XCTFail("Expected file list controller")
            return
        }

        pane.setDisplayMode(.grid)
        XCTAssertEqual(controller.currentDisplayMode, .grid)

        pane.setDisplayMode(.list)
        XCTAssertEqual(controller.currentDisplayMode, .list)

        pane.setDisplayMode(.columns)
        XCTAssertEqual(controller.currentDisplayMode, .columns)

        pane.setDisplayMode(.tree)
        XCTAssertEqual(controller.currentDisplayMode, .tree)
    }

    // MARK: - Search Tests

    func testSearchDoesNotCrash() throws {
        let testDir = createTestDirectory(named: "SearchDir")
        _ = createTestFile(named: "searchable_file.txt")
        _ = createTestFile(named: "unique_test_file.txt")

        let pane = PaneController(
            position: .leading,
            initialDirectory: testDir,
            delegate: nil
        )
        _ = pane.view
        drainMainRunLoop()

        guard let controller = pane.activeFileListController() else {
            XCTFail("Expected file list controller")
            return
        }

        controller.search(query: "searchable")
        drainMainRunLoop()

        XCTAssertNotNil(controller, "Search should not crash")
    }

    func testSearchWithNoResultsDoesNotCrash() throws {
        let testDir = createTestDirectory(named: "EmptySearchDir")
        _ = createTestFile(named: "file.txt")

        let pane = PaneController(
            position: .leading,
            initialDirectory: testDir,
            delegate: nil
        )
        _ = pane.view
        drainMainRunLoop()

        guard let controller = pane.activeFileListController() else {
            XCTFail("Expected file list controller")
            return
        }

        controller.search(query: "nonexistent_query_string_xyz")
        drainMainRunLoop()

        XCTAssertNotNil(controller, "Search should not crash even with no results")
    }

    // MARK: - Settings Tests

    func testSettingsWindowOpens() {
        let settingsWindow = SettingsWindowController()
        settingsWindow.showWindow(nil)
        drainMainRunLoop()

        XCTAssertNotNil(settingsWindow.window, "Settings window should exist")
        XCTAssertTrue(settingsWindow.window?.isVisible ?? false, "Settings window should be visible")
        settingsWindow.close()
    }

    func testSettingsManagerIsAccessible() {
        let settings = SettingsManager.shared

        XCTAssertNotNil(settings, "SettingsManager should be accessible")
        XCTAssertEqual(settings.appTheme, .system, "App theme should be system by default")
    }

    // MARK: - Onboarding Tests

    func testOnboardingWindowControllerCreatesWindow() {
        let onboardingController = OnboardingWindowController()
        onboardingController.showWindow(nil)
        drainMainRunLoop()

        XCTAssertNotNil(onboardingController.window, "Onboarding window should exist")
        onboardingController.close()
    }

    func testOnboardingViewControllerRenders() {
        let onboardingVC = OnboardingViewController()
        _ = onboardingVC.view

        XCTAssertNotNil(onboardingVC.view, "Onboarding view should render")
    }
}