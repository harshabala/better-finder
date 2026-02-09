import Foundation
import AppKit

/// Manages trash operations using NSWorkspace
public final class TrashManager {
    public static let shared = TrashManager()
    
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
                        trashedURLs.append(trashed)
                    }
                } catch {
                    errors.append(error)
                    #if DEBUG
                    print("[TrashManager] Failed to trash \(url.lastPathComponent): \(error)")
                    #endif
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
            #if DEBUG
            if let error = error {
                print("[TrashManager] Empty trash error: \(error)")
            }
            #endif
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
}
