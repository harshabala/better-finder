import Foundation
import NaturalLanguage

public final class LocalModelRunner: AIModel {
    
    public var isAvailable: Bool { get async { true } }
    public var displayName: String { "Local (Apple Silicon)" }
    public var qualityTier: QualityTier { .localFast }
    
    public init() {}
    
    public func generate(prompt: String, systemPrompt: String?) async throws -> String {
        throw AIError.localModelNotImplemented
    }
    
    public func embed(text: String) async throws -> [Float] {
        let embedding = NLEmbedding.sentenceEmbedding(for: .english)
        guard let vector = embedding?.vector(for: text) else {
            throw AIError.embeddingFailed
        }
        return vector.map { Float($0) }
    }
}

public enum AIError: Error, LocalizedError {
    case localModelNotImplemented
    case embeddingFailed
    case cloudModelNotConfigured
    
    public var errorDescription: String? {
        switch self {
        case .localModelNotImplemented:
            return "Local model not yet implemented"
        case .embeddingFailed:
            return "Failed to generate embedding"
        case .cloudModelNotConfigured:
            return "Cloud model not configured"
        }
    }
}
