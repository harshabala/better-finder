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
            home.appendingPathComponent("Library/Containers/com.apple.Music"),
            // Do not index/watch Better Finder's own database and caches.
            home.appendingPathComponent("Library/Application Support/BetterFinder"),
            home.appendingPathComponent("Library/Caches/BetterFinder"),
            home.appendingPathComponent("Library/Logs/BetterFinder"),
            home.appendingPathComponent("Library/Saved Application State/com.betterfinder.app.savedState")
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
        let fm = FileManager.default
        
        func add(_ url: URL) {
            let standardized = url.standardizedFileURL
            // Guardrail: avoid indexing whole-system roots by default.
            if standardized.path == "/" || standardized.path == "/System" || standardized.path == "/Volumes" {
                return
            }
            guard !isExcluded(standardized.path, excluded: excluded) else { return }
            rootSet.insert(standardized)
            pathSet.insert(standardized.path)
        }
        
        func addIfDirectory(_ url: URL) {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
            add(url)
        }
        
        let home = fm.homeDirectoryForCurrentUser
        // Keep default scope intentionally narrow for predictable memory/CPU at launch.
        addIfDirectory(home.appendingPathComponent("Desktop"))
        addIfDirectory(home.appendingPathComponent("Documents"))
        addIfDirectory(home.appendingPathComponent("Downloads"))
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

        if rootSet.isEmpty {
            add(home)
        }
        
        let paths = Array(pathSet).sorted()
        let roots = Array(rootSet).sorted { $0.path < $1.path }
        return (paths, roots)
    }

    public static func normalize(_ path: String) -> String {
        if path == "/" { return path }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
    }


}
