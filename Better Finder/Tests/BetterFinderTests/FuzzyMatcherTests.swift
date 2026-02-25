import XCTest
@testable import BetterFinderCore

final class FuzzyMatcherTests: XCTestCase {
    
    func testExactMatch() {
        let result = FuzzyMatcher.match(query: "document", target: "document")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 9000) // Expect high score for exact match
        XCTAssertEqual(result.matchedRanges.count, 1)
    }
    
    func testPrefixMatch() {
        let result = FuzzyMatcher.match(query: "doc", target: "Documents")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 4000)
        XCTAssertLessThan(result.score, 9000)
    }
    
    func testSubstringMatch() {
        let result = FuzzyMatcher.match(query: "ment", target: "Documents")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 2000)
        XCTAssertLessThan(result.score, 5000)
    }
    
    func testFuzzyMatch() {
        // "dmn" -> "Documents"
        let result = FuzzyMatcher.match(query: "dmn", target: "Documents")
        XCTAssertTrue(result.isMatch)
        XCTAssertGreaterThan(result.score, 0)
    }
    
    func testNoMatch() {
        let result = FuzzyMatcher.match(query: "xyz", target: "Documents")
        XCTAssertFalse(result.isMatch)
        XCTAssertEqual(result.score, 0)
    }
    
    func testRanking() {
        let exact = FuzzyMatcher.match(query: "test", target: "test").score
        let prefix = FuzzyMatcher.match(query: "test", target: "testFile").score
        let substring = FuzzyMatcher.match(query: "test", target: "myTest").score
        let fuzzy = FuzzyMatcher.match(query: "tst", target: "test").score
        
        XCTAssertGreaterThan(exact, prefix, "Exact match should beat prefix match")
        XCTAssertGreaterThan(prefix, substring, "Prefix match should beat substring match")
        XCTAssertGreaterThan(substring, fuzzy, "Substring match should beat scattered fuzzy match")
    }
    
    func testEmptyQuery() {
        let result = FuzzyMatcher.match(query: "", target: "Anything")
        XCTAssertTrue(result.isMatch, "Empty query should match everything (or be handled by caller)")
        XCTAssertEqual(result.score, 1000)
    }
    
    func testSmartCase() {
        // "doc" should match "Documents" (case insensitive)
        let result = FuzzyMatcher.match(query: "doc", target: "Documents")
        XCTAssertTrue(result.isMatch)
    }
    
    func testCamelCaseBonus() {
        // "bf" matching "BetterFinder"
        let result = FuzzyMatcher.match(query: "bf", target: "BetterFinder")
        XCTAssertTrue(result.isMatch)
        
        // "bf" matching "buffer"
        let bufferResult = FuzzyMatcher.match(query: "bf", target: "buffer")
        
        XCTAssertGreaterThan(result.score, bufferResult.score, "CamelCase boundary matches should score higher")
    }
    
    func testFilterAndSort() {
        let items = ["buffer", "BetterFinder", "beef", "other"]
        let results = FuzzyMatcher.filter(items: items, query: "bf", keyPath: \.self)
        
        XCTAssertEqual(results.count, 3)
        // BetterFinder (CamelCase/Boundary) should beat buffer (consecutive) and beef (scattered)
        XCTAssertEqual(results.first?.item, "BetterFinder", "BetterFinder should score highest due to CamelCase/Boundary")
    }
}
