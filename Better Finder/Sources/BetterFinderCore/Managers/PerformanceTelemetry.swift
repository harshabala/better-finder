import Foundation

struct BenchmarkConfiguration {
    enum Scenario: String {
        case launch
        case directoryLoad = "dir-load"
        case search
    }

    let scenario: Scenario
    let initialDirectory: URL?
    let searchQuery: String?
    let timeoutSeconds: Double

    static let current: BenchmarkConfiguration? = {
        let env = ProcessInfo.processInfo.environment
        guard let rawScenario = env["BF_BENCHMARK_SCENARIO"],
              let scenario = Scenario(rawValue: rawScenario) else {
            return nil
        }

        let initialDirectory: URL?
        if let path = env["BF_INITIAL_DIRECTORY"], !path.isEmpty {
            initialDirectory = URL(fileURLWithPath: path).standardizedFileURL
        } else {
            initialDirectory = nil
        }

        let timeoutSeconds = Double(env["BF_BENCHMARK_TIMEOUT_SECONDS"] ?? "") ?? 12
        return BenchmarkConfiguration(
            scenario: scenario,
            initialDirectory: initialDirectory,
            searchQuery: env["BF_BENCHMARK_SEARCH_QUERY"],
            timeoutSeconds: max(timeoutSeconds, 3)
        )
    }()
}

extension Notification.Name {
    static let benchmarkLaunchInteractive = Notification.Name("BenchmarkLaunchInteractive")
    static let benchmarkDirectoryLoadFirstPaint = Notification.Name("BenchmarkDirectoryLoadFirstPaint")
    static let benchmarkDirectoryLoadComplete = Notification.Name("BenchmarkDirectoryLoadComplete")
    static let benchmarkSearchResultsVisible = Notification.Name("BenchmarkSearchResultsVisible")
}

public final class PerformanceTelemetry {
    public static let shared = PerformanceTelemetry()

    private struct ActiveSpan {
        let name: String
        let startedAt: TimeInterval
        let context: [String: String]
    }

    private struct Event: Codable {
        let timestamp: String
        let sessionID: String
        let buildID: String
        let eventName: String
        let spanID: String?
        let status: String
        let durationMs: Double?
        let context: [String: String]

        enum CodingKeys: String, CodingKey {
            case timestamp
            case sessionID = "session_id"
            case buildID = "build_id"
            case eventName = "event_name"
            case spanID = "span_id"
            case status
            case durationMs = "duration_ms"
            case context
        }
    }

    private let queue = DispatchQueue(label: "BetterFinder.PerformanceTelemetry")
    private let enabled: Bool
    private let sessionID = UUID().uuidString
    private let buildID: String
    private let writerURL: URL?
    private let encoder = JSONEncoder()
    private let formatter = ISO8601DateFormatter()

    private var activeSpans: [UUID: ActiveSpan] = [:]
    private var appLaunchSpanID: UUID?

    private init() {
        let env = ProcessInfo.processInfo.environment
        let benchmarkEnabled = BenchmarkConfiguration.current != nil
        let telemetryEnv = env["BF_PERFORMANCE_TELEMETRY"] ?? ""
        #if DEBUG
        enabled = true
        #else
        enabled = benchmarkEnabled || telemetryEnv == "1" || telemetryEnv.lowercased() == "true"
        #endif

        buildID = env["BF_BUILD_SHA"]
            ?? env["GITHUB_SHA"]
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ?? "development"

        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        encoder.outputFormatting = [.sortedKeys]

        if enabled {
            let baseDirectory = Self.metricsDirectory(from: env)
            do {
                try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
                writerURL = baseDirectory.appendingPathComponent("performance-events.jsonl")
            } catch {
                AppLogger.shared.error(
                    "Failed to create performance telemetry directory",
                    category: .telemetry,
                    metadata: [
                        "directory": baseDirectory.path,
                        "error": error.localizedDescription
                    ]
                )
                writerURL = nil
            }
        } else {
            writerURL = nil
        }
    }

    public var isEnabled: Bool {
        enabled
    }

    public func beginAppLaunch() {
        guard enabled else { return }
        queue.sync {
            guard appLaunchSpanID == nil else { return }
            appLaunchSpanID = startSpanLocked("app.launch", context: globalContextLocked())
        }
    }

