import Foundation
import Combine

public struct IndexingProgressSnapshot {
    public let fractionCompleted: Double
    public let completedDirectories: Int
    public let estimatedTotalDirectories: Int
}

public final class IndexingManager {
    public static let shared = IndexingManager()
    
    private let queue = DispatchQueue(label: "BetterFinder.IndexingManager", qos: .utility)
    private let fileManager = FileManager.default
    private var isGlobalIndexing = false

    private struct ProgressState {
        var processedDirectories: Int
        var estimatedTotalDirectories: Int
        var lastPublishedFraction: Double
    }
    
    // Progress Publishing
    public let isIndexingSubject = CurrentValueSubject<Bool, Never>(false)
    public let statusSubject = CurrentValueSubject<String, Never>("Indexing idle")
    public let progressSubject = CurrentValueSubject<IndexingProgressSnapshot, Never>(
        IndexingProgressSnapshot(fractionCompleted: 0, completedDirectories: 0, estimatedTotalDirectories: 0)
    )
    
    private init() {}

    private func indexingContext(
        roots: [URL],
        includeHidden: Bool,
        extra: [String: String] = [:]
    ) -> [String: String] {
        var context: [String: String] = [
            "root_count": "\(roots.count)",
            "include_hidden": includeHidden ? "true" : "false"
        ]
        if let firstRoot = roots.first {
            context["first_root"] = firstRoot.path
        }
        extra.forEach { context[$0.key] = $0.value }
        return context
    }
    
    public func warmDirectories(_ urls: [URL], depth: Int = 2, includeHidden: Bool = false) {
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        queue.async { [weak self] in
            guard let self else { return }
            self.isIndexingSubject.send(true)
            defer {
                self.isIndexingSubject.send(false)
            }

            let unique = Array(Set(urls.map { $0.standardizedFileURL }))
                .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
                .sorted { $0.path < $1.path }

            // Skip directories that haven't changed since last index
            let stalePaths = MetadataIndex.shared.staleDirectories(among: unique.map(\.path))
            let toIndex = unique.filter { stalePaths.contains(IndexingPaths.normalize($0.path)) }

            if toIndex.isEmpty {
                AppLogger.shared.debug("All warm directories are up-to-date, skipping re-index", category: .indexing)
                return
            }

            AppLogger.shared.info("Warming \(toIndex.count)/\(unique.count) stale directories", category: .indexing)

            if NativeIndexer.shared.index(roots: toIndex, depth: depth, includeHidden: includeHidden) {
                SharedIndexMap.shared.forceReload()
                return
            }
            for url in toIndex {
                self.indexDirectory(url, depth: depth, includeHidden: includeHidden, excluded: excluded)
            }
        }
    }

