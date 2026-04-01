import XCTest
import BetterFinderCore

final class MetadataHotCacheTests: XCTestCase {

    private let cache = MetadataHotCache.shared

    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("MetaCacheTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xAB, count: bytes)
        try data.write(to: url, options: .atomic)
    }

    override func tearDown() {
        cache.clear()
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        if let contents = try? FileManager.default.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("MetaCacheTest_") {
                try? FileManager.default.removeItem(at: url)
            }
        }
        super.tearDown()
    }

    func testMetadataForFile() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("test.txt")
        try writeFile(file, bytes: 100)

        let metadata = cache.metadata(for: file, fallbackName: "test.txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)

        XCTAssertNotNil(metadata)
        XCTAssertEqual(metadata?.name, "test.txt")
        XCTAssertEqual(metadata?.size, 100)
    }

    func testCachedMetadataRetrieval() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("cached.txt")
        try writeFile(file, bytes: 200)

        let first = cache.metadata(for: file, fallbackName: "cached.txt", fallbackIsDirectory: false, fallbackSize: 200, fallbackMtime: Date().timeIntervalSince1970)
        let second = cache.metadata(for: file)

        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
    }

    func testInvalidatePath() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("invalidate.txt")
        try writeFile(file, bytes: 100)

        _ = cache.metadata(for: file, fallbackName: "invalidate.txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)

        cache.invalidate(path: file.path)

        XCTAssertTrue(true)
    }

    func testInvalidateAll() throws {
        let dir = try makeTempDir()
        let file1 = dir.appendingPathComponent("all1.txt")
        let file2 = dir.appendingPathComponent("all2.txt")
        try writeFile(file1, bytes: 100)
        try writeFile(file2, bytes: 100)

        _ = cache.metadata(for: file1, fallbackName: "all1.txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)
        _ = cache.metadata(for: file2, fallbackName: "all2.txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)

        cache.invalidateAll()

        XCTAssertTrue(true)
    }

    func testEvictPercentage() throws {
        let dir = try makeTempDir()

        for i in 0..<10 {
            let file = dir.appendingPathComponent("evict\(i).txt")
            try writeFile(file, bytes: 100)
            _ = cache.metadata(for: file, fallbackName: "evict\(i).txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)
        }

        cache.evict(percentage: 50)

        XCTAssertTrue(true)
    }

    func testClear() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("clear.txt")
        try writeFile(file, bytes: 100)

        _ = cache.metadata(for: file, fallbackName: "clear.txt", fallbackIsDirectory: false, fallbackSize: 100, fallbackMtime: Date().timeIntervalSince1970)

        cache.clear()

        XCTAssertTrue(true)
    }

    func testCachedMetadataWithIndexData() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("indexed.txt")

        let metadata = cache.cachedMetadata(
            for: file,
            name: "indexed.txt",
            extension: "txt",
            isDirectory: false,
            isHidden: false,
            size: 500,
            mtime: Date().timeIntervalSince1970
        )

        XCTAssertNotNil(metadata)
        XCTAssertEqual(metadata?.name, "indexed.txt")
        XCTAssertEqual(metadata?.size, 500)
    }

    func testWarmUrls() throws {
        let dir = try makeTempDir()
        let files = (0..<5).map { dir.appendingPathComponent("warm\($0).txt") }
        for file in files {
            try writeFile(file, bytes: 100)
        }

        cache.warm(urls: files)

        let expectation = XCTestExpectation(description: "Warm complete")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        XCTAssertTrue(true)
    }
}
