import Foundation

public final class CloudModelClient: AIModel {
    
    private let config: ModelConfiguration
    
    public var isAvailable: Bool { get async {
        SecureKeyManager.shared.getKey(for: "openai") != nil ||
        SecureKeyManager.shared.getKey(for: "claude") != nil
    }}
    public var displayName: String { "Cloud (OpenAI/Claude)" }
    public var qualityTier: QualityTier { .cloudBest }
    
    public init(config: ModelConfiguration = ModelConfiguration()) {
        self.config = config
    }
    
    public func generate(prompt: String, systemPrompt: String?) async throws -> String {
        // Try OpenAI first
        if let apiKey = SecureKeyManager.shared.getKey(for: "openai") {
            return try await callOpenAI(prompt: prompt, systemPrompt: systemPrompt, apiKey: apiKey)
        }
        
        // Fallback to Claude
        if let apiKey = SecureKeyManager.shared.getKey(for: "claude") {
            return try await callClaude(prompt: prompt, systemPrompt: systemPrompt, apiKey: apiKey)
        }
        
        throw AIError.cloudModelNotConfigured
    }
    
    private func callOpenAI(prompt: String, systemPrompt: String?, apiKey: String) async throws -> String {
        let url = URL(string: "https://api.openai.com/v1/chat/completions")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [[String: String]] = []
        if let systemPrompt = systemPrompt, !systemPrompt.isEmpty {
            messages.append(["role": "system", "content": systemPrompt])
        }
        messages.append(["role": "user", "content": prompt])

        let body: [String: Any] = [
            "model": "gpt-4o-mini",
            "messages": messages
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIError.cloudModelNotConfigured
        }

        guard httpResponse.statusCode == 200 else {
            throw AIError.cloudModelNotConfigured
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let firstChoice = choices.first,
              let message = firstChoice["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIError.cloudModelNotConfigured
        }

        return content
    }
    
    private func callClaude(prompt: String, systemPrompt: String?, apiKey: String) async throws -> String {
        let url = URL(string: "https://api.anthropic.com/v1/messages")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [[String: String]] = []
        if let systemPrompt = systemPrompt, !systemPrompt.isEmpty {
            messages.append(["role": "user", "content": systemPrompt + "\n\n" + prompt])
        } else {
            messages.append(["role": "user", "content": prompt])
        }

        let body: [String: Any] = [
            "model": "claude-3-5-haiku-20241022",
            "max_tokens": 1024,
            "messages": messages
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIError.cloudModelNotConfigured
        }

        guard httpResponse.statusCode == 200 else {
            throw AIError.cloudModelNotConfigured
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]],
              let firstBlock = content.first,
              let text = firstBlock["text"] as? String else {
            throw AIError.cloudModelNotConfigured
        }

        return text
    }
    
    public func embed(text: String) async throws -> [Float] {
        guard let apiKey = SecureKeyManager.shared.getKey(for: "openai") else {
            throw AIError.cloudModelNotConfigured
        }

        let url = URL(string: "https://api.openai.com/v1/embeddings")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": "text-embedding-3-small",
            "input": text
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIError.embeddingFailed
        }

        guard httpResponse.statusCode == 200 else {
            throw AIError.embeddingFailed
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataArray = json["data"] as? [[String: Any]],
              let firstItem = dataArray.first,
              let embedding = firstItem["embedding"] as? [Double] else {
            throw AIError.embeddingFailed
        }

        return embedding.map { Float($0) }
    }
}
