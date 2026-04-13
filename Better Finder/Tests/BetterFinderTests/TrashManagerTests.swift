import XCTest
import Foundation
import BetterFinderCore

final class TrashManagerTests: XCTestCase {
    override func tearDown() {
        TestHelpers.cleanupTempDirs(withPrefix: "TrashManagerTests")
        super.tearDown()
    }

    func testTrashFileMovesToTrash() async throws {
        let tempDir = TestHelpers.makeTempDir(prefix: "TrashManagerTests")
        defer { TestHelpers.cleanupTempDir(tempDir) }

        let fileURL = tempDir.appendingPathComponent("file.txt")
        TestHelpers.writeFile(at: fileURL, bytes: 100)

        let result = await TrashManager.shared.moveToTrash(fileURL)

        XCTAssertNotNil(result, "Trash operation should succeed")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: fileURL.path),
            "Original file should no longer exist"
        )
    }

    func testRestoreFromTrash() async throws {
        let tempDir = TestHelpers.makeTempDir(prefix: "TrashManagerTests")
        defer { TestHelpers.cleanupTempDir(tempDir) }

        let fileURL = tempDir.appendingPathComponent("restorable.txt")
        let originalContent = "test content for restore"
        try originalContent.write(to: fileURL, atomically: true, encoding: .utf8)

        let trashedURL = await TrashManager.shared.moveToTrash(fileURL)
        XCTAssertNotNil(trashedURL, "File should have been moved to trash")

        let restored = await TrashManager.shared.restoreFromTrash(trashedURL!)
        XCTAssertTrue(restored, "Restore should succeed")

        let restoredContent = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(restoredContent, originalContent, "Restored content should match original")
    }

    func testTrashEmptyFolder() async throws {
        let tempDir = TestHelpers.makeTempDir(prefix: "TrashManagerTests")
        defer { TestHelpers.cleanupTempDir(tempDir) }

        let folderURL = tempDir.appendingPathComponent("emptyFolder")
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let result = await TrashManager.shared.moveToTrash(folderURL)

        XCTAssertNotNil(result, "Empty folder trash operation should succeed")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: folderURL.path),
            "Original folder should no longer exist"
        )
    }

    func testTrashMultipleFiles() async throws {
        let tempDir = TestHelpers.makeTempDir(prefix: "TrashManagerTests")
        defer { TestHelpers.cleanupTempDir(tempDir) }

        let files = (0..<3).map { tempDir.appendingPathComponent("file\($0).txt") }
        for file in files {
            TestHelpers.writeFile(at: file, bytes: 50)
        }

        let result = await TrashManager.shared.moveToTrash(files)

        XCTAssertNotNil(result)
        XCTAssertEqual(result?.count, 3, "All 3 files should be trashed")
    }
}