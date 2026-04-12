import XCTest
@testable import BetterFinderCore

final class GlobalSearchBenchmarkTests: XCTestCase {
    
    private var testDatasetURL: URL?
    private let datasetSize = 1000 // files for quick benchmark

    private enum BenchmarkError: LocalizedError {
        case datasetEnumerationFailed(URL)
        case resourceValuesFailed(URL, Error)

        var errorDescription: String? {
            switch self {
            case .datasetEnumerationFailed(let url):
                return "Failed to enumerate benchmark dataset at \(url.path)"
            case .resourceValuesFailed(let url, let error):
                return "Failed to read resource values for \(url.path): \(error.localizedDescription)"
            }
        }
    }
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        // Reset the index before each test
        MetadataIndex.shared.reset()
    }
    
    override func tearDownWithError() throws {
        // Cleanup test dataset
        if let url = testDatasetURL {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            testDatasetURL = nil
        }
        MetadataIndex.shared.reset()
        try super.tearDownWithError()
    }
    
    func testFTSearchLatency() throws {
        // Create test dataset
        let dataset = try createTestDataset(size: datasetSize)
        testDatasetURL = dataset
        addTeardownBlock {
            XCTAssertNoThrow(try FileManager.default.removeItem(at: dataset))
        }
        
        // Index the dataset
        let indexStart = Date()
        try indexDataset(at: dataset)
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
    
    func testFTSearchScalability() throws {
        // Test with increasing dataset sizes
        let sizes = [100, 500, 1000]
        var results: [(size: Int, p95: Double)] = []
        
        for size in sizes {
            MetadataIndex.shared.reset()
            let dataset = try createTestDataset(size: size)
            addTeardownBlock {
                XCTAssertNoThrow(try FileManager.default.removeItem(at: dataset))
            }
            try indexDataset(at: dataset)
            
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
    
    private func createTestDataset(size: Int) throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        let prefixes = ["report", "doc", "file", "notes", "config", "source", "preview", "invoice", "design", "clip"]
        let extensions = ["txt", "md", "json", "swift", "jpg", "png", "pdf"]
        
        for i in 0..<size {
            let prefix = prefixes[i % prefixes.count]
            let ext = extensions[i % extensions.count]
            let fileName = "\(prefix)-\(String(format: "%05d", i)).\(ext)"
            let fileURL = tempDir.appendingPathComponent(fileName)
            
            let content = "file:\(i)\nprefix:\(prefix)\n"
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        
        return tempDir
    }
    
    private func indexDataset(at url: URL) throws {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]) else {
            throw BenchmarkError.datasetEnumerationFailed(url)
        }
        
        var items: [FileMetadata] = []
        
        while let fileURL = enumerator.nextObject() as? URL {
            let resourceValues: URLResourceValues
            do {
                resourceValues = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            } catch {
                throw BenchmarkError.resourceValuesFailed(fileURL, error)
            }

            guard resourceValues.isRegularFile == true else {
                continue
            }
            
            let _ = fileURL.deletingPathExtension().lastPathComponent
            let _ = fileURL.pathExtension
            let _ = Int64(resourceValues.fileSize ?? 0)
            let _ = resourceValues.contentModificationDate ?? Date()
            
            let metadata = try FileMetadata(url: fileURL)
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
