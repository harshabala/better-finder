import Foundation
import AppKit

class PermissionsManager {
    static let shared = PermissionsManager()
    
    private init() {}
    
    /// Check if the app has Full Disk Access
    var hasFullDiskAccess: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let probes = fullDiskAccessProbeTargets(home: home)
        let results = probes.map { probeProtectedPath($0) }
        return Self.evaluateFullDiskAccess(from: results)
    }
    
    /// Opens the System Settings > Privacy & Security > Full Disk Access pane.
    @discardableResult
    func requestFullDiskAccess() -> Bool {
        let deepLinks = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy"
        ]

        for candidate in deepLinks {
            if openURLString(candidate) {
                return true
            }
        }

        // Fallback: open System Settings app directly.
        let settingsAppCandidates = [
            "/System/Applications/System Settings.app",
            "/Applications/System Settings.app",
            "/System/Applications/System Preferences.app",
            "/Applications/System Preferences.app"
        ]

        for appPath in settingsAppCandidates {
            let appURL = URL(fileURLWithPath: appPath)
            if FileManager.default.fileExists(atPath: appURL.path), NSWorkspace.shared.open(appURL) {
                return true
            }
        }

        // Last fallback through `open` command.
        if openViaCommand(arguments: ["-b", "com.apple.systempreferences"]) {
            return true
        }

        return false
    }

    enum ProbeResult {
        case granted
        case denied
        case notFound
    }

    private func fullDiskAccessProbeTargets(home: URL) -> [URL] {
        [
            home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db"),
            home.appendingPathComponent("Library/Safari/History.db"),
            home.appendingPathComponent("Library/Messages/chat.db"),
            home.appendingPathComponent("Library/Mail")
        ]
    }

    static func evaluateFullDiskAccess(from results: [ProbeResult]) -> Bool {
        if results.contains(.denied) {
            return false
        }
        return results.contains(.granted)
    }

    private func probeProtectedPath(_ url: URL) -> ProbeResult {
        do {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            if values.isDirectory == true {
                _ = try FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: nil,
                    options: [.skipsSubdirectoryDescendants]
                )
            } else {
                let handle = try FileHandle(forReadingFrom: url)
                defer {
                    do {
                        try handle.close()
                    } catch {
                        AppLogger.shared.debug(
                            "Protected path probe handle close failed",
                            category: .security,
                            metadata: [
                                "path": url.path,
                                "error": error.localizedDescription
                            ]
                        )
                    }
                }
                _ = try handle.read(upToCount: 1)
            }
            return .granted
        } catch {
            if isNotFoundError(error) {
                return .notFound
            }
            return .denied
        }
    }

    private func isNotFoundError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == ENOENT {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            if underlying.domain == NSPOSIXErrorDomain && underlying.code == ENOENT {
                return true
            }
        }
        return false
    }

    private func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == EACCES || nsError.code == EPERM) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            if underlying.domain == NSPOSIXErrorDomain && (underlying.code == EACCES || underlying.code == EPERM) {
                return true
            }
        }
        return false
    }

    private func openURLString(_ target: String) -> Bool {
        guard let url = URL(string: target) else { return false }
        if NSWorkspace.shared.open(url) {
            return true
        }
        return openViaCommand(arguments: [target])
    }

    private func openViaCommand(arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = arguments
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            AppLogger.shared.warning(
                "Failed to open System Settings via command",
                category: .security,
                metadata: [
                    "arguments": arguments.joined(separator: " "),
                    "error": error.localizedDescription
                ]
            )
            return false
        }
    }
}
