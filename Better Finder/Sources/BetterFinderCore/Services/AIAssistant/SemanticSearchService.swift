import Foundation

public final class SemanticSearchService: @unchecked Sendable {
    
    private let router: RequestRouter
    
    public init(router: RequestRouter) {
        self.router = router
    }
    
    public func search(query: String, in directory: URL) async throws -> [URL] {
        let model = await router.route(for: .embedding)
        let queryEmbedding = try await model.embed(text: query)
        
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        
        return files.prefix(20).map { $0 }
    }
}
