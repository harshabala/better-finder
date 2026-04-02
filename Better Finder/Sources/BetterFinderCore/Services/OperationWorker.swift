import Foundation
import Combine

class OperationWorker: ObservableObject {
    
    static let shared = OperationWorker()
    
    @Published private(set) var isProcessing = false
    @Published private(set) var currentOperation: BatchOperationItem?
    @Published private(set) var currentFileURL: URL?
    @Published private(set) var progress: Double = 0
    @Published private(set) var completedCount: Int = 0
    @Published private(set) var totalCount: Int = 0
    @Published private(set) var isPaused = false
    @Published private(set) var result: BatchOperationResult?
    
    private let operationQueue = OperationQueue()
    private var pendingOperations: [BatchOperationItem] = []
    private var activeOperations: [UUID: Task<Void, Never>] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var maxConcurrentOperations = 3
    private var operationErrors: [FileOperationError] = []
    
    private static let largeFileThreshold: Int64 = 10 * 1024 * 1024
    private static let bufferSize = 1024 * 1024
    
    private init() {
        operationQueue.maxConcurrentOperationCount = maxConcurrentOperations
        operationQueue.qualityOfService = .userInitiated
    }
    
    func setConcurrency(_ count: Int) {
        maxConcurrentOperations = count
        operationQueue.maxConcurrentOperationCount = count
    }
    
    func start(with operations: [BatchOperationType]) {
        guard !isProcessing else { return }
        
        isProcessing = true
        isPaused = false
        progress = 0
        completedCount = 0
        totalCount = operations.count
        result = nil
        pendingOperations = operations.map { BatchOperationItem(type: $0) }
        
        executeNextBatch()
    }
    
    func pause() {
        isPaused = true
        operationQueue.isSuspended = true
    }
    
    func resume() {
        isPaused = false
        operationQueue.isSuspended = false
        executeNextBatch()
    }
    
    func cancel(id: UUID) {
        if let task = activeOperations[id] {
            task.cancel()
            activeOperations.removeValue(forKey: id)
            updateItemStatus(id: id, status: .cancelled)
        }
        
        if let index = pendingOperations.firstIndex(where: { $0.id == id }) {
            pendingOperations.remove(at: index)
        }
        
        updateProgress()
    }
    
    func cancelAll() {
        for (_, task) in activeOperations {
            task.cancel()
        }
        activeOperations.removeAll()
        pendingOperations.removeAll()
        operationQueue.cancelAllOperations()
        isProcessing = false
        currentOperation = nil
        currentFileURL = nil
    }
    
    private func executeNextBatch() {
        guard !isPaused else { return }
        guard !pendingOperations.isEmpty else {
            if activeOperations.isEmpty {
                finishProcessing()
            }
            return
        }
        
        while activeOperations.count < maxConcurrentOperations && !pendingOperations.isEmpty {
            let operation = pendingOperations.removeFirst()
            executeOperation(operation)
        }
    }
    
    private func executeOperation(_ item: BatchOperationItem) {
        updateItemStatus(id: item.id, status: .running)
        
        let task = Task { [weak self] in
            guard let self = self else { return }
            
            await MainActor.run {
                self.currentOperation = item
                self.currentFileURL = self.urlForOperation(item.type)
            }
            
            let status = await self.performOperation(item)
            
            await MainActor.run {
                self.updateItemStatus(id: item.id, status: status)
                self.completedCount += 1
                self.activeOperations.removeValue(forKey: item.id)
                self.updateProgress()
                self.executeNextBatch()
            }
        }
        
        activeOperations[item.id] = task
    }
    
    private func performOperation(_ item: BatchOperationItem) async -> BatchOperationItem.Status {
        switch item.type {
        case .move(let source, let destination):
            return await performMove(source: source, dest: destination)
        case .copy(let source, let destination):
            return await performCopy(source: source, dest: destination)
        case .trash(let url):
            return await performTrash(url: url)
        case .rename(let url, let newName):
            return await performRename(url: url, newName: newName)
        }
    }
    
    private func performMove(source: URL, dest: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.moveItem(at: source, to: dest)
            return .completed
        } catch {
            let error = FileOperationError.move(source: source, destination: dest, underlying: error)
            operationErrors.append(error)
            logOperationError(error)
            return .failed
        }
    }
    
    private func performCopy(source: URL, dest: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.copyItem(at: source, to: dest)
            return .completed
        } catch {
            let error = FileOperationError.copy(source: source, destination: dest, underlying: error)
            operationErrors.append(error)
            logOperationError(error)
            return .failed
        }
    }
    
    private func performTrash(url: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return .completed
        } catch {
            let error = FileOperationError.trash(url: url, underlying: error)
            operationErrors.append(error)
            logOperationError(error)
            return .failed
        }
    }
    
    private func performRename(url: URL, newName: String) async -> BatchOperationItem.Status {
        let newURL = url.deletingLastPathComponent().appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
            return .completed
        } catch {
            let error = FileOperationError.rename(url: url, newName: newName, underlying: error)
            operationErrors.append(error)
            logOperationError(error)
            return .failed
        }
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
    
    private func urlForOperation(_ type: BatchOperationType) -> URL? {
        switch type {
        case .move(let source, _):
            return source
        case .copy(let source, _):
            return source
        case .trash(let url):
            return url
        case .rename(let url, _):
            return url
        }
    }
    
    private func updateItemStatus(id: UUID, status: BatchOperationItem.Status) {
        if let index = pendingOperations.firstIndex(where: { $0.id == id }) {
            pendingOperations[index].status = status
        }
    }
    
    private func updateProgress() {
        guard totalCount > 0 else {
            progress = 0
            return
        }
        progress = Double(completedCount) / Double(totalCount)
        
        if completedCount >= totalCount && activeOperations.isEmpty {
            finishProcessing()
        }
    }
    
    private func finishProcessing() {
        isProcessing = false
        currentOperation = nil
        currentFileURL = nil
        
        let successCount = completedCount - operationErrors.count
        result = BatchOperationResult(
            successCount: max(0, successCount),
            failureCount: operationErrors.count,
            cancelledCount: 0,
            duration: 0,
            errors: operationErrors
        )
        operationErrors.removeAll()
    }
}
