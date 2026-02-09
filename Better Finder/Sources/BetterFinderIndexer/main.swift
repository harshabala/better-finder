import Foundation
import Dispatch
import AppKit
import BetterFinderCore

final class IndexingDebouncer {
    private let queue = DispatchQueue(label: "BetterFinder.IndexerDebounce")
    private var workItems: [String: DispatchWorkItem] = [:]
    
    func schedule(key: String, delay: TimeInterval, action: @escaping () -> Void) {
        queue.async {
            if let existing = self.workItems[key] {
                existing.cancel()
            }
            let item = DispatchWorkItem(block: action)
            self.workItems[key] = item
            self.queue.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }
}

let args = Set(CommandLine.arguments)
let runDeep = args.contains("--deep")
let includeHidden = args.contains("--include-hidden")

func currentConfig() -> (paths: [String], roots: [URL]) {
    let defaults = UserDefaults(suiteName: "com.betterfinder.app") ?? .standard
    return IndexingPaths.current(defaults: defaults)
}

var config = currentConfig()

let env = ProcessInfo.processInfo.environment
let useCppDaemon = env["BF_CPP_DAEMON"] == "1" || env["BF_CPP_DAEMON"]?.lowercased() == "true"
let interval = Int(env["BF_CPP_INTERVAL"] ?? "") ?? 300
let waitForApp = env["BF_INDEXER_WAIT_FOR_APP"] == "1" || env["BF_INDEXER_WAIT_FOR_APP"]?.lowercased() == "true"
let postLaunchDelay = Double(env["BF_INDEXER_POST_LAUNCH_DELAY"] ?? "") ?? 1.5

if runDeep {
    IndexingManager.shared.runGlobalIndexingSync(roots: config.roots, includeHidden: includeHidden)
    exit(0)
}

if waitForApp {
    let timeout = Double(env["BF_INDEXER_WAIT_TIMEOUT"] ?? "") ?? 600
    let start = Date()
    while Date().timeIntervalSince(start) < timeout {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.betterfinder.app")
        if !running.isEmpty {
            break
        }
        Thread.sleep(forTimeInterval: 1.0)
    }
    if postLaunchDelay > 0 {
        Thread.sleep(forTimeInterval: postLaunchDelay)
    }
}

if useCppDaemon {
    _ = NativeIndexer.shared.startDaemon(roots: config.roots, includeHidden: includeHidden, interval: interval)
}

let debouncer = IndexingDebouncer()
FileSystemEventsMonitor.shared.onEvent = { path in
    let url = URL(fileURLWithPath: path)
    let parent = url.deletingLastPathComponent()
    debouncer.schedule(key: parent.path, delay: 0.6) {
        IndexingManager.shared.warmDirectories([parent], depth: 0, includeHidden: includeHidden)
    }
}

FileSystemEventsMonitor.shared.updateWatchedPaths(config.paths)
IndexingManager.shared.warmDirectories(config.roots, depth: 2, includeHidden: includeHidden)

let refreshTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
refreshTimer.schedule(deadline: .now() + 60, repeating: 300)
refreshTimer.setEventHandler {
    let updated = currentConfig()
    config = updated
    FileSystemEventsMonitor.shared.updateWatchedPaths(updated.paths)
}
refreshTimer.resume()
dispatchMain()
