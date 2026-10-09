import Foundation

final class LRUCache<Key: Hashable, Value> {
    private final class Node {
        let key: Key
        var value: Value
        var cost: Int
        var prev: Node?
        var next: Node?

        init(key: Key, value: Value, cost: Int) {
            self.key = key
            self.value = value
            self.cost = cost
        }
    }

    private var cache: [Key: Node] = [:]
    private var head: Node?
    private var tail: Node?
    private let maxEntries: Int
    private let maxBytes: Int?
    private var currentBytes: Int = 0
    private let queue = DispatchQueue(label: "BetterFinder.LRUCache", qos: .utility)

    init(maxEntries: Int, maxBytes: Int? = nil) {
        self.maxEntries = maxEntries
        self.maxBytes = maxBytes
    }

    deinit {
        var node = head
        while let current = node {
            let next = current.next
            current.prev = nil
            current.next = nil
            node = next
        }
    }

    func get(_ key: Key) -> Value? {
        queue.sync {
            guard let node = cache[key] else { return nil }
            moveToRecent(node)
            return node.value
        }
    }

    func set(_ key: Key, value: Value, cost: Int = 0) {
        queue.sync {
            if let existing = cache[key] {
                currentBytes -= existing.cost
                existing.value = value
                existing.cost = cost
                currentBytes += cost
                moveToRecent(existing)
                return
            }

            while cache.count >= maxEntries, head != nil {
                evictHead()
            }
            if let maxBytes {
                while head != nil && currentBytes + cost > maxBytes {
                    evictHead()
                }
            }

            let node = Node(key: key, value: value, cost: cost)
            cache[key] = node
            currentBytes += cost
            append(node)
        }
    }

    func remove(_ key: Key) {
        queue.sync {
            guard let node = cache.removeValue(forKey: key) else { return }
            currentBytes -= node.cost
            detach(node)
        }
    }

    func removeAll() {
        queue.sync {
            var node = head
            while let current = node {
                let next = current.next
                current.prev = nil
                current.next = nil
                node = next
            }
            cache.removeAll()
            head = nil
            tail = nil
            currentBytes = 0
        }
    }

    func evictLRU(count: Int) {
        queue.sync {
            var removed = 0
            while removed < count, head != nil {
                evictHead()
                removed += 1
            }
        }
    }

    var count: Int {
        queue.sync { cache.count }
    }

    var allKeys: [Key] {
        queue.sync {
            var keys: [Key] = []
            keys.reserveCapacity(cache.count)
            var node = head
            while let current = node {
                keys.append(current.key)
                node = current.next
            }
            return keys
        }
    }

    private func moveToRecent(_ node: Node) {
        if node === tail { return }
        detach(node)
        append(node)
    }

    private func append(_ node: Node) {
        node.prev = tail
        node.next = nil
        if let tail {
            tail.next = node
        } else {
            head = node
        }
        tail = node
    }

    private func detach(_ node: Node) {
        node.prev?.next = node.next
        node.next?.prev = node.prev
        if node === head { head = node.next }
        if node === tail { tail = node.prev }
        node.prev = nil
        node.next = nil
    }

    private func evictHead() {
        guard let oldest = head else { return }
        cache.removeValue(forKey: oldest.key)
        currentBytes -= oldest.cost
        detach(oldest)
    }
}
