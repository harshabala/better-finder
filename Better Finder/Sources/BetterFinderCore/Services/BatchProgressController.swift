import Foundation
import AppKit
import Combine

class BatchProgressController {
    
    static let shared = BatchProgressController()
    
    private var panel: NSPanel?
    private var progressBar: NSProgressIndicator?
    private var statusLabel: NSTextField?
    private var cancelButton: NSButton?
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        setupPanel()
        bindToOperationQueue()
    }
    
    private func setupPanel() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel?.title = "File Operations"
        panel?.isFloatingPanel = true
        panel?.becomesKeyOnlyIfNeeded = true
        
        let contentView = NSView(frame: panel!.contentView!.bounds)
        contentView.autoresizingMask = [.width, .height]
        
        progressBar = NSProgressIndicator(frame: NSRect(x: 20, y: 70, width: 360, height: 20))
        progressBar?.style = .bar
        progressBar?.isIndeterminate = false
        contentView.addSubview(progressBar!)
        
        statusLabel = NSTextField(labelWithString: "Preparing...")
        statusLabel?.frame = NSRect(x: 20, y: 45, width: 360, height: 20)
        contentView.addSubview(statusLabel!)
        
        cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancelButton?.frame = NSRect(x: 300, y: 10, width: 80, height: 30)
        contentView.addSubview(cancelButton!)
        
        panel?.contentView = contentView
    }
    
    private func bindToOperationQueue() {
        FileOperationQueue.shared.$isRunning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRunning in
                if isRunning {
                    self?.show()
                } else {
                    self?.hide()
                }
            }
            .store(in: &cancellables)
        
        FileOperationQueue.shared.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items in
                self?.updateProgress(items)
            }
            .store(in: &cancellables)
    }
    
    private func updateProgress(_ items: [BatchOperationItem]) {
        let pending = items.filter { $0.status == .pending }.count
        let running = items.filter { $0.status == .running }.count
        let completed = items.filter { $0.status == .completed }.count
        let failed = items.filter { $0.status == .failed }.count
        let cancelled = items.filter { $0.status == .cancelled }.count
        let total = items.count
        let finished = completed + failed + cancelled
        let progress = total > 0 ? Double(finished) / Double(total) : 0

        progressBar?.doubleValue = progress * 100
        if total == 0 {
            statusLabel?.stringValue = "Preparing..."
        } else if running > 0 {
            statusLabel?.stringValue = "Processing \(finished) of \(total) files..."
        } else if pending > 0 {
            statusLabel?.stringValue = "Queued \(pending) of \(total) files..."
        } else if failed > 0 || cancelled > 0 {
            statusLabel?.stringValue = "Completed \(completed) of \(total) files"
        } else {
            statusLabel?.stringValue = "Completed \(completed) of \(total) files"
        }
        cancelButton?.isEnabled = pending > 0 || running > 0
    }
    
    func show() {
        panel?.orderFront(nil)
    }
    
    func hide() {
        panel?.orderOut(nil)
    }
    
    @objc private func cancelClicked() {
        FileOperationQueue.shared.cancelAll()
    }
}
