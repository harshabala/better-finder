import Foundation

private enum BenchError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(message):
            return message
        }
    }
}

private enum BenchmarkScenario: String {
    case launch
    case directoryLoad = "dir-load"
    case search
    case globalSearch = "global-search"

    var requiredEventName: String {
        switch self {
        case .launch:
            return "app.launch.window_interactive"
        case .directoryLoad:
            return "directory.load.complete"
        case .search:
            return "search.local.results_visible"
        case .globalSearch:
            return "search.global.results_visible"
        }
    }
}

private enum DatasetProfile: String {
    case small
    case medium
    case large

    struct Spec {
        let rootFiles: Int
        let directories: Int
        let nestedFilesPerDirectory: Int
    }

    var spec: Spec {
        switch self {
        case .small:
            return Spec(rootFiles: 240, directories: 100, nestedFilesPerDirectory: 8)
        case .medium:
            return Spec(rootFiles: 1000, directories: 1000, nestedFilesPerDirectory: 9)
        case .large:
            return Spec(rootFiles: 5000, directories: 5000, nestedFilesPerDirectory: 9)
        }
    }
}

private struct TelemetryEvent: Decodable {
    let eventName: String
    let status: String

    enum CodingKeys: String, CodingKey {
        case eventName = "event_name"
        case status
    }
}

private struct BenchmarkManifest: Encodable {
    let generatedAt: String
    let scenario: String
    let runs: Int
    let datasetPath: String?
    let query: String?
    let appBinary: String
    let outputDirectory: String

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case scenario
        case runs
        case datasetPath = "dataset_path"
        case query
        case appBinary = "app_binary"
        case outputDirectory = "output_directory"
    }
}

private let isoFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

