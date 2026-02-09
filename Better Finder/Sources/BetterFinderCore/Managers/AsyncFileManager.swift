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
        
        return AsyncThrowingStream { continuation in
            let task = Task {
                let key = cacheKey(url: url, showHidden: showHidden, flattened: false)
                if let cached = cache[key],
                   let cachedDate = cacheDates[key],
                   Date().timeIntervalSince(cachedDate) < cacheTTL {
                    continuation.yield(sortBatch(cached, by: sort))
                }
                
                let directoryPath = url.path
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
                    let urls = try fileManager.contentsOfDirectory(
                        at: url,
                        includingPropertiesForKeys: resourceKeys,
                        options: options
                    )
                    
                    var batch: [FileMetadata] = []
                    var allFiles: [FileMetadata] = []
                    let batchSize = 100
                    
                    for fileURL in urls {
                        if Task.isCancelled { break }
                        
                        let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
                        if let metadata = MetadataHotCache.shared.metadata(for: fileURL, resourceValues: values) {
                            batch.append(metadata)
                            allFiles.append(metadata)
                            
                            if batch.count >= batchSize {
                                let sortedBatch = sortBatch(batch, by: sort)
                                continuation.yield(sortedBatch)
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
                    
                    if let mtime = directoryMTime(url) {
                        MetadataIndex.shared.replaceChildren(
                            parentPath: directoryPath,
                            items: allFiles,
                            directoryMTime: mtime
                        )
                    }
                } catch {
                    continuation.finish(throwing: error)
                    return
                }
                
                continuation.finish()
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
                    includeHidden: showHidden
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
                    continuation.finish()
                    return
                }
                
                var batch: [FileMetadata] = []
                var allFiles: [FileMetadata] = []
                let batchSize = 200
                
                while let next = enumerator.nextObject() {
                    if Task.isCancelled { break }
                    guard let fileURL = next as? URL else { continue }
                    let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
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
    public func search(in directory: URL, query: String) async throws -> [FileMetadata] {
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
                let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
                
                // Enumerator is much faster than manual recursion as it uses fts(3) or similar internally
                guard let enumerator = fileManager.enumerator(
                    at: directory,
                    includingPropertiesForKeys: [], // Load properties later only for matches to save mem
                    options: options
                ) else {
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
    
    private func directoryMTime(_ url: URL) -> TimeInterval? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate?.timeIntervalSince1970
    }
}

public enum SortOption {
    case name, date, size, type
}