    public func completeAppLaunch(context: [String: String] = [:]) {
        guard enabled else { return }
        let spanID = queue.sync { () -> UUID? in
            defer { appLaunchSpanID = nil }
            return appLaunchSpanID
        }
        guard let spanID else { return }
        finishSpan(
            spanID,
            status: "ok",
            context: context,
            completionEventName: "app.launch.window_interactive"
        )
    }

    @discardableResult
    public func startSpan(_ name: String, context: [String: String] = [:]) -> UUID {
        guard enabled else { return UUID() }
        return queue.sync {
            startSpanLocked(name, context: context)
        }
    }

    public func finishSpan(
        _ id: UUID,
        status: String = "ok",
        context: [String: String] = [:],
        completionEventName: String? = nil
    ) {
        guard enabled else { return }
        let finishedAt = ProcessInfo.processInfo.systemUptime
        queue.async {
            guard let span = self.activeSpans.removeValue(forKey: id) else { return }
            let mergedContext = self.mergedContext(span.context, context)
            let durationMs = max(0, (finishedAt - span.startedAt) * 1000)
            self.writeEvent(
                Event(
                    timestamp: self.formatter.string(from: Date()),
                    sessionID: self.sessionID,
                    buildID: self.buildID,
                    eventName: completionEventName ?? "\(span.name).complete",
                    spanID: id.uuidString,
                    status: status,
                    durationMs: durationMs,
                    context: mergedContext
                )
            )
        }
    }

    public func cancelSpan(
        _ id: UUID,
        context: [String: String] = [:],
        completionEventName: String? = nil
    ) {
        finishSpan(id, status: "cancelled", context: context, completionEventName: completionEventName)
    }

    public func recordEvent(
        _ eventName: String,
        durationMs: Double? = nil,
        status: String = "ok",
        context: [String: String] = [:]
    ) {
        guard enabled else { return }
        queue.async {
            let mergedContext = self.mergedContext(self.globalContextLocked(), context)
            self.writeEvent(
                Event(
                    timestamp: self.formatter.string(from: Date()),
                    sessionID: self.sessionID,
                    buildID: self.buildID,
                    eventName: eventName,
                    spanID: nil,
                    status: status,
                    durationMs: durationMs,
                    context: mergedContext
                )
            )
        }
    }

    private static func metricsDirectory(from env: [String: String]) -> URL {
        if let raw = env["BF_METRICS_DIR"], !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return (support ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))
            .appendingPathComponent("BetterFinder/metrics", isDirectory: true)
    }

    private func startSpanLocked(_ name: String, context: [String: String]) -> UUID {
        let id = UUID()
        let mergedContext = mergedContext(globalContextLocked(), context)
        activeSpans[id] = ActiveSpan(
            name: name,
            startedAt: ProcessInfo.processInfo.systemUptime,
            context: mergedContext
        )
        writeEvent(
            Event(
                timestamp: formatter.string(from: Date()),
                sessionID: sessionID,
                buildID: buildID,
                eventName: "\(name).start",
                spanID: id.uuidString,
                status: "started",
                durationMs: nil,
                context: mergedContext
            )
        )
        return id
    }

    private func globalContextLocked() -> [String: String] {
        var context: [String: String] = [:]
        if let benchmark = BenchmarkConfiguration.current {
            context["benchmark_scenario"] = benchmark.scenario.rawValue
            if let initialDirectory = benchmark.initialDirectory {
                context["benchmark_directory"] = initialDirectory.path
            }
            if let searchQuery = benchmark.searchQuery, !searchQuery.isEmpty {
                context["benchmark_search_query"] = searchQuery
            }
        }
        return context
    }

    private func mergedContext(_ lhs: [String: String], _ rhs: [String: String]) -> [String: String] {
        lhs.merging(rhs) { _, new in new }
    }

    private func writeEvent(_ event: Event) {
        guard let writerURL else { return }
        let data: Data
        do {
            data = try encoder.encode(event)
        } catch {
            AppLogger.shared.error(
                "Failed to encode telemetry event",
                category: .telemetry,
                metadata: ["error": error.localizedDescription]
            )
            return
        }

        var line = data
        line.append(0x0A)
        do {
            let handle = try FileHandle(forWritingTo: writerURL)
            defer { handle.closeFile() }
            handle.seekToEndOfFile()
            handle.write(line)
        } catch {
            do {
                try line.write(to: writerURL, options: .atomic)
            } catch {
                AppLogger.shared.error(
                    "Failed to persist telemetry event",
                    category: .telemetry,
                    metadata: [
                        "path": writerURL.path,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }
}
