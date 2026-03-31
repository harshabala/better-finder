import Foundation

class SearchQueryCache {
    
    static let shared = SearchQueryCache()
    
    private var cache: [String: CachedQueryResult] = [:]
    private let maxEntries = 100
    private let queue = DispatchQueue(label: "SearchQueryCache.queue")
    
    struct CachedQueryResult {
        let results: [URL]
        let timestamp: Date
        let fileCount: Int
    }
    
    private init() {}
    
    func get(query: String, directory: URL) -> [URL]? {
        let key = makeKey(query: query, directory: directory)
        return queue.sync {
            guard let cached = cache[key] else { return nil }
            if Date().timeIntervalSince(cached.timestamp) > 30 {
                cache.removeValue(forKey: key)
                return nil
            }
            return cached.results
        }
    }
    
    func set(query: String, directory: URL, results: [URL]) {
        let key = makeKey(query: query, directory: directory)
        queue.async { [weak self] in
            guard let self = self else { return }
            if self.cache.count >= self.maxEntries {
                self.evictOldest()
            }
            self.cache[key] = CachedQueryResult(
                results: results,
                timestamp: Date(),
                fileCount: results.count
            )
        }
    }
    
    func invalidate(directory: URL) {
        queue.async { [weak self] in
            self?.cache = self?.cache.filter { !$0.key.hasPrefix(directory.path) } ?? [:]
        }
    }
    
    func clear() {
        queue.async { [weak self] in
            self?.cache.removeAll()
        }
    }
    
    private func makeKey(query: String, directory: URL) -> String {
        return "\(directory.path):\(query.lowercased())"
    }
    
    private func evictOldest() {
        let sorted = cache.sorted { $0.value.timestamp < $1.value.timestamp }
        let toRemove = sorted.prefix(maxEntries / 4)
        for (key, _) in toRemove {
            cache.removeValue(forKey: key)
        }
    }
}
