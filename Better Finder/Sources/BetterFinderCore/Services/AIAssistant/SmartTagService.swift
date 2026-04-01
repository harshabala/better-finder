import Foundation

public final class SmartTagService: @unchecked Sendable {
    
    private let router: RequestRouter
    
    public init(router: RequestRouter) {
        self.router = router
    }
    
    public func generateTags(for url: URL) async throws -> [String] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        
        let model = await router.route(for: .bestQuality)
        let prompt = "Analyze this file and suggest 3-5 tags for categorization:\n\n\(content.prefix(500))"
        
        let response = try await model.generate(prompt: prompt, systemPrompt: "You are a file categorization assistant. Respond with only a comma-separated list of tags.")
        
        return response.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
    }
}
