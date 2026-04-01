import XCTest
import BetterFinderCore

final class OrganizationSuggestionTests: XCTestCase {

    func testSuggestionCreation() {
        let source = URL(fileURLWithPath: "/tmp/test.txt")
        let destination = URL(fileURLWithPath: "/tmp/Organized/test.txt")

        let suggestion = OrganizationSuggestion(
            sourceURL: source,
            suggestedDestination: destination,
            reason: "Similar file type",
            confidence: 0.85,
            category: .byType
        )

        XCTAssertEqual(suggestion.sourceURL, source)
        XCTAssertEqual(suggestion.suggestedDestination, destination)
        XCTAssertEqual(suggestion.reason, "Similar file type")
        XCTAssertEqual(suggestion.confidence, 0.85)
        XCTAssertEqual(suggestion.category, .byType)
        XCTAssertNotEqual(suggestion.id, UUID())
    }

    func testSuggestionCategories() {
        let categories: [OrganizationSuggestion.Category] = [
            .byType, .byDate, .byProject, .duplicate, .cleanup
        ]

        for category in categories {
            let source = URL(fileURLWithPath: "/tmp/test.txt")
            let suggestion = OrganizationSuggestion(
                sourceURL: source,
                suggestedDestination: source,
                reason: "Test",
                confidence: 0.5,
                category: category
            )
            XCTAssertEqual(suggestion.category, category)
        }
    }

    func testConfidenceRange() {
        let source = URL(fileURLWithPath: "/tmp/test.txt")
        let destination = URL(fileURLWithPath: "/tmp/Dest/")

        let lowConfidence = OrganizationSuggestion(
            sourceURL: source,
            suggestedDestination: destination,
            reason: "Low confidence",
            confidence: 0.1,
            category: .cleanup
        )
        XCTAssertEqual(lowConfidence.confidence, 0.1)

        let highConfidence = OrganizationSuggestion(
            sourceURL: source,
            suggestedDestination: destination,
            reason: "High confidence",
            confidence: 0.99,
            category: .byType
        )
        XCTAssertEqual(highConfidence.confidence, 0.99)
    }
}

final class SuggestionHistoryTests: XCTestCase {

    private var history: SuggestionHistory!
    private var testSuggestion: OrganizationSuggestion!

    override func setUp() {
        super.setUp()
        history = SuggestionHistory()
        testSuggestion = OrganizationSuggestion(
            sourceURL: URL(fileURLWithPath: "/tmp/test.txt"),
            suggestedDestination: URL(fileURLWithPath: "/tmp/Dest/"),
            reason: "Test reason",
            confidence: 0.85,
            category: .byType
        )
    }

    func testAcceptSuggestion() {
        history.accept(testSuggestion)
        let recent = history.recentAccepted(limit: 10)
        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent.first?.id, testSuggestion.id)
    }

    func testIgnoreSuggestion() {
        history.ignore(testSuggestion)
        let recent = history.recentIgnored(limit: 10)
        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent.first?.id, testSuggestion.id)
    }

    func testRecentAcceptedLimit() {
        for i in 0..<5 {
            let suggestion = OrganizationSuggestion(
                sourceURL: URL(fileURLWithPath: "/tmp/test\(i).txt"),
                suggestedDestination: URL(fileURLWithPath: "/tmp/Dest/"),
                reason: "Test",
                confidence: 0.5,
                category: .byType
            )
            history.accept(suggestion)
        }

        let recent = history.recentAccepted(limit: 3)
        XCTAssertEqual(recent.count, 3)
    }

    func testClearHistory() {
        history.accept(testSuggestion)
        history.ignore(testSuggestion)
        history.clear()

        XCTAssertEqual(history.recentAccepted().count, 0)
        XCTAssertEqual(history.recentIgnored().count, 0)
    }
}

final class AIModelManagerTests: XCTestCase {

    func testModelManagerSingleton() {
        let manager1 = AIModelManager.shared
        let manager2 = AIModelManager.shared
        XCTAssertTrue(manager1 === manager2)
    }

    func testModelConfigurationCreation() {
        let config = ModelConfiguration()
        XCTAssertEqual(config.preference, .hybrid)
        XCTAssertTrue(config.preferCloudForQuality)
    }

    func testModelConfigurationPreference() {
        let config = ModelConfiguration()
        config.preference = .localOnly
        XCTAssertEqual(config.preference, .localOnly)

        config.preference = .cloudOnly
        XCTAssertEqual(config.preference, .cloudOnly)

        config.preference = .hybrid
        XCTAssertEqual(config.preference, .hybrid)
    }
}

final class OrganizationSuggestionEngineTests: XCTestCase {

    private var engine: OrganizationSuggestionEngine!
    private var testDirectory: URL!
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        let manager = AIModelManager.shared
        engine = OrganizationSuggestionEngine(router: manager.router)

        let tempDir = fm.temporaryDirectory
        testDirectory = tempDir.appendingPathComponent("EngineTest_\(UUID().uuidString)")
        try? fm.createDirectory(at: testDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(at: testDirectory)
        super.tearDown()
    }

    func testGenerateSuggestionsForDirectory() async throws {
        let file1 = testDirectory.appendingPathComponent("test1.txt")
        let file2 = testDirectory.appendingPathComponent("test2.txt")
        let file3 = testDirectory.appendingPathComponent("test3.txt")

        fm.createFile(atPath: file1.path, contents: Data())
        fm.createFile(atPath: file2.path, contents: Data())
        fm.createFile(atPath: file3.path, contents: Data())

        let suggestions = try await engine.generateSuggestions(for: testDirectory)

        XCTAssertFalse(suggestions.isEmpty)
    }

    func testSuggestionHasValidSourceAndDestination() async throws {
        let file1 = testDirectory.appendingPathComponent("doc1.pdf")
        let file2 = testDirectory.appendingPathComponent("doc2.pdf")

        fm.createFile(atPath: file1.path, contents: Data())
        fm.createFile(atPath: file2.path, contents: Data())

        let suggestions = try await engine.generateSuggestions(for: testDirectory)

        for suggestion in suggestions {
            XCTAssertTrue(suggestion.sourceURL.path.contains("doc"))
            XCTAssertTrue(suggestion.suggestedDestination.path.contains("PDF"))
            XCTAssertGreaterThan(suggestion.confidence, 0)
            XCTAssertLessThanOrEqual(suggestion.confidence, 1)
        }
    }
}

final class RequestRouterTests: XCTestCase {

    func testRouterCreation() {
        let config = ModelConfiguration()
        let local = LocalModelRunner()
        let cloud = CloudModelClient(config: config)
        let router = RequestRouter(local: local, cloud: cloud, config: config)
        XCTAssertNotNil(router)
    }
}