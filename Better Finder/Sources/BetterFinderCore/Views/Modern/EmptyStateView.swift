import AppKit

class EmptyStateView: NSView {
    
    enum Context {
        case emptyFolder
        case noSearchResults
        case noFavorites
        case noRecentFiles
        case error(String)
        
        var icon: String {
            switch self {
            case .emptyFolder: return "folder"
            case .noSearchResults: return "magnifyingglass"
            case .noFavorites: return "star"
            case .noRecentFiles: return "clock"
            case .error: return "exclamationmark.triangle"
            }
        }
        
        var title: String {
            switch self {
            case .emptyFolder: return "No Files"
            case .noSearchResults: return "No Results"
            case .noFavorites: return "No Favorites"
            case .noRecentFiles: return "No Recent Files"
            case .error: return "Something Went Wrong"
            }
        }
        
        var subtitle: String {
            switch self {
            case .emptyFolder: return "This folder is empty"
            case .noSearchResults: return "Try a different search term"
            case .noFavorites: return "Drag folders here to add favorites"
            case .noRecentFiles: return "Recently opened files will appear here"
            case .error(let message): return message
            }
        }
    }
    
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let actionButton = NSButton(title: "", target: nil, action: nil)
    
    var actionHandler: (() -> Void)?
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        // Icon
        iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        iconView.contentTintColor = DesignSystem.Colors.textTertiary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
        addSubview(iconView)
        
        // Title
        titleLabel.stringValue = "No Files"
        titleLabel.font = DesignSystem.Typography.headingMedium
        titleLabel.textColor = DesignSystem.Colors.textPrimary
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        
        // Subtitle
        subtitleLabel.stringValue = "This folder is empty"
        subtitleLabel.font = DesignSystem.Typography.bodyMedium
        subtitleLabel.textColor = DesignSystem.Colors.textSecondary
        subtitleLabel.alignment = .center
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)
        
        // Action button
        actionButton.bezelStyle = .rounded
        actionButton.isHidden = true
        actionButton.target = self
        actionButton.action = #selector(actionButtonClicked)
        actionButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionButton)
        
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
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            
            actionButton.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: DesignSystem.Spacing.lg),
            actionButton.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }
    
    @objc private func actionButtonClicked() {
        actionHandler?()
    }

    func configure(title: String, subtitle: String, iconSystemName: String = "folder") {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        iconView.image = NSImage(systemSymbolName: iconSystemName, accessibilityDescription: nil)
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
        actionButton.isHidden = true
    }
    
    func configure(context: Context, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        titleLabel.stringValue = context.title
        subtitleLabel.stringValue = context.subtitle
        iconView.image = NSImage(systemSymbolName: context.icon, accessibilityDescription: nil)
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
        
        if let actionTitle, let action {
            actionButton.title = actionTitle
            actionButton.isHidden = false
            actionHandler = action
        } else {
            actionButton.isHidden = true
            actionHandler = nil
        }
    }
}
