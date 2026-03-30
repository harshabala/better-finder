import Foundation
import AppKit

// MARK: - Data Models

public struct DiskUsage {
    public let volumeName: String
    public let mountPoint: String
    public let totalBytes: Int64
    public let freeBytes: Int64
    
    public var usedBytes: Int64 { totalBytes - freeBytes }
    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }
    
    public var totalFormatted: String { ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file) }
    public var usedFormatted: String { ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file) }
    public var freeFormatted: String { ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file) }
}

public struct MemoryUsage {
    public let totalBytes: UInt64
    public let activeBytes: UInt64
    public let inactiveBytes: UInt64
    public let wiredBytes: UInt64
    public let freeBytes: UInt64
    
    public var usedBytes: UInt64 { activeBytes + wiredBytes }
    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }
    
    public var totalFormatted: String { ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .memory) }
    public var usedFormatted: String { ByteCountFormatter.string(fromByteCount: Int64(usedBytes), countStyle: .memory) }
    public var freeFormatted: String {
        let free = Int64(totalBytes) - Int64(usedBytes)
        return ByteCountFormatter.string(fromByteCount: max(free, 0), countStyle: .memory)
    }
}

public struct CPUUsage {
    public let loadAverage1Min: Double
    public let loadAverage5Min: Double
    public let loadAverage15Min: Double
    public let coreCount: Int
    
    /// Approximate load percentage (1-min avg / core count, clamped to 100%)
    public var loadPercentage: Double {
        guard coreCount > 0 else { return 0 }
        return min(loadAverage1Min / Double(coreCount), 1.0)
    }
}

public struct OptimizationSuggestion {
    public let id: String
    public let title: String
    public let detail: String
    public let iconName: String
    public let estimatedBytes: Int64
    public let action: () -> Void
    
    public var estimatedFormatted: String {
        ByteCountFormatter.string(fromByteCount: estimatedBytes, countStyle: .file)
    }
}

public struct SystemStats {
    public let machineName: String
    public let osVersion: String
    public let uptime: String
    public let disk: [DiskUsage]
    public let memory: MemoryUsage
    public let cpu: CPUUsage
    public let suggestions: [OptimizationSuggestion]
}

// MARK: - Manager

public final class SystemStatsManager {
    public static let shared = SystemStatsManager()
    private init() {}
    
    public func gatherStats() -> SystemStats {
        let machineName = Host.current().localizedName ?? "Mac"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let uptime = formatUptime(ProcessInfo.processInfo.systemUptime)
        
        return SystemStats(
            machineName: machineName,
            osVersion: "macOS " + osVersion,
            uptime: uptime,
            disk: gatherDiskUsage(),
            memory: gatherMemoryUsage(),
            cpu: gatherCPUUsage(),
            suggestions: gatherSuggestions()
        )
    }
    
    // MARK: - Disk
    
    private func gatherDiskUsage() -> [DiskUsage] {
        var results: [DiskUsage] = []
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        
        guard let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            // Fallback: just query root
            if let rootDisk = diskUsageFor(url: URL(fileURLWithPath: "/")) {
                results.append(rootDisk)
            }
            return results
        }
        
        for volumeURL in volumes {
            if let disk = diskUsageFor(url: volumeURL) {
                results.append(disk)
            }
        }
        
