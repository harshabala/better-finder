import Foundation

public final class IndexingManager {
    public static let shared = IndexingManager()
    
    private let queue = DispatchQueue(label: "BetterFinder.IndexingManager", qos: .utility)
    private let fileManager = FileManager.default
    private var isGlobalIndexing = false
    
    private init() {}
    
    public func warmDirectories(_ urls: [URL], depth: Int = 2, includeHidden: Bool = false) {
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        let unique = Array(Set(urls.map { $0.standardizedFileURL }))
            .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
            .sorted { $0.path < $1.path }
        queue.async { [weak self] in
            guard let self else { return }
            if NativeIndexer.shared.index(roots: unique, depth: depth, includeHidden: includeHidden) {
                SharedIndexMap.shared.forceReload()
                return
            }
            for url in unique {
                self.indexDirectory(url, depth: depth, includeHidden: includeHidden, excluded: excluded)
            }
        }
    }

    public func startGlobalIndexing(roots: [URL], includeHidden: Bool = false) {
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        let unique = Array(Set(roots.map { $0.standardizedFileURL }))
            .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
            .sorted { $0.path < $1.path }
        guard !unique.isEmpty else { return }
        guard !isGlobalIndexing else { return }
        isGlobalIndexing = true
        
        queue.async { [weak self] in
            guard let self else { return }
            if !NativeIndexer.shared.index(roots: unique, depth: -1, includeHidden: includeHidden) {
                for root in unique {
                    self.indexRecursively(root, includeHidden: includeHidden, excluded: excluded)
                }
            } else {
                SharedIndexMap.shared.forceReload()
            }
            self.isGlobalIndexing = false
        }
    }

    public func runGlobalIndexingSync(roots: [URL], includeHidden: Bool = false) {
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        let unique = Array(Set(roots.map { $0.standardizedFileURL }))
            .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
            .sorted { $0.path < $1.path }
        guard !unique.isEmpty else { return }
        if NativeIndexer.shared.index(roots: unique, depth: -1, includeHidden: includeHidden) {
            SharedIndexMap.shared.forceReload()
            return
        }
        for root in unique {
            indexRecursively(root, includeHidden: includeHidden, excluded: excluded)
        }
    }
    
    private func indexDirectory(_ url: URL, depth: Int, includeHidden: Bool, excluded: [String]) {
        guard depth >= 0 else { return }
        if IndexingPaths.isExcluded(url.path, excluded: excluded) { return }
        
        let path = url.path
        if let mtime = directoryMTime(url),
           !MetadataIndex.shared.isDirty(path),
           let state = MetadataIndex.shared.directoryState(path: path),
           abs(state.mtime - mtime) < 0.001 {
            return
        }
        
        let resourceKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .isHiddenKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let options: FileManager.DirectoryEnumerationOptions = includeHidden
            ? [.skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        
        guard let mtime = directoryMTime(url) else { return }
        
        let urls = (try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: resourceKeys,
            options: options
        )) ?? []
        
        var entries: [MetadataIndex.IndexedEntry] = []
        entries.reserveCapacity(urls.count)

        for fileURL in urls {
            if IndexingPaths.isExcluded(fileURL.path, excluded: excluded) {
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
            let isDir = values?.isDirectory ?? false
            let isHidden = values?.isHidden ?? false
            let size = Int64(values?.fileSize ?? 0)
            let fileMtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let ext = fileURL.pathExtension
            let entry = MetadataIndex.IndexedEntry(
                path: fileURL.path,
                parent: url.path,
                name: fileURL.lastPathComponent,
                extension_: ext,
                isDirectory: isDir,
                isHidden: isHidden,
                size: size,
                mtime: fileMtime
            )
            entries.append(entry)
        }

        MetadataIndex.shared.replaceChildren(parentPath: url.path, entries: entries, directoryMTime: mtime)

        guard depth > 0 else { return }
        for entry in entries where entry.isDirectory {
            indexDirectory(URL(fileURLWithPath: entry.path), depth: depth - 1, includeHidden: includeHidden, excluded: excluded)
        }
    }

    private func indexRecursively(_ root: URL, includeHidden: Bool, excluded: [String]) {
        var stack: [URL] = [root]
        let resourceKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .isHiddenKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let options: FileManager.DirectoryEnumerationOptions = includeHidden
            ? [.skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        
        while let dir = stack.popLast() {
            if IndexingPaths.isExcluded(dir.path, excluded: excluded) {
                continue
            }
            let path = dir.path
            if let mtime = directoryMTime(dir),
               !MetadataIndex.shared.isDirty(path),
               let state = MetadataIndex.shared.directoryState(path: path),
               abs(state.mtime - mtime) < 0.001 {
                continue
            }
            
            let urls = (try? fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: resourceKeys,
                options: options
            )) ?? []
            
            var entries: [MetadataIndex.IndexedEntry] = []
            entries.reserveCapacity(urls.count)
            
            for fileURL in urls {
                if IndexingPaths.isExcluded(fileURL.path, excluded: excluded) {
                    continue
                }
                let values = try? fileURL.resourceValues(forKeys: Set(resourceKeys))
                let isDir = values?.isDirectory ?? false
                let isHidden = values?.isHidden ?? false
                let size = Int64(values?.fileSize ?? 0)
                let fileMtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                let ext = fileURL.pathExtension
                let entry = MetadataIndex.IndexedEntry(
                    path: fileURL.path,
                    parent: dir.path,
                    name: fileURL.lastPathComponent,
                    extension_: ext,
                    isDirectory: isDir,
                    isHidden: isHidden,
                    size: size,
                    mtime: fileMtime
                )
                entries.append(entry)
                if isDir {
                    stack.append(fileURL)
                }
            }

            if let mtime = directoryMTime(dir) {
                MetadataIndex.shared.replaceChildren(parentPath: dir.path, entries: entries, directoryMTime: mtime)
            }
        }
    }
    
    private func directoryMTime(_ url: URL) -> TimeInterval? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate?.timeIntervalSince1970
    }
}
