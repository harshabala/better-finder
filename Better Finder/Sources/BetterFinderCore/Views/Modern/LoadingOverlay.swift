import AppKit

class LoadingOverlay: NSView {
    
    private let blurView = NSVisualEffectView()
    private let progressIndicator = NSProgressIndicator()
    private let titleLabel = NSTextField(labelWithString: "Indexing...")
    private let folderLabel = NSTextField(labelWithString: "")
    private let progressLabel = NSTextField(labelWithString: "")
    
    private var folderName: String = "" {
        didSet { folderLabel.stringValue = folderName.isEmpty ? "" : "📁 \(folderName)" }
    }
    
    private var progressInfo: String = "" {
        didSet { progressLabel.stringValue = progressInfo }
    }
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupViews() {
        wantsLayer = true
        alphaValue = 0
        
        blurView.material = .hudWindow
        blurView.state = .active
        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)
        
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .regular
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(progressIndicator)
        
        titleLabel.font = DesignSystem.Typography.bodyMedium
        titleLabel.textColor = DesignSystem.Colors.textSecondary
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(titleLabel)
        
        folderLabel.font = DesignSystem.Typography.bodySmall
        folderLabel.textColor = DesignSystem.Colors.textTertiary
        folderLabel.alignment = .center
        folderLabel.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(folderLabel)
        
        progressLabel.font = DesignSystem.Typography.captionMedium
        progressLabel.textColor = DesignSystem.Colors.textTertiary
        progressLabel.alignment = .center
        progressLabel.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(progressLabel)
        
        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            progressIndicator.centerXAnchor.constraint(equalTo: centerXAnchor),
            progressIndicator.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -30),
            
            titleLabel.topAnchor.constraint(equalTo: progressIndicator.bottomAnchor, constant: DesignSystem.Spacing.md),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            
            folderLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: DesignSystem.Spacing.xs),
            folderLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            folderLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.8),
            
            progressLabel.topAnchor.constraint(equalTo: folderLabel.bottomAnchor, constant: DesignSystem.Spacing.xs),
            progressLabel.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }
    
    func show(folderName: String = "", progress: String = "") {
        self.folderName = folderName
        self.progressInfo = progress

        if !isHidden && alphaValue >= 1.0 { return }
        isHidden = false
        progressIndicator.startAnimation(nil)

        if DesignSystem.prefersReducedMotion() {
            alphaValue = 1.0
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1.0
        }
    }
    
    func hide() {
        if DesignSystem.prefersReducedMotion() {
            alphaValue = 0.0
            isHidden = true
            progressIndicator.stopAnimation(nil)
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            self?.isHidden = true
            self?.progressIndicator.stopAnimation(nil)
        })
    }
}
