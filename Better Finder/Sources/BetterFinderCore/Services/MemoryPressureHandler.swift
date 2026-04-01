import Foundation
import AppKit

public class MemoryPressureHandler {
    
    public static let shared = MemoryPressureHandler()
    
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    
    private init() {}
    
    public func startMonitoring() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

        source.setEventHandler { [weak self] in
            let event = source.data
            if event.contains(.critical) {
                self?.handleCriticalMemory()
            } else if event.contains(.warning) {
                self?.handleMemoryWarning()
            }
        }

        source.setCancelHandler {
            AppLogger.shared.debug("Memory pressure monitoring cancelled", category: .system)
        }

        memoryPressureSource = source
        source.resume()

        AppLogger.shared.info("Memory pressure monitoring started", category: .system)
    }

    public func stopMonitoring() {
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
    }

    public func handleMemoryWarning() {
        AppLogger.shared.warning("Memory pressure warning received", category: .system)

        MetadataHotCache.shared.invalidateAll()
        ThumbnailManager.shared.clearMemoryCache()
    }

    public func handleCriticalMemory() {
        AppLogger.shared.warning("Critical memory pressure", category: .system)

        MetadataHotCache.shared.invalidateAll()
        ThumbnailManager.shared.clearMemoryCache()
    }
}
