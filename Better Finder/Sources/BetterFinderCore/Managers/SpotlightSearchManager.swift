import Foundation

final class SpotlightSearchManager: NSObject {
    static let shared = SpotlightSearchManager()

    private var query: NSMetadataQuery?
    private var completion: (([URL]) -> Void)?
    private var timeoutWorkItem: DispatchWorkItem?

    /// Maximum time to wait for Spotlight results before returning empty.
    private let timeoutSeconds: TimeInterval = 10

    func search(query text: String, completion: @escaping ([URL]) -> Void) {
        // Cancel any in-flight search and timeout
        cancelCurrentSearch()
        self.completion = completion

        query?.stop()
        query = NSMetadataQuery()
        guard let query else {
            completion([])
            return
        }

        query.searchScopes = [NSMetadataQueryUserHomeScope, NSMetadataQueryLocalComputerScope]
        query.predicate = NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, text)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidFinish(_:)),
            name: .NSMetadataQueryDidFinishGathering,
            object: query
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(queryDidFinish(_:)),
            name: .NSMetadataQueryDidUpdate,
            object: query
        )

        // Schedule a timeout to prevent indefinite hangs
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, let activeQuery = self.query else { return }
            AppLogger.shared.warning(
                "Spotlight search timed out",
                category: .search,
                metadata: ["query": text, "timeoutSeconds": "\(self.timeoutSeconds)"]
            )
            self.finishSearch(query: activeQuery, results: [])
        }
        timeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds, execute: timeout)

        query.start()
    }

    @objc private func queryDidFinish(_ notification: Notification) {
        guard let query = notification.object as? NSMetadataQuery else { return }

        var results: [URL] = []
        results.reserveCapacity(query.resultCount)

        for item in query.results {
            if let metadataItem = item as? NSMetadataItem,
               let path = metadataItem.value(forAttribute: NSMetadataItemPathKey) as? String {
                results.append(URL(fileURLWithPath: path))
            }
        }

        finishSearch(query: query, results: results)
    }

    private func finishSearch(query: NSMetadataQuery, results: [URL]) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil

        completion?(results)
        completion = nil

        query.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: query)
    }

    private func cancelCurrentSearch() {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        if let query {
            query.stop()
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: query)
        }
        completion = nil
    }
}
