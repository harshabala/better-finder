import AppKit

extension Notification.Name {
    static let sidebarVisibilityDidChange = Notification.Name("SidebarVisibilityDidChange")
}

class ModernSidebarView: NSView {
    
    private let scrollView = NSScrollView()
    private let outlineView = NSOutlineView()
    
    private var sidebarItems: [SidebarSection] = []
    weak var delegate: ModernSidebarDelegate?
    
    private var bonjourBrowser: BonjourBrowser?
    private var discoveredServices: [NetService] = []
    private var networkNode: SidebarItem?
    
    private enum SidebarItemType {
        case section(String)
        case item(SidebarItem)
    }
    
    private class SidebarSection {
        let title: String
        let visibilityKey: String?
        var items: [SidebarItem]
        var isExpanded: Bool = true
        
        init(title: String, visibilityKey: String? = nil, items: [SidebarItem] = []) {
            self.title = title
            self.visibilityKey = visibilityKey
            self.items = items
        }
    }
    
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
        bonjourBrowser = BonjourBrowser()
        bonjourBrowser?.delegate = self
        bonjourBrowser?.startBrowsing()
        loadSections()
        
        NotificationCenter.default.addObserver(self, selector: #selector(handleVisibilityChange), name: .sidebarVisibilityDidChange, object: nil)
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupViews() {
        wantsLayer = true
        
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        addSubview(scrollView)
        
        outlineView.delegate = self
        outlineView.dataSource = self
        outlineView.headerView = nil
        if #available(macOS 11.0, *) {
            outlineView.style = .sourceList
        } else {
            outlineView.selectionHighlightStyle = .sourceList
        }
        outlineView.floatsGroupRows = false
        outlineView.allowsMultipleSelection = false
        outlineView.backgroundColor = .clear
        
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarColumn"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        
        scrollView.documentView = outlineView
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
    
    private func loadSections() {
        sidebarItems = []
        
        // Favorites
        let favorites = SidebarSection(title: "Favorites", visibilityKey: "ShowFavoritesSection")
        sidebarItems.append(favorites)
        
        // Recents
        let recents = SidebarSection(title: "Recents", visibilityKey: "ShowRecentSection")
        sidebarItems.append(recents)
        
        // Flattened
        let flattened = SidebarSection(title: "Flattened")
        sidebarItems.append(flattened)

        // Places - separate Documents and Applications items for visibility control
        let placesSection = SidebarSection(title: "Places")
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let rootURL = URL(fileURLWithPath: "/")
        let rootName = volumeName(for: rootURL) ?? "Macintosh HD"
        
        let places: [(String, URL, String, Bool)] = [
            ("My Computer", URL.myComputer, "desktopcomputer", false),
            (rootName, rootURL, "internaldrive.fill", false),
            ("Desktop", home.appendingPathComponent("Desktop"), "display", false),
            ("Documents", home.appendingPathComponent("Documents"), "doc.text.fill", false),
            ("Downloads", home.appendingPathComponent("Downloads"), "arrow.down.circle.fill", false),
            ("Applications", URL(fileURLWithPath: "/Applications"), "app.fill", false),
            ("Trash", TrashManager.shared.trashURL, "trash", true)
        ]
        
        for (name, url, icon, isTrash) in places {
            let item = SidebarItem(name: name, url: url, iconName: icon, opensFlattened: false, searchQuery: nil, isTrash: isTrash)
            placesSection.items.append(item)
        }
        sidebarItems.append(placesSection)
        
        let networkSection = SidebarSection(title: "Network")
        networkNode = SidebarItem(
            name: "Network",
            url: URL(fileURLWithPath: "/Network"),
            iconName: "network",
            opensFlattened: false,
            searchQuery: nil,
            isNetwork: true
        )
        networkSection.items.append(networkNode!)
        sidebarItems.append(networkSection)
        
        loadFavorites(into: favorites)
        loadRecents(into: recents)
        loadFlattened(into: flattened)
        
        outlineView.reloadData()
        
        // Expand all by default
        for section in sidebarItems {
            outlineView.expandItem(section)
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(handleRecentsChange), name: .recentLocationsDidChange, object: nil)
    }
    
    private func loadFavorites(into section: SidebarSection) {
        guard UserDefaults.standard.object(forKey: "Favorites") == nil else {
            if let data = UserDefaults.standard.array(forKey: "Favorites") as? [String] {
                for path in data {
                    let url = URL(fileURLWithPath: path)
                    let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
                    section.items.append(item)
                }
            }
            return
        }

        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaults: [(String, URL)] = [
            ("Desktop", home.appendingPathComponent("Desktop")),
            ("Documents", home.appendingPathComponent("Documents")),
            ("Downloads", home.appendingPathComponent("Downloads"))
        ]
        var paths: [String] = []
        for (name, url) in defaults {
            if FileManager.default.fileExists(atPath: url.path) {
                let item = SidebarItem(name: name, url: url, iconName: "folder.fill", opensFlattened: false, searchQuery: nil)
                section.items.append(item)
                paths.append(url.path)
            }
        }
        UserDefaults.standard.set(paths, forKey: "Favorites")
    }
    
    private func loadRecents(into section: SidebarSection) {
        for url in RecentLocationsManager.shared.recentLocations {
            let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "clock", opensFlattened: false, searchQuery: nil)
            section.items.append(item)
        }
    }
    
