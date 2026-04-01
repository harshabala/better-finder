import XCTest
import AppKit
import BetterFinderCore

final class ThumbnailManagerTests: XCTestCase {

    private let manager = ThumbnailManager.shared

    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("ThumbTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xAB, count: bytes)
        try data.write(to: url, options: .atomic)
    }

    override func tearDown() {
        manager.clearMemoryCache()
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        if let contents = try? FileManager.default.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("ThumbTest_") {
                try? FileManager.default.removeItem(at: url)
            }
        }
        super.tearDown()
    }

    func testClearMemoryCache() {
        manager.clearMemoryCache()
        XCTAssertTrue(true)
    }

    func testReduceCache() {
        manager.reduceCache()
        XCTAssertTrue(true)
    }

    func testClearCache() {
        manager.clearCache()
        XCTAssertTrue(true)
    }

    func testSupportsThumbnailForImage() throws {
        let dir = try makeTempDir()
        let imageFile = dir.appendingPathComponent("test.png")
        try writeFile(imageFile, bytes: 100)

        let supported = manager.supportsThumbnail(for: imageFile)
        XCTAssertTrue(supported)
    }

    func testSupportsThumbnailForMovie() throws {
        let dir = try makeTempDir()
        let movieFile = dir.appendingPathComponent("test.mp4")
        try writeFile(movieFile, bytes: 100)

        let supported = manager.supportsThumbnail(for: movieFile)
        XCTAssertTrue(supported)
    }

    func testSupportsThumbnailForPDF() throws {
        let dir = try makeTempDir()
        let pdfFile = dir.appendingPathComponent("test.pdf")
        try writeFile(pdfFile, bytes: 100)

        let supported = manager.supportsThumbnail(for: pdfFile)
        XCTAssertTrue(supported)
    }

    func testDoesNotSupportThumbnailForUnknown() throws {
        let dir = try makeTempDir()
        let unknownFile = dir.appendingPathComponent("test.xyz")
        try writeFile(unknownFile, bytes: 100)

        let supported = manager.supportsThumbnail(for: unknownFile)
        XCTAssertFalse(supported)
    }

    func testCachedThumbnailReturnsNilForUncached() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("uncached.txt")
        try writeFile(file, bytes: 100)

        let size = CGSize(width: 100, height: 100)
        let thumbnail = manager.cachedThumbnail(for: file, size: size)

        XCTAssertNil(thumbnail)
    }

    func testPrefetchThumbnailsDoesNotCrash() throws {
        let dir = try makeTempDir()
        let files = (0..<3).map { dir.appendingPathComponent("pref\($0).png") }
        for file in files {
            try writeFile(file, bytes: 100)
        }

        let size = CGSize(width: 100, height: 100)
        manager.prefetchThumbnails(for: files, size: size)

        let expectation = XCTestExpectation(description: "Prefetch complete")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        XCTAssertTrue(true)
    }
}
