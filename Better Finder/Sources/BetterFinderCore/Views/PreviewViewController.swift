import AppKit

class PreviewViewController: NSViewController {
    
    // The view is our existing PreviewPanel class
    private let previewPanel = PreviewPanel()
    
    override func loadView() {
        self.view = previewPanel
    }
    
    func update(with item: FileMetadata?) {
        if let item = item {
            previewPanel.isHidden = false
            previewPanel.update(with: item)
        } else {
            // Optional: hide or clear
            // previewPanel.isHidden = true 
        }
    }
}
