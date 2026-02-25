import XCTest
import AppKit
@testable import BetterFinderCore

/// Tests for view-related functionality
final class ViewTests: XCTestCase {
    
    // MARK: - FileMetadata Tests
    
    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("BetterFinderViewTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xCD, count: bytes)
        try data.write(to: url, options: .atomic)
    }

    private func currentCollectionItemSize(
        in view: ModernFileListView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> NSSize {
        guard let scrollView = view.subviews.compactMap({ $0 as? NSScrollView }).first,
              let collectionView = scrollView.documentView as? NSCollectionView,
              let layout = collectionView.collectionViewLayout as? NSCollectionViewFlowLayout else {
            XCTFail("Unable to inspect ModernFileListView collection layout", file: file, line: line)
            return .zero
        }
        return layout.itemSize
    }
    
    override func tearDown() {
        super.tearDown()
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("BetterFinderViewTests_") {
                try? fm.removeItem(at: url)
            }
        }
    }
    
    func testFileMetadataDirectory() throws {
        let dir = try makeTempDir()
        let subDir = dir.appendingPathComponent("TestFolder")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        
        let metadata = try FileMetadata(url: subDir)
        
        XCTAssertEqual(metadata.name, "TestFolder")
        XCTAssertTrue(metadata.isDirectory)
    }
    
    func testFileMetadataFileExtension() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("document.pdf")
        try writeFile(file, bytes: 1024)
        
        let metadata = try FileMetadata(url: file)
        
        // Verify it's a PDF file
        XCTAssertTrue(metadata.name.hasSuffix(".pdf"))
        XCTAssertFalse(metadata.isDirectory)
    }
    
    func testFileMetadataHiddenFile() throws {
        let dir = try makeTempDir()
        let hiddenFile = dir.appendingPathComponent(".hidden")
        try writeFile(hiddenFile, bytes: 10)
        
        let metadata = try FileMetadata(url: hiddenFile)
        
        XCTAssertEqual(metadata.name, ".hidden")
        XCTAssertTrue(metadata.isHidden)
    }
    
    func testFileMetadataHumanSize() throws {
        let dir = try makeTempDir()
        
        let smallFile = dir.appendingPathComponent("small.txt")
        try writeFile(smallFile, bytes: 512)
        let smallMeta = try FileMetadata(url: smallFile)
        XCTAssertFalse(smallMeta.humanSize.isEmpty)
        XCTAssertTrue(smallMeta.humanSize.contains("bytes") || smallMeta.humanSize.contains("KB"))
        
        let largeFile = dir.appendingPathComponent("large.bin")
        try writeFile(largeFile, bytes: 1024 * 1024)
        let largeMeta = try FileMetadata(url: largeFile)
        XCTAssertTrue(largeMeta.humanSize.contains("MB") || largeMeta.humanSize.contains("KB"))
    }
    
    func testFileMetadataDateStrings() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("dated.txt")
        try writeFile(file, bytes: 100)
        
        let metadata = try FileMetadata(url: file)
        
        XCTAssertFalse(metadata.relativeDateString.isEmpty)
    }
    
    // MARK: - DesignSystem Tests
    
    func testDesignSystemColors() {
        // Ensure all colors can be created without crashing
        _ = DesignSystem.Colors.background.nsColor
        _ = DesignSystem.Colors.surfaceBase.nsColor
        _ = DesignSystem.Colors.surfaceHover.nsColor
        _ = DesignSystem.Colors.textPrimary.nsColor
        _ = DesignSystem.Colors.textSecondary.nsColor
        _ = DesignSystem.Colors.textTertiary.nsColor
        _ = DesignSystem.Colors.primary.nsColor
        _ = DesignSystem.Colors.selection.nsColor
        _ = DesignSystem.Colors.separator.nsColor
        
        XCTAssertTrue(true, "All colors created successfully")
    }
    
    func testDesignSystemTypography() {
        let fonts = [
            DesignSystem.Typography.bodyMedium.nsFont,
            DesignSystem.Typography.bodySmall.nsFont,
            DesignSystem.Typography.labelSmall.nsFont,
            DesignSystem.Typography.captionMedium.nsFont
        ]
        
        for font in fonts {
            XCTAssertGreaterThan(font.pointSize, 0)
        }
    }
    
    func testDesignSystemLayout() {
        XCTAssertGreaterThan(DesignSystem.Layout.rowHeight, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarMinWidth, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarMaxWidth, DesignSystem.Layout.sidebarMinWidth)
        XCTAssertGreaterThan(DesignSystem.Layout.sidebarRowHeight, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.iconSizeSmall, 0)
        XCTAssertGreaterThan(DesignSystem.Layout.iconSizeMedium, DesignSystem.Layout.iconSizeSmall)
    }
    
    func testDesignSystemSpacing() {
        XCTAssertGreaterThan(DesignSystem.Spacing.xxs, 0)
        XCTAssertGreaterThan(DesignSystem.Spacing.xs, DesignSystem.Spacing.xxs)
        XCTAssertGreaterThan(DesignSystem.Spacing.sm, DesignSystem.Spacing.xs)
        XCTAssertGreaterThan(DesignSystem.Spacing.md, DesignSystem.Spacing.sm)
        XCTAssertGreaterThan(DesignSystem.Spacing.lg, DesignSystem.Spacing.md)
        XCTAssertGreaterThan(DesignSystem.Spacing.xl, DesignSystem.Spacing.lg)
    }
    
    func testDesignSystemAnimation() {
        XCTAssertGreaterThan(DesignSystem.Animation.fast, 0)
        XCTAssertGreaterThan(DesignSystem.Animation.medium, DesignSystem.Animation.fast)
        XCTAssertGreaterThan(DesignSystem.Animation.slow, DesignSystem.Animation.medium)
    }
    
    func testDesignSystemRadius() {
        XCTAssertGreaterThanOrEqual(DesignSystem.Radius.sm, 0)
        XCTAssertGreaterThanOrEqual(DesignSystem.Radius.md, DesignSystem.Radius.sm)
        XCTAssertGreaterThanOrEqual(DesignSystem.Radius.lg, DesignSystem.Radius.md)
    }

    func testModernFileListViewGridLayoutClampsInvalidDimensions() {
        let originalGridIconSize = SettingsManager.shared.gridIconSize
        defer { SettingsManager.shared.gridIconSize = originalGridIconSize }

        let view = ModernFileListView(frame: NSRect(x: 0, y: 0, width: 0, height: 300))
        view.setDisplayMode(.grid)

        // Regression: invalid sizes from slider/settings must not propagate to flow layout.
        SettingsManager.shared.gridIconSize = -500
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()

        let negativeSize = currentCollectionItemSize(in: view)
        XCTAssertTrue(negativeSize.width.isFinite)
        XCTAssertTrue(negativeSize.height.isFinite)
        XCTAssertGreaterThan(negativeSize.width, 0)
        XCTAssertGreaterThan(negativeSize.height, 0)

        SettingsManager.shared.gridIconSize = .greatestFiniteMagnitude
        view.frame = NSRect(x: 0, y: 0, width: 1, height: 300)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()

        let hugeSize = currentCollectionItemSize(in: view)
        XCTAssertTrue(hugeSize.width.isFinite)
        XCTAssertTrue(hugeSize.height.isFinite)
        XCTAssertGreaterThan(hugeSize.width, 0)
        XCTAssertGreaterThan(hugeSize.height, 0)
    }
}
