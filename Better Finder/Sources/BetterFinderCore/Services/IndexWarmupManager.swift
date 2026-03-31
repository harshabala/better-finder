import Foundation

class IndexWarmupManager {
    
    static let shared = IndexWarmupManager()
    
    private var isWarmedUp = false
    
    private init() {}
    
    func warmup() async {
        guard !isWarmedUp else { return }
        
        await Task.detached(priority: .background) {
            AppLogger.shared.info("Starting index warmup", category: .indexing)
            
            let startTime = Date()
            
            do {
                let index = try MetadataIndex.shared
                index.wait()
                _ = index.ftsSearch(query: "", limit: 1)
                
                self.isWarmedUp = true
                
                let duration = Date().timeIntervalSince(startTime)
                AppLogger.shared.info("Index warmup completed in \(duration)s", category: .indexing)
            } catch {
                AppLogger.shared.error("Index warmup failed: \(error)", category: .indexing)
            }
        }.value
    }
    
    func resetWarmupState() {
        isWarmedUp = false
    }
}
