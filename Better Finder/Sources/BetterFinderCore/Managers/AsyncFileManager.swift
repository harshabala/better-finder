import Foundation

public actor AsyncFileManager {
    
    public static let shared = AsyncFileManager()
    private let fileManager = FileManager.default
    private var cache: [String: [FileMetadata]] = [:]
    private var cacheDates: [String: Date] = [:]
    private let cacheTTL: TimeInterval = 30

    public func invalidateCache(for path: String) {
        let normalized = path.hasSuffix("/") ? path : path + "/"
        let keys = cache.keys.filter {
            $0.hasPrefix("flat|\(path)|") ||
            $0.hasPrefix("dir|\(path)|") ||
            $0.hasPrefix("flat|\(normalized)") ||
            $0.hasPrefix("dir|\(normalized)")
        }
        for key in keys {
            cache.removeValue(forKey: key)
            cacheDates.removeValue(forKey: key)
        }
        MetadataIndex.shared.markDirty(path)
    }

    public func invalidateAllCache() {
        cache.removeAll()
        cacheDates.removeAll()
    }
    
    // Stream directory contents for instant UI feedback
    public func contentsOfDirectory(
        at url: URL,
        sort: SortOption = .name,
        showHidden: Bool = false
    ) -> AsyncThrowingStream<[FileMetadata], Error> {
        
        AppLogger.shared.debug("Directory contents requested", category: .storage, metadata: ["path": url.path])
        return AsyncThrowingStream { continuation in
            let task = Task {
                let key = cacheKey(url: url, showHidden: showHidden, flattened: false)
                if let cached = cache[key],
                   let cachedDate = cacheDates[key],
                   Date().timeIntervalSince(cachedDate) < cacheTTL {
                    continuation.yield(sortBatch(cached, by: sort))
                    continuation.finish()
                    return
                }
                
                let directoryPath = url.path
                let isIndexingActive = IndexingManager.shared.isIndexingSubject.value
                if !isIndexingActive {
                    if let mtime = directoryMTime(url),
                       !MetadataIndex.shared.isDirty(directoryPath),
                       let state = MetadataIndex.shared.directoryState(path: directoryPath),
                       abs(state.mtime - mtime) < 0.001 {
                        let indexed = MetadataIndex.shared.listChildren(parentPath: directoryPath, includeHidden: showHidden)
                        if !indexed.isEmpty {
                            continuation.yield(sortBatch(indexed, by: sort))
                            continuation.finish()
                            return
                        }
                    }
                }
                
                let resourceKeys: [URLResourceKey] = [
                    .fileSizeKey,
                    .contentModificationDateKey,
                    .isDirectoryKey,
                    .isHiddenKey,
                    .contentTypeKey
                ]
                
                let options: FileManager.DirectoryEnumerationOptions = showHidden
                    ? [.skipsPackageDescendants]
                    : [.skipsHiddenFiles, .skipsPackageDescendants]
                
                do {
                    // Stream entries instead of materializing a full URL array first.
                    // This keeps launch-time memory bounded and lets the first files paint quickly.
                    let enumerationOptions: FileManager.DirectoryEnumerationOptions = options.union([.skipsSubdirectoryDescendants])
                    guard let enumerator = fileManager.enumerator(
                        at: url,
                        includingPropertiesForKeys: resourceKeys,
                        options: enumerationOptions,
                        errorHandler: { failingURL, error in
                            AppLogger.shared.warning(
                                "Directory enumeration error",
                                category: .storage,
                                metadata: [
                                    "path": failingURL.path,
                                    "error": error.localizedDescription
                                ]
                            )
                            return true
                        }
                    ) else {
                        throw NSError(
                            domain: NSCocoaErrorDomain,
                            code: NSFileReadUnknownError,
                            userInfo: [NSURLErrorKey: url]
                        )
                    }

                    var batch: [FileMetadata] = []
                    var allFiles: [FileMetadata] = []
                    let batchSize = 100
                    let firstBatchSize = 10
                    var emittedFirstBatch = false
                    
                    while let fileURL = enumerator.nextObject() as? URL {
                        if Task.isCancelled { break }
                        
                        let values = self.resourceValues(for: fileURL, keys: Set(resourceKeys))
                        if let metadata = MetadataHotCache.shared.metadata(for: fileURL, resourceValues: values) {
                            batch.append(metadata)
                            allFiles.append(metadata)

                            let shouldEmitFirstBatch = !emittedFirstBatch && batch.count >= firstBatchSize
                            let shouldEmitRegularBatch = emittedFirstBatch && batch.count >= batchSize
                            if shouldEmitFirstBatch || shouldEmitRegularBatch {
                                let sortedBatch = sortBatch(batch, by: sort)
                                continuation.yield(sortedBatch)
                                emittedFirstBatch = true
                                batch.removeAll(keepingCapacity: true)
                                await Task.yield()
                            }
                        }
                    }
                    
                    if !batch.isEmpty {
                        let sortedBatch = sortBatch(batch, by: sort)
                        continuation.yield(sortedBatch)
                    }

                    cache[key] = allFiles
                    cacheDates[key] = Date()
                    
                    if !isIndexingActive, let mtime = directoryMTime(url) {
                        MetadataIndex.shared.replaceChildren(
                            parentPath: directoryPath,
                            items: allFiles,
                            directoryMTime: mtime
                        )
                    }
                    
                    AppLogger.shared.debug(
                        "Directory contents loaded",
                        category: .storage,
                        metadata: [
                            "path": directoryPath,
                            "item_count": "\(allFiles.count)"
                        ]
                    )
                    continuation.finish()
                } catch {
                    AppLogger.shared.error(
                        "Directory contents load failed",
                        category: .storage,
                        metadata: [
                            "path": directoryPath,
                            "error": error.localizedDescription
                        ]
                    )
                    continuation.finish(throwing: error)
                    return
                }
            }
            
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    // Flattened directory contents (recursive)
    public func flattenedContents(
        at url: URL,
        sort: SortOption = .name,
        showHidden: Bool = false
    ) -> AsyncThrowingStream<[FileMetadata], Error> {
        return AsyncThrowingStream { continuation in
            let task = Task {
                let maxFlattenedResults = 20_000
                let key = cacheKey(url: url, showHidden: showHidden, flattened: true)
                if let cached = cache[key],
                   let cachedDate = cacheDates[key],
                   Date().timeIntervalSince(cachedDate) < cacheTTL {
                    continuation.yield(sortBatch(cached, by: sort))
                    continuation.finish()
                    return
                }
                
                let indexed = MetadataIndex.shared.listDescendants(
                    parentPath: url.path,
                    includeHidden: showHidden,
                    limit: maxFlattenedResults
                )
                if !indexed.isEmpty {
                    let sorted = sortBatch(indexed, by: sort)
                    let batchSize = 200
                    var i = 0
                    while i < sorted.count {
                        let end = min(i + batchSize, sorted.count)
                        continuation.yield(Array(sorted[i..<end]))
                        i = end
                    }
                    if indexed.count >= maxFlattenedResults {
                        Self.postTruncationNotification(count: indexed.count, limit: maxFlattenedResults)
                    }
                    cache[key] = indexed
                    cacheDates[key] = Date()
                    continuation.finish()
                    return
                }
                
                let resourceKeys: [URLResourceKey] = [
                    .fileSizeKey,
                    .contentModificationDateKey,
                    .isDirectoryKey,
                    .isHiddenKey,
                    .contentTypeKey
                ]
                let options: FileManager.DirectoryEnumerationOptions = showHidden
                    ? [.skipsPackageDescendants]
                    : [.skipsHiddenFiles, .skipsPackageDescendants]
                
                guard let enumerator = fileManager.enumerator(
                    at: url,
                    includingPropertiesForKeys: resourceKeys,
                    options: options
                ) else {
                    AppLogger.shared.warning(
                        "Failed to create flattened directory enumerator",
                        category: .storage,
                        metadata: ["path": url.path]
                    )
                    continuation.finish()
                    return
                }
                
                var batch: [FileMetadata] = []
                var allFiles: [FileMetadata] = []
                let batchSize = 200
                
                while let next = enumerator.nextObject() {
                    if Task.isCancelled { break }
                    if allFiles.count >= maxFlattenedResults { break }
                    guard let fileURL = next as? URL else { continue }
                    let values = self.resourceValues(for: fileURL, keys: Set(resourceKeys))
                    if let metadata = MetadataHotCache.shared.metadata(for: fileURL, resourceValues: values) {
                        batch.append(metadata)
                        allFiles.append(metadata)
                        if batch.count >= batchSize {
                            continuation.yield(sortBatch(batch, by: sort))
                            batch.removeAll(keepingCapacity: true)
                            await Task.yield()
                        }
                    }
                }
                
                if !batch.isEmpty {
                    continuation.yield(sortBatch(batch, by: sort))
                }

                if allFiles.count >= maxFlattenedResults {
                    Self.postTruncationNotification(count: allFiles.count, limit: maxFlattenedResults)
                }

                cache[key] = allFiles
                cacheDates[key] = Date()
                continuation.finish()
            }
            
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
    
    // Efficient Search using Enumerator
    public func search(in directory: URL, query: String, includeHidden: Bool = false) async throws -> [FileMetadata] {
        if query.count >= 2 {
            let cached = MetadataIndex.shared.searchByName(in: directory.path, query: query)
            if !cached.isEmpty {
                return cached
            }
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var results: [FileMetadata] = []
                let fileManager = FileManager.default
                let options: FileManager.DirectoryEnumerationOptions = includeHidden
                    ? [.skipsPackageDescendants]
                    : [.skipsHiddenFiles, .skipsPackageDescendants]
                
                // Enumerator is much faster than manual recursion as it uses fts(3) or similar internally
                guard let enumerator = fileManager.enumerator(
                    at: directory,
                    includingPropertiesForKeys: [], // Load properties later only for matches to save mem
                    options: options
                ) else {
                    AppLogger.shared.warning(
                        "Failed to create search enumerator",
                        category: .search,
                        metadata: ["path": directory.path]
                    )
                    continuation.resume(returning: [])
                    return
                }
                
                for case let fileURL as URL in enumerator {
                    if fileURL.lastPathComponent.localizedCaseInsensitiveContains(query) {
                        if let metadata = MetadataHotCache.shared.metadata(for: fileURL) {
                            results.append(metadata)
                        }
                    }
                    
                    // Limit search depth prevents blowing up on /
                    if enumerator.level > 10 {
                        enumerator.skipDescendants()
                    }
                }
                continuation.resume(returning: results)
            }
        }
    }
    
    /// Fuzzy search with scoring - returns results sorted by match quality
    public func fuzzySearch(in directory: URL, query: String, includeHidden: Bool = false) async throws -> [FileMetadata] {
        // First try cache
        if query.count >= 2 {
            let cached = MetadataIndex.shared.searchByName(in: directory.path, query: query)
            if !cached.isEmpty {
                let filtered = FuzzyMatcher.filter(items: cached, query: query, keyPath: \.name)
                return filtered.map { $0.item }
            }
        }
        
        // Fall back to enumeration with fuzzy matching
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var candidates: [FileMetadata] = []
                let fileManager = FileManager.default
                let options: FileManager.DirectoryEnumerationOptions = includeHidden
                    ? [.skipsPackageDescendants]
                    : [.skipsHiddenFiles, .skipsPackageDescendants]
                
                guard let enumerator = fileManager.enumerator(
                    at: directory,
                    includingPropertiesForKeys: [],
                    options: options
                ) else {
                    AppLogger.shared.warning(
                        "Failed to create fuzzy search enumerator",
                        category: .search,
                        metadata: ["path": directory.path]
                    )
                    continuation.resume(returning: [])
                    return
                }
                
                for case let fileURL as URL in enumerator {
                    let name = fileURL.lastPathComponent
                    let matchResult = FuzzyMatcher.match(query: query, target: name)
                    
                    if matchResult.isMatch {
                        if let metadata = MetadataHotCache.shared.metadata(for: fileURL) {
                            candidates.append(metadata)
                        }
                    }
                    
                    if enumerator.level > 10 {
                        enumerator.skipDescendants()
                    }
                }
                
                // Sort by fuzzy score
                let sorted = FuzzyMatcher.filter(items: candidates, query: query, keyPath: \.name)
                continuation.resume(returning: sorted.map { $0.item })
            }
        }
    }
    
    private func sortBatch(_ files: [FileMetadata], by option: SortOption) -> [FileMetadata] {
        switch option {
        case .name: return files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .date: return files.sorted { $0.modificationDate > $1.modificationDate }
        case .size: return files.sorted { $0.size > $1.size }
        case .type: return files.sorted { $0.type < $1.type }
        }
    }

    private func cacheKey(url: URL, showHidden: Bool, flattened: Bool) -> String {
        "\(flattened ? "flat" : "dir")|\(url.path)|\(showHidden)"
    }
    
    private func resourceValues(for url: URL, keys: Set<URLResourceKey>) -> URLResourceValues? {
        do {
            return try url.resourceValues(forKeys: keys)
        } catch {
            AppLogger.shared.debug(
                "Failed to read URL resource values",
                category: .storage,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }

    private static func postTruncationNotification(count: Int, limit: Int) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .flattenedResultsTruncated,
                object: nil,
                userInfo: ["count": count, "limit": limit]
            )
        }
    }

    private func directoryMTime(_ url: URL) -> TimeInterval? {
        do {
            return try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970
        } catch {
            AppLogger.shared.debug(
                "Failed to read directory modification time",
                category: .storage,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }
}

public enum SortOption {
    case name, date, size, type
}

extension Notification.Name {
    static let flattenedResultsTruncated = Notification.Name("flattenedResultsTruncated")
}
