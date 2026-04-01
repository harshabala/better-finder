import Foundation
import AppKit

struct FileConflict {
    let source: URL
    let destination: URL
    let sourceSize: Int64
    let destSize: Int64
    let sourceDate: Date
    let destDate: Date
    
    enum Resolution {
        case skip
        case replace
        case rename
    }
}

class FileConflictDialog {
    
    static func show(conflict: FileConflict, parentWindow: NSWindow? = nil) async -> FileConflict.Resolution {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "A file with this name already exists"
                alert.informativeText = """
                Source: \(conflict.source.lastPathComponent)
                Size: \(ByteCountFormatter.string(fromByteCount: conflict.sourceSize, countStyle: .file))
                Modified: \(Self.formatDate(conflict.sourceDate))
                
                Destination: \(conflict.destination.lastPathComponent)
                Size: \(ByteCountFormatter.string(fromByteCount: conflict.destSize, countStyle: .file))
                Modified: \(Self.formatDate(conflict.destDate))
                """
                alert.alertStyle = .warning
                
                alert.addButton(withTitle: "Skip")
                alert.addButton(withTitle: "Skip All")
                alert.addButton(withTitle: "Replace")
                alert.addButton(withTitle: "Replace All")
                alert.addButton(withTitle: "Rename")
                alert.addButton(withTitle: "Cancel")
                
                if let parentWindow = parentWindow {
                    alert.beginSheetModal(for: parentWindow) { sheetResponse in
                        continuation.resume(returning: Self.mapResponse(sheetResponse))
                    }
                } else {
                    let response = alert.runModal()
                    continuation.resume(returning: Self.mapResponse(response))
                }
            }
        }
    }
    
    private static func mapResponse(_ response: NSApplication.ModalResponse) -> FileConflict.Resolution {
        switch response {
        case .alertFirstButtonReturn:
            return .skip
        case .alertSecondButtonReturn:
            return .skip
        case .alertThirdButtonReturn:
            return .replace
        default:
            let rawValue = response.rawValue
            if rawValue == 1003 {
                return .replace
            } else if rawValue == 1004 {
                return .rename
            }
            return .skip
        }
    }
    
    private static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

class FileConflictResolver {
    private var skipAll = false
    private var replaceAll = false
    
    func resolve(conflict: FileConflict, parentWindow: NSWindow? = nil) async -> FileConflict.Resolution {
        if skipAll {
            return .skip
        }
        if replaceAll {
            return .replace
        }
        
        let resolution = await FileConflictDialog.show(conflict: conflict, parentWindow: parentWindow)
        
        switch resolution {
        case .skip:
            return .skip
        case .replace:
            return .replace
        case .rename:
            return .rename
        }
    }
    
    func reset() {
        skipAll = false
        replaceAll = false
    }
}
