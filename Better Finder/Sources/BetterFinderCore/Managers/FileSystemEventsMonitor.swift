import Foundation
import CoreServices

public final class FileSystemEventsMonitor {
    public static let shared = FileSystemEventsMonitor()
    
    private var stream: FSEventStreamRef?
    private var watchedPaths: [String] = []
    private let eventQueue = DispatchQueue(label: "BetterFinder.FSEvents", qos: .utility)
    public var onEvent: ((String) -> Void)?
    private var pendingPaths = Set<String>()
    private var flushWorkItem: DispatchWorkItem?
    private let flushInterval: TimeInterval = 0.35
    private let maxPendingPaths = 512
    
    private init() {}
    
    public func updateWatchedPaths(_ paths: [String]) {
        let normalized = Array(Set(paths.filter { !$0.isEmpty })).sorted()
        guard normalized != watchedPaths else { return }
        watchedPaths = normalized
        restartStream()
    }
    
    public func stop() {
        eventQueue.sync {
            flushWorkItem?.cancel()
            flushWorkItem = nil
            pendingPaths.removeAll()
        }
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
    
    private func restartStream() {
        stop()
        guard !watchedPaths.isEmpty else { return }
        
        let paths = watchedPaths as NSArray
        var context = FSEventStreamContext(
            version: 0,
            info: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents |
                                             kFSEventStreamCreateFlagNoDefer |
                                             kFSEventStreamCreateFlagUseCFTypes)
        
        let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { (_, clientCallbackInfo, numEvents, eventPaths, eventFlags, _) in
                guard let clientCallbackInfo else { return }
                let monitor = Unmanaged<FileSystemEventsMonitor>.fromOpaque(clientCallbackInfo).takeUnretainedValue()
                let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
                for path in paths {
                    monitor.handleEvent(path: path)
                }
            },
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            flags
        )
        
        guard let stream else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, eventQueue)
        FSEventStreamStart(stream)
    }
    
    private func handleEvent(path: String) {
        let normalizedPath = IndexingPaths.normalize(path)
        let normalizedParent = IndexingPaths.normalize(
            URL(fileURLWithPath: normalizedPath).deletingLastPathComponent().path
        )
        
        if pendingPaths.count < maxPendingPaths {
            pendingPaths.insert(normalizedPath)
            pendingPaths.insert(normalizedParent)
        }
        
        guard flushWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.flushPendingEvents()
        }
        flushWorkItem = work
        eventQueue.asyncAfter(deadline: .now() + flushInterval, execute: work)
    }
    
    private func flushPendingEvents() {
        let paths = pendingPaths
        pendingPaths.removeAll()
        flushWorkItem = nil
        
        for path in paths {
            MetadataIndex.shared.markDirty(path)
            MetadataHotCache.shared.invalidate(path: path)
            Task { await AsyncFileManager.shared.invalidateCache(for: path) }
            onEvent?(path)
        }
    }
}
