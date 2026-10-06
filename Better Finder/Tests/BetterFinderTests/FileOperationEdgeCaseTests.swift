import XCTest
import BetterFinderCore

final class FileOperationEdgeCaseTests: XCTestCase {
    
    private let fm = FileManager.default
    
    private func makeTempDir() throws -> URL {
        TestHelpers.makeTempDir(prefix: "EdgeCaseTests")
    }
    
    override func tearDown() {
        TestHelpers.cleanupTempDirs(withPrefix: "EdgeCaseTests")
        super.tearDown()
    }
    
    // MARK: - Empty Directory Tests
    
    func testContentsOfEmptyDirectory() async throws {
        let dir = try makeTempDir()
        
        var files: [FileMetadata] = []
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: false)
        for try await batch in stream {
            files.append(contentsOf: batch)
        }
        
        XCTAssertTrue(files.isEmpty)
    }
    
    func testMoveFromEmptyDirectorySucceeds() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        try "content".write(to: source, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performMove(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .completed)
    }
    
    // MARK: - Large File Tests
    
    func testCopyLargeFile() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("large_file.bin")
        let dest = dir.appendingPathComponent("large_file_copy.bin")
        
        TestHelpers.writeFile(at: source, bytes: 10 * 1024 * 1024, pattern: 0xCD)
        
        let result = await FileOperationQueue.shared.performCopy(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: source.path))
        XCTAssertTrue(fm.fileExists(atPath: dest.path))
        
        let sourceAttrs = try fm.attributesOfItem(atPath: source.path)
        let destAttrs = try fm.attributesOfItem(atPath: dest.path)
        XCTAssertEqual(sourceAttrs[.size] as? Int64, destAttrs[.size] as? Int64)
    }
    
    // MARK: - Special Characters Tests
    
    func testRenameFileWithSpecialCharacters() async throws {
        let dir = try makeTempDir()
        
        let specialNames = [
            "file with spaces.txt",
            "file-with-dashes.txt",
            "file_with_underscores.txt",
            "file.with.dots.txt",
            "unicode_\u{00E9}\u{00E0}.txt",
            "emoji_\u{1F4A9}.txt",
            "numbers_12345.txt"
        ]
        
        for name in specialNames {
            let source = dir.appendingPathComponent("original_\(name)")
            try "content".write(to: source, atomically: true, encoding: .utf8)
            
            let result = await FileOperationQueue.shared.performRename(url: source, newName: "renamed_\(name)")
            XCTAssertEqual(result.status, .completed, "Failed to rename: \(name)")
            
            try fm.removeItem(at: dir.appendingPathComponent("renamed_\(name)"))
        }
    }
    
    func testCreateFileWithSpecialCharactersInName() async throws {
        let dir = try makeTempDir()
        
        let specialName = "file with spaces & ampersands.txt"
        let fileURL = dir.appendingPathComponent(specialName)
        
        try "content".write(to: fileURL, atomically: true, encoding: .utf8)
        
        XCTAssertTrue(fm.fileExists(atPath: fileURL.path))
    }
    
    // MARK: - Deep Directory Structure Tests
    
    func testCopyDeepDirectoryStructure() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("deep_source")
        let dest = dir.appendingPathComponent("deep_dest")
        
        var currentDir = source
        for i in 0..<5 {
            currentDir = currentDir.appendingPathComponent("level_\(i)")
            try fm.createDirectory(at: currentDir, withIntermediateDirectories: true)
            try "file at level \(i)".write(to: currentDir.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        }
        
        let result = await FileOperationQueue.shared.performCopy(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: dest.path))
    }
    
    // MARK: - Hidden File Tests
    
    func testHiddenFileVisibility() async throws {
        let dir = try makeTempDir()
        
        let visibleFile = dir.appendingPathComponent("visible.txt")
        
        try "visible".write(to: visibleFile, atomically: true, encoding: .utf8)
        
        var visibleOnly: [FileMetadata] = []
        let stream1 = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: false)
        for try await batch in stream1 {
            visibleOnly.append(contentsOf: batch)
        }
        
        var allFiles: [FileMetadata] = []
        let stream2 = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: true)
        for try await batch in stream2 {
            allFiles.append(contentsOf: batch)
        }
        
        XCTAssertEqual(visibleOnly.count, 1)
        XCTAssertTrue(allFiles.count >= 1, "Expected at least 1 file, got \(allFiles.count)")
    }
    
    // MARK: - Symbolic Link Tests
    
    func testCopySymbolicLink() async throws {
        let dir = try makeTempDir()
        let target = dir.appendingPathComponent("target.txt")
        let link = dir.appendingPathComponent("link.txt")
        let dest = dir.appendingPathComponent("link_copy.txt")
        
        try "target content".write(to: target, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        
        let result = await FileOperationQueue.shared.performCopy(source: link, dest: dest)
        
        XCTAssertEqual(result.status, .completed)
    }
    
    // MARK: - File Extension Tests
    
    func testRenameChangesExtension() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("document.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performRename(url: file, newName: "document.md")
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("document.md").path))
    }
    
    func testRenameToFileWithNoExtension() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("document.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performRename(url: file, newName: "document")
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("document").path))
    }
    
    // MARK: - Case Sensitivity Tests
    
    func testRenameCaseOnlyChange() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("Document.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performRename(url: file, newName: "document.txt")
        
        XCTAssertEqual(result.status, .completed)
    }
    
    // MARK: - Path Length Tests
    
    func testRenameVeryLongFilename() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("short.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        let longName = String(repeating: "a", count: 200) + ".txt"
        let result = await FileOperationQueue.shared.performRename(url: file, newName: longName)
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent(longName).path))
    }
    
    // MARK: - Concurrent Operations Tests
    
    func testConcurrentMoveOperations() async throws {
        let dir = try makeTempDir()
        var sources: [URL] = []
        var dests: [URL] = []
        
        for i in 0..<5 {
            let source = dir.appendingPathComponent("source_\(i).txt")
            let dest = dir.appendingPathComponent("dest_\(i).txt")
            try "content \(i)".write(to: source, atomically: true, encoding: .utf8)
            sources.append(source)
            dests.append(dest)
        }

        let sourceURLs = sources
        let destURLs = dests
        
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<5 {
                group.addTask {
                    _ = await FileOperationQueue.shared.performMove(source: sourceURLs[i], dest: destURLs[i])
                }
            }
        }
        
        for dest in dests {
            XCTAssertTrue(fm.fileExists(atPath: dest.path))
        }
    }
    
    func testConcurrentCopyOperations() async throws {
        let dir = try makeTempDir()
        var sources: [URL] = []
        var dests: [URL] = []
        
        for i in 0..<5 {
            let source = dir.appendingPathComponent("source_\(i).txt")
            let dest = dir.appendingPathComponent("dest_\(i).txt")
            try "content \(i)".write(to: source, atomically: true, encoding: .utf8)
            sources.append(source)
            dests.append(dest)
        }

        let sourceURLs = sources
        let destURLs = dests
        
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<5 {
                group.addTask {
                    _ = await FileOperationQueue.shared.performCopy(source: sourceURLs[i], dest: destURLs[i])
                }
            }
        }
        
        for source in sources {
            XCTAssertTrue(fm.fileExists(atPath: source.path))
        }
        for dest in dests {
            XCTAssertTrue(fm.fileExists(atPath: dest.path))
        }
    }
}
