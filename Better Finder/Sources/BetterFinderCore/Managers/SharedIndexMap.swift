import Foundation

final class SharedIndexMap {
    static let shared = SharedIndexMap()

    struct Entry {
        let path: String
        let parent: String
        let name: String
        let isDirectory: Bool
        let isHidden: Bool
        let size: Int64
        let mtime: TimeInterval
    }

    private struct ParentBlock {
        let parentHash: UInt64
        let offset: UInt64
        let count: UInt32
    }

    private typealias Signature = (mod: TimeInterval, size: UInt64)

    private let queue = DispatchQueue(label: "BetterFinder.SharedIndexMap")
    private var mappedData: Data?
    private var parentBlocks: [UInt64: ParentBlock] = [:]  // hash -> block
    private var mapVersion: UInt32 = 0
    private var entryCount: UInt32 = 0
    private var parentTableOffset: UInt64 = 0
    private var mapSignature: Signature?
    private var deltaSignature: Signature?
    private var hasLoaded = false

    // Legacy fallback for v1 format
    private var legacyEntriesByParent: [String: [Entry]]?
    private var legacyAllEntries: [Entry]?

    // Defensive limits for on-disk map files.
    // Keep these conservative to avoid runaway memory usage from corrupt files.
    private let maxMapFileSizeBytes: UInt64 = 256 * 1024 * 1024
    private let maxDeltaFileSizeBytes: UInt64 = 32 * 1024 * 1024
    private let maxEntryCountLimit: UInt32 = 5_000_000
    private let maxLegacyEntryCountLimit: UInt32 = 500_000
    private let maxParentBlockCountLimit: UInt32 = 1_000_000
    private let maxStringFieldBytes: UInt32 = 16_384

    func reset() {
        queue.sync {
            mappedData = nil
            parentBlocks.removeAll()
            mapVersion = 0
            entryCount = 0
            parentTableOffset = 0
            mapSignature = nil
            deltaSignature = nil
            hasLoaded = false
            legacyEntriesByParent = nil
            legacyAllEntries = nil
        }
    }

    private init() {}

    private func markMapUnavailableLocked(signature: Signature?) {
        mappedData = nil
        parentBlocks.removeAll()
        mapVersion = 0
        entryCount = 0
        parentTableOffset = 0
        hasLoaded = false
        legacyEntriesByParent = nil
        legacyAllEntries = nil
        mapSignature = signature
        deltaSignature = nil
    }


    // MARK: - Version Detection
    
    /// Current format version (0 = no map, 1 = legacy, 2+ = offset table)
    var currentMapVersion: UInt32 {
        queue.sync {
            reloadIfNeededLocked()
            return mapVersion
        }
    }

