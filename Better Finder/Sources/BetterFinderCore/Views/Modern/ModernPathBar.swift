import AppKit

class ModernPathBar: NSView {
    
    private let stackView = NSStackView()
    private let scrollView = NSScrollView()
    private let controlsStack = NSStackView()
    private let flattenButton = NSButton()
    
    private var currentURL: URL?
    weak var delegate: ModernPathBarDelegate?
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
        
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = DesignSystem.Spacing.xxs
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        scrollView.documentView = stackView
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        
        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = DesignSystem.Spacing.xs
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        
        flattenButton.setButtonType(.toggle)
        flattenButton.isBordered = false
        flattenButton.image = NSImage(systemSymbolName: "square.stack.3d.down.right", accessibilityDescription: "Flattened")
        flattenButton.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        flattenButton.target = self
        flattenButton.action = #selector(flattenToggled)
        flattenButton.toolTip = "Flattened Folder Mode"
        controlsStack.addArrangedSubview(flattenButton)
        
        addSubview(scrollView)
        addSubview(controlsStack)
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.md),
            scrollView.trailingAnchor.constraint(equalTo: controlsStack.leadingAnchor, constant: -DesignSystem.Spacing.sm),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            controlsStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            controlsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.md),
            
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor)
        ])
    }
    
    func setURL(_ url: URL) {
        currentURL = url
        rebuildPath()
    }

    func setFlattenedEnabled(_ enabled: Bool) {
        flattenButton.state = enabled ? .on : .off
        flattenButton.contentTintColor = enabled
            ? DesignSystem.Colors.primary.nsColor
            : DesignSystem.Colors.textSecondary.nsColor
    }
    
    private func rebuildPath() {
        guard let url = currentURL else { return }
        
        // Clear existing
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        // Build path components
        var components: [URL] = []
        var current = url
        
        while current.path != "/" {
            components.insert(current, at: 0)
            current = current.deletingLastPathComponent()
        }
        components.insert(URL(fileURLWithPath: "/"), at: 0)
        
        for (index, componentURL) in components.enumerated() {
            let isLast = index == components.count - 1
            
            let segment = PathSegmentView(
                name: componentURL.path == "/" ? "Macintosh HD" : componentURL.lastPathComponent,
                url: componentURL,
                isLast: isLast
            )
            
            segment.onTap = { [weak self] in
                self?.delegate?.pathBar(self!, didSelectURL: componentURL)
            }
            
            stackView.addArrangedSubview(segment)
            
            if !isLast {
                let chevron = NSImageView()
                chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
                chevron.contentTintColor = DesignSystem.Colors.textTertiary.nsColor
                stackView.addArrangedSubview(chevron)
            }
        }
    }

    @objc private func flattenToggled() {
        let enabled = flattenButton.state == .on
        setFlattenedEnabled(enabled)
        delegate?.pathBarDidToggleFlattened(self, enabled: enabled)
    }
}

class PathSegmentView: NSView {
    
    private let label = NSTextField(labelWithString: "")
    private let url: URL
    var onTap: (() -> Void)?
    
    private var isHovered = false
    private let isLast: Bool
    
    init(name: String, url: URL, isLast: Bool) {
        self.url = url
        self.isLast = isLast
        super.init(frame: .zero)
        
        label.stringValue = name
        label.font = isLast
            ? DesignSystem.Typography.bodyMedium.nsFont.withWeight(.semibold)
            : DesignSystem.Typography.bodySmall.nsFont
        label.textColor = isLast
            ? DesignSystem.Colors.textPrimary.nsColor
            : DesignSystem.Colors.textSecondary.nsColor
        label.translatesAutoresizingMaskIntoConstraints = false
        
        addSubview(label)
        
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.sm
        
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: DesignSystem.Spacing.xxs),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.xs),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.xs),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -DesignSystem.Spacing.xxs)
        ])
        
        setupTracking()
        setupGesture()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupTracking() {
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
    }
    
    private func setupGesture() {
        let click = NSClickGestureRecognizer(target: self, action: #selector(handleClick))
        addGestureRecognizer(click)
    }
    
    @objc private func handleClick() {
        onTap?()
    }
    
    override func mouseEntered(with event: NSEvent) {
        guard !isLast else { return }
        isHovered = true
        updateAppearance(animated: true)
    }
    
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance(animated: true)
    }
    
    private func updateAppearance(animated: Bool) {
        let duration = animated ? DesignSystem.Animation.fast : 0
        
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            
            if isHovered {
                animator().layer?.backgroundColor = DesignSystem.Colors.surfaceHover.nsColor.cgColor
            } else {
                animator().layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }
}

protocol ModernPathBarDelegate: AnyObject {
    func pathBar(_ pathBar: ModernPathBar, didSelectURL url: URL)
    func pathBarDidToggleFlattened(_ pathBar: ModernPathBar, enabled: Bool)
}

extension ModernPathBarDelegate {
    func pathBarDidToggleFlattened(_ pathBar: ModernPathBar, enabled: Bool) {}
}

extension NSFont {
    func withWeight(_ weight: NSFont.Weight) -> NSFont {
        return NSFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
