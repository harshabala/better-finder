import AppKit

public class IconManager {
    public static let shared = IconManager()
    
    private let iconCache = NSCache<NSString, NSImage>()
    
    private init() {
        iconCache.countLimit = 200
    }
    
    public func icon(for url: URL, isDirectory: Bool) -> NSImage {
        let ext = url.pathExtension.lowercased()
        let cacheKey = cacheKeyFor(isDirectory: isDirectory, extension: ext, name: url.lastPathComponent)
        
        if let cached = iconCache.object(forKey: cacheKey as NSString) {
            return cached
        }
        
        let symbolName = symbolNameFor(isDirectory: isDirectory, extension: ext, name: url.lastPathComponent)
        
        let description = isDirectory ? "Folder" : (ext.isEmpty ? "File" : "\(ext.uppercased()) file")
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description) {
            image.isTemplate = true
            iconCache.setObject(image, forKey: cacheKey as NSString)
            return image
        }
        
        // Fallback to workspace icon
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    
    private func cacheKeyFor(isDirectory: Bool, extension ext: String, name: String) -> String {
        if isDirectory {
            // Special folders get unique keys
            switch name {
            case "Desktop", "Downloads", "Documents", "Applications":
                return "dir_\(name)"
            default:
                return "dir_folder"
            }
        }
        return "file_\(ext.isEmpty ? "unknown" : ext)"
    }
    
    private func symbolNameFor(isDirectory: Bool, extension ext: String, name: String) -> String {
        if isDirectory {
            switch name {
            case "Desktop": return "desktopcomputer"
            case "Downloads": return "arrow.down.circle"
            case "Documents": return "doc.text.fill"
            case "Applications": return "app.fill"
            default: return "folder.fill"
            }
        }
        
        switch ext {
        case "swift", "js", "py", "c", "cpp", "h", "ts", "go", "rs":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "txt", "rtf":
            return "doc.text"
        case "png", "jpg", "jpeg", "gif", "webp", "heic":
            return "photo"
        case "pdf":
            return "doc.text.fill"
        case "zip", "dmg", "tar", "gz", "rar":
            return "archivebox"
        case "mp3", "wav", "m4a", "flac", "aac":
            return "music.note"
        case "mp4", "mov", "avi", "mkv":
            return "film"
        case "json", "xml", "yaml", "yml":
            return "curlybraces"
        case "html", "css":
            return "globe"
        default:
            return "doc"
        }
    }
}

