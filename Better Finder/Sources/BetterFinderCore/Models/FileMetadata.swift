import Foundation
import AppKit

public struct FileMetadata: Identifiable, Hashable, Sendable {
    public let id: URL
    public let url: URL
    public let name: String
    public let size: Int64
    public let modificationDate: Date
    public let isDirectory: Bool
    public let isHidden: Bool
    public let type: String
    public var `extension`: String { url.pathExtension }
    
    // Performance: Pre-calculated values
    public let humanSize: String
    public let relativeDateString: String
    
    private static let formatterQueue = DispatchQueue(label: "FileMetadata.Formatters")
    private static let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
    
    public init(url: URL, resourceValues: URLResourceValues? = nil) throws {
        self.id = url
        self.url = url
        self.name = url.lastPathComponent
        
        let values = try resourceValues ?? url.resourceValues(forKeys: [
            .fileSizeKey,
            .contentModificationDateKey,
            .isDirectoryKey,
            .isHiddenKey,
            .contentTypeKey
        ])
        
        let size = Int64(values.fileSize ?? 0)
        let modificationDate = values.contentModificationDate ?? Date()
        let isDirectory = values.isDirectory ?? false
        let isHidden = values.isHidden ?? false
        let type = values.contentType?.localizedDescription ?? "Unknown"
        
        // Pre-calculate expensive formatting
        let humanSize = FileMetadata.formatterQueue.sync {
            FileMetadata.sizeFormatter.string(fromByteCount: size)
        }
        let relativeDateString = FileMetadata.formatterQueue.sync {
            FileMetadata.relativeFormatter.localizedString(for: modificationDate, relativeTo: Date())
        }
        
        self.size = size
        self.modificationDate = modificationDate
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.type = type
        self.humanSize = humanSize
        self.relativeDateString = relativeDateString
    }

    internal init(
        cachedURL: URL,
        name: String,
        size: Int64,
        modificationDate: Date,
        isDirectory: Bool,
        isHidden: Bool,
        type: String
    ) {
        self.id = cachedURL
        self.url = cachedURL
        self.name = name
        self.size = size
        self.modificationDate = modificationDate
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.type = type
        
        let humanSize = FileMetadata.formatterQueue.sync {
            FileMetadata.sizeFormatter.string(fromByteCount: size)
        }
        let relativeDateString = FileMetadata.formatterQueue.sync {
            FileMetadata.relativeFormatter.localizedString(for: modificationDate, relativeTo: Date())
        }
        self.humanSize = humanSize
        self.relativeDateString = relativeDateString
    }
    
    /// Tags for this file (lazily fetched from extended attributes)
    public var tags: [TagsManager.Tag] {
        TagsManager.shared.tags(for: url)
    }
}

enum GroupOption: String, CaseIterable {
    case none = "None"
    case type = "Type"
    case date = "Date"
    case size = "Size"
}

enum FileGroup: Hashable {
    case type(String)
    case date(String)
    case size(String)
    
    var displayName: String {
        switch self {
        case .type(let name): return name
        case .date(let name): return name
        case .size(let name): return name
        }
    }
    
    var icon: NSImage? {
        switch self {
        case .type(let name):
            return NSImage(systemSymbolName: iconForType(name), accessibilityDescription: name)
        case .date:
            return NSImage(systemSymbolName: "calendar", accessibilityDescription: "Date")
        case .size:
            return NSImage(systemSymbolName: "doc", accessibilityDescription: "Size")
        }
    }
    
    private func iconForType(_ name: String) -> String {
        switch name.lowercased() {
        case "images": return "photo"
        case "documents": return "doc.text"
        case "code": return "chevron.left.forwardslash.chevron.right"
        case "media": return "film"
        case "archives": return "doc.zipper"
        case "apps": return "app"
        default: return "doc"
        }
    }
}

extension FileMetadata {
    func group(by option: GroupOption) -> FileGroup {
        switch option {
        case .none:
            return .type("Other")
        case .type:
            return .type(groupTypeName())
        case .date:
            return .date(groupDateName())
        case .size:
            return .size(groupSizeName())
        }
    }
    
    private func groupTypeName() -> String {
        let ext = url.pathExtension.lowercased()
        let imageExts = ["jpg", "jpeg", "png", "gif", "bmp", "tiff", "webp", "heic", "svg", "psd", "ai"]
        let docExts = ["pdf", "doc", "docx", "txt", "rtf", "pages", "odt", "xls", "xlsx", "ppt", "pptx"]
        let codeExts = ["swift", "m", "h", "c", "cpp", "js", "ts", "py", "rb", "go", "rs", "java", "kt"]
        let mediaExts = ["mp3", "mp4", "mov", "avi", "mkv", "wmv", "flac", "aac", "m4a", "wav"]
        let archiveExts = ["zip", "tar", "gz", "rar", "7z", "dmg", "pkg"]
        
        if imageExts.contains(ext) { return "Images" }
        if docExts.contains(ext) { return "Documents" }
        if codeExts.contains(ext) { return "Code" }
        if mediaExts.contains(ext) { return "Media" }
        if archiveExts.contains(ext) { return "Archives" }
        if url.pathExtension.lowercased() == "app" { return "Apps" }
        if isDirectory { return "Folders" }
        return "Other"
    }
    
    private func groupDateName() -> String {
        let calendar = Calendar.current
        let now = Date()
        
        if calendar.isDateInToday(modificationDate) { return "Today" }
        if calendar.isDateInYesterday(modificationDate) { return "Yesterday" }
        
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now)!
        if modificationDate > weekAgo { return "This Week" }
        
        let monthAgo = calendar.date(byAdding: .month, value: -1, to: now)!
        if modificationDate > monthAgo { return "This Month" }
        
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: now)!
        if modificationDate > yearAgo { return "This Year" }
        
        return "Older"
    }
    
    private func groupSizeName() -> String {
        if size < 1_000_000 { return "Tiny (< 1 MB)" }
        if size < 10_000_000 { return "Small (1-10 MB)" }
        if size < 100_000_000 { return "Medium (10-100 MB)" }
        if size < 1_000_000_000 { return "Large (100 MB - 1 GB)" }
        return "Huge (> 1 GB)"
    }
}
