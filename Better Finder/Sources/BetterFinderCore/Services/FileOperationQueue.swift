import Foundation
import Combine
import AppKit

public class FileOperationQueue: ObservableObject {
    
    @available(*, deprecated, message: "Use dependency injection or ServiceLocator.resolve(FileOperationQueue.self) instead")
    public static let shared = FileOperationQueue()
    
    @Published public private(set) var items: [BatchOperationItem] = []
    @Published public var isRunning = false

    private var operationErrors: [FileOperationError] = []
    private let errorsLock = NSLock()
    private let cancellationLock = NSLock()
    private var cancelledOperationIDs = Set<UUID>()
    
    public init() {
    }
    
    public func enqueue(_ operations: [BatchOperationType]) -> [UUID] {
        let items = operations.map { BatchOperationItem(type: $0) }
        self.items.append(contentsOf: items)
        return items.map(\.id)
    }
    
    public func enqueueSingle(_ operation: BatchOperationType) -> UUID {
        let item = BatchOperationItem(type: operation)
        self.items.append(item)
        return item.id
    }
    
    public func cancel(id: UUID) {
        addCancelledOperationID(id)

        if let index = items.firstIndex(where: { $0.id == id }) {
            if items[index].status == .pending {
                items[index].status = .cancelled
            }
        }
    }
    
    public func cancelAll() {
        addCancelledOperationIDs(items.map(\.id))

        for index in items.indices {
            if items[index].status == .pending {
                items[index].status = .cancelled
            }
        }
    }

    public func clearItems() {
        items.removeAll()
        clearCancelledOperationIDs()
    }

    public func execute(operations: [BatchOperationType], parallel: Bool = true) async -> BatchOperationResult {
        await runBatch(operations: operations, parallel: parallel, resolver: nil, parentWindow: nil)
    }
    
    func executeWithConflictResolution(
        operations: [BatchOperationType],
        parallel: Bool = true,
        parentWindow: NSWindow? = nil
    ) async -> BatchOperationResult {
        let resolver = FileConflictResolver()
        return await executeWithResolver(resolver, operations: operations, parallel: parallel, parentWindow: parentWindow)
    }
    
    func executeWithResolver(
        _ resolver: FileConflictResolver,
        operations: [BatchOperationType],
        parallel: Bool = true,
        parentWindow: NSWindow? = nil
    ) async -> BatchOperationResult {
        let result = await runBatch(
            operations: operations,
            parallel: parallel,
            resolver: resolver,
            parentWindow: parentWindow
        )
        await resolver.reset()
        return result
    }

    private func runBatch(
        operations: [BatchOperationType],
        parallel: Bool,
        resolver: FileConflictResolver?,
        parentWindow: NSWindow?
    ) async -> BatchOperationResult {
        let startTime = Date()
        let batchItems = operations.map { BatchOperationItem(type: $0) }

        clearCancelledOperationIDs()
        clearOperationErrors()

        await MainActor.run {
            self.items = batchItems
            self.isRunning = true
        }

        var successCount = 0
        var failureCount = 0
        var cancelledCount = 0

        if parallel {
            let results = await withTaskGroup(
                of: (status: BatchOperationItem.Status, error: FileOperationError?).self,
                returning: [(status: BatchOperationItem.Status, error: FileOperationError?)].self
            ) { group in
                for item in batchItems {
                    group.addTask {
                        await self.executeBatchItem(
                            item,
                            resolver: resolver,
                            parentWindow: parentWindow
                        )
                    }
                }

                var collectedResults: [(status: BatchOperationItem.Status, error: FileOperationError?)] = []
                for await result in group {
                    collectedResults.append(result)
                }
                return collectedResults
            }

            for result in results {
                switch result.status {
                case .completed:
                    successCount += 1
                case .failed:
                    failureCount += 1
                case .cancelled:
                    cancelledCount += 1
                case .pending, .running:
                    break
                }
                if let error = result.error {
                    appendOperationError(error)
                }
            }
        } else {
            for item in batchItems {
                let result = await executeBatchItem(
                    item,
                    resolver: resolver,
                    parentWindow: parentWindow
                )
                switch result.status {
                case .completed:
                    successCount += 1
                case .failed:
                    failureCount += 1
                case .cancelled:
                    cancelledCount += 1
                case .pending, .running:
                    break
                }
                if let error = result.error {
                    appendOperationError(error)
                }
            }
        }

        let duration = Date().timeIntervalSince(startTime)
        let errors = drainOperationErrors()
        await MainActor.run {
            self.isRunning = false
        }

        return BatchOperationResult(
            successCount: successCount,
            failureCount: failureCount,
            cancelledCount: cancelledCount,
            duration: duration,
            errors: errors
        )
    }

    private func executeBatchItem(
        _ item: BatchOperationItem,
        resolver: FileConflictResolver?,
        parentWindow: NSWindow?
    ) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        if isCancelled(id: item.id) {
            await updateItem(id: item.id, status: .cancelled)
            return (.cancelled, nil)
        }

