import Foundation

public enum BatchOperationType {
    case move(source: URL, destination: URL)
    case copy(source: URL, destination: URL)
    case trash(url: URL)
    case rename(url: URL, newName: String)
}

public struct BatchOperationItem: Identifiable {
    public let id: UUID
    public let type: BatchOperationType
    public var status: Status
    public var progress: Double
    public var error: Error?

    public enum Status {
        case pending
        case running
        case completed
        case failed
        case cancelled
    }

    public init(type: BatchOperationType) {
        self.id = UUID()
        self.type = type
        self.status = .pending
        self.progress = 0
        self.error = nil
    }
}

public struct BatchOperationResult {
    public let successCount: Int
    public let failureCount: Int
    public let cancelledCount: Int
    public let duration: TimeInterval

    public init(successCount: Int, failureCount: Int, cancelledCount: Int, duration: TimeInterval) {
        self.successCount = successCount
        self.failureCount = failureCount
        self.cancelledCount = cancelledCount
        self.duration = duration
    }
}
