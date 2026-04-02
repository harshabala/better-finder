import XCTest
import BetterFinderCore

final class FileOperationQueueTests: XCTestCase {

    private let queue = FileOperationQueue.shared
    private let fm = FileManager.default

    private func makeTempDir() throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("FileOpTest_\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        let data = Data(repeating: 0xAB, count: bytes)
        try data.write(to: url, options: .atomic)
    }

    override func setUp() {
        super.setUp()
        queue.clearItems()
    }

    override func tearDown() {
        queue.clearItems()
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix("FileOpTest_") {
                try? fm.removeItem(at: url)
            }
        }
        super.tearDown()
    }

    func testEnqueueSingleOperation() {
        let id = queue.enqueueSingle(.trash(url: URL(fileURLWithPath: "/tmp/test.txt")))
        XCTAssertNotEqual(id, UUID())
        XCTAssertEqual(queue.items.count, 1)
    }

    func testEnqueueMultipleOperations() {
        let operations: [BatchOperationType] = [
            .trash(url: URL(fileURLWithPath: "/tmp/test1.txt")),
            .trash(url: URL(fileURLWithPath: "/tmp/test2.txt"))
        ]
        let ids = queue.enqueue(operations)
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(queue.items.count, 2)
    }

    func testCancelOperation() {
        let id = queue.enqueueSingle(.trash(url: URL(fileURLWithPath: "/tmp/test.txt")))

        queue.cancel(id: id)
        XCTAssertEqual(queue.items.first?.status, .cancelled)
    }

    func testCancelAll() {
        let operations: [BatchOperationType] = [
            .trash(url: URL(fileURLWithPath: "/tmp/test1.txt")),
            .trash(url: URL(fileURLWithPath: "/tmp/test2.txt"))
        ]
        _ = queue.enqueue(operations)

        queue.cancelAll()

        XCTAssertTrue(queue.items.allSatisfy { $0.status == .cancelled })
    }

    func testExecuteParallelOperations() async throws {
        let dir = try makeTempDir()
        let trash1 = dir.appendingPathComponent("parallel1.txt")
        let trash2 = dir.appendingPathComponent("parallel2.txt")
        let trash3 = dir.appendingPathComponent("parallel3.txt")
        try writeFile(trash1, bytes: 100)
        try writeFile(trash2, bytes: 100)
        try writeFile(trash3, bytes: 100)

        let operations: [BatchOperationType] = [.trash(url: trash1), .trash(url: trash2), .trash(url: trash3)]
        let result = await queue.execute(operations: operations, parallel: true)

        XCTAssertEqual(result.successCount, 3)
        XCTAssertEqual(result.failureCount, 0)
    }

    func testExecuteSequentialOperations() async throws {
        let dir = try makeTempDir()
        let trash1 = dir.appendingPathComponent("seq1.txt")
        let trash2 = dir.appendingPathComponent("seq2.txt")
        try writeFile(trash1, bytes: 100)
        try writeFile(trash2, bytes: 100)

        let operations: [BatchOperationType] = [.trash(url: trash1), .trash(url: trash2)]
        let result = await queue.execute(operations: operations, parallel: false)

        XCTAssertEqual(result.successCount, 2)
    }

    func testExecuteReturnsValidResult() async throws {
        let dir = try makeTempDir()
        let trash = dir.appendingPathComponent("result_trash.txt")
        try writeFile(trash, bytes: 100)

        let operations: [BatchOperationType] = [.trash(url: trash)]
        let result = await queue.execute(operations: operations, parallel: true)

        XCTAssertGreaterThanOrEqual(result.duration, 0)
    }

    func testPerformMoveOperation() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("move_source.txt")
        let dest = dir.appendingPathComponent("move_dest.txt")
        try writeFile(source, bytes: 100)

        let result = await queue.performMove(source: source, dest: dest)

        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: dest.path))
        XCTAssertFalse(fm.fileExists(atPath: source.path))
    }

    func testPerformCopyOperation() async throws {
        let dir = try makeTempDir()
        let source = dir.appendingPathComponent("copy_source.txt")
        let dest = dir.appendingPathComponent("copy_dest.txt")
        try writeFile(source, bytes: 100)

        let result = await queue.performCopy(source: source, dest: dest)

        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: source.path))
        XCTAssertTrue(fm.fileExists(atPath: dest.path))
    }

    func testPerformRenameOperation() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("rename_old.txt")
        try writeFile(file, bytes: 100)

        let result = await queue.performRename(url: file, newName: "rename_new.txt")

        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("rename_new.txt").path))
    }
}
