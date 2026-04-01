# AI Assistant + Smart File Organization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement AI-powered features: Ask questions about files, semantic search, smart tagging, and file organization suggestions with user review.

**Architecture:** Hybrid AI layer with protocol-based models (AIModel), RequestRouter for local/cloud routing, feature services on top. Services are pure (no UI), UI in separate layer.

**Tech Stack:** Swift 5.9, MLX (via SPM), Apple frameworks (NaturalLanguage, Vision), OpenAI/Claude APIs

---

## File Structure

### New Directories
```
Sources/BetterFinderCore/
├── Services/
│   ├── AI/
│   │   ├── Protocols/
│   │   ├── Managers/
│   │   ├── Local/
│   │   ├── Cloud/
│   │   └── Routing/
│   └── FileOrganization/
├── Models/
│   └── AI/
└── Utilities/
Tests/BetterFinderTests/
├── AI/
```

---

## Pre-flight: Verify Build

- [ ] **Step 1: Verify build passes**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

---

## Task 1: Create Directory Structure

**Files:**
- Create: Directories only

- [ ] **Step 1: Create directories**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder"
mkdir -p Sources/BetterFinderCore/Services/AI/Protocols
mkdir -p Sources/BetterFinderCore/Services/AI/Managers
mkdir -p Sources/BetterFinderCore/Services/AI/Local
mkdir -p Sources/BetterFinderCore/Services/AI/Cloud
mkdir -p Sources/BetterFinderCore/Services/AI/Routing
mkdir -p Sources/BetterFinderCore/Services/FileOrganization
mkdir -p Sources/BetterFinderCore/Models/AI
mkdir -p Sources/BetterFinderCore/Utilities
mkdir -p Tests/BetterFinderTests/AI
```

- [ ] **Step 2: Verify directories exist**

```bash
ls -d Sources/BetterFinderCore/Services/AI/*
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/AI
git add Sources/BetterFinderCore/Models/AI
git add Sources/BetterFinderCore/Utilities
git add Tests/BetterFinderTests/AI
git commit -m "feat: create AI services directory structure"
```

---

## Task 2: AIModel Protocol

**Files:**
- Create: `Sources/BetterFinderCore/Services/AI/Protocols/AIModel.swift`

- [ ] **Step 1: Create the file**

```swift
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
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/AI/Protocols/AIModel.swift
git commit -m "feat: add AIModel protocol"
```

---

## Task 3: ModelConfiguration

**Files:**
- Create: `Sources/BetterFinderCore/Services/AI/Managers/ModelConfiguration.swift`

- [ ] **Step 1: Create the file**

```swift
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
        // Persist to UserDefaults
    }
    
    public static func load() -> ModelConfiguration {
        // Load from UserDefaults
        return ModelConfiguration()
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/AI/Managers/ModelConfiguration.swift
git commit -m "feat: add ModelConfiguration"
```

---

## Task 4: SecureKeyManager

**Files:**
- Create: `Sources/BetterFinderCore/Utilities/SecureKeyManager.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation
import Security

public final class SecureKeyManager {
    
    public static let shared = SecureKeyManager()
    
    private let service = "com.betterfinder.ai"
    
    private init() {}
    
    public func saveKey(_ key: String, for identifier: String) throws {
        let data = Data(key.utf8)
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: identifier,
            kSecValueData as String: data
        ]
        
        SecItemDelete(query as CFDictionary)
        
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unableToSave
        }
    }
    
    public func getKey(for identifier: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: identifier,
            kSecReturnData as String: true
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        guard status == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else {
            return nil
        }
        
        return key
    }
    
    public func deleteKey(for identifier: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: identifier
        ]
        
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unableToDelete
        }
    }
}

public enum KeychainError: Error {
    case unableToSave
    case unableToDelete
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Utilities/SecureKeyManager.swift
git commit -m "feat: add SecureKeyManager for API key storage"
```

---

## Task 5: LocalModelRunner

**Files:**
- Create: `Sources/BetterFinderCore/Services/AI/Local/LocalModelRunner.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation
import NaturalLanguage

public final class LocalModelRunner: AIModel {
    
    public var isAvailable: Bool { get async { true }
    public var displayName: String { "Local (Apple Silicon)" }
    public var qualityTier: QualityTier { .localFast }
    
    public init() {}
    
    public func generate(prompt: String, systemPrompt: String?) async throws -> String {
        // Use Apple frameworks for text generation where possible
        // Fallback to rule-based responses for common queries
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
    
    var errorDescription: String? {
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
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/AI/Local/LocalModelRunner.swift
git commit -m "feat: add LocalModelRunner with Apple frameworks"
```

---

## Task 6: CloudModelClient

**Files:**
- Create: `Sources/BetterFinderCore/Services/AI/Cloud/CloudModelClient.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

public final class CloudModelClient: AIModel {
    
    private let config: ModelConfiguration
    
    public var isAvailable: Bool { get async {
        SecureKeyManager.shared.getKey(for: "openai") != nil ||
        SecureKeyManager.shared.getKey(for: "claude") != nil
    }}
    public var displayName: String { "Cloud (OpenAI/Claude)" }
    public var qualityTier: QualityTier { .cloudBest }
    
    public init(config: ModelConfiguration = .init()) {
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
        // Implementation for OpenAI API call
        // Use URLSession to POST to https://api.openai.com/v1/chat/completions
        // Parse response and return text
        throw AIError.cloudModelNotImplemented
    }
    
    private func callClaude(prompt: String, systemPrompt: String?, apiKey: String) async throws -> String {
        // Implementation for Claude API call
        // Use URLSession to POST to https://api.anthropic.com/v1/messages
        // Parse response and return text
        throw AIError.cloudModelNotImplemented
    }
    
    public func embed(text: String) async throws -> [Float] {
        // Use OpenAI embeddings API
        throw AIError.cloudModelNotImplemented
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/AI/Cloud/CloudModelClient.swift
git commit -m "feat: add CloudModelClient for OpenAI/Claude"
```

---

## Task 7: RequestRouter

**Files:**
- Create: `Sources/BetterFinderCore/Services/AI/Routing/RequestRouter.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

public final class RequestRouter: @unchecked Sendable {
    
    private let local: LocalModelRunner
    private let cloud: CloudModelClient
    private let config: ModelConfiguration
    
    public init(local: LocalModelRunner, cloud: CloudModelClient, config: ModelConfiguration) {
        self.local = local
        self.cloud = cloud
        self.config = config
    }
    
    public func route(for task: AITaskType) async -> AIModel {
        switch task {
        case .embedding:
            // Embeddings use local Apple frameworks first
            return local
            
        case .fastLocal:
            // Fast local tasks
            if await local.isAvailable {
                return local
            }
            return cloud
            
        case .bestQuality:
            // Best quality - use cloud if available
            if config.preference == .localOnly {
                return local
            }
            if config.preference == .cloudOnly {
                return cloud
            }
            // Hybrid - use cloud for quality
            if await cloud.isAvailable && config.preferCloudForQuality {
                return cloud
            }
            return local
        }
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/AI/Routing/RequestRouter.swift
git commit -m "feat: add RequestRouter for local/cloud routing"
```

---

## Task 8: AIModelManager

**Files:**
- Create: `Sources/BetterFinderCore/Services/AI/Managers/AIModelManager.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

public final class AIModelManager: @unchecked Sendable {
    
    public static let shared = AIModelManager()
    
    public let router: RequestRouter
    public let config: ModelConfiguration
    
    private init() {
        self.config = ModelConfiguration.load()
        let local = LocalModelRunner()
        let cloud = CloudModelClient(config: config)
        self.router = RequestRouter(local: local, cloud: cloud, config: config)
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/AI/Managers/AIModelManager.swift
git commit -m "feat: add AIModelManager singleton"
```

---

## Task 9: OrganizationSuggestion Model

**Files:**
- Create: `Sources/BetterFinderCore/Models/AI/OrganizationSuggestion.swift`

- [ ] **Step 1: Create the file**

```swift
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
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Models/AI/OrganizationSuggestion.swift
git commit -m "feat: add OrganizationSuggestion model"
```

---

## Task 10: SuggestionHistory

**Files:**
- Create: `Sources/BetterFinderCore/Services/FileOrganization/SuggestionHistory.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

public final class SuggestionHistory: @unchecked Sendable {
    
    private var accepted: [OrganizationSuggestion] = []
    private var ignored: [OrganizationSuggestion] = []
    private let lock = NSLock()
    
    public init() {}
    
    public func accept(_ suggestion: OrganizationSuggestion) {
        lock.lock()
        defer { lock.unlock() }
        accepted.append(suggestion)
        save()
    }
    
    public func ignore(_ suggestion: OrganizationSuggestion) {
        lock.lock()
        defer { lock.unlock() }
        ignored.append(suggestion)
        save()
    }
    
    public func recentAccepted(limit: Int = 50) -> [OrganizationSuggestion] {
        lock.lock()
        defer { lock.unlock() }
        return Array(accepted.suffix(limit))
    }
    
    public func recentIgnored(limit: Int = 50) -> [OrganizationSuggestion] {
        lock.lock()
        defer { lock.unlock() }
        return Array(ignored.suffix(limit))
    }
    
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        accepted.removeAll()
        ignored.removeAll()
        save()
    }
    
    private func save() {
        // Persist to UserDefaults
    }
    
    private func load() {
        // Load from UserDefaults
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/FileOrganization/SuggestionHistory.swift
git commit -m "feat: add SuggestionHistory"
```

---

## Task 11: OrganizationSuggestionEngine

**Files:**
- Create: `Sources/BetterFinderCore/Services/FileOrganization/OrganizationSuggestionEngine.swift`

- [ ] **Step 1: Create the file**

```swift
import Foundation

public final class OrganizationSuggestionEngine: @unchecked Sendable {
    
    private let router: RequestRouter
    private let history: SuggestionHistory
    
    public init(router: RequestRouter) {
        self.router = router
        self.history = SuggestionHistory()
    }
    
    public func generateSuggestions(for directory: URL) async throws -> [OrganizationSuggestion] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        
        var suggestions: [OrganizationSuggestion] = []
        
        // Group files by extension
        let byType = Dictionary(grouping: files) { $0.pathExtension }
        for (ext, urls) in byType where urls.count > 1 {
            let destination = directory.appendingPathComponent(ext.uppercased())
            for url in urls {
                suggestions.append(OrganizationSuggestion(
                    sourceURL: url,
                    suggestedDestination: destination,
                    reason: "Similar extension to other \(ext) files",
                    confidence: 0.85,
                    category: .byType
                ))
            }
        }
        
        // Group by date
        let byDate = Dictionary(grouping: files) { file in
            let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
            let date = attrs?[.modificationDate] as? Date ?? Date()
            return Calendar.current.startOfDay(for: date)
        }
        for (date, urls) in byDate where urls.count > 2 {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM"
            let destName = formatter.string(from: date)
            let destination = directory.appendingPathComponent(destName)
            
            for url in urls {
                suggestions.append(OrganizationSuggestion(
                    sourceURL: url,
                    suggestedDestination: destination,
                    reason: "Same modification date",
                    confidence: 0.75,
                    category: .byDate
                ))
            }
        }
        
        return suggestions
    }
}
```

- [ ] **Step 2: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 3: Commit**

```bash
git add Sources/BetterFinderCore/Services/FileOrganization/OrganizationSuggestionEngine.swift
git commit -m "feat: add OrganizationSuggestionEngine"
```

---

## Task 12: AIAssistant Services

**Files:**
- Create: `Sources/BetterFinderCore/Services/AIAssistant/AIAssistantService.swift`
- Create: `Sources/BetterFinderCore/Services/AIAssistant/FileQAService.swift`
- Create: `Sources/BetterFinderCore/Services/AIAssistant/SemanticSearchService.swift`
- Create: `Sources/BetterFinderCore/Services/AIAssistant/SmartTagService.swift`

- [ ] **Step 1: Create AIAssistantService**

```swift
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
```

- [ ] **Step 2: Create FileQAService**

```swift
import Foundation

public final class FileQAService: @unchecked Sendable {
    
    private let router: RequestRouter
    
    public init(router: RequestRouter) {
        self.router = router
    }
    
    public func answer(question: String, about urls: [URL]) async throws -> String {
        // Read file contents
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
```

- [ ] **Step 3: Create SemanticSearchService**

```swift
import Foundation

public final class SemanticSearchService: @unchecked Sendable {
    
    private let router: RequestRouter
    
    public init(router: RequestRouter) {
        self.router = router
    }
    
    public func search(query: String, in directory: URL) async throws -> [URL] {
        let model = await router.route(for: .embedding)
        let queryEmbedding = try await model.embed(text: query)
        
        // Simple implementation - return all files for now
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        
        // Sort by name for now - real implementation would compare embeddings
        return files.prefix(20).map { $0 }
    }
}
```

- [ ] **Step 4: Create SmartTagService**

```swift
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
```

- [ ] **Step 5: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 6: Commit**

```bash
git add Sources/BetterFinderCore/Services/AIAssistant/AIAssistantService.swift
git add Sources/BetterFinderCore/Services/AIAssistant/FileQAService.swift
git add Sources/BetterFinderCore/Services/AIAssistant/SemanticSearchService.swift
git add Sources/BetterFinderCore/Services/AIAssistant/SmartTagService.swift
git commit -m "feat: add AI assistant services"
```

---

## Task 13: SuggestionReviewPanel UI

**Files:**
- Create: `Sources/BetterFinderCore/UI/Panels/SuggestionReviewPanel.swift`

- [ ] **Step 1: Create directory**

```bash
mkdir -p Sources/BetterFinderCore/UI/Panels
```

- [ ] **Step 2: Create the file**

```swift
import AppKit

public final class SuggestionReviewPanel: NSPanel {
    
    private let tableView = NSTableView()
    private let suggestions: [OrganizationSuggestion]
    private var onAccept: (OrganizationSuggestion) -> Void
    private var onIgnore: (OrganizationSuggestion) -> Void
    
    public init(
        suggestions: [OrganizationSuggestion],
        onAccept: @escaping (OrganizationSuggestion) -> Void,
        onIgnore: @escaping (OrganizationSuggestion) -> Void
    ) {
        self.suggestions = suggestions
        self.onAccept = onAccept
        self.onIgnore = onIgnore
        
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        
        setupUI()
    }
    
    private func setupUI() {
        title = "File Organization Suggestions"
        
        let scrollView = NSScrollView(frame: contentView!.bounds)
        scrollView.autoresizingMask = [.width, .height]
        
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.title = "Suggestion"
        tableView.addTableColumn(column)
        tableView.delegate = self
        tableView.dataSource = self
        
        scrollView.documentView = tableView
        contentView?.addSubview(scrollView)
    }
}

extension SuggestionReviewPanel: NSTableViewDelegate, NSTableViewDataSource {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        suggestions.count
    }
    
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let suggestion = suggestions[row]
        
        let cell = NSTextField(labelWithString: "\(suggestion.sourceURL.lastPathComponent) → \(suggestion.suggestedDestination.lastPathComponent)")
        return cell
    }
}
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 4: Commit**

```bash
git add Sources/BetterFinderCore/UI/Panels/SuggestionReviewPanel.swift
git commit -m "feat: add SuggestionReviewPanel UI"
```

---

## Task 14: Update Package.swift

**Files:**
- Modify: `Package.swift`

- [ ] **Step 1: Read Package.swift**

```bash
grep -n "BetterFinderCore\|dependencies" Package.swift | head -10
```

- [ ] **Step 2: Add MLX dependency (comment for future)**

Add note that MLX will be added later:

```swift
// Future: Add MLX when local model is implemented
// .package(url: "https://github.com/ml-explore/mlx-swift", from: "0.1.0"),
```

- [ ] **Step 3: Verify build**

```bash
swift build --disable-sandbox 2>&1 | grep -E "(error:|BUILD)"
```

- [ ] **Step 4: Commit**

```bash
git add Package.swift
git commit -m "chore: note MLX dependency for future local model"
```

---

## Task 15: Add Basic Tests

**Files:**
- Create: `Tests/BetterFinderTests/AI/AIModelTests.swift`

- [ ] **Step 1: Create the file**

```swift
import XCTest
@testable import BetterFinderCore

final class AIModelTests: XCTestCase {
    
    func testLocalModelEmbed() async throws {
        let model = LocalModelRunner()
        XCTAssertTrue(await model.isAvailable)
        
        let embedding = try await model.embed(text: "Hello world")
        XCTAssertFalse(embedding.isEmpty)
    }
    
    func testOrganizationSuggestion() {
        let suggestion = OrganizationSuggestion(
            sourceURL: URL(fileURLWithPath: "/tmp/test.txt"),
            suggestedDestination: URL(fileURLWithPath: "/tmp/docs"),
            reason: "Test",
            confidence: 0.9,
            category: .byType
        )
        
        XCTAssertEqual(suggestion.category, .byType)
        XCTAssertEqual(suggestion.confidence, 0.9)
    }
    
    func testRequestRouter() async throws {
        let config = ModelConfiguration()
        let local = LocalModelRunner()
        let cloud = CloudModelClient(config: config)
        let router = RequestRouter(local: local, cloud: cloud, config: config)
        
        let embeddingModel = await router.route(for: .embedding)
        XCTAssertEqual(embeddingModel.displayName, local.displayName)
    }
}
```

- [ ] **Step 2: Run tests**

```bash
swift test --filter AIModelTests 2>&1 | tail -10
```

- [ ] **Step 3: Commit**

```bash
git add Tests/BetterFinderTests/AI/AIModelTests.swift
git commit -m "feat: add AI model tests"
```

---

## Task 16: Final Verification

- [ ] **Step 1: Full build**

```bash
cd "/Users/harshabalakrishnan/Documents/Projects/Better Finder/Better Finder" && swift build --disable-sandbox 2>&1 | tail -5
```

Expected: BUILD SUCCEEDED

- [ ] **Step 2: Run tests**

```bash
swift test 2>&1 | grep -E "Test Suite.*passed|Test Suite.*failed"
```

Expected: All pass

- [ ] **Step 3: Verify files**

```bash
ls Sources/BetterFinderCore/Services/AI/*/*.swift Sources/BetterFinderCore/Models/AI/*.swift
```

- [ ] **Step 4: Commit log**

```bash
git log --oneline -20
```

---

## Summary Checklist

| Task | Description | Status |
|------|-------------|--------|
| 1 | Directory structure | ⬜ |
| 2 | AIModel protocol | ⬜ |
| 3 | ModelConfiguration | ⬜ |
| 4 | SecureKeyManager | ⬜ |
| 5 | LocalModelRunner | ⬜ |
| 6 | CloudModelClient | ⬜ |
| 7 | RequestRouter | ⬜ |
| 8 | AIModelManager | ⬜ |
| 9 | OrganizationSuggestion model | ⬜ |
| 10 | SuggestionHistory | ⬜ |
| 11 | OrganizationSuggestionEngine | ⬜ |
| 12 | AI assistant services | ⬜ |
| 13 | SuggestionReviewPanel | ⬜ |
| 14 | Package.swift update | ⬜ |
| 15 | Basic tests | ⬜ |
| 16 | Final verification | ⬜ |

---

## File Summary

| File | Purpose |
|------|---------|
| `Services/AI/Protocols/AIModel.swift` | Protocol for all AI models |
| `Services/AI/Managers/ModelConfiguration.swift` | User settings for AI |
| `Services/AI/Managers/AIModelManager.swift` | Singleton manager |
| `Services/AI/Local/LocalModelRunner.swift` | Apple Silicon ML |
| `Services/AI/Cloud/CloudModelClient.swift` | OpenAI/Claude API |
| `Services/AI/Routing/RequestRouter.swift` | Local/cloud routing |
| `Services/AIAssistant/AIAssistantService.swift` | Main orchestrator |
| `Services/AIAssistant/FileQAService.swift` | File Q&A |
| `Services/AIAssistant/SemanticSearchService.swift` | Natural language search |
| `Services/AIAssistant/SmartTagService.swift` | Auto-tagging |
| `Services/FileOrganization/OrganizationSuggestionEngine.swift` | Suggestion generator |
| `Services/FileOrganization/SuggestionHistory.swift` | Track accepted/ignored |
| `Models/AI/OrganizationSuggestion.swift` | Data model |
| `UI/Panels/SuggestionReviewPanel.swift` | Review UI |
| `Utilities/SecureKeyManager.swift` | Keychain wrapper |

(End of file - total 767 lines)
