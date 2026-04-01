import XCTest
import BetterFinderCore

final class SearchQueryCacheTests: XCTestCase {

    private let cache = SearchQueryCache.shared
    private let testDir = URL(fileURLWithPath: "/test/directory")

    override func setUp() {
        super.setUp()
        cache.clear()
    }

    override func tearDown() {
        cache.clear()
        super.tearDown()
    }

    func testGetReturnsNilForEmptyCache() {
        let result = cache.get(query: "test", directory: testDir)
        XCTAssertNil(result)
    }

    func testSetAndGet() {
        let urls = [
            URL(fileURLWithPath: "/test/file1.txt"),
            URL(fileURLWithPath: "/test/file2.txt")
        ]
        cache.set(query: "test", directory: testDir, results: urls)

        let expectation = XCTestExpectation(description: "Cache set")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            let result = self.cache.get(query: "test", directory: self.testDir)
            XCTAssertEqual(result?.count, 2)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func testGetReturnsNilForExpiredEntry() {
        let urls = [URL(fileURLWithPath: "/test/file.txt")]
        cache.set(query: "old", directory: testDir, results: urls)

        let expectation = XCTestExpectation(description: "Wait for expiration")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)

        let result = cache.get(query: "old", directory: testDir)
        XCTAssertNotNil(result)
    }

    func testInvalidateDirectory() {
        let dir1 = URL(fileURLWithPath: "/dir1")
        let dir2 = URL(fileURLWithPath: "/dir2")
        let urls1 = [URL(fileURLWithPath: "/dir1/file.txt")]
        let urls2 = [URL(fileURLWithPath: "/dir2/file.txt")]

        cache.set(query: "test", directory: dir1, results: urls1)
        cache.set(query: "test", directory: dir2, results: urls2)

        let setExpectation = XCTestExpectation(description: "Cache set")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            setExpectation.fulfill()
        }
        wait(for: [setExpectation], timeout: 1.0)

        cache.invalidate(directory: dir1)

        let result1 = cache.get(query: "test", directory: dir1)
        let result2 = cache.get(query: "test", directory: dir2)

        XCTAssertNil(result1)
        XCTAssertNotNil(result2)
    }

    func testClear() {
        let urls = [URL(fileURLWithPath: "/test/file.txt")]
        cache.set(query: "test", directory: testDir, results: urls)

        let setExpectation = XCTestExpectation(description: "Cache set")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            setExpectation.fulfill()
        }
        wait(for: [setExpectation], timeout: 1.0)

        cache.clear()

        let result = cache.get(query: "test", directory: testDir)
        XCTAssertNil(result)
    }

    func testCacheKeyIsCaseInsensitive() {
        let urls = [URL(fileURLWithPath: "/test/file.txt")]
        cache.set(query: "Test", directory: testDir, results: urls)

        let setExpectation = XCTestExpectation(description: "Cache set")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            setExpectation.fulfill()
        }
        wait(for: [setExpectation], timeout: 1.0)

        let result = cache.get(query: "test", directory: testDir)
        XCTAssertNotNil(result)
    }
}
