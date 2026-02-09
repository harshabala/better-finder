import Foundation

final class SpotlightSearchManager: NSObject {
    static let shared = SpotlightSearchManager()
    
    private var query: NSMetadataQuery?
    private var completion: (([URL]) -> Void)?
    
    func search(query text: String, completion: @escaping ([URL]) -> Void) {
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
        
        completion?(results)
        completion = nil
        query.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: query)
    }
}
