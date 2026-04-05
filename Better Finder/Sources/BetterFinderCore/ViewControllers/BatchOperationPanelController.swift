import AppKit
import Combine

class BatchOperationPanelController: NSWindowController {
    
    static let shared = BatchOperationPanelController()
    
    private let operationIconView = NSImageView()
    private let descriptionLabel = NSTextField(labelWithString: "")
    private let currentFileLabel = NSTextField(labelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let countLabel = NSTextField(labelWithString: "")
    private let timeRemainingLabel = NSTextField(labelWithString: "")
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let pauseButton = NSButton(title: "Pause", target: nil, action: nil)
    
    private let completionView = NSView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private let closeCompletionButton = NSButton(title: "Close", target: nil, action: nil)
    
    private var cancellables = Set<AnyCancellable>()
    private var totalCount: Int = 0
    private var startTime: Date?
    private var onCancel: (() -> Void)?
    
    private init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 200),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Batch Operations"
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.center()
        
        super.init(window: panel)
        setupUI()
        bindToWorker()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    deinit {
        cancellables.removeAll()
    }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        operationIconView.translatesAutoresizingMaskIntoConstraints = false
        operationIconView.imageScaling = .scaleProportionallyUpOrDown
        contentView.addSubview(operationIconView)
        
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        descriptionLabel.font = DesignSystem.Typography.bodyMedium
        descriptionLabel.textColor = .labelColor
        descriptionLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(descriptionLabel)
        
        currentFileLabel.translatesAutoresizingMaskIntoConstraints = false
        currentFileLabel.font = DesignSystem.Typography.captionMedium
        currentFileLabel.textColor = .secondaryLabelColor
        currentFileLabel.lineBreakMode = .byTruncatingMiddle
        contentView.addSubview(currentFileLabel)
        
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1.0
        contentView.addSubview(progressBar)
        
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = DesignSystem.Typography.captionMedium
        countLabel.textColor = .secondaryLabelColor
        contentView.addSubview(countLabel)
        
        timeRemainingLabel.translatesAutoresizingMaskIntoConstraints = false
        timeRemainingLabel.font = DesignSystem.Typography.captionMedium
        timeRemainingLabel.textColor = .tertiaryLabelColor
        timeRemainingLabel.alignment = .right
        contentView.addSubview(timeRemainingLabel)
        
        pauseButton.translatesAutoresizingMaskIntoConstraints = false
        pauseButton.target = self
        pauseButton.action = #selector(pauseClicked)
        pauseButton.bezelStyle = .rounded
        contentView.addSubview(pauseButton)
        
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        cancelButton.bezelStyle = .rounded
        contentView.addSubview(cancelButton)
        
        completionView.translatesAutoresizingMaskIntoConstraints = false
        completionView.isHidden = true
        contentView.addSubview(completionView)
        
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryLabel.font = DesignSystem.Typography.bodyMedium
        summaryLabel.alignment = .center
        summaryLabel.lineBreakMode = .byWordWrapping
        summaryLabel.maximumNumberOfLines = 3
        completionView.addSubview(summaryLabel)
        
        closeCompletionButton.translatesAutoresizingMaskIntoConstraints = false
        closeCompletionButton.target = self
        closeCompletionButton.action = #selector(closeCompletionClicked)
        closeCompletionButton.bezelStyle = .rounded
        completionView.addSubview(closeCompletionButton)
        
        NSLayoutConstraint.activate([
            operationIconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            operationIconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            operationIconView.widthAnchor.constraint(equalToConstant: 32),
            operationIconView.heightAnchor.constraint(equalToConstant: 32),
            
            descriptionLabel.leadingAnchor.constraint(equalTo: operationIconView.trailingAnchor, constant: 12),
            descriptionLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            descriptionLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            
            currentFileLabel.leadingAnchor.constraint(equalTo: descriptionLabel.leadingAnchor),
            currentFileLabel.trailingAnchor.constraint(equalTo: descriptionLabel.trailingAnchor),
            currentFileLabel.topAnchor.constraint(equalTo: descriptionLabel.bottomAnchor, constant: 4),
            
            progressBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            progressBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            progressBar.topAnchor.constraint(equalTo: currentFileLabel.bottomAnchor, constant: 12),
            
            countLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            countLabel.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 6),
            
            timeRemainingLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            timeRemainingLabel.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 6),
            timeRemainingLabel.leadingAnchor.constraint(greaterThanOrEqualTo: countLabel.trailingAnchor, constant: 8),
            
            pauseButton.trailingAnchor.constraint(equalTo: cancelButton.leadingAnchor, constant: -12),
            pauseButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            pauseButton.widthAnchor.constraint(equalToConstant: 70),
            
            cancelButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            cancelButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            
            completionView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            completionView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            completionView.topAnchor.constraint(equalTo: contentView.topAnchor),
            completionView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            
            summaryLabel.centerXAnchor.constraint(equalTo: completionView.centerXAnchor),
            summaryLabel.centerYAnchor.constraint(equalTo: completionView.centerYAnchor, constant: -20),
            summaryLabel.leadingAnchor.constraint(equalTo: completionView.leadingAnchor, constant: 40),
            summaryLabel.trailingAnchor.constraint(equalTo: completionView.trailingAnchor, constant: -40),
            
