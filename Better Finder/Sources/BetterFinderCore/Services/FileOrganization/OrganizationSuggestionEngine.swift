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