@main
private struct BetterFinderBench {
    static func main() {
        do {
            try run()
        } catch {
            fputs("BetterFinderBench error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func run() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first else {
            printUsage()
            return
        }

        let options = try parseOptions(Array(arguments.dropFirst()))
        switch command {
        case "generate-dataset":
            try handleGenerateDataset(options: options)
        case "run":
            try handleRun(options: options)
        default:
            throw BenchError.message("Unknown command: \(command)")
        }
    }

    private static func handleGenerateDataset(options: [String: String]) throws {
        guard let rawProfile = options["dataset"],
              let profile = DatasetProfile(rawValue: rawProfile) else {
            throw BenchError.message("Missing or invalid --dataset (small|medium|large)")
        }
        let output = try requiredPath("output", in: options)
        try ensureWritableEmptyDirectory(output)
        try generateDataset(profile: profile, output: output)
        print("Generated dataset '\(profile.rawValue)' at \(output.path)")
    }

    private static func handleRun(options: [String: String]) throws {
        guard let rawScenario = options["scenario"],
              let scenario = BenchmarkScenario(rawValue: rawScenario) else {
            throw BenchError.message("Missing or invalid --scenario (launch|dir-load|search|global-search)")
        }

        let runs = Int(options["runs"] ?? "") ?? 10
        guard runs > 0 else {
            throw BenchError.message("--runs must be greater than zero")
        }

        let output = try requiredPath("output", in: options)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let dataset = try optionalPath("dataset", in: options)
        let query = options["query"] ?? "report"
        let timeoutSeconds = Double(options["timeout"] ?? "") ?? 12
        let appBinary = try resolveAppBinary()

        let manifest = BenchmarkManifest(
            generatedAt: isoFormatter.string(from: Date()),
            scenario: scenario.rawValue,
            runs: runs,
            datasetPath: dataset?.path,
            query: scenario == .search || scenario == .globalSearch ? query : nil,
            appBinary: appBinary.path,
            outputDirectory: output.path
        )
        try writeJSON(
            manifest,
            to: output.appendingPathComponent("benchmark-manifest.json"),
            prettyPrinted: true
        )

        let rawEventsURL = output.appendingPathComponent("raw-events.jsonl")
        if FileManager.default.fileExists(atPath: rawEventsURL.path) {
            try FileManager.default.removeItem(at: rawEventsURL)
        }

        for runNumber in 1...runs {
            let runDirectory = output
                .appendingPathComponent("runs", isDirectory: true)
                .appendingPathComponent(String(format: "run-%03d", runNumber), isDirectory: true)
            let metricsDirectory = runDirectory.appendingPathComponent("metrics", isDirectory: true)
            let logURL = runDirectory.appendingPathComponent("app.log")
            try FileManager.default.createDirectory(at: metricsDirectory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: logURL.path, contents: nil)

            let process = Process()
            process.executableURL = appBinary
            process.currentDirectoryURL = output

            var environment = ProcessInfo.processInfo.environment
            environment["BF_SKIP_ONBOARDING"] = "1"
            environment["BF_PERFORMANCE_TELEMETRY"] = "1"
            environment["BF_METRICS_DIR"] = metricsDirectory.path
            environment["BF_BENCHMARK_SCENARIO"] = scenario.rawValue
            environment["BF_BENCHMARK_TIMEOUT_SECONDS"] = String(format: "%.2f", max(timeoutSeconds, 3))
            if let dataset {
                environment["BF_INITIAL_DIRECTORY"] = dataset.path
            }
            if scenario == .search || scenario == .globalSearch {
                environment["BF_BENCHMARK_SEARCH_QUERY"] = query
            }
            process.environment = environment

            let logHandle = try FileHandle(forWritingTo: logURL)
            process.standardOutput = logHandle
            process.standardError = logHandle

            let termination = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in
                termination.signal()
            }

            print("Running \(scenario.rawValue) benchmark \(runNumber)/\(runs)")
            try process.run()
            let waitDeadline = DispatchTime.now() + timeoutSeconds + 5
            if termination.wait(timeout: waitDeadline) == .timedOut {
                process.terminate()
                try? logHandle.close()
                throw BenchError.message("Benchmark run timed out for scenario \(scenario.rawValue)")
            }
            try? logHandle.close()

            guard process.terminationStatus == 0 else {
                throw BenchError.message(
                    "Benchmark run \(runNumber) failed with exit status \(process.terminationStatus). See \(logURL.path)"
                )
            }

            let metricsURL = metricsDirectory.appendingPathComponent("performance-events.jsonl")
            guard FileManager.default.fileExists(atPath: metricsURL.path) else {
                throw BenchError.message("Missing telemetry output for run \(runNumber): \(metricsURL.path)")
            }

            let metricsData = try Data(contentsOf: metricsURL)
            let events = try decodeEvents(from: metricsData)
            guard events.contains(where: { $0.eventName == scenario.requiredEventName && $0.status == "ok" }) else {
                throw BenchError.message(
                    "Run \(runNumber) did not emit required event '\(scenario.requiredEventName)'. See \(logURL.path)"
                )
            }

            try append(data: metricsData, to: rawEventsURL)
        }

        print("Benchmark output written to \(output.path)")
    }

    private static func generateDataset(profile: DatasetProfile, output: URL) throws {
        let fileManager = FileManager.default
        let spec = profile.spec
        let extensions = ["txt", "md", "json", "swift", "jpg", "png", "pdf", "mp4"]
        let prefixes = ["report", "notes", "config", "source", "preview", "invoice", "design", "clip"]

        for rootIndex in 0..<spec.rootFiles {
            let fileName = makeFileName(index: rootIndex, prefixes: prefixes, extensions: extensions, hiddenEvery: 37)
            let fileURL = output.appendingPathComponent(fileName)
            try writeDatasetFile(at: fileURL, contents: "root:\(rootIndex)\nprofile:\(profile.rawValue)\n")
        }

        for directoryIndex in 0..<spec.directories {
            let directoryURL = output.appendingPathComponent(String(format: "dir-%04d", directoryIndex), isDirectory: true)
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

            for fileIndex in 0..<spec.nestedFilesPerDirectory {
                let globalIndex = directoryIndex * spec.nestedFilesPerDirectory + fileIndex
                let fileName = makeFileName(index: globalIndex, prefixes: prefixes, extensions: extensions, hiddenEvery: 53)
                let fileURL = directoryURL.appendingPathComponent(fileName)
                try writeDatasetFile(
                    at: fileURL,
                    contents: "dir:\(directoryIndex)\nfile:\(fileIndex)\nprofile:\(profile.rawValue)\n"
                )
            }
        }

        let manifest: [String: String] = [
            "profile": profile.rawValue,
            "generated_at": isoFormatter.string(from: Date())
        ]
        try writeJSON(manifest, to: output.appendingPathComponent(".betterfinder-dataset.json"), prettyPrinted: true)
    }

