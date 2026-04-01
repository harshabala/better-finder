# AI Assistant + Smart File Organization - Design Specification

> **Status:** Approved
> **Date:** 2026-04-01

## Overview

Implement AI-powered features for Better Finder:
1. **Ask questions about files** - AI-powered Q&A for file content
2. **Smart categorization** - Auto-tag files based on content analysis
3. **Semantic search** - Natural language file search
4. **File organization suggestions** - AI suggestions with user review

Architecture uses **hybrid approach**: local MLX on Apple Silicon + cloud API fallback.

---

## Architecture Overview

### Hybrid AI Pipeline

```
User Query → RequestRouter
                ↓
        ┌───────┴───────┐
        ↓               ↓
   Local (MLX)      Cloud (API)
   - Apple Silicon  - OpenAI/Claude
   - Neural Engine  - Best quality
   - Offline        - Internet required
```

### Clean Folder Structure

```
BetterFinderCore/
├── Services/
│   ├── AI/
│   │   ├── Protocols/
│   │   │   └── AIModel.swift
│   │   ├── Managers/
│   │   │   ├── AIModelManager.swift
│   │   │   └── ModelConfiguration.swift
│   │   ├── Local/
│   │   │   └── LocalModelRunner.swift
│   │   ├── Cloud/
│   │   │   └── CloudModelClient.swift
│   │   └── Routing/
│   │       └── RequestRouter.swift
│   │
│   ├── AIAssistant/
│   │   ├── AIAssistantService.swift
│   │   ├── FileQAService.swift
│   │   ├── SemanticSearchService.swift
│   │   └── SmartTagService.swift
│   │
│   └── FileOrganization/
│       ├── OrganizationSuggestionEngine.swift
│       └── SuggestionHistory.swift
│
├── UI/
│   └── Panels/
│       └── SuggestionReviewPanel.swift
│
├── Models/
│   └── AI/
│       └── OrganizationSuggestion.swift
│
└── Utilities/
    └── SecureKeyManager.swift
```

### Key Principles

1. **Services pure** - No UI code, no `@Observable`/`@MainActor` in services
2. **Protocol-based** - All models conform to `AIModel`
3. **Dependency injection** - Feature services receive `AIModelManager.shared.router`
4. **Modern Swift** - async/await everywhere
5. **Offline-first** - Local MLX when possible, cloud fallback

---

## Part 1: AI Foundation Layer

### AIModel Protocol

```swift
import Foundation

public protocol AIModel: Sendable {
    func generate(prompt: String, systemPrompt: String?) async throws -> String
    func embed(text: String) async throws -> [Float]  // for semantic search
    var isAvailable: Bool { get async }
    var displayName: String { get }
    var qualityTier: QualityTier { get }
}

public enum QualityTier: String, Codable, Sendable {
    case localFast
    case cloudBest
}
```

### Request Router

```swift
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
        case .embedding, .fastLocal:
            return await local.isAvailable ? local : cloud
        case .bestQuality:
            return config.preferCloudForQuality ? cloud : local
        }
    }
}

public enum AITaskType {
    case embedding      // Semantic search embeddings
    case fastLocal      // Quick local tasks
    case bestQuality    // Complex reasoning
}
```

### AIModel Manager

```swift
public final class AIModelManager: @unchecked Sendable {
    public static let shared = AIModelManager()
    
    public let router: RequestRouter
    public let config: ModelConfiguration
    
    private init() {
        let config = ModelConfiguration()
        let local = LocalModelRunner()
        let cloud = CloudModelClient()
        self.config = config
        self.router = RequestRouter(local: local, cloud: cloud, config: config)
    }
}
```

### Model Configuration

```swift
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
}
```

### Local Model Runner

**Uses:**
- MLX framework for Apple Silicon
- Apple `NaturalLanguage` framework for embeddings
- `Vision` framework for image classification

```swift
public final class LocalModelRunner: AIModel {
    public var isAvailable: Bool { get async { true } }
    public var displayName: String { "Local (MLX + Apple Silicon)" }
    public var qualityTier: QualityTier { .localFast }
    
    public func generate(prompt: String, systemPrompt: String?) async throws -> String {
        // Use MLX for text generation
        // Fallback to NaturalLanguage for embeddings
    }
    
    public func embed(text: String) async throws -> [Float] {
        // Use Apple's NLEmbedding for semantic search
    }
}
```

### Cloud Model Client

**Supports:**
- OpenAI GPT-4o
- Claude 3.5 Sonnet

