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
        UserDefaults.standard.set(preference.rawValue, forKey: "aiModelPreference")
        UserDefaults.standard.set(preferCloudForQuality, forKey: "aiPreferCloudForQuality")
        UserDefaults.standard.set(localModelPath, forKey: "aiLocalModelPath")
        // API keys are stored via SecureKeyManager — not UserDefaults
        if let key = openAIKey {
            try? SecureKeyManager.shared.saveKey(key, for: "openai")
        }
        if let key = claudeKey {
            try? SecureKeyManager.shared.saveKey(key, for: "claude")
        }
    }

    public static func load() -> ModelConfiguration {
        let config = ModelConfiguration()
        if let raw = UserDefaults.standard.string(forKey: "aiModelPreference"),
           let pref = Preference(rawValue: raw) {
            config.preference = pref
        }
        config.preferCloudForQuality = UserDefaults.standard.object(forKey: "aiPreferCloudForQuality") as? Bool ?? true
        config.localModelPath = UserDefaults.standard.string(forKey: "aiLocalModelPath")
        config.openAIKey = SecureKeyManager.shared.getKey(for: "openai")
        config.claudeKey = SecureKeyManager.shared.getKey(for: "claude")
        return config
    }
}
