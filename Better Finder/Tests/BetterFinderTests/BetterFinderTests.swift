import XCTest
import BetterFinderCore

final class BetterFinderTests: XCTestCase {
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xAB, count: bytes)
        try data.write(to: url, options: .atomic)
    }
    
    // MARK: - Icon Manager Tests
    
    func testIconManagerFiles() {
        let manager = IconManager.shared
        
        let swiftFile = URL(fileURLWithPath: "/tmp/test.swift")
        let icon = manager.icon(for: swiftFile, isDirectory: false)
        XCTAssertTrue(icon.isTemplate, "Icon should be a template (monochrome)")
        XCTAssertNotNil(icon.accessibilityDescription, "SF Symbols usually have descriptions or names")
        // We can't easily check the systemName string, but we can check if it returns valid image
        XCTAssertTrue(icon.isValid)
    }
    
    func testIconManagerDirectories() {
        let manager = IconManager.shared
        let folder = URL(fileURLWithPath: "/Users/me/Downloads")
        let icon = manager.icon(for: folder, isDirectory: true)
        
        XCTAssertTrue(icon.isTemplate)
        XCTAssertTrue(icon.isValid)
    }
    
    // MARK: - App State Tests
    
    func testPrivateModeToggle() {
        let state = AppState.shared
        let original = state.isPrivateMode
        
        state.togglePrivateMode()
        XCTAssertNotEqual(state.isPrivateMode, original, "Private mode should toggle")
        
        state.togglePrivateMode()
        XCTAssertEqual(state.isPrivateMode, original, "Private mode should toggle back")
    }
    
    // MARK: - Design System Tests
    
    func testDesignSystemTokens() {
        XCTAssertGreaterThan(DesignSystem.Layout.rowHeight, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarMinWidth, 0)
        XCTAssertNotNil(DesignSystem.Colors.background.nsColor)
        XCTAssertNotNil(DesignSystem.Colors.textPrimary.nsColor)
        XCTAssertNotNil(DesignSystem.Typography.bodyMedium.nsFont)
    }
    
    // MARK: - File Metadata Tests
    
    func testFileMetadataReadsValues() throws {
        let dir = try makeTempDir()
        let fileURL = dir.appendingPathComponent("sample.txt")
        try writeFile(fileURL, bytes: 128)
        
        let metadata = try FileMetadata(url: fileURL)
        XCTAssertEqual(metadata.name, "sample.txt")
        XCTAssertEqual(metadata.isDirectory, false)
        XCTAssertEqual(metadata.size, 128)
        XCTAssertFalse(metadata.humanSize.isEmpty)
        XCTAssertFalse(metadata.relativeDateString.isEmpty)
    }
    
    // MARK: - Async File Manager Tests
    
    func testContentsOfDirectoryShallowOnly() async throws {
        let dir = try makeTempDir()
        let childFile = dir.appendingPathComponent("a.txt")
        let subDir = dir.appendingPathComponent("Subfolder")
        let deepFile = subDir.appendingPathComponent("deep.txt")
        
        try writeFile(childFile, bytes: 10)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try writeFile(deepFile, bytes: 10)
        
        let stream = await AsyncFileManager.shared.contentsOfDirectory(at: dir, sort: .name, showHidden: true)
        
        var files: [FileMetadata] = []
        for try await batch in stream {
            files.append(contentsOf: batch)
        }
        
        let names = Set(files.map { $0.name })
        XCTAssertTrue(names.contains("a.txt"))
        XCTAssertTrue(names.contains("Subfolder"))
        XCTAssertFalse(names.contains("deep.txt"))
    }
}
