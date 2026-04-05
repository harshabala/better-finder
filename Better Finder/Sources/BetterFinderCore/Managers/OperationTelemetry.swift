import Foundation

public class OperationTelemetry {
    public static let shared = OperationTelemetry()
    
    public enum OperationType: String, Codable {
        case copy = "fileop.copy"
        case move = "fileop.move"
        case rename = "fileop.rename"
        case trash = "fileop.trash"
        case undo = "fileop.undo"
        case redo = "fileop.redo"
    }
    
    public struct Event: Codable {
        public let name: String
        public let timestamp: Date
        public let success: Bool
        public let durationMs: Double
        public let sourcePath: String?
        public let destPath: String?
        
        public init(type: OperationType, success: Bool, durationMs: Double, sourcePath: String? = nil, destPath: String? = nil) {
            self.name = type.rawValue
            self.timestamp = Date()
            self.success = success
            self.durationMs = durationMs
            self.sourcePath = sourcePath
            self.destPath = destPath
        }
    }
    
    /// WARNING: Calling this method clears all accumulated events!
    /// Use only at end of benchmark/synthetic runs where you want batch metrics.
    /// Returns `nil` when no events have been recorded.
    public func successRate() -> Double? {
        let all = flush()
        guard !all.isEmpty else { return nil }
        let successful = all.filter { $0.success }.count
        return Double(successful) / Double(all.count)
    }
    
    /// WARNING: This method clears all accumulated events!
    public func flush() -> [Event] {
        var result: [Event] = []
        queue.sync {
            result = events
            events.removeAll()
        }
        return result
    }
    
    public func record(type: OperationType, success: Bool, durationMs: Double, sourcePath: String? = nil, destPath: String? = nil) {
        let event = Event(type: type, success: success, durationMs: durationMs, sourcePath: sourcePath, destPath: destPath)
        queue.async { [weak self] in
            self?.events.append(event)
        }
    }
    
    /// Helper for wrapping file operations with timing (non-throwing)
    public func measure<T>(type: OperationType, sourcePath: String? = nil, destPath: String? = nil, operation: () -> T) -> T {
        let start = Date()
        let result = operation()
        let durationMs = Date().timeIntervalSince(start) * 1000
        record(type: type, success: true, durationMs: durationMs, sourcePath: sourcePath, destPath: destPath)
        return result
    }
    
    /// Helper for wrapping throwing operations with timing
    public func measureThrowing<T>(type: OperationType, sourcePath: String? = nil, destPath: String? = nil, operation: () throws -> T) throws -> T {
        let start = Date()
        do {
            let result = try operation()
            let durationMs = Date().timeIntervalSince(start) * 1000
            record(type: type, success: true, durationMs: durationMs, sourcePath: sourcePath, destPath: destPath)
            return result
        } catch {
            let durationMs = Date().timeIntervalSince(start) * 1000
            record(type: type, success: false, durationMs: durationMs, sourcePath: sourcePath, destPath: destPath)
            throw error
        }
    }
    
    private let queue = DispatchQueue(label: "com.betterfinder.oplog")
    private var events: [Event] = []
    
    private init() {}
}
