import Foundation

class IndexWarmupManager {
    
    static let shared = IndexWarmupManager()
    
    private var isWarmedUp = false
    private let stateLock = NSLock()
    
    private init() {}
    
    func warmup() async {
        guard markWarmupStartedIfNeeded() else { return }

        AppLogger.shared.info("Starting index warmup", category: .indexing)

        let startTime = Date()
        let index = MetadataIndex.shared

        await Task(priority: .background) {
            index.wait()

            let warmupRoots = [
                FileManager.default.homeDirectoryForCurrentUser.path,
                FileManager.default.currentDirectoryPath,
                "/"
            ]

            for root in warmupRoots {
                let children = index.listChildren(parentPath: root, includeHidden: false)
                if !children.isEmpty {
                    _ = children.prefix(8)
                    break
                }
            }

            _ = index.ftsSearch(query: "a", limit: 8)
        }.value

        let duration = Date().timeIntervalSince(startTime)
        AppLogger.shared.info("Index warmup completed in \(duration)s", category: .indexing)
    }
    
    func resetWarmupState() {
        stateLock.lock()
        isWarmedUp = false
        stateLock.unlock()
    }

    private func markWarmupStartedIfNeeded() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }

        guard !isWarmedUp else { return false }
        isWarmedUp = true
        return true
    }
}
