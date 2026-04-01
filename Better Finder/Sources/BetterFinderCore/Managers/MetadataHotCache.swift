import Foundation

public final class MetadataHotCache {
    public static let shared = MetadataHotCache()

    static let memoryBudgetBytes = 50 * 1024 * 1024

    private var cache: LRUCache<String, FileMetadata>
    private var cacheKeys = Set<String>()
    private let queue = DispatchQueue(label: "BetterFinder.MetadataHotCache", qos: .utility)
    private let keys: Set<URLResourceKey> = [
        .fileSizeKey,
        .contentModificationDateKey,
        .isDirectoryKey,
        .isHiddenKey,
        .contentTypeKey
    ]

    private var currentMemoryBytes: Int = 0

    private init() {
        cache = LRUCache(maxEntries: 20000)
    }

    public func metadata(for url: URL,
                  fallbackName: String? = nil,
                  fallbackIsDirectory: Bool? = nil,
                  fallbackIsHidden: Bool? = nil,
                  fallbackSize: Int64? = nil,
                  fallbackMtime: TimeInterval? = nil,
                  fallbackType: String? = nil) -> FileMetadata? {
        let key = url.path
        if let cached = cache.get(key) {
            return cached
        }

        let values = resourceValues(for: url)
        let size = Int64(values?.fileSize ?? Int(fallbackSize ?? 0))
        let modificationDate = values?.contentModificationDate ?? (fallbackMtime != nil ? Date(timeIntervalSince1970: fallbackMtime!) : Date())
        let isDirectory = values?.isDirectory ?? fallbackIsDirectory ?? false
        let isHidden = values?.isHidden ?? fallbackIsHidden ?? false
        let type = values?.contentType?.localizedDescription ?? fallbackType ?? "Unknown"
        let name = fallbackName ?? url.lastPathComponent

        let metadata = FileMetadata(
            cachedURL: url,
            name: name,
            size: size,
            modificationDate: modificationDate,
            isDirectory: isDirectory,
            isHidden: isHidden,
            type: type
        )

        cache.set(key, value: metadata)
        cacheKeys.insert(key)
        let metadataSize = estimateMemorySize(of: metadata)
        currentMemoryBytes += metadataSize
        CacheBudgetManager.shared.incrementUsage(name: "metadata", bytes: metadataSize)

        return metadata
    }

    public func metadata(for url: URL, resourceValues: URLResourceValues?) -> FileMetadata? {
        let key = url.path
        if let cached = cache.get(key) {
            return cached
        }

        let values = resourceValues ?? self.resourceValues(for: url)
        let size = Int64(values?.fileSize ?? 0)
        let modificationDate = values?.contentModificationDate ?? Date()
        let isDirectory = values?.isDirectory ?? false
        let isHidden = values?.isHidden ?? false
        let type = values?.contentType?.localizedDescription ?? "Unknown"

        let metadata = FileMetadata(
            cachedURL: url,
            name: url.lastPathComponent,
            size: size,
            modificationDate: modificationDate,
            isDirectory: isDirectory,
            isHidden: isHidden,
            type: type
        )

        cache.set(key, value: metadata)
        cacheKeys.insert(key)
        let metadataSize = estimateMemorySize(of: metadata)
        currentMemoryBytes += metadataSize
        CacheBudgetManager.shared.incrementUsage(name: "metadata", bytes: metadataSize)

        return metadata
    }

    public func warm(urls: [URL]) {
        guard !urls.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            for url in urls {
                _ = self.metadata(for: url)
            }
        }
    }

    public func cachedMetadata(
        for url: URL,
        name: String,
        extension ext: String,
        isDirectory: Bool,
        isHidden: Bool,
        size: Int64,
        mtime: TimeInterval
    ) -> FileMetadata? {
        let key = url.path
        if let cached = cache.get(key) {
            return cached
        }

        let type = MetadataHotCache.typeString(isDirectory: isDirectory, extension: ext)
        let metadata = FileMetadata(
            cachedURL: url,
            name: name,
            size: size,
            modificationDate: Date(timeIntervalSince1970: mtime),
            isDirectory: isDirectory,
            isHidden: isHidden,
            type: type
        )

        cache.set(key, value: metadata)
        cacheKeys.insert(key)
        let metadataSize = estimateMemorySize(of: metadata)
        currentMemoryBytes += metadataSize
        CacheBudgetManager.shared.incrementUsage(name: "metadata", bytes: metadataSize)

        return metadata
    }

    private static func typeString(isDirectory: Bool, extension ext: String) -> String {
        if isDirectory { return "Folder" }
        if ext.isEmpty { return "File" }
        return ext.uppercased() + " file"
    }

    public func invalidate(path: String) {
        queue.async { [weak self] in
            guard let self else { return }
            if let metadata = self.cache.get(path) {
                let size = self.estimateMemorySize(of: metadata)
                self.currentMemoryBytes -= size
                CacheBudgetManager.shared.decrementUsage(name: "metadata", bytes: size)
            }
            self.cache.remove(path)
            self.cacheKeys.remove(path)
        }
    }

    public func invalidateAll() {
        cache.removeAll()
        cacheKeys.removeAll()
        currentMemoryBytes = 0
        CacheBudgetManager.shared.updateUsage(name: "metadata", bytes: 0)
    }

    public func evict(percentage: Int) {
        let countToRemove = max(1, cacheKeys.count * percentage / 100)
        cache.evictLRU(count: countToRemove)
    }

    public func evictLRU(bytesToFree: Int) {
        var freedBytes = 0
        let allKeys = cache.allKeys
        for key in allKeys {
            if freedBytes >= bytesToFree { break }
            if let metadata = cache.get(key) {
                freedBytes += estimateMemorySize(of: metadata)
            }
            cache.remove(key)
            cacheKeys.remove(key)
        }
        currentMemoryBytes = max(0, currentMemoryBytes - freedBytes)
        CacheBudgetManager.shared.decrementUsage(name: "metadata", bytes: freedBytes)
    }

    public func stats() -> (count: Int, estimatedMemoryMB: Int) {
        let count = cache.count
        let memMB = currentMemoryBytes / (1024 * 1024)
        return (count: count, estimatedMemoryMB: memMB)
    }

    public func clear() {
        cache.removeAll()
        cacheKeys.removeAll()
        currentMemoryBytes = 0
        CacheBudgetManager.shared.updateUsage(name: "metadata", bytes: 0)
    }

    private func resourceValues(for url: URL) -> URLResourceValues? {
        do {
            return try url.resourceValues(forKeys: keys)
        } catch {
            AppLogger.shared.debug(
                "Metadata hot cache resource lookup failed",
                category: .metadata,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }

    private func estimateMemorySize(of metadata: FileMetadata) -> Int {
        let baseSize = 200
        let nameSize = metadata.name.utf8.count
        let typeSize = metadata.type.utf8.count
        return baseSize + nameSize + typeSize
    }
}

final class FileMetadataBox: NSObject {
    let value: FileMetadata

    init(_ value: FileMetadata) {
        self.value = value
    }
}
