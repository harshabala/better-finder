import Foundation

public final class FileQAService: @unchecked Sendable {
    
    private let router: RequestRouter
    
    public init(router: RequestRouter) {
        self.router = router
    }
    
    public func answer(question: String, about urls: [URL]) async throws -> String {
        var context = ""
        for url in urls.prefix(5) {
            if let content = try? String(contentsOf: url, encoding: .utf8) {
                context += "File: \(url.lastPathComponent)\n\(content.prefix(1000))\n\n"
            }
        }
        
        let model = await router.route(for: .bestQuality)
        let prompt = "Context:\n\(context)\n\nQuestion: \(question)"
        return try await model.generate(prompt: prompt, systemPrompt: "You are a helpful AI assistant answering questions about files.")
    }
}