    private func loadFlattened(into section: SidebarSection) {
        if let data = UserDefaults.standard.array(forKey: "FlattenedRoots") as? [String] {
            for path in data {
                let url = URL(fileURLWithPath: path)
                let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "square.stack.3d.down.right", opensFlattened: true, searchQuery: nil)
                section.items.append(item)
            }
        }
        
        if let data = UserDefaults.standard.array(forKey: "FlattenedSearches") as? [[String: String]] {
            for entry in data {
                guard let root = entry["root"], let query = entry["query"] else { continue }
                let url = URL(fileURLWithPath: root)
                let item = SidebarItem(name: query, url: url, iconName: "magnifyingglass", opensFlattened: true, searchQuery: query)
                section.items.append(item)
            }
        }
    }
    
    @objc private func handleRecentsChange() {
        if let recentsSection = sidebarItems.first(where: { $0.title == "Recents" }) {
            recentsSection.items = []
            loadRecents(into: recentsSection)
            outlineView.reloadItem(recentsSection, reloadChildren: true)
        }
    }
    
    @objc private func handleVisibilityChange() {
        outlineView.reloadData()
        for section in sidebarItems {
            if isSectionVisible(section) {
                outlineView.expandItem(section)
            } else {
                outlineView.collapseItem(section)
            }
        }
    }
    
    private func isSectionVisible(_ section: SidebarSection) -> Bool {
        guard let key = section.visibilityKey else { return true }
        return UserDefaults.standard.bool(forKey: key)
    }
    
    func addFavorite(url: URL) {
        guard let favorites = sidebarItems.first(where: { $0.title == "Favorites" }) else { return }
        let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "folder", opensFlattened: false, searchQuery: nil)
        favorites.items.append(item)
        saveFavorites()
        outlineView.reloadItem(favorites, reloadChildren: true)
    }

    func addFlattenedRoot(url: URL) {
        guard let flattened = sidebarItems.first(where: { $0.title == "Flattened" }) else { return }
        if flattened.items.contains(where: { $0.url.path == url.path }) { return }
        let item = SidebarItem(name: url.lastPathComponent, url: url, iconName: "square.stack.3d.down.right", opensFlattened: true, searchQuery: nil)
        flattened.items.append(item)
        saveFlattenedRoots()
        outlineView.reloadItem(flattened, reloadChildren: true)
    }

    func addFlattenedSearch(root: URL, query: String) {
        guard let flattened = sidebarItems.first(where: { $0.title == "Flattened" }) else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if flattened.items.contains(where: { $0.searchQuery == trimmed && $0.url.path == root.path }) { return }
        let item = SidebarItem(name: trimmed, url: root, iconName: "magnifyingglass", opensFlattened: true, searchQuery: trimmed)
        flattened.items.append(item)
        saveFlattenedSearches()
        outlineView.reloadItem(flattened, reloadChildren: true)
    }

    func setFlattenedEnabled(_ enabled: Bool) {
        // This is now purely visual in the toolbar, but we can highlight flattened items if we want
    }
    
    private func saveFavorites() {
        guard let favorites = sidebarItems.first(where: { $0.title == "Favorites" }) else { return }
        let paths = favorites.items.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: "Favorites")
    }
    
    private func saveFlattenedRoots() {
        guard let flattened = sidebarItems.first(where: { $0.title == "Flattened" }) else { return }
        let paths = flattened.items.filter { $0.searchQuery == nil }.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: "FlattenedRoots")
    }
    
    private func saveFlattenedSearches() {
        guard let flattened = sidebarItems.first(where: { $0.title == "Flattened" }) else { return }
        let entries: [[String: String]] = flattened.items.compactMap { item in
            guard let query = item.searchQuery else { return nil }
            return ["root": item.url.path, "query": query]
        }
        UserDefaults.standard.set(entries, forKey: "FlattenedSearches")
    }

    private func volumeName(for url: URL) -> String? {
        do {
            return try url.resourceValues(forKeys: [.volumeNameKey]).volumeName
        } catch {
            AppLogger.shared.debug(
                "Sidebar volume name lookup failed",
                category: .ui,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }
}

// MARK: - NSOutlineViewDataSource
extension ModernSidebarView: NSOutlineViewDataSource {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            return visibleSections.count
        } else if let section = item as? SidebarSection {
            return visibleItems(in: section).count
        }
        return 0
    }
    
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return visibleSections[index]
        } else if let section = item as? SidebarSection {
            return visibleItems(in: section)[index]
        }
        return ""
    }
    
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        return item is SidebarSection
    }
    
    private var visibleSections: [SidebarSection] {
        sidebarItems.filter { isSectionVisible($0) }
    }
    
    private func visibleItems(in section: SidebarSection) -> [SidebarItem] {
        if section.title == "Places" {
            return section.items.filter { item in
                if item.name == "Applications" {
                    return UserDefaults.standard.bool(forKey: "ShowApplicationsSection")
                } else if item.name == "Documents" {
                    return UserDefaults.standard.bool(forKey: "ShowDocumentsSection")
                }
                return true
            }
        }
        return section.items
    }
}

