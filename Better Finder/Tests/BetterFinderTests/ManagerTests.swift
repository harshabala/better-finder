import XCTest
import BetterFinderCore

/// Tests for manager classes
final class ManagerTests: XCTestCase {
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("BetterFinderTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xAB, count: bytes)
        try data.write(to: url, options: .atomic)
    }
    
    override func tearDown() {
        super.tearDown()
        // Clean up temp directories
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("BetterFinderTests_") {
                try? fm.removeItem(at: url)
            }
        }
    }
    
    // MARK: - TrashManager Tests
    
    func testTrashManagerMoveToTrash() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("trash_test.txt")
        try writeFile(file, bytes: 100)
        
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        
        let trashedURL = await TrashManager.shared.moveToTrash(file)
        
        XCTAssertNotNil(trashedURL, "File should be moved to trash")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "Original file should be gone")
        XCTAssertTrue(TrashManager.shared.isInTrash(trashedURL!), "Trashed file should be in trash")
    }
    
    func testTrashManagerMoveMultipleToTrash() async throws {
        let dir = try makeTempDir()
        let files = (0..<3).map { dir.appendingPathComponent("file_\($0).txt") }
        for file in files {
            try writeFile(file, bytes: 50)
        }
        
        let trashedURLs = await TrashManager.shared.moveToTrash(files)
        
        XCTAssertNotNil(trashedURLs)
        XCTAssertEqual(trashedURLs?.count, 3)
        
        for file in files {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }
    
    func testTrashManagerTrashURL() {
        let trashURL = TrashManager.shared.trashURL
        XCTAssertTrue(trashURL.path.contains(".Trash"))
    }
    
    func testTrashManagerIsInTrash() {
        let normalFile = URL(fileURLWithPath: "/Users/test/Documents/file.txt")
        let trashFile = URL(fileURLWithPath: "/Users/test/.Trash/file.txt")
        
        XCTAssertFalse(TrashManager.shared.isInTrash(normalFile))
        XCTAssertTrue(TrashManager.shared.isInTrash(trashFile))
    }
    
    // MARK: - FileOperationHistory Tests
    
    func testFileOperationHistoryRecordAndUndo() async throws {
        let history = FileOperationHistory.shared
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        try writeFile(source, bytes: 100)
        
        // Simulate a move operation
        try FileManager.default.moveItem(at: source, to: dest)
        history.record(.move(source: source, destination: dest))
        
        XCTAssertTrue(history.canUndo, "Should be able to undo")
        XCTAssertEqual(history.undoActionName, "Undo Move")
        
        // Undo the move
        let success = await history.undo()
        XCTAssertTrue(success, "Undo should succeed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "Source should exist after undo")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "Dest should not exist after undo")
    }
    
    func testFileOperationHistoryRecordAndRedo() async throws {
        let history = FileOperationHistory.shared
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("redo_source.txt")
        let dest = dir.appendingPathComponent("redo_dest.txt")
        
        try writeFile(source, bytes: 100)
        
        // Move and record
        try FileManager.default.moveItem(at: source, to: dest)
        history.record(.move(source: source, destination: dest))
        
        // Undo
        _ = await history.undo()
        XCTAssertTrue(history.canRedo, "Should be able to redo after undo")
        XCTAssertEqual(history.redoActionName, "Redo Move")
        
        // Redo
        let success = await history.redo()
        XCTAssertTrue(success, "Redo should succeed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "Source should not exist after redo")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path), "Dest should exist after redo")
    }
    
    func testFileOperationHistoryCopyUndo() async throws {
        let history = FileOperationHistory.shared
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("copy_source.txt")
        let dest = dir.appendingPathComponent("copy_dest.txt")
        
        try writeFile(source, bytes: 100)
        try FileManager.default.copyItem(at: source, to: dest)
        history.record(.copy(source: source, destination: dest))
        
        XCTAssertEqual(history.undoActionName, "Undo Copy")
        
        let success = await history.undo()
        XCTAssertTrue(success)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "Source should still exist")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "Copy should be deleted on undo")
    }
    
    // MARK: - FileOperationProgress Tests
    
    func testFileOperationProgressInitialization() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/a.txt"), destination: nil, totalBytes: 1000),
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/b.txt"), destination: nil, totalBytes: 2000)
        ]
        
        let progress = FileOperationProgress(operationType: .delete, items: items)
        
        XCTAssertEqual(progress.operationType, .delete)
        XCTAssertEqual(progress.items.count, 2)
        XCTAssertEqual(progress.totalBytes, 3000)
        XCTAssertEqual(progress.overallProgress, 0)
        XCTAssertFalse(progress.isComplete)
        XCTAssertFalse(progress.isCancelled)
    }
    
    func testFileOperationProgressUpdate() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/a.txt"), destination: nil, totalBytes: 1000),
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/b.txt"), destination: nil, totalBytes: 1000)
        ]
        
        let progress = FileOperationProgress(operationType: .copy, items: items)
        
        progress.updateProgress(itemIndex: 0, bytesCompleted: 500)
        XCTAssertEqual(progress.overallProgress, 0.25, accuracy: 0.01)
        
        progress.updateProgress(itemIndex: 0, bytesCompleted: 1000)
        XCTAssertEqual(progress.overallProgress, 0.5, accuracy: 0.01)
        
        progress.markItemComplete(at: 0)
        XCTAssertEqual(progress.currentIndex, 1)
        
        progress.markItemComplete(at: 1)
        XCTAssertTrue(progress.isComplete)
    }
    
    func testFileOperationProgressCancel() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/a.txt"), destination: nil, totalBytes: 1000)
        ]
        
        let progress = FileOperationProgress(operationType: .move, items: items)
        XCTAssertFalse(progress.isCancelled)
        
        progress.cancel()
        XCTAssertTrue(progress.isCancelled)
    }
    
    func testFileOperationProgressStatusText() {
        let items = [
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/file1.txt"), destination: nil, totalBytes: 100),
            FileOperationProgress.Item(source: URL(fileURLWithPath: "/tmp/file2.txt"), destination: nil, totalBytes: 100)
        ]
        
        let progress = FileOperationProgress(operationType: .copy, items: items)
        XCTAssertEqual(progress.statusText, "Copying 1 of 2")
        XCTAssertEqual(progress.currentFileName, "file1.txt")
        
        progress.markItemComplete(at: 0)
        XCTAssertEqual(progress.statusText, "Copying 2 of 2")
        XCTAssertEqual(progress.currentFileName, "file2.txt")
    }
    
    // MARK: - AsyncFileManager Tests
    
    func testAsyncFileManagerSearchContainsQuery() async throws {
        let dir = try makeTempDir()
        
        // Create files with different names
        let matches = ["findme.txt", "also_findme.log", "findme_too.swift"]
        let nonMatches = ["other.txt", "random.log"]
        
        for name in matches + nonMatches {
            try writeFile(dir.appendingPathComponent(name), bytes: 10)
        }
        
        let results = try await AsyncFileManager.shared.search(in: dir, query: "findme")
        
        let names = Set(results.map { $0.name })
        
        for match in matches {
            XCTAssertTrue(names.contains(match), "Should find \(match)")
        }
        for nonMatch in nonMatches {
            XCTAssertFalse(names.contains(nonMatch), "Should not find \(nonMatch)")
        }
    }
    
    func testAsyncFileManagerDirectoryListing() async throws {
        let dir = try makeTempDir()
        
        // Create some files
        try writeFile(dir.appendingPathComponent("file1.txt"), bytes: 100)
        try writeFile(dir.appendingPathComponent("file2.txt"), bytes: 200)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("subdir"), withIntermediateDirectories: true)
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: false)
        
        var results: [FileMetadata] = []
        for try await batch in stream {
            results.append(contentsOf: batch)
        }
        
        XCTAssertEqual(results.count, 3)
        let names = results.map { $0.name }
        XCTAssertTrue(names.contains("file1.txt"))
        XCTAssertTrue(names.contains("file2.txt"))
        XCTAssertTrue(names.contains("subdir"))
    }
    
    func testAsyncFileManagerSortBySize() async throws {
        let dir = try makeTempDir()
        
        try writeFile(dir.appendingPathComponent("small.txt"), bytes: 10)
        try writeFile(dir.appendingPathComponent("medium.txt"), bytes: 100)
        try writeFile(dir.appendingPathComponent("large.txt"), bytes: 1000)
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .size, showHidden: false)
        
        var results: [FileMetadata] = []
        for try await batch in stream {
            results.append(contentsOf: batch)
        }
        
        XCTAssertEqual(results.count, 3)
        // Size sort is descending by default
        XCTAssertEqual(results[0].name, "large.txt")
        XCTAssertEqual(results[2].name, "small.txt")
    }
    
    // MARK: - Icon Manager Extended Tests
    
    func testIconManagerVariousFileTypes() {
        let manager = IconManager.shared
        
        let testCases: [(String, Bool)] = [
            ("/tmp/test.pdf", false),
            ("/tmp/test.swift", false),
            ("/tmp/test.py", false),
            ("/tmp/test.js", false),
            ("/tmp/test.png", false),
            ("/tmp/test.mp4", false),
            ("/Applications", true),
            ("/Users", true),
            ("/tmp/test.zip", false),
        ]
        
        for (path, isDir) in testCases {
            let url = URL(fileURLWithPath: path)
            let icon = manager.icon(for: url, isDirectory: isDir)
            XCTAssertTrue(icon.isValid, "Icon for \(path) should be valid")
        }
    }
}
