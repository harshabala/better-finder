import Foundation
import AppKit
import Darwin

/// Manages trash operations using NSWorkspace
public final class TrashManager {
    public static let shared = TrashManager()
    
    private var originalPaths: [URL: URL] = [:]
    private let lock = NSLock()
    
    private init() {}
    
    /// Move files to Trash
    /// - Parameter urls: Files to trash
    /// - Returns: URLs of items in Trash, or nil if failed
    @discardableResult
    public func moveToTrash(_ urls: [URL]) async -> [URL]? {
        guard !urls.isEmpty else { return [] }
        
        return await withCheckedContinuation { continuation in
            var trashedURLs: [URL] = []
            var errors: [Error] = []
            
            for url in urls {
                do {
                    var resultingURL: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
                    if let trashed = resultingURL as URL? {
                        lock.lock()
                        originalPaths[trashed] = url
                        lock.unlock()
                        trashedURLs.append(trashed)
                    }
                } catch {
                    errors.append(error)
                    AppLogger.shared.error(
                        "Failed to move item to trash",
                        category: .fileOperations,
                        metadata: [
                            "path": url.path,
                            "error": error.localizedDescription
                        ]
                    )
                }
            }
            
            continuation.resume(returning: errors.isEmpty ? trashedURLs : nil)
        }
    }
    
    /// Move single file to Trash
    @discardableResult
    public func moveToTrash(_ url: URL) async -> URL? {
        let result = await moveToTrash([url])
        return result?.first
    }
    
    func trashBatch(_ urls: [URL]) async -> BatchOperationResult {
        let operations = urls.map { BatchOperationType.trash(url: $0) }
        return await FileOperationQueue.shared.execute(operations: operations, parallel: true)
    }
    
    /// Open Trash folder in Finder
    public func openTrash() {
        let trashURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
        NSWorkspace.shared.open(trashURL)
    }
    
    /// Empty the Trash (requires user confirmation via Finder)
    public func emptyTrash() {
        // AppleScript to empty trash with confirmation
        let script = """
        tell application "Finder"
            empty trash
        end tell
        """
        
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
            if let error = error {
                AppLogger.shared.error(
                    "Finder empty trash AppleScript failed",
                    category: .fileOperations,
                    metadata: ["error": error.description]
                )
            }
        }
    }
    
    /// Get Trash URL
    public var trashURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
    }
    
    /// Check if file is in Trash
    public func isInTrash(_ url: URL) -> Bool {
        url.path.contains("/.Trash/")
    }

    /// Restore file from Trash to original location
    /// - Parameter url: URL of item in Trash
    /// - Returns: true if restore succeeded
    public func restoreFromTrash(_ url: URL) async -> Bool {
        guard isInTrash(url) else { return false }

        guard let originalPath = getOriginalPath(for: url) else {
            return false
        }

        return await withCheckedContinuation { continuation in
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: originalPath.path) {
                    try fm.removeItem(at: originalPath)
                }
                try fm.moveItem(at: url, to: originalPath)
                self.lock.lock()
                self.originalPaths.removeValue(forKey: url)
                self.lock.unlock()
                continuation.resume(returning: true)
            } catch {
                AppLogger.shared.error(
                    "Failed to restore from trash",
                    category: .fileOperations,
                    metadata: [
                        "trashPath": url.path,
                        "originalPath": originalPath.path,
                        "error": error.localizedDescription
                    ]
                )
                continuation.resume(returning: false)
            }
        }
    }

    private func getOriginalPath(for url: URL) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return originalPaths[url]
    }
}
