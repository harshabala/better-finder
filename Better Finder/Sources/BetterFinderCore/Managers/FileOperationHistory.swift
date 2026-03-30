import Foundation

/// Manages undo/redo for file operations
public final class FileOperationHistory {
    public static let shared = FileOperationHistory()
    
    public enum Operation {
        case move(source: URL, destination: URL)
        case copy(source: URL, destination: URL)
        case trash(original: URL, trashedURL: URL)
        case rename(original: URL, renamed: URL)
    }
    
    private var undoStack: [Operation] = []
    private var redoStack: [Operation] = []
    private let maxHistory = 50
    
    private init() {}
    
    /// Record an operation for undo
    public func record(_ operation: Operation) {
        undoStack.append(operation)
        if undoStack.count > maxHistory {
            undoStack.removeFirst()
        }
        redoStack.removeAll() // Clear redo when new action is performed
    }
    
    /// Undo the last operation
    @discardableResult
    public func undo() async -> Bool {
        guard let operation = undoStack.popLast() else { return false }
        
        let success: Bool
        switch operation {
        case .move(let source, let destination):
            // Move back
            success = await moveFile(from: destination, to: source)
            if success { redoStack.append(operation) }
            
        case .copy(_, let destination):
            // Delete the copy
            success = await deleteFile(destination)
            if success { redoStack.append(operation) }
            
        case .trash(let original, let trashedURL):
            // Move from trash back to original
            success = await moveFile(from: trashedURL, to: original)
            if success { redoStack.append(operation) }
            
        case .rename(let original, let renamed):
            // Rename back
            success = await moveFile(from: renamed, to: original)
            if success { redoStack.append(operation) }
        }
        
        return success
    }
    
    /// Redo the last undone operation
    @discardableResult
    public func redo() async -> Bool {
        guard let operation = redoStack.popLast() else { return false }
        
        let success: Bool
        switch operation {
        case .move(let source, let destination):
            success = await moveFile(from: source, to: destination)
            if success { undoStack.append(operation) }
            
        case .copy(let source, let destination):
            success = await copyFile(from: source, to: destination)
            if success { undoStack.append(operation) }
            
        case .trash(let original, _):
            if let trashedURL = await TrashManager.shared.moveToTrash(original) {
                undoStack.append(.trash(original: original, trashedURL: trashedURL))
                success = true
            } else {
                success = false
            }
            
        case .rename(let original, let renamed):
            success = await moveFile(from: original, to: renamed)
            if success { undoStack.append(operation) }
        }
        
        return success
    }
    
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    
    public var undoActionName: String? {
        guard let op = undoStack.last else { return nil }
        switch op {
        case .move: return "Undo Move"
        case .copy: return "Undo Copy"
        case .trash: return "Undo Trash"
        case .rename: return "Undo Rename"
        }
    }
    
    public var redoActionName: String? {
        guard let op = redoStack.last else { return nil }
        switch op {
        case .move: return "Redo Move"
        case .copy: return "Redo Copy"
        case .trash: return "Redo Trash"
        case .rename: return "Redo Rename"
        }
    }
    
    // MARK: - Private Helpers
    private func moveFile(from source: URL, to destination: URL) async -> Bool {
        do {
            try FileManager.default.moveItem(at: source, to: destination)
            return true
        } catch {
            AppLogger.shared.error(
                "Undo/redo move failed",
                category: .fileOperations,
                metadata: [
                    "source": source.path,
                    "destination": destination.path,
                    "error": error.localizedDescription
                ]
            )
            return false
        }
    }
    
    private func copyFile(from source: URL, to destination: URL) async -> Bool {
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            return true
        } catch {
            AppLogger.shared.error(
                "Undo/redo copy failed",
                category: .fileOperations,
                metadata: [
                    "source": source.path,
                    "destination": destination.path,
                    "error": error.localizedDescription
                ]
            )
            return false
        }
    }
    
    private func deleteFile(_ url: URL) async -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            AppLogger.shared.error(
                "Undo/redo delete failed",
                category: .fileOperations,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return false
        }
    }
}
