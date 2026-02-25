import AppKit

class ModernSidebarView: NSView {
    
    private let scrollView = NSScrollView()
    private let stackView = NSStackView()
    private let headerView = NSView()
    private let headerLabel = NSTextField(labelWithString: "BROWSE")
    private let headerToggle = NSButton()
    private weak var selectedItemView: SidebarItemView?
    
    private var favoritesSection: SidebarSection!
    private var recentsSection: SidebarSection!
    private var flattenedSection: SidebarSection!
    private var flattenedSearchesSection: SidebarSection!
    private var placesSection: SidebarSection!
    
    weak var delegate: ModernSidebarDelegate?
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
        loadSections()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
        
        // Header
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.font = DesignSystem.Typography.labelSmall.nsFont
        headerLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        headerLabel.alignment = .left
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        
        headerToggle.setButtonType(.toggle)
        headerToggle.isBordered = false
        headerToggle.image = NSImage(systemSymbolName: "square.stack.3d.down.right", accessibilityDescription: "Flattened")
        headerToggle.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        headerToggle.translatesAutoresizingMaskIntoConstraints = false
        headerToggle.target = self
        headerToggle.action = #selector(toggleFlattened)
        headerToggle.toolTip = "Flattened Folder Mode"
        
        headerView.addSubview(headerLabel)
        headerView.addSubview(headerToggle)
        addSubview(headerView)
        
