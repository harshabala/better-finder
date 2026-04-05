import Foundation

final class LRUCache<Key: Hashable, Value> {
    private var cache: [Key: Value] = [:]
    private var costs: [Key: Int] = [:]
    private var order: [Key] = []
    private let maxEntries: Int
    private let maxBytes: Int?
    private var currentBytes: Int = 0
    private let queue = DispatchQueue(label: "BetterFinder.LRUCache", qos: .utility)

    init(maxEntries: Int, maxBytes: Int? = nil) {
        self.maxEntries = maxEntries
        self.maxBytes = maxBytes
    }

    func get(_ key: Key) -> Value? {
        queue.sync {
            guard let value = cache[key] else { return nil }
            if let index = order.firstIndex(of: key) {
                order.remove(at: index)
                order.append(key)
            }
            return value
        }
    }

    func set(_ key: Key, value: Value, cost: Int = 0) {
        queue.sync {
            if cache[key] != nil {
                if let index = order.firstIndex(of: key) {
                    order.remove(at: index)
                }
                currentBytes -= costs[key] ?? 0
            } else {
                while order.count >= maxEntries {
                    if let oldest = order.first {
                        currentBytes -= costs[oldest] ?? 0
                        costs.removeValue(forKey: oldest)
                        cache.removeValue(forKey: oldest)
                        order.removeFirst()
                    }
                }
                if let maxBytes, currentBytes + cost > maxBytes {
                    while !order.isEmpty && currentBytes + cost > maxBytes {
                        if let oldest = order.first {
                            currentBytes -= costs[oldest] ?? 0
                            costs.removeValue(forKey: oldest)
                            cache.removeValue(forKey: oldest)
                            order.removeFirst()
                        }
                    }
                }
            }
            cache[key] = value
            costs[key] = cost
            currentBytes += cost
            order.append(key)
        }
    }

    func remove(_ key: Key) {
        queue.sync {
            currentBytes -= costs[key] ?? 0
            costs.removeValue(forKey: key)
            cache.removeValue(forKey: key)
            if let index = order.firstIndex(of: key) {
                order.remove(at: index)
            }
        }
    }

    func removeAll() {
        queue.sync {
            cache.removeAll()
            costs.removeAll()
            order.removeAll()
            currentBytes = 0
        }
    }

    func evictLRU(count: Int) {
        queue.sync {
            var removed = 0
            while removed < count && !order.isEmpty {
                if let oldest = order.first {
                    currentBytes -= costs[oldest] ?? 0
                    costs.removeValue(forKey: oldest)
                    cache.removeValue(forKey: oldest)
                    order.removeFirst()
                    removed += 1
                }
            }
        }
    }

    var count: Int {
        queue.sync { order.count }
    }

    var allKeys: [Key] {
        queue.sync { order }
    }
}
