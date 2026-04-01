import Foundation

public final class ModelConfiguration: @unchecked Sendable {
    
    public enum Preference: String, Codable {
        case localOnly
        case cloudOnly
        case hybrid
    }
    
    public var preference: Preference
    public var preferCloudForQuality: Bool
    public var openAIKey: String?
    public var claudeKey: String?
    public var localModelPath: String?
    
    public init() {
        self.preference = .hybrid
        self.preferCloudForQuality = true
    }
    
    public func save() {
        if let data = try? JSONEncoder().encode(preference.rawValue) {
            UserDefaults.standard.set(data, forKey: "aiModelPreference")
        }
    }
    
    public static func load() -> ModelConfiguration {
        let config = ModelConfiguration()
        if let data = UserDefaults.standard.data(forKey: "aiModelPreference"),
           let raw = try? JSONDecoder().decode(String.self, from: data),
           let pref = Preference(rawValue: raw) {
            config.preference = pref
        }
        return config
    }
}
