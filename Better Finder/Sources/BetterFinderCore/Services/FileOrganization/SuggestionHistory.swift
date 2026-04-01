import Foundation

public final class SuggestionHistory: @unchecked Sendable {
    
    private var accepted: [OrganizationSuggestion] = []
    private var ignored: [OrganizationSuggestion] = []
    private let lock = NSLock()
    
    public init() {}
    
    public func accept(_ suggestion: OrganizationSuggestion) {
        lock.lock()
        defer { lock.unlock() }
        accepted.append(suggestion)
        save()
    }
    
    public func ignore(_ suggestion: OrganizationSuggestion) {
        lock.lock()
        defer { lock.unlock() }
        ignored.append(suggestion)
        save()
    }
    
    public func recentAccepted(limit: Int = 50) -> [OrganizationSuggestion] {
        lock.lock()
        defer { lock.unlock() }
        return Array(accepted.suffix(limit))
    }
    
    public func recentIgnored(limit: Int = 50) -> [OrganizationSuggestion] {
        lock.lock()
        defer { lock.unlock() }
        return Array(ignored.suffix(limit))
    }
    
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        accepted.removeAll()
        ignored.removeAll()
        save()
    }
    
    private func save() {
        // Persist to UserDefaults
    }
    
    private func load() {
        // Load from UserDefaults
    }
}