// MARK: - NSOutlineViewDelegate
extension ModernSidebarView: NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let section = item as? SidebarSection {
            let view = outlineView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("HeaderView"), owner: self) as? NSTableCellView ?? NSTableCellView()
            view.identifier = NSUserInterfaceItemIdentifier("HeaderView")
            
            let label = view.textField ?? NSTextField(labelWithString: "")
            label.stringValue = section.title.uppercased()
            label.font = DesignSystem.Typography.labelMedium
            label.textColor = .secondaryLabelColor
            if view.textField == nil {
                view.textField = label
                label.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(label)
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
                    label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
                ])
            }
            return view
            
        } else if let sidebarItem = item as? SidebarItem {
            let view = outlineView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("ItemView"), owner: self) as? NSTableCellView ?? NSTableCellView()
            view.identifier = NSUserInterfaceItemIdentifier("ItemView")
            
            let icon = view.imageView ?? NSImageView()
            icon.image = NSImage(systemSymbolName: sidebarItem.iconName, accessibilityDescription: sidebarItem.name)
            icon.contentTintColor = .secondaryLabelColor
            
            let label = view.textField ?? NSTextField(labelWithString: "")
            label.stringValue = sidebarItem.name
            label.font = DesignSystem.Typography.bodyMedium
            label.textColor = .labelColor
            
            if view.textField == nil {
                view.imageView = icon
                view.textField = label
                icon.translatesAutoresizingMaskIntoConstraints = false
                label.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(icon)
                view.addSubview(label)
                
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
                    icon.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 16),
                    icon.heightAnchor.constraint(equalToConstant: 16),
                    
                    label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
                    label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
                    label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
                ])
            }
            return view
        }
        return nil
    }
    
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        return item is SidebarSection
    }
    
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        return !(item is SidebarSection)
    }
    
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard let selectedItem = outlineView.item(atRow: outlineView.selectedRow) as? SidebarItem else { return }
        
        if selectedItem.url == URL.myComputer {
            delegate?.sidebarDidSelectMyComputer(self)
        } else {
            delegate?.sidebar(self, didSelectURL: selectedItem.url, flattened: selectedItem.opensFlattened, searchQuery: selectedItem.searchQuery)
        }
    }
    
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        return SidebarRowView()
    }
    
    func goBack() {}
    func goForward() {}
}

private class SidebarRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        if selectionHighlightStyle != .none {
            let selectionRect = NSInsetRect(bounds, 4, 0)
            DesignSystem.Colors.selection.set()
            let path = NSBezierPath(roundedRect: selectionRect, xRadius: 4, yRadius: 4)
            path.fill()
        }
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
    var isNetwork: Bool = false
}

// MARK: - Delegates
protocol ModernSidebarDelegate: AnyObject {
    func sidebar(_ sidebar: ModernSidebarView, didSelectURL url: URL, flattened: Bool, searchQuery: String?)
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool)
    func sidebarDidSelectMyComputer(_ sidebar: ModernSidebarView)
}

extension ModernSidebarDelegate {
    func sidebarDidToggleFlattened(_ sidebar: ModernSidebarView, enabled: Bool) {}
    func sidebarDidSelectMyComputer(_ sidebar: ModernSidebarView) {}
}

extension ModernSidebarView: BonjourBrowserDelegate {
    func bonjourBrowser(_ browser: BonjourBrowser, didDiscover service: NetService) {
        discoveredServices.append(service)
        outlineView.reloadItem(networkNode, reloadChildren: true)
    }
    
    func bonjourBrowser(_ browser: BonjourBrowser, didRemove service: NetService) {
        if let index = discoveredServices.firstIndex(of: service) {
            discoveredServices.remove(at: index)
        }
        outlineView.reloadItem(networkNode, reloadChildren: true)
    }
    
    func bonjourBrowser(_ browser: BonjourBrowser, didFail error: Error) {
        AppLogger.shared.error("Bonjour browser error: \(error)", category: .general)
    }
}
