import Foundation

final class MetadataHotCache {
    static let shared = MetadataHotCache()

    private let cache = NSCache<NSString, FileMetadataBox>()
    private var cacheKeys = Set<String>()
    private let queue = DispatchQueue(label: "BetterFinder.MetadataHotCache", qos: .utility)
    private let keys: Set<URLResourceKey> = [
        .fileSizeKey,
        .contentModificationDateKey,
        .isDirectoryKey,
        .isHiddenKey,
        .contentTypeKey
    ]

    private init() {
        cache.countLimit = 20000
    }

    func metadata(for url: URL,
                  fallbackName: String? = nil,
                  fallbackIsDirectory: Bool? = nil,
                  fallbackIsHidden: Bool? = nil,
                  fallbackSize: Int64? = nil,
                  fallbackMtime: TimeInterval? = nil,
                  fallbackType: String? = nil) -> FileMetadata? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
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

        cache.setObject(FileMetadataBox(metadata), forKey: key)
        cacheKeys.insert(url.path)
        return metadata
    }

    func metadata(for url: URL, resourceValues: URLResourceValues?) -> FileMetadata? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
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

        cache.setObject(FileMetadataBox(metadata), forKey: key)
        cacheKeys.insert(url.path)
        return metadata
    }

    func warm(urls: [URL]) {
        guard !urls.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            for url in urls {
                _ = self.metadata(for: url)
            }
        }
    }

    /// Creates FileMetadata purely from index data without any filesystem calls
    func cachedMetadata(
        for url: URL,
        name: String,
        extension ext: String,
        isDirectory: Bool,
        isHidden: Bool,
        size: Int64,
        mtime: TimeInterval
    ) -> FileMetadata? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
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

        cache.setObject(FileMetadataBox(metadata), forKey: key)
        cacheKeys.insert(url.path)
        return metadata
    }

    private static func typeString(isDirectory: Bool, extension ext: String) -> String {
        if isDirectory { return "Folder" }
        if ext.isEmpty { return "File" }
        return ext.uppercased() + " file"
    }

    func invalidate(path: String) {
        cache.removeObject(forKey: path as NSString)
        cacheKeys.remove(path)
    }

    func invalidateAll() {
        cache.removeAllObjects()
        cacheKeys.removeAll()
    }

    func evict(percentage: Int) {
        let countToRemove = max(1, cacheKeys.count * percentage / 100)
        var removed = 0
        for key in cacheKeys {
            if removed >= countToRemove { break }
            cache.removeObject(forKey: key as NSString)
            cacheKeys.remove(key)
            removed += 1
        }
    }

    func clear() {
        cache.removeAllObjects()
        cacheKeys.removeAll()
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
}

final class FileMetadataBox: NSObject {
    let value: FileMetadata

    init(_ value: FileMetadata) {
        self.value = value
    }
}
