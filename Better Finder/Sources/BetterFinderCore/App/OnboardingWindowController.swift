import AppKit

class OnboardingWindowController: NSWindowController {
    
    private let titleLabel = NSTextField(labelWithString: "Welcome to Better Finder")
    private let descriptionLabel = NSTextField(labelWithString: "Better Finder needs Full Disk Access to index and search your files efficiently. Without this permission, it cannot see most of your documents.")
    private let grantButton = NSButton(title: "Grant Access in Settings", target: nil, action: nil)
    private let checkStatusButton = NSButton(title: "I Have Granted Access", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "Waiting for permission...")
    
    private var timer: Timer?
    
    convenience init() {
        print("[OnboardingWindowController] init started")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "Welcome to Better Finder"
        window.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor
        
        // Make sure window appears in front
        window.level = .normal
        window.collectionBehavior = [.canJoinAllSpaces]
        
        self.init(window: window)
        setupUI()
        
        // CRITICAL: Actually show the window!
        print("[OnboardingWindowController] About to show window")
        print("[OnboardingWindowController] Window frame: \(window.frame)")
        print("[OnboardingWindowController] Screen frame: \(NSScreen.main?.frame ?? .zero)")
        
        // Activate app and show window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        
        print("[OnboardingWindowController] Window shown, isVisible: \(window.isVisible)")
        print("[OnboardingWindowController] Window isKeyWindow: \(window.isKeyWindow)")
        print("[OnboardingWindowController] Window level: \(window.level.rawValue)")
    }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        // Title
        titleLabel.font = DesignSystem.Typography.display.nsFont
        titleLabel.textColor = DesignSystem.Colors.textPrimary.nsColor
        titleLabel.alignment = .center

        // Features
        let feature1 = makeFeatureRow(icon: "cpu", title: "Metal Powered", description: "Hardware accelerated UI for buttery smooth performance.")
        let feature2 = makeFeatureRow(icon: "bolt.fill", title: "Instant Speed", description: "Engineered for raw speed using C++ and SQLite.")
        let feature3 = makeFeatureRow(icon: "internaldrive", title: "Deep Access", description: "Finds system files and hidden caches that Finder hides.")
        
        let featuresStack = NSStackView(views: [feature1, feature2, feature3])
        featuresStack.orientation = .vertical
        featuresStack.alignment = .leading
        featuresStack.spacing = 24
        featuresStack.translatesAutoresizingMaskIntoConstraints = false
        
        // Permission Section
        let permTitle = NSTextField(labelWithString: "Permission Required")
        permTitle.font = .systemFont(ofSize: 14, weight: .bold)
        
        descriptionLabel.stringValue = "Better Finder needs Full Disk Access to power its deep search engine."
        descriptionLabel.font = DesignSystem.Typography.bodyLarge.nsFont
        descriptionLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        descriptionLabel.alignment = .center
        descriptionLabel.cell?.wraps = true
        descriptionLabel.maximumNumberOfLines = 0
        
        // Buttons
        grantButton.bezelStyle = .rounded
        grantButton.controlSize = .large
        grantButton.target = self
        grantButton.action = #selector(openSettings)
        
        checkStatusButton.bezelStyle = .rounded
        checkStatusButton.controlSize = .regular
        checkStatusButton.target = self
        checkStatusButton.action = #selector(checkStatus)
        
        statusLabel.font = DesignSystem.Typography.labelSmall.nsFont
        statusLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        statusLabel.alignment = .center

        let mainStack = NSStackView(views: [titleLabel, featuresStack, permTitle, descriptionLabel, grantButton, checkStatusButton, statusLabel])
        mainStack.orientation = .vertical
        mainStack.spacing = 16
        mainStack.alignment = .centerX
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        
        contentView.addSubview(mainStack)
        
        NSLayoutConstraint.activate([
            mainStack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            mainStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            mainStack.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -60),
            
            featuresStack.leadingAnchor.constraint(equalTo: mainStack.leadingAnchor),
            featuresStack.trailingAnchor.constraint(equalTo: mainStack.trailingAnchor),
            
            descriptionLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor)
        ])
        
        startPolling()
    }

    private func makeFeatureRow(icon: String, title: String, description: String) -> NSView {
        let imageView = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
        imageView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        imageView.contentTintColor = DesignSystem.Colors.primary.nsColor
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.widthAnchor.constraint(equalToConstant: 30).isActive = true
        imageView.heightAnchor.constraint(equalToConstant: 30).isActive = true
        
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .bold)
        titleLabel.textColor = .labelColor
        
        let descLabel = NSTextField(labelWithString: description)
        descLabel.font = .systemFont(ofSize: 12)
        descLabel.textColor = .secondaryLabelColor
        descLabel.cell?.wraps = true
        descLabel.maximumNumberOfLines = 2
        
        let textStack = NSStackView(views: [titleLabel, descLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        
        let rowStack = NSStackView(views: [imageView, textStack])
        rowStack.orientation = .horizontal
        rowStack.alignment = .top
        rowStack.spacing = 12
        
        return rowStack
    }
    
    @objc private func openSettings() {
        if !PermissionsManager.shared.requestFullDiskAccess() {
            statusLabel.stringValue = "Unable to open System Settings automatically."
            statusLabel.textColor = NSColor.systemRed
        }
    }
    
    @objc private func checkStatus() {
        if PermissionsManager.shared.hasFullDiskAccess {
            // Success!
            statusLabel.stringValue = "✅ Permission Granted!"
            statusLabel.textColor = NSColor.systemGreen
            
            // Wait a moment then close and notify app delegate
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.close()
                (NSApp.delegate as? AppDelegate)?.onboardingDidComplete()
            }
            stopPolling()
        } else {
            statusLabel.stringValue = "Still waiting... Please enable Full Disk Access."
            statusLabel.textColor = NSColor.systemOrange
        }
    }
    
    private func startPolling() {
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task.detached(priority: .utility) {
                let granted = PermissionsManager.shared.hasFullDiskAccess
                await MainActor.run {
                    if granted {
                        self.checkStatus()
                    } else {
                        self.statusLabel.stringValue = "Still waiting... Please enable Full Disk Access."
                        self.statusLabel.textColor = NSColor.systemOrange
                    }
                }
            }
        }
    }
    
    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }
    
    deinit {
        stopPolling()
    }
}
