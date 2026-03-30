import Foundation

/// Manages Finder-compatible file tags using extended attributes
public final class TagsManager {
    public static let shared = TagsManager()
    
    /// Finder tag colors (index matches Finder's color picker order)
    public enum TagColor: Int, CaseIterable {
        case none = 0
        case gray = 1
        case green = 2
        case purple = 3
        case blue = 4
        case yellow = 5
        case red = 6
        case orange = 7
        
        public var name: String {
            switch self {
            case .none: return "None"
            case .gray: return "Gray"
            case .green: return "Green"
            case .purple: return "Purple"
            case .blue: return "Blue"
            case .yellow: return "Yellow"
            case .red: return "Red"
            case .orange: return "Orange"
            }
        }
        
        public var nsColor: NSColor {
            switch self {
            case .none: return .clear
            case .gray: return NSColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1)
            case .green: return NSColor(red: 0.3, green: 0.85, blue: 0.4, alpha: 1)
            case .purple: return NSColor(red: 0.7, green: 0.4, blue: 0.9, alpha: 1)
            case .blue: return NSColor(red: 0.3, green: 0.6, blue: 1.0, alpha: 1)
            case .yellow: return NSColor(red: 1.0, green: 0.85, blue: 0.3, alpha: 1)
            case .red: return NSColor(red: 1.0, green: 0.35, blue: 0.35, alpha: 1)
            case .orange: return NSColor(red: 1.0, green: 0.6, blue: 0.2, alpha: 1)
            }
        }
    }
    
    /// A file tag with name and optional color
    public struct Tag: Hashable, Codable {
        public let name: String
        public let colorIndex: Int
        
        public init(name: String, colorIndex: Int = 0) {
            self.name = name
            self.colorIndex = colorIndex
        }
        
        public var color: TagColor {
            TagColor(rawValue: colorIndex) ?? .none
        }
    }
    
    private let xattrName = "com.apple.metadata:_kMDItemUserTags"
    
    private init() {}
    
    // MARK: - Read Tags
    
    /// Get tags for a file URL
    public func tags(for url: URL) -> [Tag] {
        guard let data = getXattr(url: url, name: xattrName) else { return [] }
        
        // Tags are stored as a plist array of strings like "TagName\n6" where 6 is color index
        do {
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
            guard let tagStrings = plist as? [String] else {
                AppLogger.shared.warning(
                    "Unexpected tag property list format",
                    category: .storage,
                    metadata: ["path": url.path]
                )
                return []
            }
            return tagStrings.compactMap { parseTag($0) }
        } catch {
            AppLogger.shared.warning(
                "Failed to decode Finder tags",
                category: .storage,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return []
        }
    }
    
    private func parseTag(_ string: String) -> Tag? {
        let components = string.components(separatedBy: "\n")
        guard let name = components.first, !name.isEmpty else { return nil }
        let colorIndex = components.count > 1 ? Int(components[1]) ?? 0 : 0
        return Tag(name: name, colorIndex: colorIndex)
    }
    
    // MARK: - Write Tags
    
    /// Set tags for a file URL
    public func setTags(_ tags: [Tag], for url: URL) {
        let tagStrings = tags.map { "\($0.name)\n\($0.colorIndex)" }
        
        let data: Data
        do {
            data = try PropertyListSerialization.data(
                fromPropertyList: tagStrings,
                format: .binary,
                options: 0
            )
        } catch {
            AppLogger.shared.error(
                "Failed to encode Finder tags",
                category: .storage,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return
        }
        
        setXattr(url: url, name: xattrName, data: data)
    }
    
    /// Add a tag to a file
    public func addTag(_ tag: Tag, to url: URL) {
        var current = tags(for: url)
        guard !current.contains(where: { $0.name == tag.name }) else { return }
        current.append(tag)
        setTags(current, for: url)
    }
    
    /// Remove a tag from a file
    public func removeTag(_ tag: Tag, from url: URL) {
        var current = tags(for: url)
        current.removeAll { $0.name == tag.name }
        setTags(current, for: url)
    }
    
    /// Clear all tags from a file
    public func clearTags(for url: URL) {
        removeXattr(url: url, name: xattrName)
    }
    
    // MARK: - Common Tags
    
    /// Get all unique tags from a list of files
    public func allTags(in urls: [URL]) -> [Tag] {
        var seen = Set<String>()
        var result: [Tag] = []
        
        for url in urls {
            for tag in tags(for: url) {
                if !seen.contains(tag.name) {
                    seen.insert(tag.name)
                    result.append(tag)
                }
            }
        }
        
        return result.sorted { $0.name < $1.name }
    }
    
    // MARK: - Extended Attributes Helpers
    
    private func getXattr(url: URL, name: String) -> Data? {
        let path = url.path
        let length = getxattr(path, name, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        
        var data = Data(count: length)
        let result = data.withUnsafeMutableBytes { ptr in
            getxattr(path, name, ptr.baseAddress, length, 0, 0)
        }
        
        return result > 0 ? data : nil
    }
    
    private func setXattr(url: URL, name: String, data: Data) {
        let path = url.path
        _ = data.withUnsafeBytes { ptr in
            setxattr(path, name, ptr.baseAddress, data.count, 0, 0)
        }
    }
    
    private func removeXattr(url: URL, name: String) {
        removexattr(url.path, name, 0)
    }
}

import AppKit
