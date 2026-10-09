import Foundation
import OSLog

public final class AppLogger {
    public enum Level {
        case debug
        case info
        case notice
        case warning
        case error
        case fault

        fileprivate var osLogType: OSLogType {
            switch self {
            case .debug:
                return .debug
            case .info:
                return .info
            case .notice:
                return .default
            case .warning:
                return .error
            case .error:
                return .error
            case .fault:
                return .fault
            }
        }

        fileprivate var label: String {
            switch self {
            case .debug:
                return "DEBUG"
            case .info:
                return "INFO"
            case .notice:
                return "NOTICE"
            case .warning:
                return "WARN"
            case .error:
                return "ERROR"
            case .fault:
                return "FAULT"
            }
        }
    }

    public enum Category: String, CaseIterable {
        case app
        case fileOperations = "fileops"
        case indexing
        case metadata
        case search
        case security
        case storage
        case system
        case telemetry
        case ui
        case general
        case performance
    }

    public static let shared = AppLogger()

    private let subsystem: String
    private let loggers: [Category: Logger]
    private let formatter = ISO8601DateFormatter()
    private let fileLoggingEnabled: Bool
    private let fileURL: URL?
    private let queue = DispatchQueue(label: "BetterFinder.AppLogger")

    private init() {
        subsystem = Bundle.main.bundleIdentifier ?? "com.betterfinder.app"
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var categoryLoggers: [Category: Logger] = [:]
        for category in Category.allCases {
            categoryLoggers[category] = Logger(subsystem: subsystem, category: category.rawValue)
        }
        loggers = categoryLoggers

        let env = ProcessInfo.processInfo.environment["BF_DEBUG_LOG"] ?? ""
        fileLoggingEnabled = env == "1" || env.lowercased() == "true"

        if fileLoggingEnabled {
            fileURL = Self.makeLogFileURL()
        } else {
            fileURL = nil
        }
    }

    public func debug(
        _ message: String,
        category: Category = .general,
        metadata: [String: String] = [:],
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        log(.debug, message, category: category, metadata: metadata, file: file, function: function, line: line)
    }

    public func info(
        _ message: String,
        category: Category = .general,
        metadata: [String: String] = [:],
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        log(.info, message, category: category, metadata: metadata, file: file, function: function, line: line)
    }

    public func notice(
        _ message: String,
        category: Category = .general,
        metadata: [String: String] = [:],
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        log(.notice, message, category: category, metadata: metadata, file: file, function: function, line: line)
    }

    public func warning(
        _ message: String,
        category: Category = .general,
        metadata: [String: String] = [:],
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        log(.warning, message, category: category, metadata: metadata, file: file, function: function, line: line)
    }

    public func error(
        _ message: String,
        category: Category = .general,
        metadata: [String: String] = [:],
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        log(.error, message, category: category, metadata: metadata, file: file, function: function, line: line)
    }

    public func fault(
        _ message: String,
        category: Category = .general,
        metadata: [String: String] = [:],
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        log(.fault, message, category: category, metadata: metadata, file: file, function: function, line: line)
    }

    private func log(
        _ level: Level,
        _ message: String,
        category: Category,
        metadata: [String: String],
        file: String,
        function: String,
        line: Int
    ) {
        let formatted = format(message: message, metadata: metadata, file: file, function: function, line: line)
        let logger = loggers[category] ?? Logger(subsystem: subsystem, category: category.rawValue)
        logger.log(level: level.osLogType, "\(formatted, privacy: .private)")
        writeToFile(level: level, category: category, message: formatted)
    }

    private func format(
        message: String,
        metadata: [String: String],
        file: String,
        function: String,
        line: Int
    ) -> String {
        let fileName = (file as NSString).lastPathComponent
        let metadataString: String
        if metadata.isEmpty {
            metadataString = ""
        } else {
            let pairs = metadata
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ")
            metadataString = " | \(pairs)"
        }
        return "[\(fileName):\(line) \(function)] \(message)\(metadataString)"
    }

    private func writeToFile(level: Level, category: Category, message: String) {
        guard fileLoggingEnabled, let fileURL else { return }

        let line = "[\(formatter.string(from: Date()))] [\(level.label)] [\(category.rawValue)] \(message)\n"
        queue.async {
            do {
                if !FileManager.default.fileExists(atPath: fileURL.path) {
                    try Data().write(to: fileURL, options: .atomic)
                }

                let handle = try FileHandle(forWritingTo: fileURL)
                defer { handle.closeFile() }
                handle.seekToEndOfFile()
                if let data = line.data(using: .utf8) {
                    handle.write(data)
                }
            } catch {
                let fallbackLogger = Logger(subsystem: self.subsystem, category: Category.system.rawValue)
                fallbackLogger.error("Failed to write BetterFinder debug log: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func makeLogFileURL() -> URL? {
        let fileManager = FileManager.default
        let baseURL =
            fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs/BetterFinder", isDirectory: true)
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("BetterFinderLogs", isDirectory: true)

        do {
            try fileManager.createDirectory(at: baseURL, withIntermediateDirectories: true)
            return baseURL.appendingPathComponent("BetterFinder.log")
        } catch {
            return nil
        }
    }
}