            closeCompletionButton.centerXAnchor.constraint(equalTo: completionView.centerXAnchor),
            closeCompletionButton.bottomAnchor.constraint(equalTo: completionView.bottomAnchor, constant: -20),
        ])
    }
    
    private func bindToWorker() {
        OperationWorker.shared.$isProcessing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isProcessing in
                if isProcessing {
                    self?.showWindow(nil)
                    self?.hideCompletion()
                }
            }
            .store(in: &cancellables)
        
        OperationWorker.shared.$currentOperation
            .receive(on: DispatchQueue.main)
            .sink { [weak self] operation in
                self?.updateCurrentOperation(operation)
            }
            .store(in: &cancellables)
        
        OperationWorker.shared.$currentFileURL
            .receive(on: DispatchQueue.main)
            .sink { [weak self] url in
                self?.updateCurrentFile(url)
            }
            .store(in: &cancellables)
        
        OperationWorker.shared.$progress
            .receive(on: DispatchQueue.main)
            .sink { [weak self] progress in
                self?.progressBar.doubleValue = progress
                self?.updateTimeRemaining(progress: progress)
            }
            .store(in: &cancellables)
        
        OperationWorker.shared.$completedCount
            .combineLatest(OperationWorker.shared.$totalCount)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completed, total in
                self?.countLabel.stringValue = "\(completed) of \(total) files"
            }
            .store(in: &cancellables)
        
        OperationWorker.shared.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isPaused in
                self?.pauseButton.title = isPaused ? "Resume" : "Pause"
            }
            .store(in: &cancellables)
        
        OperationWorker.shared.$result
            .receive(on: DispatchQueue.main)
            .sink { [weak self] result in
                if let result = result {
                    self?.showCompletion(result)
                }
            }
            .store(in: &cancellables)
    }
    
    private func updateCurrentOperation(_ operation: BatchOperationItem?) {
        guard let operation = operation else {
            descriptionLabel.stringValue = "Processing..."
            return
        }
        
        let typeString: String
        var iconName: String
        
        switch operation.type {
        case .move:
            typeString = "Moving files"
            iconName = "arrow.right.doc.on.clipboard"
        case .copy:
            typeString = "Copying files"
            iconName = "doc.on.doc"
        case .trash:
            typeString = "Moving to Trash"
            iconName = "trash"
        case .rename:
            typeString = "Renaming files"
            iconName = "pencil"
        }
        
        descriptionLabel.stringValue = typeString
        operationIconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: typeString)
    }
    
    private func updateCurrentFile(_ url: URL?) {
        if let url = url {
            currentFileLabel.stringValue = url.lastPathComponent
        } else {
            currentFileLabel.stringValue = ""
        }
    }
    
    private func updateTimeRemaining(progress: Double) {
        guard let startTime = startTime, progress > 0.01 else {
            timeRemainingLabel.stringValue = "Estimating time remaining..."
            return
        }
        
        let elapsed = Date().timeIntervalSince(startTime)
        let estimatedTotal = elapsed / progress
        let remaining = estimatedTotal - elapsed
        
        if remaining < 5 {
            timeRemainingLabel.stringValue = "Almost done..."
        } else if remaining < 60 {
            timeRemainingLabel.stringValue = "About \(Int(remaining)) seconds remaining"
        } else {
            let minutes = Int(remaining / 60)
            timeRemainingLabel.stringValue = "About \(minutes) minute\(minutes == 1 ? "" : "s") remaining"
        }
    }
    
    private func showCompletion(_ result: BatchOperationResult) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            completionView.isHidden = false
        } else {
            completionView.alphaValue = 0
            completionView.isHidden = false
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                completionView.animator().alphaValue = 1
            })
        }
        descriptionLabel.stringValue = "Operation Complete"
        
        let durationMinutes = Int(result.duration) / 60
        let durationSeconds = Int(result.duration) % 60
        let durationString = durationMinutes > 0 ? "\(durationMinutes)m \(durationSeconds)s" : "\(durationSeconds)s"
        
        summaryLabel.stringValue = """
        Completed successfully
        
        \(result.successCount) files processed
        Duration: \(durationString)
        """
    }
    
    private func hideCompletion() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            completionView.isHidden = true
            completionView.alphaValue = 1
        } else {
            NSAnimationContext.runAnimationGroup({ [weak self] context in
                context.duration = 0.2
                self?.completionView.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                self?.completionView.isHidden = true
                self?.completionView.alphaValue = 1
            })
        }
        startTime = Date()
    }
    
    override func showWindow(_ sender: Any?) {
        window?.orderFront(sender)
    }
    
    @objc private func pauseClicked() {
        if OperationWorker.shared.isPaused {
            OperationWorker.shared.resume()
        } else {
            OperationWorker.shared.pause()
        }
    }
    
    @objc private func cancelClicked() {
        OperationWorker.shared.cancelAll()
        window?.orderOut(nil)
    }
    
    @objc private func closeCompletionClicked() {
        window?.orderOut(nil)
    }
}
