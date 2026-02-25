import XCTest
import BetterFinderCore

/// Integration tests for end-to-end workflows
final class IntegrationTests: XCTestCase {
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("BetterFinderIntegration_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xEF, count: bytes)
        try data.write(to: url, options: .atomic)
    }
    
    override func tearDown() {
        super.tearDown()
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("BetterFinderIntegration_") {
                try? fm.removeItem(at: url)
            }
        }
    }
    
    // MARK: - File Operation Flow Tests
    
    func testTrashAndUndoFlow() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("integration_test.txt")
        try writeFile(file, bytes: 100)
        
        // Step 1: Verify file exists
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        
        // Step 2: Move to trash
        let trashedURL = await TrashManager.shared.moveToTrash(file)
        XCTAssertNotNil(trashedURL)
        
        // Step 3: Record operation for undo
        FileOperationHistory.shared.record(.trash(original: file, trashedURL: trashedURL!))
        
        // Step 4: Verify original is gone
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        
        // Step 5: Undo the trash operation
        XCTAssertTrue(FileOperationHistory.shared.canUndo)
        let undoSuccess = await FileOperationHistory.shared.undo()
        XCTAssertTrue(undoSuccess)
        
        // Step 6: Verify file is restored
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    
    func testCopyAndUndoFlow() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("source_copy.txt")
        let dest = dir.appendingPathComponent("dest_copy.txt")
        try writeFile(source, bytes: 256)
        
        // Step 1: Copy file
        try FileManager.default.copyItem(at: source, to: dest)
        FileOperationHistory.shared.record(.copy(source: source, destination: dest))
        
        // Step 2: Verify copy exists
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
        
        // Step 3: Undo should delete the copy
        let undoSuccess = await FileOperationHistory.shared.undo()
        XCTAssertTrue(undoSuccess)
        
        // Step 4: Verify copy is gone, source remains
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
    }
    
    func testRenameAndUndoFlow() async throws {
        let dir = try makeTempDir()
        let original = dir.appendingPathComponent("original_name.txt")
        let renamed = dir.appendingPathComponent("new_name.txt")
        try writeFile(original, bytes: 50)
        
        // Step 1: Rename
        try FileManager.default.moveItem(at: original, to: renamed)
        FileOperationHistory.shared.record(.rename(original: original, renamed: renamed))
        
        // Step 2: Verify rename
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        
        // Step 3: Undo
        let undoSuccess = await FileOperationHistory.shared.undo()
        XCTAssertTrue(undoSuccess)
        
        // Step 4: Verify original name restored
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
    }
    
    // MARK: - Search Integration Tests
    
    func testSearchAcrossNestedDirectories() async throws {
        let dir = try makeTempDir()
        
        // Create nested structure
        let sub1 = dir.appendingPathComponent("folder1")
        let sub2 = dir.appendingPathComponent("folder2")
        let deep = sub1.appendingPathComponent("deep")
        
        try FileManager.default.createDirectory(at: sub1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sub2, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        
        // Create files at various levels
        try writeFile(dir.appendingPathComponent("target_root.txt"), bytes: 10)
        try writeFile(sub1.appendingPathComponent("target_level1.txt"), bytes: 10)
        try writeFile(sub2.appendingPathComponent("other.txt"), bytes: 10)
        try writeFile(deep.appendingPathComponent("target_deep.txt"), bytes: 10)
        
        // Search for "target"
        let results = try await AsyncFileManager.shared.search(in: dir, query: "target")
        
        let names = Set(results.map { $0.name })
        
        XCTAssertTrue(names.contains("target_root.txt"))
        XCTAssertTrue(names.contains("target_level1.txt"))
        XCTAssertTrue(names.contains("target_deep.txt"))
        XCTAssertFalse(names.contains("other.txt"))
    }
    
    // MARK: - Progress Tracking Integration Tests
    
    func testProgressTrackingMultipleFiles() {
        let items = (0..<5).map {
            FileOperationProgress.Item(
                source: URL(fileURLWithPath: "/tmp/file\($0).txt"),
                destination: URL(fileURLWithPath: "/tmp/dest/file\($0).txt"),
                totalBytes: Int64(($0 + 1) * 100)
            )
        }
        
        let progress = FileOperationProgress(operationType: .copy, items: items)
        
        // Total should be 100 + 200 + 300 + 400 + 500 = 1500
        XCTAssertEqual(progress.totalBytes, 1500)
        XCTAssertEqual(progress.overallProgress, 0)
        
        // Simulate copying first file
        progress.updateProgress(itemIndex: 0, bytesCompleted: 50)
        XCTAssertEqual(progress.overallProgress, 50.0 / 1500.0, accuracy: 0.01)
        
        progress.updateProgress(itemIndex: 0, bytesCompleted: 100)
        progress.markItemComplete(at: 0)
        
        XCTAssertEqual(progress.currentIndex, 1)
        XCTAssertFalse(progress.isComplete)
        
        // Complete all remaining
        for i in 1..<5 {
            progress.updateProgress(itemIndex: i, bytesCompleted: Int64((i + 1) * 100))
            progress.markItemComplete(at: i)
        }
        
        XCTAssertTrue(progress.isComplete)
        XCTAssertEqual(progress.overallProgress, 1.0, accuracy: 0.01)
    }
    
    // MARK: - AppState Integration Tests
    
    func testAppStatePrivateMode() {
        let state = AppState.shared
        
        // Store original state
        let originalPrivateMode = state.isPrivateMode
        
        // Toggle and verify
        state.togglePrivateMode()
        XCTAssertNotEqual(state.isPrivateMode, originalPrivateMode)
        
        // Toggle back
        state.togglePrivateMode()
        XCTAssertEqual(state.isPrivateMode, originalPrivateMode)
    }
    
    // MARK: - FileMetadata Batch Processing Tests
    
    func testBatchFileMetadataCreation() async throws {
        let dir = try makeTempDir()
        
        // Create 20 files
        for i in 0..<20 {
            try writeFile(dir.appendingPathComponent("batch_\(i).txt"), bytes: i * 10 + 10)
        }
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: false)
        
        var allMetadata: [FileMetadata] = []
        for try await batch in stream {
            allMetadata.append(contentsOf: batch)
        }
        
        XCTAssertEqual(allMetadata.count, 20)
        
        // Verify all have valid properties
        for metadata in allMetadata {
            XCTAssertFalse(metadata.name.isEmpty)
            XCTAssertGreaterThan(metadata.size, 0)
            XCTAssertFalse(metadata.humanSize.isEmpty)
        }
    }
}
