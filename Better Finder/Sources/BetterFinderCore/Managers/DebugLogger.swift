import Foundation

public final class DebugLogger {
    public static let shared = DebugLogger()
    private init() {}

    public func log(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
        AppLogger.shared.debug(message, category: .general, file: file, function: function, line: line)
    }

    public func info(_ message: String, category: AppLogger.Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        AppLogger.shared.info(message, category: category, file: file, function: function, line: line)
    }

    public func warning(_ message: String, category: AppLogger.Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        AppLogger.shared.warning(message, category: category, file: file, function: function, line: line)
    }

    public func error(_ message: String, category: AppLogger.Category = .general, file: String = #file, function: String = #function, line: Int = #line) {
        AppLogger.shared.error(message, category: category, file: file, function: function, line: line)
    }
}
