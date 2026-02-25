import XCTest
@testable import BetterFinderCore

final class AsyncFileManagerTests: XCTestCase {
    
    private var tempDir: URL!
    
    override func setUp() {
        super.setUp()
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString).standardizedFileURL
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }
    
    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }
    
    func testContentsOfDirectory() async throws {
        // Create 10 files
        for i in 0..<10 {
            let file = tempDir.appendingPathComponent("file_\(i).txt")
            try "content".write(to: file, atomically: true, encoding: .utf8)
        }
        
        // Fetch
        var files: [FileMetadata] = []
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        for try await batch in stream {
            files.append(contentsOf: batch)
        }
        
        XCTAssertEqual(files.count, 10)
    }
    
    func testCacheInvalidation() async throws {
        // 1. Initial fetch to populate cache
        let file1 = tempDir.appendingPathComponent("file1.txt")
        try "content".write(to: file1, atomically: true, encoding: .utf8)
        
        var files: [FileMetadata] = []
        let stream1 = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        for try await batch in stream1 {
            files.append(contentsOf: batch)
        }
        MetadataIndex.shared.wait()
        XCTAssertEqual(files.count, 1)

        
        // 2. Add new file
        let file2 = tempDir.appendingPathComponent("file2.txt")
        try "content".write(to: file2, atomically: true, encoding: .utf8)
        
        // 3. Invalidate cache
        await AsyncFileManager.shared.invalidateCache(for: tempDir.path)
        MetadataIndex.shared.wait()
        
        // 4. Fetch again
        var newFiles: [FileMetadata] = []
        let stream2 = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        for try await batch in stream2 {
            newFiles.append(contentsOf: batch)
        }

        // Regression: cache invalidation must not leave stale/partial directory state.
        let fileNames = Set(newFiles.map(\.name))
        XCTAssertEqual(fileNames, Set(["file1.txt", "file2.txt"]))
        XCTAssertEqual(newFiles.count, 2)
    }

    func testContentsOfDirectoryStreamsFirstBatchBeforeCompletion() async throws {
        for i in 0..<240 {
            let file = tempDir.appendingPathComponent("file_\(i).txt")
            try "content".write(to: file, atomically: true, encoding: .utf8)
        }

        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: tempDir)
        var firstBatch: [FileMetadata] = []
        for try await batch in stream {
            firstBatch = batch
            break
        }

        // Regression: launch flow relies on an early batch to unblock the list view.
        XCTAssertEqual(firstBatch.count, 20)
    }
}
