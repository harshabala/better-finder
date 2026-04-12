import Foundation

public enum BatchOperationType {
    case move(source: URL, destination: URL)
    case copy(source: URL, destination: URL)
    case trash(url: URL)
    case rename(url: URL, newName: String)
}

public enum FileOperationError: Error, LocalizedError {
    case move(source: URL, destination: URL, underlying: Error)
    case copy(source: URL, destination: URL, underlying: Error)
    case trash(url: URL, underlying: Error)
    case rename(url: URL, newName: String, underlying: Error)

    public var errorDescription: String? {
        switch self {
        case .move(let source, let dest, let error):
            return "Could not move \"\(source.lastPathComponent)\" to \"\(dest.lastPathComponent)\": \(error.localizedDescription)"
        case .copy(let source, let dest, let error):
            return "Could not copy \"\(source.lastPathComponent)\" to \"\(dest.lastPathComponent)\": \(error.localizedDescription)"
        case .trash(let url, let error):
            return "Could not move \"\(url.lastPathComponent)\" to trash: \(error.localizedDescription)"
        case .rename(let url, _, let error):
            return "Could not rename \"\(url.lastPathComponent)\": \(error.localizedDescription)"
        }
    }

    public var recoveryHint: String? {
        let nsError: NSError
        switch self {
        case .move(_, _, let err), .copy(_, _, let err), .trash(_, let err), .rename(_, _, let err):
            nsError = err as NSError
        }

        let code = Int32(nsError.code)
        switch code {
        case EACCES:
            return "Check that you have permission to access both the source and destination folders."
        case ENOENT:
            return "The file may have been deleted or moved. Check the source location."
        case EEXIST:
            return "A file with the same name already exists at the destination. Use \"Replace\" to overwrite."
        case EXDEV:
            return "Cannot move file across different volumes. Try copying instead."
        default:
            return nil
        }
    }

    public var sourceURL: URL? {
        switch self {
        case .move(let source, _, _), .copy(let source, _, _):
            return source
        case .trash(let url, _), .rename(let url, _, _):
            return url
        }
    }

    public var destinationURL: URL? {
        switch self {
        case .move(_, let dest, _), .copy(_, let dest, _):
            return dest
        default:
            return nil
        }
    }

    public var underlyingError: Error {
        switch self {
        case .move(_, _, let err), .copy(_, _, let err), .trash(_, let err), .rename(_, _, let err):
            return err
        }
    }
}

public struct BatchOperationItem: Identifiable {
    public let id: UUID
    public let type: BatchOperationType
    public var status: Status
    public var progress: Double
    public var error: FileOperationError?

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

    public var isTerminal: Bool {
        switch status {
        case .completed, .failed, .cancelled:
            return true
        case .pending, .running:
            return false
        }
    }
}

public struct BatchOperationResult {
    public let successCount: Int
    public let failureCount: Int
    public let cancelledCount: Int
    public let duration: TimeInterval
    public var errors: [FileOperationError]

    public init(successCount: Int, failureCount: Int, cancelledCount: Int, duration: TimeInterval, errors: [FileOperationError] = []) {
        self.successCount = successCount
        self.failureCount = failureCount
        self.cancelledCount = cancelledCount
        self.duration = duration
        self.errors = errors
    }
}
