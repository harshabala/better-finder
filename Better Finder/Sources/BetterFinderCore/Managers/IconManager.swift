import AppKit

public class IconManager {
    public static let shared = IconManager()
    
    private init() {}
    
    public func icon(for url: URL, isDirectory: Bool) -> NSImage {

        var symbolName = "doc"
        
        if isDirectory {
            symbolName = "folder.fill"
            // Special folder logic
            let name = url.lastPathComponent
            if name == "Desktop" { symbolName = "desktopcomputer" }
            if name == "Downloads" { symbolName = "arrow.down.circle" }
            if name == "Documents" { symbolName = "doc.text.fill" }
            if name == "Applications" { symbolName = "app.fill" }
        } else {
            let ext = url.pathExtension.lowercased()
            switch ext {
            case "swift", "js", "py", "c", "cpp", "h": symbolName = "chevron.left.forwardslash.chevron.right"
            case "md", "txt", "rtf": symbolName = "doc.text"
            case "png", "jpg", "jpeg", "gif": symbolName = "photo"
            case "pdf": symbolName = "doc.text.fill"
            case "zip", "dmg", "tar": symbolName = "archivebox"
            case "mp3", "wav", "m4a": symbolName = "music.note"
            case "mp4", "mov": symbolName = "film"
            default: symbolName = "doc"
            }
        }
        
        // Notion/Cursor Style: Monochrome, Template Image
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            image.isTemplate = true 
            return image
        }
        
        return NSWorkspace.shared.icon(forFile: url.path) // Fallback
    }
}
