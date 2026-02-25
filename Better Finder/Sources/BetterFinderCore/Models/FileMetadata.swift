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