```swift
public final class CloudModelClient: AIModel {
    public var isAvailable: Bool { get async { config.openAIKey != nil || config.claudeKey != nil } }
    public var displayName: String { "Cloud (OpenAI/Claude)" }
    public var qualityTier: QualityTier { .cloudBest }
    
    public func generate(prompt: String, systemPrompt: String?) async throws -> String {
        // Call OpenAI or Claude API based on config
    }
    
    public func embed(text: String) async throws -> [Float] {
        // Use OpenAI embeddings API
    }
}
```

### Secure Key Manager

```swift
public final class SecureKeyManager {
    public static let shared = SecureKeyManager()
    
    private let keychain = Keychain(service: "com.betterfinder.ai")
    
    public func saveKey(_ key: String, for service: String) throws {
        try keychain.set(key, key: service)
    }
    
    public func getKey(for service: String) -> String? {
        try? keychain.get(key: service)
    }
    
    public func deleteKey(for service: String) throws {
        try keychain.delete(key: service)
    }
}
```

---

## Part 2: AI Assistant Services

### AI Assistant Service

Main orchestrator for AI features.

```swift
public final class AIAssistantService: @unchecked Sendable {
    private let router: RequestRouter
    private let fileQA: FileQAService
    private let semanticSearch: SemanticSearchService
    private let smartTags: SmartTagService
    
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

### File Q&A Service

Answers questions about file content.

```swift
public final class FileQAService: @unchecked Sendable {
    public func answer(question: String, about urls: [URL]) async throws -> String {
        // 1. Read file content (text files, code, etc.)
        // 2. Build context prompt
        // 3. Route to best model
        // 4. Return answer
    }
}
```

### Semantic Search Service

Natural language file search.

```swift
public final class SemanticSearchService: @unchecked Sendable {
    public func search(query: String, in directory: URL) async throws -> [URL] {
        // 1. Get query embedding
        // 2. Compare with file embeddings in index
        // 3. Return ranked results
    }
}
```

### Smart Tag Service

Auto-categorizes files using AI.

```swift
public final class SmartTagService: @unchecked Sendable {
    public func generateTags(for url: URL) async throws -> [String] {
        // 1. Analyze file content
        // 2. Generate relevant tags
        // 3. Return tag suggestions
    }
}
```

---

## Part 3: File Organization

### Organization Suggestion Engine

Generates organization suggestions based on AI analysis.

```swift
public final class OrganizationSuggestionEngine: @unchecked Sendable {
    private let router: RequestRouter
    private let history: SuggestionHistory
    
    public init(router: RequestRouter) {
        self.router = router
        self.history = SuggestionHistory()
    }
    
