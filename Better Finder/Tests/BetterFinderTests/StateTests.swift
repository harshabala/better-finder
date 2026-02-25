import XCTest
@testable import BetterFinderCore

final class StateTests: XCTestCase {
    
    // MARK: - RecentLocationsManager Tests
    
    func testRecentLocationsRecording() {
        let manager = RecentLocationsManager.shared
        manager.clearRecents()
        
        let url1 = URL(fileURLWithPath: "/tmp/folder1", isDirectory: true)
        let url2 = URL(fileURLWithPath: "/tmp/folder2", isDirectory: true)
        
        // 1. Record first visit
        manager.recordVisit(to: url1)
        XCTAssertEqual(manager.recentLocations.count, 1)
        XCTAssertEqual(manager.recentLocations.first?.path, url1.path)
        
        // 2. Record second visit (should be prepended)
        manager.recordVisit(to: url2)
        XCTAssertEqual(manager.recentLocations.count, 2)
        XCTAssertEqual(manager.recentLocations.first?.path, url2.path)
        XCTAssertEqual(manager.recentLocations.last?.path, url1.path)
        
        // 3. Re-visit first (should move to front)
        manager.recordVisit(to: url1)
        XCTAssertEqual(manager.recentLocations.count, 2)
        XCTAssertEqual(manager.recentLocations.first?.path, url1.path)
        XCTAssertEqual(manager.recentLocations.last?.path, url2.path)
    }
    
    func testRecentLocationsCapacity() {
        let manager = RecentLocationsManager.shared
        manager.clearRecents()
        
        // Fill capacity (suppose max is 10)
        for i in 0..<15 {
            let url = URL(fileURLWithPath: "/tmp/folder_\(i)", isDirectory: true)
            manager.recordVisit(to: url)
        }
        
        XCTAssertLessThanOrEqual(manager.recentLocations.count, 10, "Should not exceed max capacity")
        XCTAssertEqual(manager.recentLocations.first?.path, "/tmp/folder_14")
    }
    
    // MARK: - TagsManager Tests
    
    func testTagsManager() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test_tags.txt")
        try "test".write(to: fileURL, atomically: true, encoding: .utf8)
        
        let manager = TagsManager.shared
        
        // 1. Initial state (empty)
        XCTAssertTrue(manager.tags(for: fileURL).isEmpty)
        
        // 2. Add tag
        let tag1 = TagsManager.Tag(name: "Project", colorIndex: 4) // Blue
        manager.addTag(tag1, to: fileURL)
        
        let tagsAfterAdd = manager.tags(for: fileURL)
        XCTAssertEqual(tagsAfterAdd.count, 1)
        XCTAssertEqual(tagsAfterAdd.first?.name, "Project")
        XCTAssertEqual(tagsAfterAdd.first?.color, .blue)
        
        // 3. Add another tag
        let tag2 = TagsManager.Tag(name: "Important", colorIndex: 6) // Red
        manager.addTag(tag2, to: fileURL)
        
        let tagsAfterSecond = manager.tags(for: fileURL)
        XCTAssertEqual(tagsAfterSecond.count, 2)
        XCTAssertTrue(tagsAfterSecond.contains { $0.name == "Important" })
        
        // 4. Remove tag
        manager.removeTag(tag1, from: fileURL)
        let tagsAfterRemove = manager.tags(for: fileURL)
        XCTAssertEqual(tagsAfterRemove.count, 1)
        XCTAssertEqual(tagsAfterRemove.first?.name, "Important")
        
        // 5. Clear tags
        manager.clearTags(for: fileURL)
        XCTAssertTrue(manager.tags(for: fileURL).isEmpty)
    }
}
