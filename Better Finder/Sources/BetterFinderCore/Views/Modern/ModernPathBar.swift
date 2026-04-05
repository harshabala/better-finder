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
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = .clear
        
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
        flattenButton.contentTintColor = DesignSystem.Colors.textSecondary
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
            ? DesignSystem.Colors.primary
            : DesignSystem.Colors.textSecondary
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
                guard let self = self else { return }
                self.delegate?.pathBar(self, didSelectURL: componentURL)
            }
            
            stackView.addArrangedSubview(segment)
            
            if !isLast {
                let chevron = NSImageView()
                chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Path separator")
                chevron.contentTintColor = .secondaryLabelColor
                chevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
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
        label.font = DesignSystem.Typography.captionMedium
        label.textColor = isLast ? .labelColor : .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        
        addSubview(label)
        
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
        
        setupTracking()
        setupGesture()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupTracking() {
        guard !isLast else { return }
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
        if isLast {
            layer?.backgroundColor = NSColor.clear.cgColor
            return
        }
        let newColor = isHovered
            ? DesignSystem.Colors.surfaceHover.cgColor
            : NSColor.clear.cgColor
        if animated && !DesignSystem.prefersReducedMotion() {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = DesignSystem.Animation.fast
                self.layer?.backgroundColor = newColor
            }
        } else {
            layer?.backgroundColor = newColor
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
