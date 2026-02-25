import XCTest
@testable import BetterFinderCore

final class IndexingTests: XCTestCase {
    
    private var tempDir: URL!
    
    override func setUp() {
        super.setUp()
        setenv("BF_NO_NATIVE_INDEXER", "1", 1)
        setenv("BF_TEST_DB_IN_MEMORY", "1", 1)
        
        // Use a local directory in the project for testing to avoid NSTemporaryDirectory issues
        let currentDir = FileManager.default.currentDirectoryPath
        tempDir = URL(fileURLWithPath: currentDir).appendingPathComponent("TestTemp-\(UUID().uuidString)").standardizedFileURL
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        MetadataIndex.shared.reopen()
        MetadataIndex.shared.reset()
        SharedIndexMap.shared.reset()
    }



    
    override func tearDown() {
        MetadataIndex.shared.reset()
        SharedIndexMap.shared.reset()
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }


    
    // Helper to create dummy files
    private func createFiles() throws {
        let sub1 = tempDir.appendingPathComponent("Sub1")
        try FileManager.default.createDirectory(at: sub1, withIntermediateDirectories: true)
        
        try "content".write(to: tempDir.appendingPathComponent("root.txt"), atomically: true, encoding: .utf8)
        try "content".write(to: sub1.appendingPathComponent("nested.txt"), atomically: true, encoding: .utf8)
    }
    
    func testIndexingWarmUp() {
        // Arrange
        try? createFiles()
        let expectation = expectation(description: "Indexing complete")
        
        // Act
        // We use the sync version or wait for the async one
        // Since `warmDirectories` is async, we might need a way to wait.
        // For testing, we can simulate calls or use `runGlobalIndexingSync` if available, 
        // but `warmDirectories` is what we want to test.
        
        // However, `IndexingManager.warmDirectories` runs on a private queue.
        // We can't easily wait for it without internals.
        // Instead, let's test `runGlobalIndexingSync` which is exposed for testing/scripting.
        
        IndexingManager.shared.runGlobalIndexingSync(roots: [tempDir], includeHidden: false)
        MetadataIndex.shared.wait()
        
        // Assert via MetadataIndex
        let allFiles = MetadataIndex.shared.searchAllByName(query: "root.txt")
        XCTAssertFalse(allFiles.isEmpty, "root.txt not found in DB")

        
        let rootChildren = MetadataIndex.shared.listChildren(parentPath: tempDir.path, includeHidden: false)
        XCTAssertFalse(rootChildren.isEmpty, "rootChildren is empty for path: \(tempDir.path)")

        XCTAssertTrue(rootChildren.contains { $0.name == "root.txt" }, "root.txt not found in \(rootChildren.map { $0.name })")
        XCTAssertTrue(rootChildren.contains { $0.name == "Sub1" }, "Sub1 not found in \(rootChildren.map { $0.name })")
        
        let subPath = tempDir.appendingPathComponent("Sub1").path
        let subChildren = MetadataIndex.shared.listChildren(parentPath: subPath, includeHidden: false)
        XCTAssertFalse(subChildren.isEmpty, "subChildren is empty for path: \(subPath)")
        XCTAssertTrue(subChildren.contains { $0.name == "nested.txt" }, "nested.txt not found in \(subChildren.map { $0.name })")

        
        expectation.fulfill()
        wait(for: [expectation], timeout: 5.0)
    }
    
    func testHiddenFileExclusion() {
        try? createFiles()
        let hidden = tempDir.appendingPathComponent(".hidden")
        try? "secret".write(to: hidden, atomically: true, encoding: .utf8)
        
        IndexingManager.shared.runGlobalIndexingSync(roots: [tempDir], includeHidden: false)
        
        let children = MetadataIndex.shared.listChildren(parentPath: tempDir.path, includeHidden: true) // Ask DB for all
        // The indexer should NOT have indexed .hidden if includeHidden was false during indexing
        // However, `listChildren` logic queries the DB. If it wasn't inserted, it won't be there.
        
        // Note: The `listChildren` method has an `includeHidden` param that filters the SELECT or results.
        // We want to verify it's not in the DB at all if possible, or at least respected.
        
        // If we index with includeHidden: false, it shouldn't be in the DB even if we ask for it?
        // Let's verify standard behavior:
        XCTAssertFalse(children.contains { $0.name == ".hidden" })
    }
}
