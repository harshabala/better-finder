import Foundation

public struct IndexingPaths {
    public static func excludedPrefixes(defaults: UserDefaults = .standard) -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var excludes = Set<String>()

        // Avoid TCC prompts and high-churn media/cloud libraries by default.
        let builtIns: [URL] = [
            home.appendingPathComponent("Music"),
            home.appendingPathComponent("Movies"),
            home.appendingPathComponent("Pictures"),
            home.appendingPathComponent("Library/CloudStorage"),
            home.appendingPathComponent("Library/Mobile Documents"),
            home.appendingPathComponent("Library/Containers/com.apple.Music")
        ]
        for url in builtIns {
            excludes.insert(normalize(url.path))
        }

        if let custom = defaults.array(forKey: "IndexingExcludedPaths") as? [String] {
            for path in custom where !path.isEmpty {
                excludes.insert(normalize(path))
            }
        }

        return excludes.sorted()
    }

    public static func isExcluded(_ path: String, defaults: UserDefaults = .standard) -> Bool {
        isExcluded(path, excluded: excludedPrefixes(defaults: defaults))
    }

    public static func isExcluded(_ path: String, excluded: [String]) -> Bool {
        let normalized = normalize(path)
        for prefix in excluded {
            if normalized == prefix || normalized.hasPrefix(prefix + "/") {
                return true
            }
        }
        return false
    }

    public static func current(defaults: UserDefaults = .standard) -> (paths: [String], roots: [URL]) {
        var pathSet = Set<String>()
        var rootSet = Set<URL>()
        let excluded = excludedPrefixes(defaults: defaults)
        
        func add(_ url: URL) {
            let standardized = url.standardizedFileURL
            guard !isExcluded(standardized.path, excluded: excluded) else { return }
            rootSet.insert(standardized)
            pathSet.insert(standardized.path)
        }
        
        let fm = FileManager.default
        add(fm.homeDirectoryForCurrentUser)
        add(URL(fileURLWithPath: "/Applications"))
        
        if let favorites = defaults.array(forKey: "Favorites") as? [String] {
            for path in favorites {
                add(URL(fileURLWithPath: path))
            }
        }

        if let flattenedRoots = defaults.array(forKey: "FlattenedRoots") as? [String] {
            for path in flattenedRoots {
                add(URL(fileURLWithPath: path))
            }
        }
        
        let volumes = fm.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsBrowsableKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        for volume in volumes {
            let isBrowsable = (try? volume.resourceValues(forKeys: [.volumeIsBrowsableKey]))?.volumeIsBrowsable ?? false
            if isBrowsable {
                add(volume)
            }
        }
        
        let paths = Array(pathSet).sorted()
        let roots = Array(rootSet).sorted { $0.path < $1.path }
        return (paths, roots)
    }

    private static func normalize(_ path: String) -> String {
        if path == "/" { return path }
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
