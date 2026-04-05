import AppKit
import Combine

/// Window controller for displaying file operation progress
public final class ProgressPanelController: NSWindowController {
    
    private let progressIndicator = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let fileLabel = NSTextField(labelWithString: "")
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    
    private var progress: FileOperationProgress?
    private var updateTimer: Timer?
    
    public init() {
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "File Operation"
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.center()
        
        super.init(window: window)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupViews() {
        guard let contentView = window?.contentView else { return }
        
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        
        statusLabel.font = DesignSystem.Typography.bodyMedium
        statusLabel.textColor = DesignSystem.Colors.textPrimary
        stack.addArrangedSubview(statusLabel)
        
        fileLabel.font = DesignSystem.Typography.captionMedium
        fileLabel.textColor = DesignSystem.Colors.textSecondary
        fileLabel.lineBreakMode = .byTruncatingMiddle
        stack.addArrangedSubview(fileLabel)
        
        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(progressIndicator)
        
        cancelButton.target = self
        cancelButton.action = #selector(cancelButtonTapped)
        stack.addArrangedSubview(cancelButton)
        
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -20),
            progressIndicator.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }
    
    public func show(progress: FileOperationProgress) {
        self.progress = progress
        window?.title = progress.operationType.rawValue
        
        updateUI()
        
        // Poll for updates
        updateTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updateUI()
        }
        
        showWindow(nil)
    }
    
    private func updateUI() {
        guard let progress = progress else { return }
        
        progressIndicator.doubleValue = progress.overallProgress
        statusLabel.stringValue = progress.statusText
        fileLabel.stringValue = progress.currentFileName
        
        if progress.isComplete || progress.isCancelled {
            updateTimer?.invalidate()
            updateTimer = nil
            close()
        }
    }
    
    @objc private func cancelButtonTapped() {
        progress?.cancel()
        updateTimer?.invalidate()
        updateTimer = nil
        close()
    }
}
