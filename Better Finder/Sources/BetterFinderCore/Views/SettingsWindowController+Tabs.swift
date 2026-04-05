import AppKit

class SidebarSettingsView: NSView {

    private let manager = SettingsManager.shared

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20)
        ])

        let favoritesLabel = NSTextField(labelWithString: "Show Favorites Section:")
        let favoritesSwitch = NSSwitch()
        favoritesSwitch.state = manager.showFavoritesSection ? .on : .off
        favoritesSwitch.target = self
        favoritesSwitch.action = #selector(favoritesChanged(_:))
        stack.addArrangedSubview(createRow(label: favoritesLabel, control: favoritesSwitch))

        let recentLabel = NSTextField(labelWithString: "Show Recent Section:")
        let recentSwitch = NSSwitch()
        recentSwitch.state = manager.showRecentSection ? .on : .off
        recentSwitch.target = self
        recentSwitch.action = #selector(recentChanged(_:))
        stack.addArrangedSubview(createRow(label: recentLabel, control: recentSwitch))

        let applicationsLabel = NSTextField(labelWithString: "Show Applications Section:")
        let applicationsSwitch = NSSwitch()
        applicationsSwitch.state = manager.showApplicationsSection ? .on : .off
        applicationsSwitch.target = self
        applicationsSwitch.action = #selector(applicationsChanged(_:))
        stack.addArrangedSubview(createRow(label: applicationsLabel, control: applicationsSwitch))

        let documentsLabel = NSTextField(labelWithString: "Show Documents Section:")
        let documentsSwitch = NSSwitch()
        documentsSwitch.state = manager.showDocumentsSection ? .on : .off
        documentsSwitch.target = self
        documentsSwitch.action = #selector(documentsChanged(_:))
        stack.addArrangedSubview(createRow(label: documentsLabel, control: documentsSwitch))

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(separator)

        let iconSizeLabel = NSTextField(labelWithString: "Sidebar Icon Size:")
        let iconSizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        iconSizePopup.addItems(withTitles: ["Small (16pt)", "Medium (24pt)", "Large (32pt)"])
        iconSizePopup.selectItem(at: manager.sidebarIconSize.rawValue)
        iconSizePopup.target = self
        iconSizePopup.action = #selector(iconSizeChanged(_:))
        stack.addArrangedSubview(createRow(label: iconSizeLabel, control: iconSizePopup))
    }

    private func createRow(label: NSTextField, control: NSView) -> NSStackView {
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.spacing = 12
        row.alignment = .centerY
        return row
    }

    @objc func favoritesChanged(_ sender: NSSwitch) {
        manager.showFavoritesSection = (sender.state == .on)
        NotificationCenter.default.post(name: .sidebarVisibilityDidChange, object: nil)
    }

    @objc func recentChanged(_ sender: NSSwitch) {
        manager.showRecentSection = (sender.state == .on)
        NotificationCenter.default.post(name: .sidebarVisibilityDidChange, object: nil)
    }

    @objc func applicationsChanged(_ sender: NSSwitch) {
        manager.showApplicationsSection = (sender.state == .on)
        NotificationCenter.default.post(name: .sidebarVisibilityDidChange, object: nil)
    }

    @objc func documentsChanged(_ sender: NSSwitch) {
        manager.showDocumentsSection = (sender.state == .on)
        NotificationCenter.default.post(name: .sidebarVisibilityDidChange, object: nil)
    }

    @objc func iconSizeChanged(_ sender: NSPopUpButton) {
        manager.sidebarIconSize = SettingsManager.SidebarIconSize(rawValue: sender.indexOfSelectedItem) ?? .medium
    }
}

class ColumnsSettingsView: NSView {

    private let manager = SettingsManager.shared

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private var columns: [(id: String, name: String, visible: Bool)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        columns = [
            ("name", "Name", manager.columnNameVisible),
            ("dateModified", "Date Modified", manager.columnDateModifiedVisible),
            ("size", "Size", manager.columnSizeVisible),
            ("kind", "Kind", manager.columnKindVisible),
            ("dateCreated", "Date Created", manager.columnDateCreatedVisible),
            ("path", "Path", manager.columnPathVisible)
        ]
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        addSubview(scrollView)

        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameColumn.title = "Column"
        nameColumn.width = 200
        tableView.addTableColumn(nameColumn)

        let visibleColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("visible"))
        visibleColumn.title = "Visible"
        visibleColumn.width = 60
        tableView.addTableColumn(visibleColumn)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 28

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -50)
        ])

        let resetButton = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetColumns))
        resetButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resetButton)

        NSLayoutConstraint.activate([
            resetButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            resetButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
    }

    @objc func resetColumns() {
        columns = [
            ("name", "Name", true),
            ("dateModified", "Date Modified", true),
            ("size", "Size", true),
            ("kind", "Kind", true),
            ("dateCreated", "Date Created", false),
            ("path", "Path", false)
        ]
        saveColumns()
        tableView.reloadData()
    }

    private func saveColumns() {
        for column in columns {
            switch column.id {
            case "name": manager.columnNameVisible = column.visible
            case "dateModified": manager.columnDateModifiedVisible = column.visible
            case "size": manager.columnSizeVisible = column.visible
            case "kind": manager.columnKindVisible = column.visible
            case "dateCreated": manager.columnDateCreatedVisible = column.visible
            case "path": manager.columnPathVisible = column.visible
            default: break
            }
        }
    }
}

