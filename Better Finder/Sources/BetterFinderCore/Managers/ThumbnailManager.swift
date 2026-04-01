import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers
import CryptoKit

public final class ThumbnailManager {
    public static let shared = ThumbnailManager()

    static let memoryBudgetBytes = 100 * 1024 * 1024

    private var cache: LRUCache<String, NSImage>
    private let ioQueue = DispatchQueue(label: "BetterFinder.ThumbnailIO", qos: .utility)
    private let generator = QLThumbnailGenerator.shared
    private let fileManager = FileManager.default

    private var currentMemoryBytes: Int = 0

    private init() {
        cache = LRUCache(maxEntries: 400)
    }

    public func clearMemoryCache() {
        cache.removeAll()
        currentMemoryBytes = 0
        CacheBudgetManager.shared.updateUsage(name: "thumbnails", bytes: 0)
    }

    public func reduceCache() {
        cache.evictLRU(count: cache.count / 2)
        AppLogger.shared.info("Thumbnail cache reduced", category: .storage)
    }

    public func clearCache() {
        cache.removeAll()
        currentMemoryBytes = 0
        CacheBudgetManager.shared.updateUsage(name: "thumbnails", bytes: 0)
        Task {
            await clearDiskCache()
        }
        AppLogger.shared.info("Thumbnail cache cleared", category: .storage)
    }

    private func clearDiskCache() async {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let dir = support?.appendingPathComponent("BetterFinder/Thumbnails", isDirectory: true)
        guard let cacheDir = dir else { return }
        do {
            let contents = try fileManager.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)
            for file in contents {
                try fileManager.removeItem(at: file)
            }
        } catch {
            AppLogger.shared.error(
                "Failed to clear disk thumbnail cache",
                category: .storage,
                metadata: ["error": error.localizedDescription]
            )
        }
    }

    public func supportsThumbnail(for url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) ||
            type.conforms(to: .movie) ||
            type.conforms(to: .pdf)
    }

    public func cachedThumbnail(for url: URL, size: CGSize) -> NSImage? {
        let key = cacheKey(for: url, size: size)
        if let image = cache.get(key) {
            return image
        }
        let diskURL = diskURLForKey(key)
        do {
            let data = try Data(contentsOf: diskURL)
            if let image = NSImage(data: data) {
                cache.set(key, value: image)
                let imageSize = estimateMemorySize(of: image)
                currentMemoryBytes += imageSize
                CacheBudgetManager.shared.incrementUsage(name: "thumbnails", bytes: imageSize)
                return image
            }
        } catch {
            AppLogger.shared.debug(
                "Disk thumbnail cache miss or read failure",
                category: .storage,
                metadata: [
                    "path": diskURL.path,
                    "error": error.localizedDescription
                ]
            )
        }
        return nil
    }

    public func requestThumbnail(for url: URL, size: CGSize, completion: @escaping (NSImage?) -> Void) {
        if let cached = cachedThumbnail(for: url, size: size) {
            completion(cached)
            return
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .all
        )

        generator.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let self else { return }
            guard let rep else {
                completion(nil)
                return
            }
            let image = NSImage(cgImage: rep.cgImage, size: size)
            let key = self.cacheKey(for: url, size: size)
            self.cache.set(key, value: image)
            let imageSize = self.estimateMemorySize(of: image)
            self.currentMemoryBytes += imageSize
            CacheBudgetManager.shared.incrementUsage(name: "thumbnails", bytes: imageSize)
            self.persist(image: image, key: key)
            completion(image)
        }
    }

    public func prefetchThumbnails(for urls: [URL], size: CGSize) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            for url in urls {
                if self.cachedThumbnail(for: url, size: size) != nil {
                    continue
                }
                let request = QLThumbnailGenerator.Request(
                    fileAt: url,
                    size: size,
                    scale: NSScreen.main?.backingScaleFactor ?? 2.0,
                    representationTypes: .all
                )
                self.generator.generateBestRepresentation(for: request) { [weak self] rep, _ in
                    guard let self, let rep else { return }
                    let image = NSImage(cgImage: rep.cgImage, size: size)
                    let key = self.cacheKey(for: url, size: size)
                    self.cache.set(key, value: image)
                    let imageSize = self.estimateMemorySize(of: image)
                    self.currentMemoryBytes += imageSize
                    CacheBudgetManager.shared.incrementUsage(name: "thumbnails", bytes: imageSize)
                    self.persist(image: image, key: key)
                }
            }
        }
    }

    func evictLRU(bytesToFree: Int) {
        var freedBytes = 0
        let allKeys = cache.allKeys
        for key in allKeys {
            if freedBytes >= bytesToFree { break }
            if let image = cache.get(key) {
                freedBytes += estimateMemorySize(of: image)
            }
            cache.remove(key)
        }
        currentMemoryBytes = max(0, currentMemoryBytes - freedBytes)
        CacheBudgetManager.shared.decrementUsage(name: "thumbnails", bytes: freedBytes)
    }

    private func estimateMemorySize(of image: NSImage) -> Int {
        guard let rep = image.representations.first else { return 10000 }
        return rep.pixelsWide * rep.pixelsHigh * 4
    }

    // MARK: - Disk Cache

    private func cacheKey(for url: URL, size: CGSize) -> String {
        let mod: TimeInterval
        do {
            mod = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970 ?? 0
        } catch {
            AppLogger.shared.debug(
                "Failed to read modification date for thumbnail cache key",
                category: .storage,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            mod = 0
        }
        let base = "\(url.path)-\(mod)-\(Int(size.width))x\(Int(size.height))"
        let digest = SHA256.hash(data: Data(base.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func diskURLForKey(_ key: String) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let dir = support?.appendingPathComponent("BetterFinder/Thumbnails", isDirectory: true)
        if let dir {
            do {
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                AppLogger.shared.error(
                    "Failed to create thumbnail cache directory",
                    category: .storage,
                    metadata: [
                        "path": dir.path,
                        "error": error.localizedDescription
                    ]
                )
            }
            return dir.appendingPathComponent("\(key).png")
        }
        return URL(fileURLWithPath: "/tmp/\(key).png")
    }

    private func persist(image: NSImage, key: String) {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let pngData = bitmap.representation(using: .png, properties: [:]) else { return }
        let url = diskURLForKey(key)
        do {
            try pngData.write(to: url)
        } catch {
            AppLogger.shared.error(
                "Failed to persist thumbnail to disk cache",
                category: .storage,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
        }
    }
}

// QLThumbnailRepresentation.cgImage is non-optional in current SDKs.
