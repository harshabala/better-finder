import Foundation
import CoreServices

public final class FileSystemEventsMonitor {
    public static let shared = FileSystemEventsMonitor()
    
    private var stream: FSEventStreamRef?
    private var watchedPaths: [String] = []
    private let eventQueue = DispatchQueue(label: "BetterFinder.FSEvents", qos: .utility)
    public var onEvent: ((String) -> Void)?
    
    private init() {}
    
    public func updateWatchedPaths(_ paths: [String]) {
        let normalized = Array(Set(paths.filter { !$0.isEmpty })).sorted()
        guard normalized != watchedPaths else { return }
        watchedPaths = normalized
        restartStream()
    }
    
    public func stop() {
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
        MetadataIndex.shared.markDirty(path)
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        MetadataIndex.shared.markDirty(parent)
        MetadataHotCache.shared.invalidate(path: path)
        MetadataHotCache.shared.invalidate(path: parent)
        Task { await AsyncFileManager.shared.invalidateCache(for: path) }
        Task { await AsyncFileManager.shared.invalidateCache(for: parent) }
        onEvent?(path)
    }
}
