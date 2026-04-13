import XCTest
import Foundation
@testable import BetterFinderCore

final class FileConflictResolverTests: XCTestCase {
    
    override func setUpWithError() throws {
        try super.setUpWithError()
    }
    
    override func tearDownWithError() throws {
        try super.tearDownWithError()
    }
    
    func testReturnsReplaceForIdenticalFiles() async throws {
        let sourceDir = TestHelpers.makeTempDir(prefix: "testReturnsReplaceForIdenticalFiles")
        defer { TestHelpers.cleanupTempDir(sourceDir) }
        
        let sourceFile = sourceDir.appendingPathComponent("file.txt")
        let destFile = sourceDir.appendingPathComponent("dest.txt")
        TestHelpers.writeFile(at: sourceFile, bytes: 100)
        TestHelpers.writeFile(at: destFile, bytes: 100)
        
        let conflict = FileConflict(
            source: sourceFile,
            destination: destFile,
            sourceSize: 100,
            destSize: 100,
            sourceDate: Date(),
            destDate: Date()
        )
        
        let resolver = FileConflictResolver()
        let result = await resolver.resolve(conflict: conflict)
        
        XCTAssertEqual(result, .replace)
    }
    
    func testReturnsSkipForNonExistent() async throws {
        let sourceDir = TestHelpers.makeTempDir(prefix: "testReturnsSkipForNonExistent")
        defer { TestHelpers.cleanupTempDir(sourceDir) }
        
        let sourceFile = sourceDir.appendingPathComponent("source.txt")
        let destFile = sourceDir.appendingPathComponent("nonexistent.txt")
        TestHelpers.writeFile(at: sourceFile, bytes: 100)
        
        let conflict = FileConflict(
            source: sourceFile,
            destination: destFile,
            sourceSize: 100,
            destSize: 0,
            sourceDate: Date(),
            destDate: Date()
        )
        
        let resolver = FileConflictResolver()
        let result = await resolver.resolve(conflict: conflict)
        
        XCTAssertEqual(result, .skip)
    }
    
    func testReturnsKeepBothForNameCollision() async throws {
        let sourceDir = TestHelpers.makeTempDir(prefix: "testReturnsKeepBothForNameCollision")
        defer { TestHelpers.cleanupTempDir(sourceDir) }
        
        let sourceFile = sourceDir.appendingPathComponent("document.txt")
        TestHelpers.writeFile(at: sourceFile, bytes: 200)
        
        let conflict = FileConflict(
            source: sourceFile,
            destination: sourceFile,
            sourceSize: 200,
            destSize: 0,
            sourceDate: Date(),
            destDate: Date()
        )
        
        let resolver = FileConflictResolver()
        let result = await resolver.resolve(conflict: conflict)
        
        XCTAssertEqual(result, .rename)
    }
}