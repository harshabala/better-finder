import AppKit

/// Small colored pill view for displaying a tag
class TagPillView: NSView {
    
    private let label = NSTextField(labelWithString: "")
    private let fileTag: TagsManager.Tag
    
    init(tag: TagsManager.Tag) {
        self.fileTag = tag
        super.init(frame: .zero)
        setupView()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupView() {
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.backgroundColor = fileTag.color.nsColor.withAlphaComponent(0.3).cgColor
        
        label.font = DesignSystem.Typography.labelSmall
        label.textColor = fileTag.color == .none ? DesignSystem.Colors.textSecondary : fileTag.color.nsColor
        label.stringValue = fileTag.name
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        addSubview(label)
        
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }
}

/// Horizontal stack of tag pills
class TagPillsStackView: NSStackView {
    
    func setTags(_ tags: [TagsManager.Tag]) {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        for tag in tags.prefix(3) { // Show max 3 tags
            let pill = TagPillView(tag: tag)
            addArrangedSubview(pill)
        }
        
        if tags.count > 3 {
            let more = NSTextField(labelWithString: "+\(tags.count - 3)")
            more.font = DesignSystem.Typography.labelSmall
            more.textColor = DesignSystem.Colors.textSecondary
            addArrangedSubview(more)
        }
    }
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        spacing = 4
        alignment = .centerY
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
