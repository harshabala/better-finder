import Foundation
import Combine

class FileOperationQueue: ObservableObject {
    
    static let shared = FileOperationQueue()
    
    @Published private(set) var items: [BatchOperationItem] = []
    @Published private(set) var isRunning = false
    
    private var operationQueue = OperationQueue()
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        operationQueue.maxConcurrentOperationCount = 3
        operationQueue.qualityOfService = .userInitiated
    }
    
    func enqueue(_ operations: [BatchOperationType]) -> [UUID] {
        let ids = operations.map { _ in UUID() }
        let items = operations.map { BatchOperationItem(type: $0) }
        self.items.append(contentsOf: items)
        return ids
    }
    
    func enqueueSingle(_ operation: BatchOperationType) -> UUID {
        let item = BatchOperationItem(type: operation)
        self.items.append(item)
        return item.id
    }
    
    func cancel(id: UUID) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].status = .cancelled
        }
    }
    
    func cancelAll() {
        for index in items.indices {
            if items[index].status == .pending || items[index].status == .running {
                items[index].status = .cancelled
            }
        }
        operationQueue.cancelAllOperations()
    }
    
    func execute(operations: [BatchOperationType], parallel: Bool = true) async -> BatchOperationResult {
        isRunning = true
        defer { isRunning = false }
        
        let startTime = Date()
        let items = operations.map { BatchOperationItem(type: $0) }
        
        var successCount = 0
        var failureCount = 0
        var cancelledCount = 0
        
        if parallel {
            await withTaskGroup(of: Void.self) { group in
                for item in items {
                    group.addTask {
                        let result = await self.executeOperation(item)
                        switch result {
                        case .completed: await MainActor.run { successCount += 1 }
                        case .failed: await MainActor.run { failureCount += 1 }
                        case .cancelled: await MainActor.run { cancelledCount += 1 }
                        default: break
                        }
                    }
                }
            }
        } else {
            for item in items {
                let result = await executeOperation(item)
                switch result {
                case .completed: successCount += 1
                case .failed: failureCount += 1
                case .cancelled: cancelledCount += 1
                default: break
                }
            }
        }
        
        let duration = Date().timeIntervalSince(startTime)
        return BatchOperationResult(
            successCount: successCount,
            failureCount: failureCount,
            cancelledCount: cancelledCount,
            duration: duration
        )
    }
    
    private func executeOperation(_ item: BatchOperationItem) async -> BatchOperationItem.Status {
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
    
    private func performMove(source: URL, dest: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.moveItem(at: source, to: dest)
            return .completed
        } catch {
            return .failed
        }
    }
    
    private func performCopy(source: URL, dest: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.copyItem(at: source, to: dest)
            return .completed
        } catch {
            return .failed
        }
    }
    
    private func performTrash(url: URL) async -> BatchOperationItem.Status {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return .completed
        } catch {
            return .failed
        }
    }
    
    private func performRename(url: URL, newName: String) async -> BatchOperationItem.Status {
        let newURL = url.deletingLastPathComponent().appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
            return .completed
        } catch {
            return .failed
        }
    }
}
