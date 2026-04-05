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

        // Compute embeddings for file names and rank by cosine similarity
        var scored: [(url: URL, score: Float)] = []
        for file in files.prefix(50) {
            let fileEmbedding = try await model.embed(text: file.lastPathComponent)
            let score = Self.cosineSimilarity(queryEmbedding, fileEmbedding)
            scored.append((file, score))
        }

        return scored
            .sorted { $0.score > $1.score }
            .prefix(20)
            .map(\.url)
    }

    private static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denom = sqrt(normA) * sqrt(normB)
        return denom > 0 ? dot / denom : 0
    }
}
