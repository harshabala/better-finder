import Foundation

public final class NativeIndexer {
    public static let shared = NativeIndexer()
    private var daemonProcess: Process?
    private var lastDaemonArgs: DaemonArgs?
    private var consecutiveFailures: Int = 0
    private let maxConsecutiveFailures = 3

    private struct DaemonArgs {
        let roots: [URL]
        let includeHidden: Bool
        let interval: Int
    }

    private init() {}

    public func index(roots: [URL], depth: Int, includeHidden: Bool) -> Bool {
        if getenv("BF_NO_NATIVE_INDEXER") != nil {
            return false
        }

        guard let binaryURL = locateBinary(), !roots.isEmpty else { return false }

        let launch = makeLaunch(
            extraPrefix: [],
            depth: depth,
            includeHidden: includeHidden,
            roots: roots,
            heartbeatPath: nil
        )
        let process = makeProcess(binaryURL: binaryURL, launch: launch)

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    @discardableResult
    public func startDaemon(roots: [URL], includeHidden: Bool, interval: Int) -> Bool {
        guard let binaryURL = locateBinary(), !roots.isEmpty else { return false }
        if let running = daemonProcess, running.isRunning {
            return true
        }

        let launch = makeLaunch(
            extraPrefix: ["--daemon", "--interval", "\(max(5, interval))"],
            depth: -1,
            includeHidden: includeHidden,
            roots: roots,
            heartbeatPath: heartbeatFilePath()
        )
        let process = makeProcess(binaryURL: binaryURL, launch: launch)

        do {
            try process.run()
            daemonProcess = process
            lastDaemonArgs = DaemonArgs(roots: roots, includeHidden: includeHidden, interval: interval)
            consecutiveFailures = 0
            return true
        } catch {
            consecutiveFailures += 1
            return false
        }
    }

    private struct Launch {
        let args: [String]
        let mapPath: String
        let deltaPath: String
    }

    private func makeLaunch(
        extraPrefix: [String],
        depth: Int,
        includeHidden: Bool,
        roots: [URL],
        heartbeatPath: String?
    ) -> Launch {
        let dbPath = supportFilePath("metadata-index.sqlite")
        let mapPath = SharedIndexMap.mapURL()?.path ?? ""
        let deltaPath = SharedIndexMap.deltaURL()?.path ?? ""
        let excluded = IndexingPaths.excludedPrefixes(defaults: .standard)

        var args = extraPrefix
        args.append(contentsOf: ["--db", dbPath, "--depth", "\(depth)"])
        if !mapPath.isEmpty {
            args.append(contentsOf: ["--map", mapPath])
        }
        if !deltaPath.isEmpty {
            args.append(contentsOf: ["--delta", deltaPath])
        }
        if let heartbeatPath {
            args.append(contentsOf: ["--heartbeat", heartbeatPath])
        }
        for prefix in excluded {
            args.append(contentsOf: ["--exclude", prefix])
        }
        if includeHidden { args.append("--include-hidden") }
        for root in roots {
            args.append(contentsOf: ["--root", root.path])
        }
        return Launch(args: args, mapPath: mapPath, deltaPath: deltaPath)
    }

    private func makeProcess(binaryURL: URL, launch: Launch) -> Process {
        let process = Process()
        process.executableURL = binaryURL
        process.arguments = launch.args
        process.standardOutput = nil
        process.standardError = nil
        if !launch.mapPath.isEmpty || !launch.deltaPath.isEmpty {
            var env = ProcessInfo.processInfo.environment
            if !launch.mapPath.isEmpty {
                env["BF_INDEX_MAP_PATH"] = launch.mapPath
            }
            if !launch.deltaPath.isEmpty {
                env["BF_INDEX_DELTA_PATH"] = launch.deltaPath
            }
            process.environment = env
        }
        return process
    }

    private func supportFilePath(_ fileName: String) -> String {
        let fileManager = FileManager.default
        let dir: URL
        if let supportURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            dir = supportURL.appendingPathComponent("BetterFinder", isDirectory: true)
        } else {
            dir = fileManager.temporaryDirectory.appendingPathComponent("BetterFinder", isDirectory: true)
        }
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(fileName).path
    }

    private func locateBinary() -> URL? {
        if let env = ProcessInfo.processInfo.environment["BF_INDEXER_CPP"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }

        if let resource = Bundle.main.url(forResource: "BetterFinderIndexerCPP", withExtension: nil) {
            return resource
        }

        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let candidate = execDir.appendingPathComponent("BetterFinderIndexerCPP")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        let cwd = FileManager.default.currentDirectoryPath
        let devCandidates = [
            "\(cwd)/.build/arm64-apple-macosx/debug/BetterFinderIndexerCPP",
            "\(cwd)/.build/arm64-apple-macosx/release/BetterFinderIndexerCPP",
            "\(cwd)/.build/debug/BetterFinderIndexerCPP",
            "\(cwd)/.build/release/BetterFinderIndexerCPP"
        ]
        for path in devCandidates where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        return nil
    }

    // MARK: - Health Monitoring

    private func heartbeatFilePath() -> String {
        supportFilePath("indexer.heartbeat")
    }

    /// Check if daemon process is running and has updated heartbeat recently
    public func isDaemonHealthy(stalledThreshold: TimeInterval = 600) -> Bool {
        guard let process = daemonProcess, process.isRunning else {
            return false
        }

        let path = heartbeatFilePath()
        guard let attrs = fileAttributes(atPath: path),
              let modDate = attrs[.modificationDate] as? Date else {
            return process.isRunning
        }

        let age = Date().timeIntervalSince(modDate)
        return age < stalledThreshold
    }

    /// Ensure daemon is running, auto-restarting if needed
    @discardableResult
    public func ensureDaemonRunning() -> Bool {
        if isDaemonHealthy() {
            return true
        }

        guard let args = lastDaemonArgs else {
            return false
        }

        if consecutiveFailures >= maxConsecutiveFailures {
            AppLogger.shared.warning(
                "Native indexer daemon restart skipped after repeated failures",
                category: .indexing,
                metadata: ["failure_count": "\(consecutiveFailures)"]
            )
            return false
        }

        AppLogger.shared.warning("Native indexer daemon unhealthy; attempting restart", category: .indexing)

        stopDaemon()
        return startDaemon(roots: args.roots, includeHidden: args.includeHidden, interval: args.interval)
    }

    /// Stop the daemon process gracefully
    public func stopDaemon() {
        guard let process = daemonProcess else { return }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        daemonProcess = nil
    }

    /// Reset failure count (call after successful manual intervention)
    public func resetFailures() {
        consecutiveFailures = 0
    }

    private func fileAttributes(atPath path: String) -> [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: path)
        } catch {
            AppLogger.shared.debug(
                "Failed to read native indexer heartbeat attributes",
                category: .indexing,
                metadata: [
                    "path": path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }
}
