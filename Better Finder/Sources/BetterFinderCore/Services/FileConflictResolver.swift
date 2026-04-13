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
        case skipAll
        case replace
        case replaceAll
        case rename
        case cancelBatch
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
        let alertFourthButtonReturn = NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1
        let alertFifthButtonReturn = NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 2
        let alertSixthButtonReturn = NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 3

        switch response.rawValue {
        case NSApplication.ModalResponse.alertFirstButtonReturn.rawValue:
            return .skip
        case NSApplication.ModalResponse.alertSecondButtonReturn.rawValue:
            return .skipAll
        case NSApplication.ModalResponse.alertThirdButtonReturn.rawValue:
            return .replace
        case alertFourthButtonReturn:
            return .replaceAll
        case alertFifthButtonReturn:
            return .rename
        case alertSixthButtonReturn:
            return .cancelBatch
        default:
            return .cancelBatch
        }
    }
    
    private static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

actor FileConflictResolver {
    private var skipAll = false
    private var replaceAll = false

    func resolve(conflict: FileConflict, parentWindow: NSWindow? = nil) async -> FileConflict.Resolution {
        if skipAll {
            return .skip
        }
        if replaceAll {
            return .replace
        }
        
        if let autoResolution = autoResolve(conflict: conflict) {
            return autoResolution
        }
        
        let resolution = await FileConflictDialog.show(conflict: conflict, parentWindow: parentWindow)
        
        switch resolution {
        case .skip:
            return .skip
        case .skipAll:
            skipAll = true
            return .skip
        case .replace:
            return .replace
        case .replaceAll:
            replaceAll = true
            return .replace
        case .rename:
            return .rename
        case .cancelBatch:
            return .cancelBatch
        }
    }
    
    private func autoResolve(conflict: FileConflict) -> FileConflict.Resolution? {
        if conflict.source == conflict.destination {
            return .rename
        }
        
        if conflict.destSize == 0 {
            return .skip
        }
        
        if conflict.sourceSize == conflict.destSize && 
           conflict.sourceDate == conflict.destDate {
            return .replace
        }
        
        return nil
    }
    
    func reset() {
        skipAll = false
        replaceAll = false
    }
}
