import AppKit

class LoadingOverlay: NSView {
    
    private let blurView = NSVisualEffectView()
    private let progressIndicator = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "Loading...")
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        alphaValue = 0
        
        // Blur background
        blurView.material = .hudWindow
        blurView.state = .active
        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)
        
        // Progress
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .regular
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(progressIndicator)
        
        // Label
        label.font = DesignSystem.Typography.bodyMedium.nsFont
        label.textColor = DesignSystem.Colors.textSecondary.nsColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        blurView.addSubview(label)
        
        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            progressIndicator.centerXAnchor.constraint(equalTo: centerXAnchor),
            progressIndicator.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            
            label.topAnchor.constraint(equalTo: progressIndicator.bottomAnchor, constant: DesignSystem.Spacing.md),
            label.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }
    
    func show() {
        isHidden = false
        progressIndicator.startAnimation(nil)
        
        NSAnimationContext.runAnimationGroup { context in
            context.duration = DesignSystem.Animation.fast
            animator().alphaValue = 1.0
        }
    }
    
    func hide() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = DesignSystem.Animation.fast
            animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            self?.isHidden = true
            self?.progressIndicator.stopAnimation(nil)
        }
    }
}
