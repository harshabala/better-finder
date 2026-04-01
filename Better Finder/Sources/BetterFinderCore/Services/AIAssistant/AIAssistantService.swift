import Foundation

public final class AIAssistantService: @unchecked Sendable {
    
    private let router: RequestRouter
    public let fileQA: FileQAService
    public let semanticSearch: SemanticSearchService
    public let smartTags: SmartTagService
    
    public init(router: RequestRouter) {
        self.router = router
        self.fileQA = FileQAService(router: router)
        self.semanticSearch = SemanticSearchService(router: router)
        self.smartTags = SmartTagService(router: router)
    }
    
    public func ask(question: String, about urls: [URL]) async throws -> String {
        try await fileQA.answer(question: question, about: urls)
    }
}