    public func generateSuggestions(for directory: URL) async throws -> [OrganizationSuggestion] {
        // 1. Scan directory
        // 2. Analyze file types, content, patterns
        // 3. Generate organization suggestions
        // 4. Store in history
        // 5. Return suggestions
    }
}
```

### Suggestion Model

```swift
public struct OrganizationSuggestion: Identifiable, Codable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let suggestedDestination: URL
    public let reason: String
    public let confidence: Double  // 0.0 - 1.0
    public let category: Category
    public let createdAt: Date
    
    public enum Category: String, Codable {
        case byType
        case byDate
        case byProject
        case duplicate
        case cleanup
    }
    
    public init(sourceURL: URL, suggestedDestination: URL, reason: String, confidence: Double, category: Category) {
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

### Suggestion History

Tracks accepted/ignored suggestions.

```swift
public final class SuggestionHistory: @unchecked Sendable {
    private var accepted: [OrganizationSuggestion] = []
    private var ignored: [OrganizationSuggestion] = []
    
    public func accept(_ suggestion: OrganizationSuggestion) {
        accepted.append(suggestion)
    }
    
    public func ignore(_ suggestion: OrganizationSuggestion) {
        ignored.append(suggestion)
    }
    
    public func recentAccepted(limit: Int = 50) -> [OrganizationSuggestion] {
        Array(accepted.suffix(limit))
    }
}
```

---

## Part 4: UI Panels

### Suggestion Review Panel

User reviews AI suggestions before files are moved.

**Features:**
- List of suggestions with confidence scores
- Preview source → destination
- Accept / Ignore / Ignore All for category
- Shows reason for suggestion
- Batch actions for multiple suggestions

**UI Layout:**
```
┌─────────────────────────────────────────────┐
│ 📁 File Organization Suggestions      [X]   │
├─────────────────────────────────────────────┤
│ Found 12 suggestions                        │
│                                             │
│ ┌─────────────────────────────────────────┐ │
│ │ 📄 report_q4.pdf                         │ │
│ │ → Documents/2024/Q4/          95%        │ │
│ │ Reason: Based on date and content        │ │
│ │                        [Accept] [Ignore] │ │
│ └─────────────────────────────────────────┘ │
│                                             │
│ ┌─────────────────────────────────────────┐ │
│ │ 🖼️ screenshot.png                        │ │
│ │ → Screenshots/              88%          │ │
│ │ Reason: Similar to other screenshots     │ │
│ │                        [Accept] [Ignore] │ │
│ └─────────────────────────────────────────┘ │
│                                             │
├─────────────────────────────────────────────┤
│ [Accept All] [Ignore All] [Review Later]    │
└─────────────────────────────────────────────┘
```

---

## Part 5: AI Access Points

### 1. Command Palette (Cmd+Shift+P)

- Type "ask" or "?" to activate AI chat
- Quick access to all AI features

### 2. Sidebar AI Panel

- Dedicated AI section in sidebar
- Shows recent questions
- Quick actions

### 3. Right-Click Context Menu

- "Ask AI about this file"
- "Get AI suggestions for this folder"
- "Find similar files"

### 4. Keyboard Shortcuts

- `Cmd+?` - Open AI assistant
- `Cmd+Shift+S` - Open semantic search
- `Cmd+Shift+G` - Generate organization suggestions

---

## Implementation Order

### Phase 1: Foundation
1. `AIModel` protocol
2. `RequestRouter`
3. `AIModelManager`
4. `ModelConfiguration`
5. `SecureKeyManager`

### Phase 2: Local Model
6. `LocalModelRunner` with MLX + Apple frameworks

### Phase 3: Cloud Model
7. `CloudModelClient` for OpenAI/Claude

### Phase 4: AI Services
8. `AIAssistantService`
9. `FileQAService`
10. `SemanticSearchService`
11. `SmartTagService`

### Phase 5: File Organization
12. `OrganizationSuggestionEngine`
13. `SuggestionHistory`
14. `SuggestionReviewPanel`

### Phase 6: UI Integration
15. Command palette AI
16. Sidebar AI panel
17. Context menu integration

---

## Dependencies

### Required (SPM)
```swift
// Package.swift additions
.package(url: "https://github.com/ml-explore/mlx-swift", from: "0.1.0"),
```

### Apple Frameworks (built-in)
- `NaturalLanguage` - Text embeddings
- `Vision` - Image classification
- `SoundAnalysis` - Audio categorization
- `Security` - Keychain

---

## Privacy & User Control

1. **Offline-first** - Local MLX used when available
2. **User choice** - Per-query model selection option
3. **No telemetry** - No data shared without consent
4. **Keychain storage** - API keys stored securely
5. **Easy opt-out** - Disable AI features entirely in settings

---

## Testing Strategy

### Unit Tests
- `RequestRouter` routing logic
- `OrganizationSuggestion` model
- `SuggestionHistory` accept/ignore

### Integration Tests
- Local model availability
- Cloud API responses (mocked)
- Suggestion generation

### UI Tests
- Suggestion panel interactions
- Command palette AI activation

---

## Files to Create

| File | Purpose |
|------|---------|
| `Services/AI/Protocols/AIModel.swift` | Model protocol |
| `Services/AI/Routing/RequestRouter.swift` | Request routing |
| `Services/AI/Managers/AIModelManager.swift` | Singleton manager |
| `Services/AI/Managers/ModelConfiguration.swift` | User settings |
| `Services/AI/Local/LocalModelRunner.swift` | MLX + Apple Silicon |
| `Services/AI/Cloud/CloudModelClient.swift` | OpenAI/Claude |
| `Utilities/SecureKeyManager.swift` | Keychain wrapper |
| `Services/AIAssistant/AIAssistantService.swift` | Orchestrator |
| `Services/AIAssistant/FileQAService.swift` | File Q&A |
| `Services/AIAssistant/SemanticSearchService.swift` | Natural language search |
| `Services/AIAssistant/SmartTagService.swift` | Auto-tagging |
| `Services/FileOrganization/OrganizationSuggestionEngine.swift` | Suggestion engine |
| `Services/FileOrganization/SuggestionHistory.swift` | History tracking |
| `Models/AI/OrganizationSuggestion.swift` | Data model |
| `UI/Panels/SuggestionReviewPanel.swift` | Review UI |