        // Stack for sections
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = DesignSystem.Spacing.lg
        stackView.edgeInsets = NSEdgeInsets(
            top: DesignSystem.Spacing.md,
            left: DesignSystem.Spacing.sm,
            bottom: DesignSystem.Spacing.md,
            right: DesignSystem.Spacing.sm
        )
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        scrollView.documentView = stackView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        
        addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 32),
            
            headerLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: DesignSystem.Spacing.md),
            headerLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            
            headerToggle.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -DesignSystem.Spacing.md),
            headerToggle.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            headerToggle.widthAnchor.constraint(equalToConstant: 18),
            headerToggle.heightAnchor.constraint(equalToConstant: 18),
            
            scrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.widthAnchor)
        ])
    }
    
    private func loadSections() {
        // Favorites
        favoritesSection = SidebarSection(title: "FAVORITES")
        favoritesSection.delegate = self
        stackView.addArrangedSubview(favoritesSection)
        
        // Recents - shows recently visited folders
        recentsSection = SidebarSection(title: "RECENTS")
        recentsSection.delegate = self
        stackView.addArrangedSubview(recentsSection)

        // Flattened Roots
        flattenedSection = SidebarSection(title: "FLATTENED")
        flattenedSection.delegate = self
        stackView.addArrangedSubview(flattenedSection)

        // Flattened Searches
        flattenedSearchesSection = SidebarSection(title: "FLATTENED SEARCHES")
        flattenedSearchesSection.delegate = self
        stackView.addArrangedSubview(flattenedSearchesSection)
        
        // Places
        placesSection = SidebarSection(title: "PLACES")
        placesSection.delegate = self
        
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let rootURL = URL(fileURLWithPath: "/")
        let rootName = (try? rootURL.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "Macintosh HD"
        
        let places: [(String, URL, String)] = [
            (rootName, rootURL, "internaldrive.fill"),
            ("Desktop", home.appendingPathComponent("Desktop"), "desktopcomputer"),
            ("Documents", home.appendingPathComponent("Documents"), "doc.text.fill"),
            ("Downloads", home.appendingPathComponent("Downloads"), "arrow.down.circle.fill"),
            ("Applications", URL(fileURLWithPath: "/Applications"), "app.fill"),
            ("Trash", TrashManager.shared.trashURL, "trash")
        ]
        
        for (name, url, icon) in places {
            let item = SidebarItem(name: name, url: url, iconName: icon, opensFlattened: false, searchQuery: nil, isTrash: name == "Trash")
            placesSection.addItem(item)
        }
        
        stackView.addArrangedSubview(placesSection)
        
        // Load saved items
        loadFavorites()
        loadRecents()
        loadFlattenedRoots()
        loadFlattenedSearches()
        
        // Observe recents changes
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRecents), name: .recentLocationsDidChange, object: nil)
    }
    
    private func loadFavorites() {
        if let data = UserDefaults.standard.array(forKey: "Favorites") as? [String] {
            for path in data {
                let url = URL(fileURLWithPath: path)
                let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
                favoritesSection.addItem(item)
            }
        }
    }
    
    private func loadRecents() {
        recentsSection.clearItems()
        for url in RecentLocationsManager.shared.recentLocations {
            let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "clock", opensFlattened: false, searchQuery: nil)
            recentsSection.addItem(item)
        }
    }
    
    @objc private func reloadRecents() {
        loadRecents()
    }

    private func loadFlattenedRoots() {
        if let data = UserDefaults.standard.array(forKey: "FlattenedRoots") as? [String] {
            for path in data {
                let url = URL(fileURLWithPath: path)
                let item = SidebarItem(
                    name: url.lastPathComponent,
                    url: url,
                    iconName: "square.stack.3d.down.right",
                    opensFlattened: true,
                    searchQuery: nil
                )
                flattenedSection.addItem(item)
            }
        }
    }

    private func loadFlattenedSearches() {
        if let data = UserDefaults.standard.array(forKey: "FlattenedSearches") as? [[String: String]] {
            for entry in data {
                guard let root = entry["root"], let query = entry["query"] else { continue }
                let url = URL(fileURLWithPath: root)
                let item = SidebarItem(
                    name: query,
                    url: url,
                    iconName: "magnifyingglass",
                    opensFlattened: true,
                    searchQuery: query
                )
                flattenedSearchesSection.addItem(item)
            }
        }
    }
    
    func addFavorite(url: URL) {
        let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
        favoritesSection.addItem(item)
        saveFavorites()
    }

    func addFlattenedRoot(url: URL) {
        if flattenedSection.items.contains(where: { $0.url.path == url.path }) {
            return
        }
        let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "square.stack.3d.down.right", opensFlattened: true, searchQuery: nil)
        flattenedSection.addItem(item)
        saveFlattenedRoots()
    }

    func addFlattenedSearch(root: URL, query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if flattenedSearchesSection.items.contains(where: { $0.searchQuery == trimmed && $0.url.path == root.path }) {
            return
        }
        let item = SidebarItem(
            name: trimmed,
            url: root,
            iconName: "magnifyingglass",
            opensFlattened: true,
            searchQuery: trimmed
        )
        flattenedSearchesSection.addItem(item)
        saveFlattenedSearches()
    }

    func setFlattenedEnabled(_ enabled: Bool) {
        headerToggle.state = enabled ? .on : .off
        headerToggle.contentTintColor = enabled
            ? DesignSystem.Colors.primary.nsColor
            : DesignSystem.Colors.textSecondary.nsColor
    }
    
    private func saveFavorites() {
        let paths = favoritesSection.items.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: "Favorites")
        NotificationCenter.default.post(name: .favoritesDidChange, object: nil)
    }
    
    private func saveFlattenedRoots() {
        let paths = flattenedSection.items.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: "FlattenedRoots")
        NotificationCenter.default.post(name: .flattenedRootsDidChange, object: nil)
    }
    
    private func saveFlattenedSearches() {
        let entries: [[String: String]] = flattenedSearchesSection.items.compactMap { item in
            guard let query = item.searchQuery else { return nil }
            return [
                "root": item.url.path,
                "query": query
            ]
        }
        UserDefaults.standard.set(entries, forKey: "FlattenedSearches")
        NotificationCenter.default.post(name: .flattenedRootsDidChange, object: nil)
    }
    
    @objc private func toggleFlattened() {
        let enabled = headerToggle.state == .on
        setFlattenedEnabled(enabled)
        delegate?.sidebarDidToggleFlattened(self, enabled: enabled)
    }
}

// MARK: - Sidebar Section
class SidebarSection: NSView {
    
    let title: String
    private let headerLabel = NSTextField(labelWithString: "")
    private let stackView = NSStackView()
    
    var items: [SidebarItem] = []
    weak var delegate: SidebarSectionDelegate?
    
    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false
        
