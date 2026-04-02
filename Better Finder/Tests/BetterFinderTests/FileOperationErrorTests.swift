import XCTest
import BetterFinderCore

final class FileOperationErrorTests: XCTestCase {
    
    private let fm = FileManager.default
    
    private func makeTempDir() throws -> URL {
        TestHelpers.makeTempDir(prefix: "FileOpErrorTests")
    }
    
    override func tearDown() {
        TestHelpers.cleanupTempDirs(withPrefix: "FileOpErrorTests")
        super.tearDown()
    }
    
    // MARK: - File Not Found Tests
    
    func testMoveFileNotFound() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("nonexistent.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        let result = await FileOperationQueue.shared.performMove(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .failed)
        XCTAssertNotNil(result.error)
        XCTAssertTrue(result.error?.underlyingError is CocoaError)
    }
    
    func testCopyFileNotFound() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("nonexistent.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        let result = await FileOperationQueue.shared.performCopy(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .failed)
        XCTAssertNotNil(result.error)
    }
    
    func testRenameFileNotFound() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("nonexistent.txt")
        
        let result = await FileOperationQueue.shared.performRename(url: file, newName: "new_name.txt")
        
        XCTAssertEqual(result.status, .failed)
        XCTAssertNotNil(result.error)
    }
    
    func testTrashFileNotFound() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("nonexistent.txt")
        
        let result = await FileOperationQueue.shared.performTrash(url: file)
        
        XCTAssertEqual(result.status, .failed)
        XCTAssertNotNil(result.error)
    }
    
    // MARK: - Permission Denied Tests
    
    func testMovePermissionDenied() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("readonly.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        try "content".write(to: source, atomically: true, encoding: .utf8)
        
        let readonlyDir = dir.appendingPathComponent("subdir_no_access")
        try fm.createDirectory(at: readonlyDir, withIntermediateDirectories: true)
        
        let protectedSource = readonlyDir.appendingPathComponent("protected.txt")
        try fm.createDirectory(at: readonlyDir, withIntermediateDirectories: true)
        try "protected".write(to: protectedSource, atomically: true, encoding: .utf8)
        
        let noAccessDest = URL(fileURLWithPath: "/private/no_access_dest.txt")
        
        let result = await FileOperationQueue.shared.performMove(source: source, dest: noAccessDest)
        
        XCTAssertEqual(result.status, .failed)
    }
    
    // MARK: - Destination Exists Tests
    
    func testMoveToExistingDestinationFails() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source.txt")
        let dest = dir.appendingPathComponent("existing.txt")
        
        try "source content".write(to: source, atomically: true, encoding: .utf8)
        try "dest content".write(to: dest, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performMove(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .failed)
        XCTAssertNotNil(result.error)
    }
    
    func testCopyToExistingDestinationFails() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source.txt")
        let dest = dir.appendingPathComponent("existing.txt")
        
        try "source content".write(to: source, atomically: true, encoding: .utf8)
        try "dest content".write(to: dest, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performCopy(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .failed)
        XCTAssertNotNil(result.error)
    }
    
    // MARK: - Invalid Name Tests
    
    func testRenameToInvalidName() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("valid.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performRename(url: file, newName: "/invalid/path.txt")
        
        XCTAssertEqual(result.status, .failed)
    }
    
    func testRenameToEmptyName() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("valid.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performRename(url: file, newName: "")
        
        XCTAssertEqual(result.status, .failed)
    }
    
    // MARK: - Success Cases
    
    func testMoveSucceeds() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        try "content".write(to: source, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performMove(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: dest.path))
        XCTAssertFalse(fm.fileExists(atPath: source.path))
    }
    
    func testCopySucceeds() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source.txt")
        let dest = dir.appendingPathComponent("dest.txt")
        
        try "content".write(to: source, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performCopy(source: source, dest: dest)
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: source.path))
        XCTAssertTrue(fm.fileExists(atPath: dest.path))
    }
    
    func testRenameSucceeds() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("old_name.txt")
        try "content".write(to: file, atomically: true, encoding: .utf8)
        
        let result = await FileOperationQueue.shared.performRename(url: file, newName: "new_name.txt")
        
        XCTAssertEqual(result.status, .completed)
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("new_name.txt").path))
    }
}