        await updateItem(id: item.id, status: .running)

        if isCancelled(id: item.id) {
            await updateItem(id: item.id, status: .cancelled)
            return (.cancelled, nil)
        }

        let result: (status: BatchOperationItem.Status, error: FileOperationError?)
        if let resolver {
            result = await executeOperationWithResolver(resolver, item: item, parentWindow: parentWindow)
        } else {
            result = await executeOperation(item)
        }

        await updateItem(id: item.id, status: result.status, error: result.error)
        return result
    }
    
    private func executeOperation(_ item: BatchOperationItem) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        switch item.type {
        case .move(let source, let dest):
            return await performMove(source: source, dest: dest)
        case .copy(let source, let dest):
            return await performCopy(source: source, dest: dest)
        case .trash(let url):
            return await performTrash(url: url)
        case .rename(let url, let newName):
            return await performRename(url: url, newName: newName)
        }
    }
    
    private func executeOperationWithResolver(
        _ resolver: FileConflictResolver,
        item: BatchOperationItem,
        parentWindow: NSWindow?
    ) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        if isCancelled(id: item.id) {
            return (.cancelled, nil)
        }

        switch item.type {
        case .move(let source, let dest):
            if let conflict = checkForConflict(source: source, destination: dest) {
                let resolution = await resolver.resolve(conflict: conflict, parentWindow: parentWindow)
                if isCancelled(id: item.id) {
                    return (.cancelled, nil)
                }
                switch resolution {
                case .skip, .skipAll:
                    return (.cancelled, nil)
                case .replace, .replaceAll:
                    return await performMove(source: source, dest: dest)
                case .rename:
                    return await performRenameWithConflict(source: source, dest: dest)
                case .cancelBatch:
                    cancelAll()
                    return (.cancelled, nil)
                }
            }
            return await performMove(source: source, dest: dest)
            
        case .copy(let source, let dest):
            if let conflict = checkForConflict(source: source, destination: dest) {
                let resolution = await resolver.resolve(conflict: conflict, parentWindow: parentWindow)
                if isCancelled(id: item.id) {
                    return (.cancelled, nil)
                }
                switch resolution {
                case .skip, .skipAll:
                    return (.cancelled, nil)
                case .replace, .replaceAll:
                    return await performCopy(source: source, dest: dest)
                case .rename:
                    return await performCopyWithRename(source: source, dest: dest)
                case .cancelBatch:
                    cancelAll()
                    return (.cancelled, nil)
                }
            }
            return await performCopy(source: source, dest: dest)
            
        case .trash(let url):
            return await performTrash(url: url)
            
        case .rename(let url, let newName):
            return await performRename(url: url, newName: newName)
        }
    }

    private func isCancelled(id: UUID) -> Bool {
        cancellationLock.lock()
        defer { cancellationLock.unlock() }
        return cancelledOperationIDs.contains(id)
    }

    private func addCancelledOperationID(_ id: UUID) {
        cancellationLock.lock()
        cancelledOperationIDs.insert(id)
        cancellationLock.unlock()
    }

    private func addCancelledOperationIDs(_ ids: [UUID]) {
        cancellationLock.lock()
        cancelledOperationIDs.formUnion(ids)
        cancellationLock.unlock()
    }

    private func clearCancelledOperationIDs() {
        cancellationLock.lock()
        cancelledOperationIDs.removeAll()
        cancellationLock.unlock()
    }

    private func updateItem(
        id: UUID,
        status: BatchOperationItem.Status,
        error: FileOperationError? = nil
    ) async {
        await MainActor.run {
            guard let index = self.items.firstIndex(where: { $0.id == id }) else { return }
            self.items[index].status = status
            self.items[index].progress = status == .completed ? 1 : self.items[index].progress
            if let error {
                self.items[index].error = error
            }
        }
    }

    private func appendOperationError(_ error: FileOperationError) {
        errorsLock.lock()
        operationErrors.append(error)
        errorsLock.unlock()
    }

    private func drainOperationErrors() -> [FileOperationError] {
        errorsLock.lock()
        let errors = operationErrors
        operationErrors.removeAll()
        errorsLock.unlock()
        return errors
    }

    private func clearOperationErrors() {
        errorsLock.lock()
        operationErrors.removeAll()
        errorsLock.unlock()
    }
    
    private func checkForConflict(source: URL, destination: URL) -> FileConflict? {
        let fm = FileManager.default
        
        guard fm.fileExists(atPath: destination.path) else {
            return nil
        }
        
        let sourceAttrs = try? fm.attributesOfItem(atPath: source.path)
        let destAttrs = try? fm.attributesOfItem(atPath: destination.path)
        
        let sourceSize = sourceAttrs?[.size] as? Int64 ?? 0
        let destSize = destAttrs?[.size] as? Int64 ?? 0
        let sourceDate = sourceAttrs?[.modificationDate] as? Date ?? Date()
        let destDate = destAttrs?[.modificationDate] as? Date ?? Date()
        
        return FileConflict(
            source: source,
            destination: destination,
            sourceSize: sourceSize,
            destSize: destSize,
            sourceDate: sourceDate,
            destDate: destDate
        )
    }
    
    public func performMove(source: URL, dest: URL) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        let start = Date()
        do {
            try FileManager.default.moveItem(at: source, to: dest)
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .move, success: true, durationMs: durationMs, sourcePath: source.path, destPath: dest.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.move", durationMs: durationMs, context: ["success": "true", "source": source.path, "dest": dest.path])
            return (.completed, nil)
        } catch {
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .move, success: false, durationMs: durationMs, sourcePath: source.path, destPath: dest.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.move", durationMs: durationMs, status: "error", context: ["success": "false", "source": source.path, "dest": dest.path])
            let error = FileOperationError.move(source: source, destination: dest, underlying: error)
            logOperationError(error)
            return (.failed, error)
        }
    }

    public func performCopy(source: URL, dest: URL) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        let start = Date()
        do {
            try FileManager.default.copyItem(at: source, to: dest)
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .copy, success: true, durationMs: durationMs, sourcePath: source.path, destPath: dest.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.copy", durationMs: durationMs, context: ["success": "true", "source": source.path, "dest": dest.path])
            return (.completed, nil)
        } catch {
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .copy, success: false, durationMs: durationMs, sourcePath: source.path, destPath: dest.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.copy", durationMs: durationMs, status: "error", context: ["success": "false", "source": source.path, "dest": dest.path])
            let error = FileOperationError.copy(source: source, destination: dest, underlying: error)
            logOperationError(error)
            return (.failed, error)
        }
    }

    public func performTrash(url: URL) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        let start = Date()
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .trash, success: true, durationMs: durationMs, sourcePath: url.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.trash", durationMs: durationMs, context: ["success": "true", "url": url.path])
            return (.completed, nil)
        } catch {
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .trash, success: false, durationMs: durationMs, sourcePath: url.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.trash", durationMs: durationMs, status: "error", context: ["success": "false", "url": url.path])
            let error = FileOperationError.trash(url: url, underlying: error)
            logOperationError(error)
            return (.failed, error)
        }
    }

    public func performRename(url: URL, newName: String) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        let newURL = url.deletingLastPathComponent().appendingPathComponent(newName)
        let start = Date()
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .rename, success: true, durationMs: durationMs, sourcePath: url.path, destPath: newURL.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.rename", durationMs: durationMs, context: ["success": "true", "source": url.path, "dest": newURL.path])
            return (.completed, nil)
        } catch {
            let durationMs = Date().timeIntervalSince(start) * 1000
            OperationTelemetry.shared.record(type: .rename, success: false, durationMs: durationMs, sourcePath: url.path, destPath: newURL.path)
            PerformanceTelemetry.shared.recordEvent("fileOperation.rename", durationMs: durationMs, status: "error", context: ["success": "false", "source": url.path, "dest": newURL.path])
            let error = FileOperationError.rename(url: url, newName: newName, underlying: error)
            logOperationError(error)
            return (.failed, error)
        }
    }
    
    private func performCopyWithRename(source: URL, dest: URL) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        let baseName = dest.deletingPathExtension().lastPathComponent
        let ext = dest.pathExtension
        let directory = dest.deletingLastPathComponent()
        
        var counter = 1
        var newName: String
        var newDest: URL
        
        repeat {
            if ext.isEmpty {
                newName = "\(baseName) (\(counter))"
            } else {
                newName = "\(baseName) (\(counter)).\(ext)"
            }
            newDest = directory.appendingPathComponent(newName)
            counter += 1
        } while FileManager.default.fileExists(atPath: newDest.path)
        
        return await performCopy(source: source, dest: newDest)
    }
    
    private func performRenameWithConflict(source: URL, dest: URL) async -> (status: BatchOperationItem.Status, error: FileOperationError?) {
        let baseName = dest.deletingPathExtension().lastPathComponent
        let ext = dest.pathExtension
        let directory = dest.deletingLastPathComponent()
        
        var counter = 1
        var newName: String
        var newDest: URL
        
        repeat {
            if ext.isEmpty {
                newName = "\(baseName) (\(counter))"
            } else {
                newName = "\(baseName) (\(counter)).\(ext)"
            }
            newDest = directory.appendingPathComponent(newName)
            counter += 1
        } while FileManager.default.fileExists(atPath: newDest.path)
        
        return await performMove(source: source, dest: newDest)
    }
    
    private func logOperationError(_ error: FileOperationError) {
        var metadata: [String: String] = [
            "source": error.sourceURL?.path ?? "unknown",
            "error": error.underlyingError.localizedDescription
        ]
        if let dest = error.destinationURL {
            metadata["destination"] = dest.path
        }
        if let hint = error.recoveryHint {
            metadata["recoveryHint"] = hint
        }
        
        AppLogger.shared.error(
            "File operation failed",
            category: .fileOperations,
            metadata: metadata
        )
    }
}
