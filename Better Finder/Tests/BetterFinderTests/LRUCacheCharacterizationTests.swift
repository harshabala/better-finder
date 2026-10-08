import XCTest
@testable import BetterFinderCore

/// Array-based LRU matching the pre-refactor firstIndex model, used as a reference.
private final class ArrayLRU<Key: Hashable, Value> {
    private var entries: [(key: Key, value: Value, cost: Int)] = []
    private let maxEntries: Int
    private let maxBytes: Int?
    private var currentBytes = 0

    init(maxEntries: Int, maxBytes: Int? = nil) {
        self.maxEntries = maxEntries
        self.maxBytes = maxBytes
    }

    func get(_ key: Key) -> Value? {
        guard let i = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let item = entries.remove(at: i)
        entries.append(item)
        return item.value
    }

    func set(_ key: Key, value: Value, cost: Int = 0) {
        if let i = entries.firstIndex(where: { $0.key == key }) {
            currentBytes -= entries[i].cost
            entries.remove(at: i)
        } else {
            while entries.count >= maxEntries, !entries.isEmpty {
                currentBytes -= entries.removeFirst().cost
            }
            if let maxBytes {
                while !entries.isEmpty && currentBytes + cost > maxBytes {
                    currentBytes -= entries.removeFirst().cost
                }
            }
        }
        entries.append((key, value, cost))
        currentBytes += cost
    }

    var allKeys: [Key] { entries.map { $0.key } }
}

final class LRUCacheCharacterizationTests: XCTestCase {
    func testGetSetEvictMatchesArrayReference() {
        var rng = SplitMix64(seed: 0xBF1A_CACE)
        let linked = LRUCache<Int, Int>(maxEntries: 8, maxBytes: 40)
        let array = ArrayLRU<Int, Int>(maxEntries: 8, maxBytes: 40)
        for _ in 0..<400 {
            let op = rng.next() % 5
            let key = Int(rng.next() % 12)
            if op == 0 {
                XCTAssertEqual(linked.get(key), array.get(key), "get \(key)")
            } else {
                let value = Int(rng.next() % 100)
                let cost = Int(rng.next() % 8)
                linked.set(key, value: value, cost: cost)
                array.set(key, value: value, cost: cost)
            }
            XCTAssertEqual(linked.allKeys, array.allKeys)
        }
    }
}

/// Tiny deterministic PRNG so CI is reproducible.
private struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