        return results.isEmpty ? [diskUsageFor(url: URL(fileURLWithPath: "/"))].compactMap { $0 } : results
    }
    
    private func diskUsageFor(url: URL) -> DiskUsage? {
        guard let values = resourceValues(
            for: url,
            keys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey],
            context: "disk usage lookup"
        ) else {
            return nil
        }
        let name = values.volumeName ?? url.lastPathComponent
        let total = Int64(values.volumeTotalCapacity ?? 0)
        // Prefer "important usage" capacity (accounts for purgeable space)
        let free = Int64(values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0))
        guard total > 0 else { return nil }
        return DiskUsage(volumeName: name, mountPoint: url.path, totalBytes: total, freeBytes: free)
    }
    
    // MARK: - Memory
    
    private func gatherMemoryUsage() -> MemoryUsage {
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        
        guard result == KERN_SUCCESS else {
            return MemoryUsage(totalBytes: totalBytes, activeBytes: 0, inactiveBytes: 0, wiredBytes: 0, freeBytes: totalBytes)
        }
        
        let pageSize = UInt64(vm_kernel_page_size)
        let active = UInt64(stats.active_count) * pageSize
        let inactive = UInt64(stats.inactive_count) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let free = UInt64(stats.free_count) * pageSize
        
        return MemoryUsage(totalBytes: totalBytes, activeBytes: active, inactiveBytes: inactive, wiredBytes: wired, freeBytes: free)
    }
    
    // MARK: - CPU
    
    private func gatherCPUUsage() -> CPUUsage {
        var loadavg = [Double](repeating: 0, count: 3)
        getloadavg(&loadavg, 3)
        return CPUUsage(
            loadAverage1Min: loadavg[0],
            loadAverage5Min: loadavg[1],
            loadAverage15Min: loadavg[2],
            coreCount: ProcessInfo.processInfo.processorCount
        )
    }
    
    // MARK: - Suggestions
    
    private func gatherSuggestions() -> [OptimizationSuggestion] {
        var suggestions: [OptimizationSuggestion] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        
        // 1. User caches
        let cachesURL = home.appendingPathComponent("Library/Caches")
        let cachesSize = directorySize(cachesURL)
        if cachesSize > 100_000_000 { // > 100 MB
            suggestions.append(OptimizationSuggestion(
                id: "clear_caches",
                title: "Clear User Caches",
                detail: "Remove cached data from ~/Library/Caches",
                iconName: "trash.circle",
                estimatedBytes: cachesSize
            ) {
                SystemStatsManager.clearDirectory(cachesURL, removeRoot: false)
            })
        }
        
        // 2. Trash
        let trashURL = home.appendingPathComponent(".Trash")
        let trashSize = directorySize(trashURL)
        if trashSize > 10_000_000 { // > 10 MB
            suggestions.append(OptimizationSuggestion(
                id: "empty_trash",
                title: "Empty Trash",
                detail: "Permanently delete items in Trash",
                iconName: "trash.fill",
                estimatedBytes: trashSize
            ) {
                SystemStatsManager.clearDirectory(trashURL, removeRoot: false)
            })
        }
        
        // 3. Old downloads (> 30 days)
        let downloadsURL = home.appendingPathComponent("Downloads")
        let oldDownloadsSize = oldFilesSize(in: downloadsURL, olderThanDays: 30)
        if oldDownloadsSize > 50_000_000 { // > 50 MB
            suggestions.append(OptimizationSuggestion(
                id: "clean_downloads",
                title: "Clean Old Downloads",
                detail: "Remove files in Downloads older than 30 days",
                iconName: "arrow.down.circle",
                estimatedBytes: oldDownloadsSize
            ) {
                SystemStatsManager.removeOldFiles(in: downloadsURL, olderThanDays: 30)
            })
        }
        
        // 4. Xcode Derived Data
        let derivedDataURL = home.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        if fm.fileExists(atPath: derivedDataURL.path) {
            let ddSize = directorySize(derivedDataURL)
            if ddSize > 500_000_000 { // > 500 MB
                suggestions.append(OptimizationSuggestion(
                    id: "clear_derived_data",
                    title: "Clear Xcode Derived Data",
                    detail: "Remove build artifacts from Xcode",
                    iconName: "hammer.circle",
                    estimatedBytes: ddSize
                ) {
                    SystemStatsManager.clearDirectory(derivedDataURL, removeRoot: false)
                })
            }
        }
        
        // 5. Log files
        let logsURL = home.appendingPathComponent("Library/Logs")
        let logsSize = directorySize(logsURL)
        if logsSize > 100_000_000 { // > 100 MB
            suggestions.append(OptimizationSuggestion(
                id: "clear_logs",
                title: "Clear Log Files",
                detail: "Remove old log files from ~/Library/Logs",
                iconName: "doc.text",
                estimatedBytes: logsSize
            ) {
                SystemStatsManager.clearDirectory(logsURL, removeRoot: false)
            })
        }
        
        return suggestions
    }
    
    // MARK: - Helpers
    
    private func formatUptime(_ seconds: TimeInterval) -> String {
        let days = Int(seconds) / 86400
        let hours = (Int(seconds) % 86400) / 3600
        let minutes = (Int(seconds) % 3600) / 60
        if days > 0 {
            return "\(days)d \(hours)h \(minutes)m"
        } else if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(minutes)m"
        }
    }
    
    private func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = resourceValues(
                for: fileURL,
                keys: [.fileSizeKey, .isRegularFileKey],
                context: "directory size scan"
            ),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
    
    private func oldFilesSize(in directory: URL, olderThanDays days: Int) -> Int64 {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        guard let contents = Self.directoryContents(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            context: "old files size scan"
        ) else {
            return 0
        }
        var total: Int64 = 0
        for url in contents {
            guard let values = resourceValues(
                for: url,
                keys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
                context: "old file metadata scan"
            ) else { continue }
            if let date = values.contentModificationDate, date < cutoff {
                if values.isRegularFile == true {
                    total += Int64(values.fileSize ?? 0)
                } else {
                    total += directorySize(url)
                }
            }
        }
        return total
    }
    
    static func clearDirectory(_ url: URL, removeRoot: Bool) {
        let fm = FileManager.default
        guard let contents = directoryContents(at: url, includingPropertiesForKeys: nil, context: "clear directory") else { return }
        for item in contents {
            do {
                try fm.removeItem(at: item)
            } catch {
                AppLogger.shared.warning(
                    "Failed to remove optimization target item",
                    category: .system,
                    metadata: [
                        "path": item.path,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
        if removeRoot {
            do {
                try fm.removeItem(at: url)
            } catch {
                AppLogger.shared.warning(
                    "Failed to remove optimization target root directory",
                    category: .system,
                    metadata: [
                        "path": url.path,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }
    
    static func removeOldFiles(in directory: URL, olderThanDays days: Int) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        guard let contents = directoryContents(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            context: "remove old files"
        ) else { return }
        for url in contents {
            guard let values = resourceValues(
                for: url,
                keys: [.contentModificationDateKey],
                context: "old file removal metadata scan"
            ),
                  let date = values.contentModificationDate, date < cutoff else { continue }
            do {
                try fm.removeItem(at: url)
            } catch {
                AppLogger.shared.warning(
                    "Failed to remove old file during optimization",
                    category: .system,
                    metadata: [
                        "path": url.path,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    private func resourceValues(for url: URL, keys: Set<URLResourceKey>, context: String) -> URLResourceValues? {
        Self.resourceValues(for: url, keys: keys, context: context)
    }

    private static func resourceValues(for url: URL, keys: Set<URLResourceKey>, context: String) -> URLResourceValues? {
        do {
            return try url.resourceValues(forKeys: keys)
        } catch {
            AppLogger.shared.debug(
                "System stats resource lookup failed",
                category: .system,
                metadata: [
                    "context": context,
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }

    private static func directoryContents(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        context: String
    ) -> [URL]? {
        do {
            return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
        } catch {
            AppLogger.shared.warning(
                "System stats directory enumeration failed",
                category: .system,
                metadata: [
                    "context": context,
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }
}
