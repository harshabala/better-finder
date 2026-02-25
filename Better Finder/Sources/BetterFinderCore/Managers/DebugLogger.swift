import Foundation

public final class DebugLogger {
    public static let shared = DebugLogger()
    private let logURL: URL
    private let enabled: Bool
    
    private init() {
        #if DEBUG
        self.enabled = true
        #else
        let env = ProcessInfo.processInfo.environment["BF_DEBUG_LOG"] ?? ""
        self.enabled = (env == "1" || env.lowercased() == "true")
        #endif

        if let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first {
             logURL = desktop.appendingPathComponent("BetterFinder_Debug_Log.txt")
        } else {
             // Fallback to tmp
             logURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("BetterFinder_Debug_Log.txt")
        }

        guard enabled else { return }

        let header = "=== BetterFinder Debug Log Started at \(Date()) ===\n"
        try? header.write(to: logURL, atomically: true, encoding: .utf8)
        print("DebugLogger: Logging to \(logURL.path)")
    }
    
    public func log(_ message: String, file: String = #file, function: String = #function, line: Int = #line) {
        guard enabled else { return }
        let fileName = (file as NSString).lastPathComponent
        let timestamp = Date().formatted(date: .omitted, time: .standard)
        let formatted = "[\(timestamp)] [\(fileName):\(line)] \(message)\n"
        
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            if let data = formatted.data(using: .utf8) {
                handle.write(data)
            }
            try? handle.close()
        } else {
             // Fallback
             if let data = formatted.data(using: .utf8),
                let handle = try? FileHandle(forWritingTo: logURL) {
                 handle.seekToEndOfFile()
                 handle.write(data)
                 try? handle.close()
             }
        }
        print(formatted, terminator: "")
    }
}