    private static func makeFileName(
        index: Int,
        prefixes: [String],
        extensions: [String],
        hiddenEvery: Int
    ) -> String {
        let prefix = prefixes[index % prefixes.count]
        let ext = extensions[index % extensions.count]
        let hiddenPrefix = index > 0 && index % hiddenEvery == 0 ? "." : ""
        return "\(hiddenPrefix)\(prefix)-\(String(format: "%05d", index)).\(ext)"
    }

    private static func writeDatasetFile(at url: URL, contents: String) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        guard let data = contents.data(using: .utf8) else {
            throw BenchError.message("Unable to encode dataset content for \(url.lastPathComponent)")
        }
        try data.write(to: url, options: .atomic)
    }

    private static func resolveAppBinary() throws -> URL {
        if let override = ProcessInfo.processInfo.environment["BF_APP_BINARY"], !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                throw BenchError.message("BF_APP_BINARY is not executable: \(override)")
            }
            return url
        }

        let executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let binDirectory = executableURL.deletingLastPathComponent()
        let candidate = binDirectory.appendingPathComponent("BetterFinder")
        guard FileManager.default.isExecutableFile(atPath: candidate.path) else {
            throw BenchError.message(
                "Unable to locate BetterFinder binary next to benchmark tool. Set BF_APP_BINARY explicitly."
            )
        }
        return candidate
    }

    private static func parseOptions(_ arguments: [String]) throws -> [String: String] {
        var options: [String: String] = [:]
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]
            guard argument.hasPrefix("--") else {
                throw BenchError.message("Unexpected argument: \(argument)")
            }
            guard index + 1 < arguments.count else {
                throw BenchError.message("Missing value for \(argument)")
            }
            options[String(argument.dropFirst(2))] = arguments[index + 1]
            index += 2
        }

        return options
    }

    private static func requiredPath(_ key: String, in options: [String: String]) throws -> URL {
        guard let value = options[key], !value.isEmpty else {
            throw BenchError.message("Missing --\(key)")
        }
        return URL(fileURLWithPath: value).standardizedFileURL
    }

    private static func optionalPath(_ key: String, in options: [String: String]) throws -> URL? {
        guard let value = options[key], !value.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: value).standardizedFileURL
    }

    private static func ensureWritableEmptyDirectory(_ url: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) {
            let contents = try fileManager.contentsOfDirectory(atPath: url.path)
            guard contents.isEmpty else {
                throw BenchError.message("Output directory must be empty: \(url.path)")
            }
        } else {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private static func decodeEvents(from data: Data) throws -> [TelemetryEvent] {
        let decoder = JSONDecoder()
        let lines = String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)

        return try lines.map { line in
            guard let lineData = line.data(using: .utf8) else {
                throw BenchError.message("Telemetry line is not valid UTF-8")
            }
            return try decoder.decode(TelemetryEvent.self, from: lineData)
        }
    }

    private static func append(data: Data, to url: URL) throws {
        if let handle = try? FileHandle(forWritingTo: url) {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.close()
            return
        }
        try data.write(to: url, options: .atomic)
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL, prettyPrinted: Bool) throws {
        let encoder = JSONEncoder()
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        } else {
            encoder.outputFormatting = [.sortedKeys]
        }
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }

    private static func printUsage() {
        let usage = """
        Usage:
          BetterFinderBench generate-dataset --dataset <small|medium|large> --output <dir>
          BetterFinderBench run --scenario <launch|dir-load|search> --runs <n> --output <dir> [--dataset <dir>] [--query <text>] [--timeout <seconds>]
        """
        print(usage)
    }
}
