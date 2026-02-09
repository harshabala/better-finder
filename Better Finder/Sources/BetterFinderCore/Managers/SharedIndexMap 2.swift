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

    private let queue = DispatchQueue(label: "BetterFinder.SharedIndexMap")
    private var entriesByParent: [String: [Entry]] = [:]
    private var allEntries: [Entry] = []
    private var lastSignature: (mod: TimeInterval, size: UInt64)?
    private var hasLoaded = false

    private init() {}

    func entries(in parent: String, includeHidden: Bool) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }
            guard let entries = entriesByParent[parent] else { return [] }
            var results: [FileMetadata] = []
            results.reserveCapacity(entries.count)
            for entry in entries {
                if !includeHidden && entry.isHidden { continue }
                if let metadata = MetadataHotCache.shared.metadata(
                    for: URL(fileURLWithPath: entry.path),
                    fallbackName: entry.name,
                    fallbackIsDirectory: entry.isDirectory,
                    fallbackIsHidden: entry.isHidden,
                    fallbackSize: entry.size,
                    fallbackMtime: entry.mtime,
                    fallbackType: SharedIndexMap.typeString(for: entry)
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func descendants(of parent: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }
            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []
            for entry in allEntries {
                if !entry.path.hasPrefix(prefix) { continue }
                if !includeHidden && entry.isHidden { continue }
                if let metadata = MetadataHotCache.shared.metadata(
                    for: URL(fileURLWithPath: entry.path),
                    fallbackName: entry.name,
                    fallbackIsDirectory: entry.isDirectory,
                    fallbackIsHidden: entry.isHidden,
                    fallbackSize: entry.size,
                    fallbackMtime: entry.mtime,
                    fallbackType: SharedIndexMap.typeString(for: entry)
                ) {
                    results.append(metadata)
                    if results.count >= limit { break }
                }
            }
            return results
        }
    }

    func searchDescendants(parent: String, query: String, includeHidden: Bool, limit: Int) -> [FileMetadata]? {
        let lowerQuery = query.lowercased()
        return queue.sync {
            reloadIfNeededLocked()
            guard hasLoaded else { return nil }
            let prefix = parent == "/" ? "/" : parent.hasSuffix("/") ? parent : parent + "/"
            var results: [FileMetadata] = []
            for entry in allEntries {
                if !entry.path.hasPrefix(prefix) { continue }
                if !includeHidden && entry.isHidden { continue }
                if !entry.name.lowercased().contains(lowerQuery) { continue }
                if let metadata = MetadataHotCache.shared.metadata(
                    for: URL(fileURLWithPath: entry.path),
                    fallbackName: entry.name,
                    fallbackIsDirectory: entry.isDirectory,
                    fallbackIsHidden: entry.isHidden,
                    fallbackSize: entry.size,
                    fallbackMtime: entry.mtime,
                    fallbackType: SharedIndexMap.typeString(for: entry)
                ) {
                    results.append(metadata)
                    if results.count >= limit { break }
                }
            }
            return results
        }
    }

    func forceReload() {
        queue.sync {
            lastSignature = nil
            reloadIfNeededLocked()
        }
    }

    private func reloadIfNeededLocked() {
        guard let url = SharedIndexMap.mapURL() else { return }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return }
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if let sig = lastSignature, sig.mod == mod && sig.size == size {
            return
        }
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return }
        parse(data: data)
        lastSignature = (mod, size)
        hasLoaded = true
    }

    private func parse(data: Data) {
        var cursor = 0
        func readUInt32() -> UInt32? {
            guard cursor + 4 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 4)].withUnsafeBytes { $0.load(as: UInt32.self) }
            cursor += 4
            return UInt32(littleEndian: value)
        }
        func readUInt64() -> UInt64? {
            guard cursor + 8 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 8)].withUnsafeBytes { $0.load(as: UInt64.self) }
            cursor += 8
            return UInt64(littleEndian: value)
        }
        func readInt64() -> Int64? {
            guard cursor + 8 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 8)].withUnsafeBytes { $0.load(as: Int64.self) }
            cursor += 8
            return Int64(littleEndian: value)
        }
        func readDouble() -> Double? {
            guard cursor + 8 <= data.count else { return nil }
            let value = data[cursor..<(cursor + 8)].withUnsafeBytes { $0.load(as: Double.self) }
            cursor += 8
            return value
        }
        func readBytes(_ length: Int) -> String? {
            guard cursor + length <= data.count else { return nil }
            let slice = data[cursor..<(cursor + length)]
            cursor += length
            return String(data: slice, encoding: .utf8)
        }

        // header
        guard data.count >= 16 else { return }
        let magic = String(data: data[0..<8], encoding: .utf8) ?? ""
        guard magic.hasPrefix("BFIMAP") else { return }
        cursor = 8
        _ = readUInt32() // version
        guard let count = readUInt32() else { return }

        var entries: [Entry] = []
        entries.reserveCapacity(Int(count))

        for _ in 0..<count {
            guard let pathLen = readUInt32(),
                  let parentLen = readUInt32(),
                  let nameLen = readUInt32() else { break }
            guard cursor + 8 <= data.count else { break }
            let flags = data[cursor]
            cursor += 8 // flags + padding
            guard let size = readInt64(),
                  let mtime = readDouble(),
                  let path = readBytes(Int(pathLen)),
                  let parent = readBytes(Int(parentLen)),
                  let name = readBytes(Int(nameLen)) else { break }

            let entry = Entry(
                path: path,
                parent: parent,
                name: name,
                isDirectory: (flags & 0x1) != 0,
                isHidden: (flags & 0x2) != 0,
                size: size,
                mtime: mtime
            )
            entries.append(entry)
        }

        var map: [String: [Entry]] = [:]
        for entry in entries {
            map[entry.parent, default: []].append(entry)
        }

        entriesByParent = map
        allEntries = entries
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
}
