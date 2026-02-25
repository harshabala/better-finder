import Foundation

/// Tracks progress of file operations (copy, move, delete)
public final class FileOperationProgress: ObservableObject {
    public enum OperationType: String {
        case copy = "Copying"
        case move = "Moving"
        case delete = "Deleting"
    }
    
    public struct Item {
        public let source: URL
        public let destination: URL?
        public var bytesCompleted: Int64 = 0
        public var totalBytes: Int64
        public var isComplete: Bool = false
        
        public init(source: URL, destination: URL?, bytesCompleted: Int64 = 0, totalBytes: Int64, isComplete: Bool = false) {
            self.source = source
            self.destination = destination
            self.bytesCompleted = bytesCompleted
            self.totalBytes = totalBytes
            self.isComplete = isComplete
        }
    }
    
    @Published public var operationType: OperationType
    @Published public var items: [Item]
    @Published public var currentIndex: Int = 0
    @Published public var totalBytesCompleted: Int64 = 0
    @Published public var totalBytes: Int64 = 0
    @Published public var isCancelled: Bool = false
    @Published public var isComplete: Bool = false
    @Published public var error: Error?
    
    public var currentItem: Item? {
        guard currentIndex >= 0 && currentIndex < items.count else { return nil }
        return items[currentIndex]
    }
    
    public var overallProgress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(totalBytesCompleted) / Double(totalBytes)
    }
    
    public var currentFileName: String {
        currentItem?.source.lastPathComponent ?? ""
    }
    
    public var statusText: String {
        "\(operationType.rawValue) \(currentIndex + 1) of \(items.count)"
    }
    
    public init(operationType: OperationType, items: [Item]) {
        self.operationType = operationType
        self.items = items
        self.totalBytes = items.reduce(0) { $0 + $1.totalBytes }
    }
    
    public func updateProgress(itemIndex: Int, bytesCompleted: Int64) {
        guard itemIndex >= 0 && itemIndex < items.count else { return }
        items[itemIndex].bytesCompleted = bytesCompleted
        totalBytesCompleted = items.reduce(0) { $0 + $1.bytesCompleted }
    }
    
    public func markItemComplete(at index: Int) {
        guard index >= 0 && index < items.count else { return }
        items[index].isComplete = true
        currentIndex = index + 1
        if currentIndex >= items.count {
            isComplete = true
        }
    }
    
    public func cancel() {
        isCancelled = true
    }
}
