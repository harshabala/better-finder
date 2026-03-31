import Foundation

enum BatchOperationType {
    case move(source: URL, destination: URL)
    case copy(source: URL, destination: URL)
    case trash(url: URL)
    case rename(url: URL, newName: String)
}

struct BatchOperationItem: Identifiable {
    let id: UUID
    let type: BatchOperationType
    var status: Status
    var progress: Double
    var error: Error?
    
    enum Status {
        case pending
        case running
        case completed
        case failed
        case cancelled
    }
    
    init(type: BatchOperationType) {
        self.id = UUID()
        self.type = type
        self.status = .pending
        self.progress = 0
        self.error = nil
    }
}

struct BatchOperationResult {
    let successCount: Int
    let failureCount: Int
    let cancelledCount: Int
    let duration: TimeInterval
}
