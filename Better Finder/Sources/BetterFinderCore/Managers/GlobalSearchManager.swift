import Foundation

final class GlobalSearchManager {
    static let shared = GlobalSearchManager()
    
    private let queue = DispatchQueue(label: "BetterFinder.GlobalSearch", qos: .userInitiated)
    
    private init() {}
    
    func search(query: String, limit: Int = 50, completion: @escaping ([FileMetadata]) -> Void) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            completion([])
            return
        }

        NotificationCenter.default.post(
            name: .benchmarkGlobalSearchStart,
            object: nil,
            userInfo: ["query": trimmed]
        )

        let startTime = Date()

        queue.async {
            let indexed = MetadataIndex.shared.ftsSearch(query: trimmed, limit: limit)
            let ftsDuration = Date().timeIntervalSince(startTime) * 1000

            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .benchmarkGlobalSearchResultsVisible,
                    object: nil,
                    userInfo: [
                        "query": trimmed,
                        "resultCount": indexed.count,
                        "source": "fts",
                        "durationMs": ftsDuration
                    ]
                )
                completion(indexed)
            }

            if indexed.count >= limit { return }

            SpotlightSearchManager.shared.search(query: trimmed) { urls in
                let existingPaths = Set(indexed.map { $0.url.path })
                let additional = urls
                    .filter { !existingPaths.contains($0.path) }
                    .prefix(limit - indexed.count)
                    .compactMap { MetadataHotCache.shared.metadata(for: $0) }

                if !additional.isEmpty {
                    let totalDuration = Date().timeIntervalSince(startTime) * 1000
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: .benchmarkGlobalSearchResultsVisible,
                            object: nil,
                            userInfo: [
                                "query": trimmed,
                                "resultCount": indexed.count + additional.count,
                                "source": "fts+spotlight",
                                "durationMs": totalDuration
                            ]
                        )
                        completion(indexed + additional)
                    }
                }
            }
        }
    }
}
