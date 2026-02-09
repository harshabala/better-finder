import AppKit

public enum IconSystem {
    
    // MARK: - File Type Icons (SF Symbols)
    public enum FileType {
        case folder(variant: FolderVariant = .default)
        case code(language: CodeLanguage)
        case document(type: DocumentType)
        case media(type: MediaType)
        case archive
        case application
        case unknown
        
        public enum FolderVariant {
            case `default`, desktop, downloads, documents, applications
            case pictures, music, movies, cloud, shared
        }
        
        public enum CodeLanguage {
            case swift, javascript, python, rust, go, cpp, generic
        }
        
        public enum DocumentType {
            case text, pdf, presentation, spreadsheet, markdown
        }
        
        public enum MediaType {
            case image, video, audio
        }
        
        var symbolName: String {
            switch self {
            case .folder(let variant):
                switch variant {
                case .default: return "folder.fill"
                case .desktop: return "desktopcomputer"
                case .downloads: return "arrow.down.circle.fill"
                case .documents: return "doc.text.fill"
                case .applications: return "app.fill"
                case .pictures: return "photo.stack.fill"
                case .music: return "music.note.list"
                case .movies: return "film.stack.fill"
                case .cloud: return "icloud.fill"
                case .shared: return "person.2.fill"
                }
                
            case .code(let language):
                switch language {
                case .swift: return "swift"
                case .javascript: return "curlybraces"
                case .python, .rust, .go, .cpp, .generic: return "chevron.left.forwardslash.chevron.right"
                }
                
            case .document(let type):
                switch type {
                case .text: return "doc.text"
                case .pdf: return "doc.richtext.fill"
                case .presentation: return "rectangle.on.rectangle.angled"
                case .spreadsheet: return "tablecells"
                case .markdown: return "doc.plaintext"
                }
                
            case .media(let type):
                switch type {
                case .image: return "photo.fill"
                case .video: return "film.fill"
                case .audio: return "music.note"
                }
                
            case .archive:
                return "archivebox.fill"
                
            case .application:
                return "app.fill"
                
            case .unknown:
                return "doc"
            }
        }
        
        var color: NSColor {
            switch self {
            case .folder: return DesignSystem.Colors.primary.nsColor
            case .code: return muted(0x8F73D4)
            case .document: return muted(0x4E6C9A)
            case .media(.image): return muted(0xD9827B)
            case .media(.video): return muted(0x8AA5D6)
            case .media(.audio): return muted(0xD4A24D)
            case .archive: return muted(0xA1A1A1)
            case .application: return muted(0x4D9FA6)
            case .unknown: return DesignSystem.Colors.textTertiary.nsColor
            }
        }
        
        private func muted(_ hex: Int) -> NSColor {
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(red: r, green: g, blue: b, alpha: 1.0)
        }
    }
    
    // MARK: - Icon Cache with Pre-rendering
    private static let cache = NSCache<NSString, NSImage>()
    
    public static func icon(
        for metadata: FileMetadata,
        size: CGFloat = DesignSystem.Layout.iconSizeMedium,
        style: IconStyle = .monotone
    ) -> NSImage {
        
        let cacheKey = "\(metadata.url.path)-\(size)-\(style.rawValue)" as NSString
        
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        
        let fileType = determineFileType(for: metadata)
        let symbolName = fileType.symbolName
        
        guard let baseImage = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: metadata.name
        ) else {
            return NSWorkspace.shared.icon(forFile: metadata.url.path)
        }
        
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        let image = baseImage.withSymbolConfiguration(config) ?? baseImage
        
        // Apply style
        switch style {
        case .monotone:
            image.isTemplate = true
        case .colored:
            // Tint with file type color
            let tinted = image.tinted(with: fileType.color)
            cache.setObject(tinted, forKey: cacheKey)
            return tinted
        case .hierarchical:
            // Use SF Symbols hierarchical rendering
            let hierarchical = image.withSymbolConfiguration(
                .init(hierarchicalColor: fileType.color)
            ) ?? image
            cache.setObject(hierarchical, forKey: cacheKey)
            return hierarchical
        }
        
        cache.setObject(image, forKey: cacheKey)
        return image
    }
    
    public enum IconStyle: String {
        case monotone
        case colored
        case hierarchical
    }
    
    private static func determineFileType(for metadata: FileMetadata) -> FileType {
        if metadata.isDirectory {
            let name = metadata.name
            switch name {
            case "Desktop": return .folder(variant: .desktop)
            case "Downloads": return .folder(variant: .downloads)
            case "Documents": return .folder(variant: .documents)
            case "Applications": return .folder(variant: .applications)
            case "Pictures": return .folder(variant: .pictures)
            case "Music": return .folder(variant: .music)
            case "Movies": return .folder(variant: .movies)
            default: return .folder(variant: .default)
            }
        }
        
        let ext = metadata.url.pathExtension.lowercased()
        
        // Code files
        switch ext {
        case "swift": return .code(language: .swift)
        case "js", "ts", "jsx", "tsx": return .code(language: .javascript)
        case "py": return .code(language: .python)
        case "rs": return .code(language: .rust)
        case "go": return .code(language: .go)
        case "c", "cpp", "h", "hpp": return .code(language: .cpp)
        case "rb", "php", "java", "kt": return .code(language: .generic)
        default: break
        }
        
        // Documents
        switch ext {
        case "txt", "rtf": return .document(type: .text)
        case "pdf": return .document(type: .pdf)
        case "md", "markdown": return .document(type: .markdown)
        case "key", "ppt", "pptx": return .document(type: .presentation)
        case "numbers", "xls", "xlsx", "csv": return .document(type: .spreadsheet)
        default: break
        }
        
        // Media
        switch ext {
        case "png", "jpg", "jpeg", "gif", "heic", "svg", "webp": return .media(type: .image)
        case "mp4", "mov", "avi", "mkv", "webm": return .media(type: .video)
        case "mp3", "wav", "m4a", "flac", "aac": return .media(type: .audio)
        default: break
        }
        
        // Archives
        switch ext {
        case "zip", "tar", "gz", "rar", "7z", "dmg": return .archive
        default: break
        }
        
        // Applications
        if ext == "app" {
            return .application
        }
        
        return .unknown
    }
}

// MARK: - NSImage Tinting Extension
extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let image = self.copy() as! NSImage
        image.lockFocus()
        
        color.set()
        
        let imageRect = NSRect(origin: .zero, size: image.size)
        imageRect.fill(using: .sourceAtop)
        
        image.unlockFocus()
        return image
    }
}
