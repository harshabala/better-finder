import XCTest
@testable import BetterFinderCore

final class GlobalSearchBenchmarkTests: XCTestCase {
    
    private var testDatasetURL: URL?
    private let datasetSize = 1000 // files for quick benchmark
    
    override func setUp() {
        super.setUp()
        // Reset the index before each test
        MetadataIndex.shared.reset()
    }
    
    override func tearDown() {
        // Cleanup test dataset
        if let url = testDatasetURL {
            try? FileManager.default.removeItem(at: url)
        }
        MetadataIndex.shared.reset()
        super.tearDown()
    }
    
    func testFTSearchLatency() {
        // Create test dataset
        let dataset = createTestDataset(size: datasetSize)
        testDatasetURL = dataset
        
        // Index the dataset
        let indexStart = Date()
        indexDataset(at: dataset)
        let indexDuration = Date().timeIntervalSince(indexStart)
        print("Indexing \(datasetSize) files took: \(indexDuration * 1000)ms")
        
        // Run search queries and measure latency
        let queries = ["report", "doc", "file", "notes", "swift", "config", "test"]
        var latencies: [Double] = []
        
        for query in queries {
            // Warmup
            _ = MetadataIndex.shared.ftsSearch(query: query, limit: 50)
            
            // Measure
            let start = Date()
            let results = MetadataIndex.shared.ftsSearch(query: query, limit: 50)
            let latency = Date().timeIntervalSince(start) * 1000 // ms
            
            latencies.append(latency)
            print("Query '\(query)': \(results.count) results in \(latency)ms")
        }
        
        // Calculate statistics
        let sorted = latencies.sorted()
        let p50 = sorted[sorted.count / 2]
        let p95Index = Int(Double(sorted.count) * 0.95)
        let p95 = sorted[p95Index]
        let avg = latencies.reduce(0, +) / Double(latencies.count)
        
        print("\n=== Global Search Benchmark Results ===")
        print("Dataset: \(datasetSize) files")
        print("Queries: \(queries.count)")
        print("Average latency: \(avg)ms")
        print("P50 latency: \(p50)ms")
        print("P95 latency: \(p95)ms")
        print("======================================\n")
        
        // Assert P95 is under 250ms target (for 1k files)
        XCTAssertLessThan(p95, 250, "P95 latency should be under 250ms for \(datasetSize) files")
    }
    
    func testFTSearchScalability() {
        // Test with increasing dataset sizes
        let sizes = [100, 500, 1000]
        var results: [(size: Int, p95: Double)] = []
        
        for size in sizes {
            MetadataIndex.shared.reset()
            let dataset = createTestDataset(size: size)
            indexDataset(at: dataset)
            
            // Run multiple queries
            let queries = ["a", "b", "c", "d", "e"]
            var latencies: [Double] = []
            
            for query in queries {
                let start = Date()
                _ = MetadataIndex.shared.ftsSearch(query: query, limit: 50)
                latencies.append(Date().timeIntervalSince(start) * 1000)
            }
            
            let sorted = latencies.sorted()
            let p95 = sorted[Int(Double(sorted.count) * 0.95)]
            results.append((size: size, p95: p95))
            
            try? FileManager.default.removeItem(at: dataset)
        }
        
        print("\n=== Scalability Results ===")
        for result in results {
            print(" \(result.size) files: P95 = \(result.p95)ms")
        }
        print("=========================\n")
        
        // Verify P95 stays reasonable
        if let last = results.last {
            XCTAssertLessThan(last.p95, 500, "P95 should stay under 500ms even at \(last.size) files")
        }
    }
    
    // MARK: - Helper Methods
    
    private func createTestDataset(size: Int) -> URL {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        let prefixes = ["report", "doc", "file", "notes", "config", "source", "preview", "invoice", "design", "clip"]
        let extensions = ["txt", "md", "json", "swift", "jpg", "png", "pdf"]
        
        for i in 0..<size {
            let prefix = prefixes[i % prefixes.count]
            let ext = extensions[i % extensions.count]
            let fileName = "\(prefix)-\(String(format: "%05d", i)).\(ext)"
            let fileURL = tempDir.appendingPathComponent(fileName)
            
            let content = "file:\(i)\nprefix:\(prefix)\n"
            try? content.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        
        return tempDir
    }
    
    private func indexDataset(at url: URL) {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]) else {
            return
        }
        
        var items: [FileMetadata] = []
        
        while let fileURL = enumerator.nextObject() as? URL {
            guard let resourceValues = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  resourceValues.isRegularFile == true else {
                continue
            }
            
            let name = fileURL.deletingPathExtension().lastPathComponent
            let ext = fileURL.pathExtension
            let size = Int64(resourceValues.fileSize ?? 0)
            let mtime = resourceValues.contentModificationDate ?? Date()
            
            guard let metadata = try? FileMetadata(url: fileURL) else { continue }
            items.append(metadata)
        }
        
        // Index all files under the dataset directory
        MetadataIndex.shared.replaceChildren(
            parentPath: url.path,
            items: items,
            directoryMTime: Date().timeIntervalSince1970
        )
        
        MetadataIndex.shared.wait()
    }
}
