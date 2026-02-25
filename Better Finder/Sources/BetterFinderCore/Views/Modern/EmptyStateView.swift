import AppKit

class EmptyStateView: NSView {
    
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        // Icon
        iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        iconView.contentTintColor = DesignSystem.Colors.textTertiary.nsColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
        addSubview(iconView)
        
        // Title
        titleLabel.stringValue = "No Files"
        titleLabel.font = DesignSystem.Typography.headingMedium.nsFont
        titleLabel.textColor = DesignSystem.Colors.textPrimary.nsColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        
        // Subtitle
        subtitleLabel.stringValue = "This folder is empty"
        subtitleLabel.font = DesignSystem.Typography.bodyMedium.nsFont
        subtitleLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        subtitleLabel.alignment = .center
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)
        
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.topAnchor.constraint(equalTo: topAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64),
            
            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: DesignSystem.Spacing.md),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: DesignSystem.Spacing.xs),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    func configure(title: String, subtitle: String, iconSystemName: String = "folder") {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        iconView.image = NSImage(systemSymbolName: iconSystemName, accessibilityDescription: nil)
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
    }
}
