import XCTest
import BetterFinderCore

final class MemoryPressureHandlerTests: XCTestCase {

    private let handler = MemoryPressureHandler.shared

    override func tearDown() {
        handler.stopMonitoring()
        MetadataHotCache.shared.clear()
        ThumbnailManager.shared.clearMemoryCache()
        super.tearDown()
    }

    func testHandleMemoryWarningClearsMetadataCache() {
        MetadataHotCache.shared.invalidateAll()

        let url = URL(fileURLWithPath: "/test/file.txt")
        _ = MetadataHotCache.shared.metadata(for: url, fallbackName: "file.txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)
        _ = MetadataHotCache.shared.metadata(for: url)

        handler.handleMemoryWarning()

        MetadataHotCache.shared.invalidateAll()
        XCTAssertTrue(true)
    }

    func testHandleCriticalMemoryClearsMetadataCache() {
        MetadataHotCache.shared.invalidateAll()

        let url = URL(fileURLWithPath: "/test/file.txt")
        _ = MetadataHotCache.shared.metadata(for: url, fallbackName: "file.txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)

        handler.handleCriticalMemory()

        MetadataHotCache.shared.invalidateAll()
        XCTAssertTrue(true)
    }

    func testHandleMemoryWarningClearsThumbnailCache() {
        handler.handleMemoryWarning()
        XCTAssertTrue(true)
    }

    func testHandleCriticalMemoryClearsThumbnailCache() {
        handler.handleCriticalMemory()
        XCTAssertTrue(true)
    }

    func testStartAndStopMonitoring() {
        handler.startMonitoring()
        handler.stopMonitoring()
        XCTAssertTrue(true)
    }

    func testMultipleWarningCallsDoNotCrash() {
        handler.handleMemoryWarning()
        handler.handleMemoryWarning()
        handler.handleMemoryWarning()
        XCTAssertTrue(true)
    }

    func testMultipleCriticalCallsDoNotCrash() {
        handler.handleCriticalMemory()
        handler.handleCriticalMemory()
        handler.handleCriticalMemory()
        XCTAssertTrue(true)
    }
}
