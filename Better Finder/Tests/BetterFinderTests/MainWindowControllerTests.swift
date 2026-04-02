import XCTest
import AppKit
@testable import BetterFinderCore

final class MainWindowControllerLifecycleTests: XCTestCase {
    
    private var controller: MainWindowController!
    
    override func setUp() {
        super.setUp()
        controller = MainWindowController()
    }
    
    override func tearDown() {
        controller.window?.close()
        controller = nil
        super.tearDown()
    }
    
    // MARK: - Window Lifecycle Tests
    
    func testWindowIsCreated() {
        XCTAssertNotNil(controller.window)
    }
    
    func testWindowHasCorrectInitialSize() {
        guard let window = controller.window else { return }
        
        let frame = window.frame
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
    }
    
    func testWindowMinSizeIsSet() {
        guard let window = controller.window else { return }
        
        let minSize = window.minSize
        XCTAssertEqual(minSize.width, 600)
        XCTAssertGreaterThanOrEqual(minSize.height, 400)
    }
    
    func testWindowIsRestorable() {
        guard let window = controller.window else { return }
        
        XCTAssertTrue(window.isRestorable)
    }
    
    // MARK: - Content Setup Tests
    
    func testPerformWindowSetupCreatesContent() {
        controller.performWindowSetup()
        
        XCTAssertNotNil(controller.contentViewController)
    }
    
    func testPerformWindowSetupIsIdempotent() {
        controller.performWindowSetup()
        let firstContent = controller.contentViewController
        
        controller.performWindowSetup()
        let secondContent = controller.contentViewController
        
        XCTAssertEqual(firstContent, secondContent)
    }
    
    // MARK: - FileList Controller Access Tests
    
    func testCurrentFileListControllerAfterSetup() {
        controller.performWindowSetup()
        
        XCTAssertNotNil(controller.currentFileListController())
    }
    
    // MARK: - Toolbar Related Tests
    
    func testWindowHasToolbar() {
        controller.performWindowSetup()
        
        XCTAssertNotNil(controller.window?.toolbar)
    }
    
    // MARK: - Title Tests
    
    func testUpdateWindowTitle() {
        controller.performWindowSetup()
        controller.updateWindowTitle()
        
        XCTAssertFalse(controller.window?.title.isEmpty ?? true)
    }
}

final class MainWindowControllerNavigationTests: XCTestCase {
    
    private var controller: MainWindowController!
    
    override func setUp() {
        super.setUp()
        controller = MainWindowController()
        controller.performWindowSetup()
    }
    
    override func tearDown() {
        controller.window?.close()
        controller = nil
        super.tearDown()
    }
    
    // MARK: - Navigation Action Tests
    
    func testGoBackDoesNotCrash() {
        controller.goBack(nil)
    }
    
    func testGoForwardDoesNotCrash() {
        controller.goForward(nil)
    }
    
    func testGoUpDoesNotCrash() {
        controller.goUp(nil)
    }
    
    func testReloadCurrentFolderDoesNotCrash() {
        controller.reloadCurrentFolder(nil)
    }
    
    // MARK: - Toggle Actions Tests
    
    func testToggleFlattenedViewDoesNotCrash() {
        controller.toggleFlattenedView(nil)
    }
    
    func testToggleInspectorDoesNotCrash() {
        controller.toggleInspector(nil)
    }
    
    func testToggleSidebarDoesNotCrash() {
        controller.toggleSidebar(nil)
    }
    
    // MARK: - Search Tests
    
    func testRunAutomationSearchDoesNotCrash() {
        controller.runAutomationSearch("test query")
    }
    
    // MARK: - Tab Management Tests
    
    func testNewTabDoesNotCrash() {
        controller.newTab(nil)
    }
    
    func testCloseTabDoesNotCrash() {
        controller.closeTab(nil)
    }
    
    func testToggleSecondPaneDoesNotCrash() {
        controller.toggleSecondPane(nil)
    }
}

final class MainWindowControllerWindowRestorationTests: XCTestCase {
    
    func testRestoreWindowCompletionHandlerIsCalled() {
        let identifier = NSUserInterfaceItemIdentifier("MainWindow")
        
        var completionCalled = false
        var restoredWindow: NSWindow? = nil
        
        MainWindowController.restoreWindow(
            withIdentifier: identifier,
            state: NSKeyedUnarchiver(forReadingWith: Data()),
            completionHandler: { window, error in
                completionCalled = true
                restoredWindow = window
            }
        )
        
        XCTAssertTrue(completionCalled)
        XCTAssertNotNil(restoredWindow)
    }
    
    func testRestoreWindowCreatesNewController() {
        let identifier = NSUserInterfaceItemIdentifier("MainWindow")
        
        var restoredController: NSWindowController? = nil
        
        MainWindowController.restoreWindow(
            withIdentifier: identifier,
            state: NSKeyedUnarchiver(forReadingWith: Data()),
            completionHandler: { window, error in
                restoredController = window?.windowController
            }
        )
        
        XCTAssertNotNil(restoredController)
    }
}