    public func startGlobalIndexing(roots: [URL], includeHidden: Bool = false) {
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.isGlobalIndexing else {
                PerformanceTelemetry.shared.recordEvent(
                    "indexing.run.skipped",
                    status: "cancelled",
                    context: self.indexingContext(
                        roots: roots,
                        includeHidden: includeHidden,
                        extra: ["reason": "already_in_progress", "mode": "async"]
                    )
                )
                self.statusSubject.send("Indexing already in progress")
                return
            }
            self.isGlobalIndexing = true
            self.isIndexingSubject.send(true)
            var progress = ProgressState(
                processedDirectories: 0,
                estimatedTotalDirectories: 0,
                lastPublishedFraction: 0
            )
            self.publishProgress(&progress, status: "Indexing started")
            defer {
                self.isGlobalIndexing = false
                self.isIndexingSubject.send(false)
                self.progressSubject.send(
                    IndexingProgressSnapshot(
                        fractionCompleted: 1,
                        completedDirectories: progress.processedDirectories,
                        estimatedTotalDirectories: max(progress.estimatedTotalDirectories, progress.processedDirectories)
                    )
                )
            }
            
            let unique = Array(Set(roots.map { $0.standardizedFileURL }))
                .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
                .sorted { $0.path < $1.path }
            progress.estimatedTotalDirectories = max(1, unique.count)
                
            guard !unique.isEmpty else {
                PerformanceTelemetry.shared.recordEvent(
                    "indexing.run.skipped",
                    status: "cancelled",
                    context: self.indexingContext(
                        roots: roots,
                        includeHidden: includeHidden,
                        extra: ["reason": "no_roots", "mode": "async"]
                    )
                )
                self.statusSubject.send("No paths to index")
                return
            }

            let spanID = PerformanceTelemetry.shared.startSpan(
                "indexing.run",
                context: self.indexingContext(
                    roots: unique,
                    includeHidden: includeHidden,
                    extra: ["mode": "async"]
                )
            )
            var completionContext = self.indexingContext(
                roots: unique,
                includeHidden: includeHidden,
                extra: ["mode": "async", "engine": "native"]
            )
            defer {
                completionContext["processed_directories"] = "\(progress.processedDirectories)"
                completionContext["estimated_directories"] = "\(progress.estimatedTotalDirectories)"
                PerformanceTelemetry.shared.finishSpan(
                    spanID,
                    context: completionContext,
                    completionEventName: "indexing.run.complete"
                )
            }
            
            if !NativeIndexer.shared.index(roots: unique, depth: -1, includeHidden: includeHidden) {
                completionContext["engine"] = "swift"
                for root in unique {
                    self.indexRecursively(root, includeHidden: includeHidden, excluded: excluded, progress: &progress)
                }
            } else {
                completionContext["engine"] = "native"
                progress.processedDirectories = max(progress.processedDirectories, progress.estimatedTotalDirectories)
                self.publishProgress(&progress, status: "Indexing: native pass complete")
                SharedIndexMap.shared.forceReload()
            }
            progress.processedDirectories = max(progress.processedDirectories, progress.estimatedTotalDirectories)
            self.publishProgress(&progress, status: "Indexing complete")
            self.statusSubject.send("Indexing complete")
        }
    }

    public func runGlobalIndexingSync(roots: [URL], includeHidden: Bool = false) {
        AppLogger.shared.info(
            "Running synchronous global indexing",
            category: .indexing,
            metadata: ["root_count": "\(roots.count)"]
        )
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)
        let unique = Array(Set(roots.map { $0.standardizedFileURL }))
            .filter { !IndexingPaths.isExcluded($0.path, excluded: excluded) }
            .sorted { $0.path < $1.path }
        
        guard !unique.isEmpty else { 
            PerformanceTelemetry.shared.recordEvent(
                "indexing.run.skipped",
                status: "cancelled",
                context: indexingContext(
                    roots: roots,
                    includeHidden: includeHidden,
                    extra: ["reason": "no_roots", "mode": "sync"]
                )
            )
            AppLogger.shared.warning("Synchronous global indexing skipped because there are no eligible roots", category: .indexing)
            return 
        }

        let spanID = PerformanceTelemetry.shared.startSpan(
            "indexing.run",
            context: indexingContext(
                roots: unique,
                includeHidden: includeHidden,
                extra: ["mode": "sync"]
            )
        )
        var completionContext = indexingContext(
            roots: unique,
            includeHidden: includeHidden,
            extra: ["mode": "sync", "engine": "native"]
        )
        defer {
            PerformanceTelemetry.shared.finishSpan(
                spanID,
                context: completionContext,
                completionEventName: "indexing.run.complete"
            )
        }

        if NativeIndexer.shared.index(roots: unique, depth: -1, includeHidden: includeHidden) {
            AppLogger.shared.notice("Native indexer completed synchronous run", category: .indexing)
            SharedIndexMap.shared.forceReload()
            return
        }
        AppLogger.shared.warning("Native indexer unavailable; falling back to Swift indexer", category: .indexing)
        completionContext["engine"] = "swift"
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
        
        let urls = contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: resourceKeys,
            options: options
        )
        
        var entries: [MetadataIndex.IndexedEntry] = []
        entries.reserveCapacity(urls.count)

        for fileURL in urls {
            if IndexingPaths.isExcluded(fileURL.path, excluded: excluded) {
                continue
            }
            let values = resourceValues(for: fileURL, keys: Set(resourceKeys))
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
        var progress = ProgressState(
            processedDirectories: 0,
            estimatedTotalDirectories: 1,
            lastPublishedFraction: 0
        )
        indexRecursively(root, includeHidden: includeHidden, excluded: excluded, progress: &progress)
    }

    private func indexRecursively(_ root: URL, includeHidden: Bool, excluded: [String], progress: inout ProgressState) {
        var stack: [URL] = [root]
        progress.estimatedTotalDirectories = max(progress.estimatedTotalDirectories, 1)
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
            progress.processedDirectories += 1
            publishProgress(&progress, status: "Indexing: \(dir.lastPathComponent)")
            if IndexingPaths.isExcluded(dir.path, excluded: excluded) {
                AppLogger.shared.debug("Skipping excluded directory during indexing", category: .indexing, metadata: ["path": dir.path])
                continue
            }
            
            let urls = contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: resourceKeys,
                options: options
            )
            
            var entries: [MetadataIndex.IndexedEntry] = []
            entries.reserveCapacity(urls.count)
            
            for fileURL in urls {
                if IndexingPaths.isExcluded(fileURL.path, excluded: excluded) {
                    continue
                }
                let values = resourceValues(for: fileURL, keys: Set(resourceKeys))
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
                    progress.estimatedTotalDirectories += 1
                }
            }

            if let mtime = directoryMTime(dir) {
                MetadataIndex.shared.replaceChildren(parentPath: dir.path, entries: entries, directoryMTime: mtime)
            }
        }
    }

    private func publishProgress(_ state: inout ProgressState, status: String) {
        let total = max(state.estimatedTotalDirectories, 1)
        let rawFraction = Double(state.processedDirectories) / Double(total)
        let clampedFraction = min(1.0, max(rawFraction, state.lastPublishedFraction))
        state.lastPublishedFraction = clampedFraction
        progressSubject.send(
            IndexingProgressSnapshot(
                fractionCompleted: clampedFraction,
                completedDirectories: state.processedDirectories,
                estimatedTotalDirectories: total
            )
        )
        statusSubject.send(status)
    }
    
    private func directoryMTime(_ url: URL) -> TimeInterval? {
        do {
            return try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970
        } catch {
            AppLogger.shared.debug(
                "Failed to read directory modification time during indexing",
                category: .indexing,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }

    private func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey],
        options: FileManager.DirectoryEnumerationOptions
    ) -> [URL] {
        do {
            return try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: keys,
                options: options
            )
        } catch {
            AppLogger.shared.warning(
                "Directory enumeration failed during indexing",
                category: .indexing,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return []
        }
    }

    private func resourceValues(for url: URL, keys: Set<URLResourceKey>) -> URLResourceValues? {
        do {
            return try url.resourceValues(forKeys: keys)
        } catch {
            AppLogger.shared.debug(
                "Failed to read URL resource values during indexing",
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
