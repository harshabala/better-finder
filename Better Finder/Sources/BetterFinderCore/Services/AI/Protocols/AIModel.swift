import Foundation

public protocol AIModel: Sendable {
    func generate(prompt: String, systemPrompt: String?) async throws -> String
    func embed(text: String) async throws -> [Float]
    var isAvailable: Bool { get async }
    var displayName: String { get }
    var qualityTier: QualityTier { get }
}

public enum QualityTier: String, Codable, Sendable {
    case localFast
    case cloudBest
}

public enum AITaskType {
    case embedding
    case fastLocal
    case bestQuality
}
