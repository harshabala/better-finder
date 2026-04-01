import Foundation

public struct OrganizationSuggestion: Identifiable, Codable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let suggestedDestination: URL
    public let reason: String
    public let confidence: Double
    public let category: Category
    public let createdAt: Date
    
    public enum Category: String, Codable, Sendable {
        case byType
        case byDate
        case byProject
        case duplicate
        case cleanup
    }
    
    public init(
        sourceURL: URL,
        suggestedDestination: URL,
        reason: String,
        confidence: Double,
        category: Category
    ) {
        self.id = UUID()
        self.sourceURL = sourceURL
        self.suggestedDestination = suggestedDestination
        self.reason = reason
        self.confidence = confidence
        self.category = category
        self.createdAt = Date()
    }
}
