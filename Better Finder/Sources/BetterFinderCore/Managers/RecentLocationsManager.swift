import Foundation

/// Tracks recently visited folder locations
final class RecentLocationsManager {
    static let shared = RecentLocationsManager()
    
    private let maxRecents = 10
    private let userDefaultsKey = "RecentLocations"
    
    private(set) var recentLocations: [URL] = []
    
    private init() {
        loadRecents()
    }
    
    func recordVisit(to url: URL) {
        guard url.hasDirectoryPath || isDirectory(url) else {
            return
        }
        
        // Remove if already exists, then add to front
        recentLocations.removeAll { $0.path == url.path }
        recentLocations.insert(url, at: 0)
        
        // Trim to max
        if recentLocations.count > maxRecents {
            recentLocations = Array(recentLocations.prefix(maxRecents))
        }
        
        saveRecents()
        NotificationCenter.default.post(name: .recentLocationsDidChange, object: nil)
    }
    
    func clearRecents() {
        recentLocations = []
        saveRecents()
        NotificationCenter.default.post(name: .recentLocationsDidChange, object: nil)
    }
    
    private func loadRecents() {
        guard let paths = UserDefaults.standard.stringArray(forKey: userDefaultsKey) else { return }
        recentLocations = paths.compactMap { URL(fileURLWithPath: $0) }
    }
    
    private func saveRecents() {
        let paths = recentLocations.map { $0.path }
        UserDefaults.standard.set(paths, forKey: userDefaultsKey)
    }

    private func isDirectory(_ url: URL) -> Bool {
        do {
            return try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        } catch {
            AppLogger.shared.debug(
                "Recent location directory probe failed",
                category: .storage,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return false
        }
    }
}

extension Notification.Name {
    static let recentLocationsDidChange = Notification.Name("recentLocationsDidChange")
}
