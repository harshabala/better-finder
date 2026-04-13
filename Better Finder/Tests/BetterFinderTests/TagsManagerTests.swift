import XCTest
import BetterFinderCore

final class TagsManagerTests: XCTestCase {
    
    private var tempDir: URL!
    
    override func setUp() {
        super.setUp()
        tempDir = TestHelpers.makeTempDir(prefix: "TagsManagerTests")
    }
    
    override func tearDown() {
        super.tearDown()
        if tempDir != nil {
            TestHelpers.cleanupTempDir(tempDir)
        }
    }
    
    func testReadingTagsFromFile() throws {
        let file = tempDir.appendingPathComponent("test.txt")
        TestHelpers.writeFile(at: file, bytes: 100)
        
        let manager = TagsManager.shared
        let tag1 = TagsManager.Tag(name: "Project", colorIndex: 4)
        let tag2 = TagsManager.Tag(name: "Important", colorIndex: 6)
        
        manager.setTags([tag1, tag2], for: file)
        
        let retrievedTags = manager.tags(for: file)
        
        XCTAssertEqual(retrievedTags.count, 2, "Should have 2 tags")
        XCTAssertTrue(retrievedTags.contains(tag1), "Should contain Project tag")
        XCTAssertTrue(retrievedTags.contains(tag2), "Should contain Important tag")
    }
    
    func testAddingTagToFile() throws {
        let file = tempDir.appendingPathComponent("add_test.txt")
        TestHelpers.writeFile(at: file, bytes: 50)
        
        let manager = TagsManager.shared
        let newTag = TagsManager.Tag(name: "Work", colorIndex: 2)
        
        manager.addTag(newTag, to: file)
        
        let tags = manager.tags(for: file)
        
        XCTAssertEqual(tags.count, 1, "Should have 1 tag after adding")
        XCTAssertEqual(tags[0].name, "Work", "Tag name should match")
        XCTAssertEqual(tags[0].colorIndex, 2, "Tag color should match")
    }
    
    func testRemovingTagFromFile() throws {
        let file = tempDir.appendingPathComponent("remove_test.txt")
        TestHelpers.writeFile(at: file, bytes: 50)
        
        let manager = TagsManager.shared
        let tag = TagsManager.Tag(name: "ToRemove", colorIndex: 5)
        
        manager.addTag(tag, to: file)
        XCTAssertEqual(manager.tags(for: file).count, 1, "Tag should be added")
        
        manager.removeTag(tag, from: file)
        
        let tags = manager.tags(for: file)
        XCTAssertTrue(tags.isEmpty, "Tag should be removed")
    }
    
    func testTagsPersistAfterWrite() throws {
        let file = tempDir.appendingPathComponent("persist_test.txt")
        TestHelpers.writeFile(at: file, bytes: 75)
        
        let manager = TagsManager.shared
        let tags = [
            TagsManager.Tag(name: "Personal", colorIndex: 1),
            TagsManager.Tag(name: "Urgent", colorIndex: 6)
        ]
        
        manager.setTags(tags, for: file)
        
        let firstRead = manager.tags(for: file)
        XCTAssertEqual(firstRead.count, 2, "Should read 2 tags initially")
        
        let secondRead = manager.tags(for: file)
        
        XCTAssertEqual(secondRead.count, 2, "Tags should persist after re-read")
        XCTAssertEqual(firstRead, secondRead, "Tags should be identical on re-read")
    }
    
    func testNoTagsReturnsEmptyArray() throws {
        let file = tempDir.appendingPathComponent("no_tags.txt")
        TestHelpers.writeFile(at: file, bytes: 25)
        
        let manager = TagsManager.shared
        let tags = manager.tags(for: file)
        
        XCTAssertTrue(tags.isEmpty, "Should return empty array for file with no tags")
    }
    
    func testDuplicateTagsNotAdded() throws {
        let file = tempDir.appendingPathComponent("duplicate_test.txt")
        TestHelpers.writeFile(at: file, bytes: 50)
        
        let manager = TagsManager.shared
        let tag = TagsManager.Tag(name: "Duplicate", colorIndex: 3)
        
        manager.addTag(tag, to: file)
        manager.addTag(tag, to: file)
        
        let tags = manager.tags(for: file)
        XCTAssertEqual(tags.count, 1, "Duplicate tag should not be added twice")
    }
    
    func testClearTagsRemovesAll() throws {
        let file = tempDir.appendingPathComponent("clear_test.txt")
        TestHelpers.writeFile(at: file, bytes: 50)
        
        let manager = TagsManager.shared
        let tags = [
            TagsManager.Tag(name: "Tag1", colorIndex: 1),
            TagsManager.Tag(name: "Tag2", colorIndex: 2),
            TagsManager.Tag(name: "Tag3", colorIndex: 3)
        ]
        
        manager.setTags(tags, for: file)
        XCTAssertEqual(manager.tags(for: file).count, 3, "Should have 3 tags")
        
        manager.clearTags(for: file)
        
        let remainingTags = manager.tags(for: file)
        XCTAssertTrue(remainingTags.isEmpty, "All tags should be cleared")
    }
}