extension ColumnsSettingsView: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        columns.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let column = columns[row]

        switch tableColumn?.identifier.rawValue {
        case "name":
            let text = NSTextField(labelWithString: column.name)
            text.font = DesignSystem.Typography.bodyMedium
            return text

        case "visible":
            let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(checkboxChanged(_:)))
            checkbox.state = column.visible ? .on : .off
            checkbox.tag = row
            return checkbox

        default:
            return nil
        }
    }

    @objc func checkboxChanged(_ sender: NSButton) {
        let row = sender.tag
        columns[row].visible = (sender.state == .on)
        saveColumns()
    }
}

class SortSettingsView: NSView {

    private let manager = SettingsManager.shared

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20)
        ])

        let defaultSortLabel = NSTextField(labelWithString: "Default Sort By:")
        let sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        sortPopup.addItems(withTitles: ["Name", "Date Modified", "Size", "Kind"])
        sortPopup.selectItem(at: sortOptionToIndex(manager.defaultSortOption))
        sortPopup.target = self
        sortPopup.action = #selector(sortOptionChanged(_:))
        stack.addArrangedSubview(createRow(label: defaultSortLabel, control: sortPopup))

        let ascendingLabel = NSTextField(labelWithString: "Sort Direction:")
        let directionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        directionPopup.addItems(withTitles: ["Ascending", "Descending"])
        directionPopup.selectItem(at: manager.sortAscending ? 0 : 1)
        directionPopup.target = self
        directionPopup.action = #selector(sortDirectionChanged(_:))
        stack.addArrangedSubview(createRow(label: ascendingLabel, control: directionPopup))

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(separator)

        let foldersFirstLabel = NSTextField(labelWithString: "Show Folders First:")
        let foldersFirstSwitch = NSSwitch()
        foldersFirstSwitch.state = manager.showFoldersFirst ? .on : .off
        foldersFirstSwitch.target = self
        foldersFirstSwitch.action = #selector(foldersFirstChanged(_:))
        stack.addArrangedSubview(createRow(label: foldersFirstLabel, control: foldersFirstSwitch))

        let caseSensitiveLabel = NSTextField(labelWithString: "Case Sensitive Sorting:")
        let caseSensitiveSwitch = NSSwitch()
        caseSensitiveSwitch.state = manager.caseSensitiveSort ? .on : .off
        caseSensitiveSwitch.target = self
        caseSensitiveSwitch.action = #selector(caseSensitiveChanged(_:))
        stack.addArrangedSubview(createRow(label: caseSensitiveLabel, control: caseSensitiveSwitch))
    }

    private func createRow(label: NSTextField, control: NSView) -> NSStackView {
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.spacing = 12
        row.alignment = .centerY
        return row
    }

    @objc func sortOptionChanged(_ sender: NSPopUpButton) {
        manager.defaultSortOption = indexToSortOption(sender.indexOfSelectedItem)
    }

    private func sortOptionToIndex(_ option: SortOption) -> Int {
        switch option {
        case .name: return 0
        case .date: return 1
        case .size: return 2
        case .type: return 3
        }
    }

    private func indexToSortOption(_ index: Int) -> SortOption {
        switch index {
        case 0: return .name
        case 1: return .date
        case 2: return .size
        case 3: return .type
        default: return .name
        }
    }

    @objc func sortDirectionChanged(_ sender: NSPopUpButton) {
        manager.sortAscending = (sender.indexOfSelectedItem == 0)
    }

    @objc func foldersFirstChanged(_ sender: NSSwitch) {
        manager.showFoldersFirst = (sender.state == .on)
    }

    @objc func caseSensitiveChanged(_ sender: NSSwitch) {
        manager.caseSensitiveSort = (sender.state == .on)
    }
}
