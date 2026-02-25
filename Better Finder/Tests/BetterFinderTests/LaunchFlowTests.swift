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
