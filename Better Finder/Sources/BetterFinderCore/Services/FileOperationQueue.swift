import Foundation
import Combine
import AppKit

public class FileOperationQueue: ObservableObject {
    
    @available(*, deprecated, message: "Use dependency injection or ServiceLocator.resolve(FileOperationQueue.self) instead")
    public static let shared = FileOperationQueue()
    
    @Published public private(set) var items: [BatchOperationItem] = []
    @Published public var isRunning = false
    
    private var operationQueue = OperationQueue()
    private var cancellables = Set<AnyCancellable>()
    private var operationErrors: [FileOperationError] = []
    private let errorsLock = NSLock()
    
    public init() {
        operationQueue.maxConcurrentOperationCount = 3
        operationQueue.qualityOfService = .userInitiated
    }
    
    public func enqueue(_ operations: [BatchOperationType]) -> [UUID] {
        let ids = operations.map { _ in UUID() }
        let items = operations.map { BatchOperationItem(type: $0) }
        self.items.append(contentsOf: items)
        return ids
    }
    
    public func enqueueSingle(_ operation: BatchOperationType) -> UUID {
        let item = BatchOperationItem(type: operation)
        self.items.append(item)
        return item.id
    }
    
    public func cancel(id: UUID) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].status = .cancelled
        }
    }
    
    public func cancelAll() {
        for index in items.indices {
            if items[index].status == .pending || items[index].status == .running {
                items[index].status = .cancelled
            }
        }
        operationQueue.cancelAllOperations()
    }

    public func clearItems() {
        items.removeAll()
    }

    public func execute(operations: [BatchOperationType], parallel: Bool = true) async -> BatchOperationResult {
        isRunning = true
        defer { isRunning = false }
        
        let startTime = Date()
        let items = operations.map { BatchOperationItem(type: $0) }
        operationErrors.removeAll()
        
        var successCount = 0
        var failureCount = 0
        var cancelledCount = 0
        
        if parallel {
            await withTaskGroup(of: Void.self) { group in
                for item in items {
                    group.addTask {
                        let result = await self.executeOperation(item)
                        await MainActor.run {
                            switch result.status {
                            case .completed: successCount += 1
                            case .failed: failureCount += 1
                            case .cancelled: cancelledCount += 1
                            default: break
                            }
                            if let error = result.error {
                                self.errorsLock.lock()
                                self.operationErrors.append(error)
                                self.errorsLock.unlock()
                            }
                        }
                    }
                }
            }
        } else {
            for item in items {
                let result = await executeOperation(item)
                switch result.status {
                case .completed: successCount += 1
                case .failed: failureCount += 1
                case .cancelled: cancelledCount += 1
                default: break
                }
                if let error = result.error {
                    operationErrors.append(error)
                }
            }
        }
        
        let duration = Date().timeIntervalSince(startTime)
        let errors = operationErrors
        operationErrors.removeAll()
        return BatchOperationResult(
            successCount: successCount,
            failureCount: failureCount,
            cancelledCount: cancelledCount,
            duration: duration,
            errors: errors
        )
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
        isRunning = true
        defer {
            isRunning = false
            resolver.reset()
        }
        
        let startTime = Date()
        let items = operations.map { BatchOperationItem(type: $0) }
        operationErrors.removeAll()
        
        var successCount = 0
        var failureCount = 0
        var cancelledCount = 0
        
        if parallel {
            await withTaskGroup(of: Void.self) { group in
                for item in items {
                    group.addTask {
                        let result = await self.executeOperationWithResolver(resolver, item: item, parentWindow: parentWindow)
                        await MainActor.run {
                            switch result.status {
                            case .completed: successCount += 1
                            case .failed: failureCount += 1
                            case .cancelled: cancelledCount += 1
                            default: break
                            }
                            if let error = result.error {
                                self.errorsLock.lock()
                                self.operationErrors.append(error)
                                self.errorsLock.unlock()
                            }
                        }
                    }
                }
            }
        } else {
            for item in items {
                let result = await executeOperationWithResolver(resolver, item: item, parentWindow: parentWindow)
                switch result.status {
                case .completed: successCount += 1
                case .failed: failureCount += 1
                case .cancelled: cancelledCount += 1
                default: break
                }
                if let error = result.error {
                    operationErrors.append(error)
                }
            }
        }
        
        let duration = Date().timeIntervalSince(startTime)
        let errors = operationErrors
        operationErrors.removeAll()
        return BatchOperationResult(
            successCount: successCount,
            failureCount: failureCount,
            cancelledCount: cancelledCount,
            duration: duration,
            errors: errors
        )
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
        switch item.type {
        case .move(let source, let dest):
            if let conflict = checkForConflict(source: source, destination: dest) {
                let resolution = await resolver.resolve(conflict: conflict, parentWindow: parentWindow)
                switch resolution {
                case .skip:
                    return (.cancelled, nil)
                case .replace:
                    return await performMove(source: source, dest: dest)
                case .rename:
                    return await performRenameWithConflict(source: source, dest: dest)
                }
            }
            return await performMove(source: source, dest: dest)
            
        case .copy(let source, let dest):
            if let conflict = checkForConflict(source: source, destination: dest) {
                let resolution = await resolver.resolve(conflict: conflict, parentWindow: parentWindow)
                switch resolution {
                case .skip:
                    return (.cancelled, nil)
                case .replace:
                    return await performCopy(source: source, dest: dest)
                case .rename:
                    return await performCopyWithRename(source: source, dest: dest)
                }
            }
            return await performCopy(source: source, dest: dest)
            
        case .trash(let url):
            return await performTrash(url: url)
            
        case .rename(let url, let newName):
            return await performRename(url: url, newName: newName)
        }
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
