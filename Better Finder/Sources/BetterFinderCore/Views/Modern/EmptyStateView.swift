import AppKit

class EmptyStateView: NSView {
    
    enum Context {
        case emptyFolder
        case noSearchResults(String)
        case noFavorites
        case noRecentFiles
        case error(String)
        case loading

        var icon: String {
            switch self {
            case .emptyFolder: return "folder"
            case .noSearchResults: return "magnifyingglass"
            case .noFavorites: return "star"
            case .noRecentFiles: return "clock"
            case .error: return "exclamationmark.triangle"
            case .loading: return "arrow.triangle.2.circlepath"
            }
        }

        var title: String {
            switch self {
            case .emptyFolder: return "No Files"
            case .noSearchResults: return "No Results"
            case .noFavorites: return "No Favorites"
            case .noRecentFiles: return "No Recent Files"
            case .error: return "Something Went Wrong"
            case .loading: return "Loading..."
            }
        }

        var subtitle: String {
            switch self {
            case .emptyFolder: return "This folder is empty. Drop files here to get started."
            case .noSearchResults(let query): return "No matches for \"\(query)\". Try different keywords or check your filters."
            case .noFavorites: return "Drag folders here to pin them for quick access"
            case .noRecentFiles: return "Files you open will appear here for easy access"
            case .error(let message): return message
            case .loading: return "Please wait while we fetch your data"
            }
        }

        var showSpinner: Bool {
            if case .loading = self { return true }
            return false
        }
    }
    
    private let iconView = NSImageView()
    private let spinnerView = NSProgressIndicator()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let actionButton = NSButton(title: "", target: nil, action: nil)

    var actionHandler: (() -> Void)?
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupViews() {
        iconView.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "Empty folder")
        iconView.contentTintColor = DesignSystem.Colors.textTertiary
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
        addSubview(iconView)

        spinnerView.style = .spinning
        spinnerView.controlSize = .regular
        spinnerView.isHidden = true
        spinnerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinnerView)

        titleLabel.stringValue = "No Files"
        titleLabel.font = DesignSystem.Typography.headingMedium
        titleLabel.textColor = DesignSystem.Colors.textPrimary
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        subtitleLabel.stringValue = "This folder is empty"
        subtitleLabel.font = DesignSystem.Typography.bodyMedium
        subtitleLabel.textColor = DesignSystem.Colors.textSecondary
        subtitleLabel.alignment = .center
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)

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

            spinnerView.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinnerView.topAnchor.constraint(equalTo: iconView.topAnchor),
            spinnerView.widthAnchor.constraint(equalToConstant: 48),
            spinnerView.heightAnchor.constraint(equalToConstant: 48),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: DesignSystem.Spacing.md),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: DesignSystem.Spacing.xs),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.lg),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.lg),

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
        iconView.image = NSImage(systemSymbolName: iconSystemName, accessibilityDescription: title)
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)
        spinnerView.isHidden = true
        spinnerView.stopAnimation(nil)
        iconView.isHidden = false
        actionButton.isHidden = true
    }
    
    func configure(context: Context, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        titleLabel.stringValue = context.title
        subtitleLabel.stringValue = context.subtitle
        iconView.image = NSImage(systemSymbolName: context.icon, accessibilityDescription: context.title)
        let config = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        iconView.image = iconView.image?.withSymbolConfiguration(config)

        if context.showSpinner {
            spinnerView.isHidden = false
            spinnerView.startAnimation(nil)
            iconView.isHidden = true
        } else {
            spinnerView.isHidden = true
            spinnerView.stopAnimation(nil)
            iconView.isHidden = false
        }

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