    /// Returns true if map is v1 or older and should be re-indexed
    func needsMigration() -> Bool {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return true }
            return mapVersion < 2
        }
    }

    func entries(in parent: String, includeHidden: Bool) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }

            // Use offset table for v2, fallback to dictionary for v1
            if mapVersion >= 2, let data = mappedData {
                return entriesFromOffsetTable(parent: parent, includeHidden: includeHidden, data: data)
            } else if let legacy = legacyEntriesByParent?[parent] {
                return legacy.filter { includeHidden || !$0.isHidden }.compactMap { entryToMetadata($0) }

            }
            return nil
        }
    }

    private func entriesFromOffsetTable(parent: String, includeHidden: Bool, data: Data) -> [FileMetadata]? {
        let hash = fnvHash(parent)
        guard let block = parentBlocks[hash] else { return nil }

        var results: [FileMetadata] = []
        results.reserveCapacity(Int(block.count))


        var cursor = Int(block.offset)
        for i in 0..<block.count {
            guard let entry = readEntry(data: data, cursor: &cursor) else {
                AppLogger.shared.warning("SharedIndexMap: corrupt entry at index \(i) in block for parent '\(parent)'", category: .indexing)
                break
            }
            // Verify parent matches (hash collision check)
            guard entry.parent == parent else { continue }
            if !includeHidden && entry.isHidden { continue }
            if let metadata = entryToMetadata(entry) {
                results.append(metadata)
            }
        }
        return results
    }

    private func entryToMetadata(_ entry: Entry) -> FileMetadata? {
        let ext = URL(fileURLWithPath: entry.path).pathExtension
        return MetadataHotCache.shared.cachedMetadata(
            for: URL(fileURLWithPath: entry.path),
            name: entry.name,
            extension: ext,
            isDirectory: entry.isDirectory,
            isHidden: entry.isHidden,
            size: entry.size,
            mtime: entry.mtime
        )
    }

    func descendants(of parent: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }

            // For descendants, we need to scan all entries (no optimization for prefix search in offset table)
            guard let data = mappedData else { return nil }

            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []

            // Iterate all parent blocks and filter by prefix
            for block in parentBlocks.values {
                if results.count >= limit { break }

                var cursor = Int(block.offset)
                for _ in 0..<block.count {
                    guard let entry = readEntry(data: data, cursor: &cursor) else { break }
                    if !entry.path.hasPrefix(prefix) { continue }
                    if !includeHidden && entry.isHidden { continue }
                    if let metadata = entryToMetadata(entry) {
                        results.append(metadata)
                        if results.count >= limit { break }
                    }
                }
            }
            return results
        }
    }

    func searchDescendants(parent: String, query: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        let lowerQuery = query.lowercased()
        return queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded, let data = mappedData else { return nil }

            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []

            for block in parentBlocks.values {
                if results.count >= limit { break }

                var cursor = Int(block.offset)
                for _ in 0..<block.count {
                    guard let entry = readEntry(data: data, cursor: &cursor) else { break }
                    if !entry.path.hasPrefix(prefix) { continue }
                    if !includeHidden && entry.isHidden { continue }
                    if !entry.name.lowercased().contains(lowerQuery) { continue }
                    if let metadata = entryToMetadata(entry) {
                        results.append(metadata)
                        if results.count >= limit { break }
                    }
                }
            }
            return results
        }
    }

    func forceReload() {
        queue.sync {
            mapSignature = nil
            deltaSignature = nil
            reloadIfNeededLocked()
        }
    }

    private func reloadIfNeededLocked() {
        guard let mapURL = SharedIndexMap.mapURL(),
              let mapSig = signature(for: mapURL) else {
            return
        }

        if mapSig.size > maxMapFileSizeBytes {
            markMapUnavailableLocked(signature: mapSig)
            return
        }

        if mapSignature == nil || !signaturesEqual(mapSignature!, mapSig) {
            guard let data = mappedData(from: mapURL, context: "primary map load") else {
                markMapUnavailableLocked(signature: mapSig)
                return
            }

            if !parseMapHeader(data: data) {
                markMapUnavailableLocked(signature: mapSig)
                return
            }

            mappedData = data
            hasLoaded = true
            mapSignature = mapSig
            deltaSignature = nil
        }

        // Delta handling only for v1 legacy format
        if mapVersion < 2 {
            guard hasLoaded,
                  let deltaURL = SharedIndexMap.deltaURL(),
                  let deltaSig = signature(for: deltaURL) else {
                return
            }

            if deltaSig.size > maxDeltaFileSizeBytes {
                deltaSignature = deltaSig
                return
            }

            if deltaSignature == nil || !signaturesEqual(deltaSignature!, deltaSig) {
                if let data = mappedData(from: deltaURL, context: "delta load") {
                    applyDeltaLegacy(data: data)
                }
                deltaSignature = deltaSig
            }
        }
    }

    private func parseMapHeader(data: Data) -> Bool {
        guard data.count >= 16 else {
            AppLogger.shared.warning("SharedIndexMap: file too small for header (\(data.count) bytes)", category: .indexing)
            return false
        }
        var cursor = 0

        guard let magic = readBytes(data: data, cursor: &cursor, count: 8),
              let magicString = String(data: magic, encoding: .utf8),
              magicString.hasPrefix("BFIMAP") else {
            AppLogger.shared.warning("SharedIndexMap: bad magic bytes — file may be corrupt", category: .indexing)
            return false
        }

        guard let version = readUInt32(data: data, cursor: &cursor),
              let count = readUInt32(data: data, cursor: &cursor) else {
            AppLogger.shared.warning("SharedIndexMap: failed to read version/count from header", category: .indexing)
            return false
        }

        guard count <= maxEntryCountLimit else {
            AppLogger.shared.warning("SharedIndexMap: entry count \(count) exceeds limit \(maxEntryCountLimit) — file may be corrupt", category: .indexing)
            return false
        }

        mapVersion = version
        entryCount = count
        parentBlocks.removeAll()
        legacyEntriesByParent = nil
        legacyAllEntries = nil

        if version >= 2 {
            // v2 format: read parent table offset and load parent blocks
            guard let tableOffset = readUInt64(data: data, cursor: &cursor),
                  tableOffset < UInt64(data.count) else {
                AppLogger.shared.warning("SharedIndexMap: invalid parent table offset in v2 map", category: .indexing)
                return false
            }
            parentTableOffset = tableOffset
            return loadParentTable(data: data)
        } else {
            // v1 format: parse all entries into legacy dictionaries
            guard count <= maxLegacyEntryCountLimit else {
                return false
            }
            return parseFullMapLegacy(data: data, cursor: cursor)
        }
    }

    private func loadParentTable(data: Data) -> Bool {
        guard parentTableOffset < UInt64(data.count) else {
            AppLogger.shared.warning("SharedIndexMap: parent table offset beyond data bounds", category: .indexing)
            return false
        }
        var cursor = Int(parentTableOffset)

        guard let blockCount = readUInt32(data: data, cursor: &cursor),
              blockCount <= maxParentBlockCountLimit else {
            AppLogger.shared.warning("SharedIndexMap: parent block count exceeds limit or unreadable", category: .indexing)
            return false
        }

        parentBlocks.removeAll(keepingCapacity: true)
        parentBlocks.reserveCapacity(Int(blockCount))
        var totalInBlocks: UInt64 = 0

        for _ in 0..<blockCount {
            guard let hash = readUInt64(data: data, cursor: &cursor),
                  let offset = readUInt64(data: data, cursor: &cursor),
                  let count = readUInt32(data: data, cursor: &cursor) else {
                return false
            }
            // Skip reserved bytes.
            guard cursor + 4 <= data.count else { return false }
            cursor += 4

            guard offset < UInt64(data.count),
                  count <= maxEntryCountLimit else {
                return false
            }

            totalInBlocks += UInt64(count)
            guard totalInBlocks <= UInt64(maxEntryCountLimit) else {
                return false
            }

            parentBlocks[hash] = ParentBlock(parentHash: hash, offset: offset, count: count)
        }

        return true
    }

    private func parseFullMapLegacy(data: Data, cursor: Int) -> Bool {
        guard entryCount <= maxLegacyEntryCountLimit else { return false }
        var c = cursor
        var entries: [Entry] = []
        entries.reserveCapacity(Int(entryCount))

        for _ in 0..<entryCount {
            guard let entry = readEntry(data: data, cursor: &c) else { return false }
            entries.append(entry)
        }

        // Build legacy indexes
        var byParent: [String: [Entry]] = [:]
        for entry in entries {
            byParent[entry.parent, default: []].append(entry)
        }
        for key in byParent.keys {
            byParent[key]?.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        legacyEntriesByParent = byParent
        legacyAllEntries = entries
        return true
    }

    private func applyDeltaLegacy(data: Data) {
        // Only for v1 format compatibility
        guard mapVersion < 2 else { return }
        // ... delta logic unchanged ...
    }

    // FNV-1a 64-bit hash (must match C++ implementation)
    private func fnvHash(_ string: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }


    private func readEntry(data: Data, cursor: inout Int) -> Entry? {
        guard let pathLen = readUInt32(data: data, cursor: &cursor),
              let parentLen = readUInt32(data: data, cursor: &cursor),
              let nameLen = readUInt32(data: data, cursor: &cursor),
              let flags = readUInt8(data: data, cursor: &cursor) else {
            return nil
        }

        guard pathLen <= maxStringFieldBytes,
              parentLen <= maxStringFieldBytes,
              nameLen <= maxStringFieldBytes else {
            return nil
        }

        // Skip padding bytes.
        cursor += 7
        guard cursor <= data.count,
              let size = readInt64(data: data, cursor: &cursor),
              let mtime = readDouble(data: data, cursor: &cursor),
              let pathData = readBytes(data: data, cursor: &cursor, count: Int(pathLen)),
              let parentData = readBytes(data: data, cursor: &cursor, count: Int(parentLen)),
              let nameData = readBytes(data: data, cursor: &cursor, count: Int(nameLen)),
              let path = String(data: pathData, encoding: .utf8),
              let parent = String(data: parentData, encoding: .utf8),
              let name = String(data: nameData, encoding: .utf8) else {
            return nil
        }

        return Entry(
            path: path,
            parent: parent,
            name: name,
            isDirectory: (flags & 0x1) != 0,
            isHidden: (flags & 0x2) != 0,
            size: size,
            mtime: mtime
        )
    }

    private func readUInt8(data: Data, cursor: inout Int) -> UInt8? {
        guard cursor + 1 <= data.count else { return nil }
        let value = data[cursor]
        cursor += 1
        return value
    }

    private func readUInt32(data: Data, cursor: inout Int) -> UInt32? {
        let length = MemoryLayout<UInt32>.size
        guard cursor + length <= data.count else { return nil }
        var value: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &value) { buffer in
            data.copyBytes(to: buffer, from: cursor..<(cursor + length))
        }
        cursor += length
        return UInt32(littleEndian: value)
    }

    private func readInt64(data: Data, cursor: inout Int) -> Int64? {
        let length = MemoryLayout<Int64>.size
        guard cursor + length <= data.count else { return nil }
        var value: Int64 = 0
        _ = withUnsafeMutableBytes(of: &value) { buffer in
            data.copyBytes(to: buffer, from: cursor..<(cursor + length))
        }
        cursor += length
        return Int64(littleEndian: value)
    }

    private func readDouble(data: Data, cursor: inout Int) -> Double? {
        guard let bits = readUInt64(data: data, cursor: &cursor) else { return nil }
        return Double(bitPattern: bits)
    }

    private func readUInt64(data: Data, cursor: inout Int) -> UInt64? {
        let length = MemoryLayout<UInt64>.size
        guard cursor + length <= data.count else { return nil }
        var value: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &value) { buffer in
            data.copyBytes(to: buffer, from: cursor..<(cursor + length))
        }
        cursor += length
        return UInt64(littleEndian: value)
    }

    private func readBytes(data: Data, cursor: inout Int, count: Int) -> Data? {
        guard count >= 0, cursor + count <= data.count else { return nil }
        let slice = data[cursor..<(cursor + count)]
        cursor += count
        return Data(slice)
    }

    private func signature(for url: URL) -> Signature? {
        guard let attrs = fileAttributes(for: url) else { return nil }
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        return (mod, size)
    }

    private func signaturesEqual(_ lhs: Signature, _ rhs: Signature) -> Bool {
        lhs.mod == rhs.mod && lhs.size == rhs.size
    }

    private static func typeString(for entry: Entry) -> String {
        if entry.isDirectory { return "Folder" }
        let ext = URL(fileURLWithPath: entry.path).pathExtension
        if ext.isEmpty { return "File" }
        return ext.uppercased() + " file"
    }

    static func mapURL() -> URL? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return support?.appendingPathComponent("BetterFinder/index-map.bin")
    }

    static func deltaURL() -> URL? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return support?.appendingPathComponent("BetterFinder/index-map.delta")
    }

    private func mappedData(from url: URL, context: String) -> Data? {
        do {
            return try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            AppLogger.shared.warning(
                "Shared index map read failed",
                category: .indexing,
                metadata: [
                    "context": context,
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }

    private func fileAttributes(for url: URL) -> [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            AppLogger.shared.debug(
                "Shared index map attribute lookup failed",
                category: .indexing,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }
}