        // Header
        let headerAttributes: [NSAttributedString.Key: Any] = [
            .font: DesignSystem.Typography.labelSmall.nsFont,
            .foregroundColor: DesignSystem.Colors.textTertiary.nsColor,
            .kern: 0.4
        ]
        headerLabel.attributedStringValue = NSAttributedString(
            string: title.uppercased(),
            attributes: headerAttributes
        )
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerLabel)
        
        // Stack
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = DesignSystem.Spacing.xxs
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)
        
        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: topAnchor),
            headerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.md),
            headerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.md),
            
            stackView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: DesignSystem.Spacing.xs),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
    
    func addItem(_ item: SidebarItem) {
        items.append(item)
        
        let itemView = SidebarItemView(item: item)
        itemView.onTap = { [weak self, weak itemView] in
            guard let self = self, let itemView = itemView else { return }
            self.delegate?.sidebarSection(self, didSelectItem: item, view: itemView)
        }
        
        stackView.addArrangedSubview(itemView)
        itemView.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
    }
    
    func clearItems() {
        items.removeAll()
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }
}

// MARK: - Sidebar Item
struct SidebarItem {
    let name: String
    let url: URL
    let iconName: String
    let opensFlattened: Bool
    let searchQuery: String?
    var isTrash: Bool = false
}

class SidebarItemView: NSView {
    
    private let item: SidebarItem
    private let iconView = NSImageView()
    private let labelView = NSTextField(labelWithString: "")
    
    var onTap: (() -> Void)?
    private var isHovered = false
    var isSelected: Bool = false {
        didSet { updateAppearance(animated: false) }
    }
    
    init(item: SidebarItem) {
        self.item = item
        super.init(frame: .zero)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.md
        layer?.masksToBounds = true
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        
        // Icon
        iconView.image = NSImage(systemSymbolName: item.iconName, accessibilityDescription: nil)
        iconView.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        
        // Label
        labelView.stringValue = item.name
        labelView.font = DesignSystem.Typography.bodyMedium.nsFont
        labelView.textColor = DesignSystem.Colors.textPrimary.nsColor
        labelView.lineBreakMode = .byTruncatingTail
        labelView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labelView)
        
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: DesignSystem.Layout.sidebarRowHeight),
            
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: DesignSystem.Spacing.sm),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: DesignSystem.Layout.iconSizeSmall),
            iconView.heightAnchor.constraint(equalToConstant: DesignSystem.Layout.iconSizeSmall),
            
            labelView.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: DesignSystem.Spacing.xs),
            labelView.centerYAnchor.constraint(equalTo: centerYAnchor),
            labelView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -DesignSystem.Spacing.sm)
        ])
        
        setupTracking()
        setupGesture()
        updateAppearance(animated: false)
    }
    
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
    
    override func rightMouseDown(with event: NSEvent) {
        guard item.isTrash else {
            super.rightMouseDown(with: event)
            return
        }
        
        let menu = NSMenu()
        let emptyItem = NSMenuItem(title: "Empty Trash", action: #selector(emptyTrash), keyEquivalent: "")
        emptyItem.target = self
        menu.addItem(emptyItem)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    
    @objc private func emptyTrash() {
        TrashManager.shared.emptyTrash()
    }
    
    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance(animated: false)
    }
    
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance(animated: false)
    }
    
    private func updateAppearance(animated: Bool) {
        if isSelected {
            layer?.backgroundColor = DesignSystem.Colors.selection.nsColor.cgColor
        } else if isHovered {
            layer?.backgroundColor = DesignSystem.Colors.surfaceHover.nsColor.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        
        if isSelected {
            labelView.textColor = DesignSystem.Colors.textPrimary.nsColor
            iconView.contentTintColor = DesignSystem.Colors.primary.nsColor
        } else {
            labelView.textColor = DesignSystem.Colors.textPrimary.nsColor
            iconView.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        }
    }
}

// MARK: - Delegates
protocol ModernSidebarDelegate: AnyObject {
    func sidebar(_ sidebar: ModernSidebarView, didSelectURL url: URL, flattened: Bool, searchQuery: String?)
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool)
}

extension ModernSidebarDelegate {
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool) {}
}

protocol SidebarSectionDelegate: AnyObject {
    func sidebarSection(_ section: SidebarSection, didSelectItem item: SidebarItem, view: SidebarItemView)
}

extension ModernSidebarView: SidebarSectionDelegate {
    func sidebarSection(_ section: SidebarSection, didSelectItem item: SidebarItem, view: SidebarItemView) {
        if selectedItemView !== view {
            selectedItemView?.isSelected = false
            view.isSelected = true
            selectedItemView = view
        }
        delegate?.sidebar(self, didSelectURL: item.url, flattened: item.opensFlattened, searchQuery: item.searchQuery)
    }
}
