import AppKit
import Combine

class SettingsWindowController: NSWindowController {
    
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 550, height: 450),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.center()
        self.init(window: window)
        self.contentViewController = SettingsTabViewController()
    }
}

// MARK: - Tab View Controller

class SettingsTabViewController: NSViewController {
    
    private let tabView = NSTabView()
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 550, height: 450))
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        tabView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabView)
        
        NSLayoutConstraint.activate([
            tabView.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            tabView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            tabView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        
        // General tab
        let generalTab = NSTabViewItem(identifier: "general")
        generalTab.label = "General"
        generalTab.view = GeneralSettingsView()
        tabView.addTabViewItem(generalTab)
        
        // Hotkeys tab
        let hotkeysTab = NSTabViewItem(identifier: "hotkeys")
        hotkeysTab.label = "Hotkeys"
        hotkeysTab.view = HotkeysSettingsView()
        tabView.addTabViewItem(hotkeysTab)

        // Sidebar tab
        let sidebarTab = NSTabViewItem(identifier: "sidebar")
        sidebarTab.label = "Sidebar"
        sidebarTab.view = SidebarSettingsView()
        tabView.addTabViewItem(sidebarTab)

        // Columns tab
        let columnsTab = NSTabViewItem(identifier: "columns")
        columnsTab.label = "Columns"
        columnsTab.view = ColumnsSettingsView()
        tabView.addTabViewItem(columnsTab)

        // Sort tab
        let sortTab = NSTabViewItem(identifier: "sort")
        sortTab.label = "Sort"
        sortTab.view = SortSettingsView()
        tabView.addTabViewItem(sortTab)
    }
}

// MARK: - General Settings

class GeneralSettingsView: NSView {
    
    private let manager = SettingsManager.shared
    
    private let scrollView = NSScrollView()
    private let contentView = NSView()
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        addSubview(scrollView)
        
        contentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = contentView
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            contentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor)
        ])
        
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.lg
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: DesignSystem.Spacing.lg),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: DesignSystem.Spacing.xl),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -DesignSystem.Spacing.xl),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -DesignSystem.Spacing.lg)
        ])
        
        // Group 1: Appearance (Miller's Chunking - 2 items)
        stack.addArrangedSubview(createGroupHeader("Appearance"))
        stack.addArrangedSubview(createAppearanceGroup())
        
        // Group 2: File Behavior (Proximity Grouping - 3 related items)
        stack.addArrangedSubview(createSeparator())
        stack.addArrangedSubview(createGroupHeader("File Behavior"))
        stack.addArrangedSubview(createFileBehaviorGroup())
        
        // Group 3: Performance (Proximity Grouping - 2 related items)
        stack.addArrangedSubview(createSeparator())
        stack.addArrangedSubview(createGroupHeader("Performance"))
        stack.addArrangedSubview(createPerformanceGroup())
        
        // Group 4: Info (separated for visual hierarchy)
        stack.addArrangedSubview(createSeparator())
        stack.addArrangedSubview(createInfoGroup())
    }
    
    private func createGroupHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = DesignSystem.Typography.headingSmall
        label.textColor = DesignSystem.Colors.textPrimary
        return label
    }
    
    private func createSeparator() -> NSBox {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        return separator
    }
    
    private func createAppearanceGroup() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.md
        stack.translatesAutoresizingMaskIntoConstraints = false
        
        let themeLabel = NSTextField(labelWithString: "Theme:")
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        themePopup.addItems(withTitles: SettingsManager.AppTheme.allCases.map { $0.rawValue })
        if let index = SettingsManager.AppTheme.allCases.firstIndex(of: manager.appTheme) {
            themePopup.selectItem(at: index)
        }
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))
        stack.addArrangedSubview(createRow(label: themeLabel, control: themePopup, minWidth: 200))
        
        let iconSizeLabel = NSTextField(labelWithString: "Grid Icon Size:")
        let iconSizeSlider = NSSlider(value: Double(manager.gridIconSize), minValue: 64, maxValue: 256, target: self, action: #selector(iconSizeChanged(_:)))
        iconSizeSlider.isContinuous = true
        let sliderRow = createRow(label: iconSizeLabel, control: iconSizeSlider, minWidth: 200)
        stack.addArrangedSubview(sliderRow)
        
        return stack
    }
    
    private func createFileBehaviorGroup() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.md
        stack.translatesAutoresizingMaskIntoConstraints = false
        
        let hiddenLabel = NSTextField(labelWithString: "Show Hidden Files:")
        let hiddenSwitch = NSSwitch()
        hiddenSwitch.state = manager.showHiddenFiles ? .on : .off
        hiddenSwitch.target = self
        hiddenSwitch.action = #selector(hiddenChanged(_:))
        stack.addArrangedSubview(createRow(label: hiddenLabel, control: hiddenSwitch, minWidth: 200))
        
        let singleClickLabel = NSTextField(labelWithString: "Open on Single Click:")
        let singleClickSwitch = NSSwitch()
        singleClickSwitch.state = manager.openOnSingleClick ? .on : .off
        singleClickSwitch.target = self
        singleClickSwitch.action = #selector(singleClickChanged(_:))
        stack.addArrangedSubview(createRow(label: singleClickLabel, control: singleClickSwitch, minWidth: 200))
        
        let sizesLabel = NSTextField(labelWithString: "Calculate Folder Sizes:")
        let sizesSwitch = NSSwitch()
        sizesSwitch.state = manager.calculateFolderSizes ? .on : .off
        sizesSwitch.target = self
        sizesSwitch.action = #selector(sizesChanged(_:))
        stack.addArrangedSubview(createRow(label: sizesLabel, control: sizesSwitch, minWidth: 200))
        
        return stack
    }
    
    private func createPerformanceGroup() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.md
        stack.translatesAutoresizingMaskIntoConstraints = false
        
        let metalLabel = NSTextField(labelWithString: "Use Metal List:")
        let metalSwitch = NSSwitch()
        metalSwitch.state = manager.useMetalList ? .on : .off
        metalSwitch.target = self
        metalSwitch.action = #selector(metalListChanged(_:))
        stack.addArrangedSubview(createRow(label: metalLabel, control: metalSwitch, minWidth: 200))
        
        let animationsLabel = NSTextField(labelWithString: "Enable Animations:")
        let animationsSwitch = NSSwitch()
        animationsSwitch.state = manager.animationsEnabled ? .on : .off
        animationsSwitch.target = self
        animationsSwitch.action = #selector(animationsChanged(_:))
        stack.addArrangedSubview(createRow(label: animationsLabel, control: animationsSwitch, minWidth: 200))
        
        return stack
    }
    
    private func createInfoGroup() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = DesignSystem.Spacing.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        
        let versionString = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildString = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let versionLabel = NSTextField(labelWithString: "Version:")
        versionLabel.font = DesignSystem.Typography.bodyMedium
        versionLabel.textColor = DesignSystem.Colors.textSecondary
        
        let versionValue = NSTextField(labelWithString: "v\(versionString) (\(buildString))")
        versionValue.font = DesignSystem.Typography.bodyMedium
        versionValue.textColor = DesignSystem.Colors.textTertiary
        
        stack.addArrangedSubview(versionLabel)
        stack.addArrangedSubview(versionValue)
        
        return stack
    }
    
    private func createRow(label: NSTextField, control: NSView, minWidth: CGFloat) -> NSStackView {
        label.font = DesignSystem.Typography.bodyMedium
        label.textColor = DesignSystem.Colors.textSecondary
        label.alignment = .right
        
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.spacing = DesignSystem.Spacing.md
        row.alignment = .centerY
        
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        
        return row
    }
    
    @objc func animationsChanged(_ sender: NSSwitch) {
        manager.animationsEnabled = (sender.state == .on)
    }
    
    @objc func themeChanged(_ sender: NSPopUpButton) {
        let selectedIndex = sender.indexOfSelectedItem
        let theme = SettingsManager.AppTheme.allCases[selectedIndex]
        manager.appTheme = theme
    }
    
    @objc func iconSizeChanged(_ sender: NSSlider) {
        manager.gridIconSize = CGFloat(sender.doubleValue)
    }
    
    @objc func hiddenChanged(_ sender: NSSwitch) {
        manager.showHiddenFiles = (sender.state == .on)
    }
    
    @objc func sizesChanged(_ sender: NSSwitch) {
        manager.calculateFolderSizes = (sender.state == .on)
    }
    
    @objc func singleClickChanged(_ sender: NSSwitch) {
        manager.openOnSingleClick = (sender.state == .on)
    }
    
    @objc func metalListChanged(_ sender: NSSwitch) {
        manager.useMetalList = (sender.state == .on)
    }
}

// MARK: - Hotkeys Settings

class HotkeysSettingsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    
    private let hotkeyManager = HotkeyManager.shared
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private var actions: [HotkeyManager.Action] = []
    private var recordingRow: Int = -1
    private var eventMonitor: Any?
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        actions = HotkeyManager.Action.allCases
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
        
        // Reset button
        let resetButton = NSButton(title: "Reset All to Defaults", target: self, action: #selector(resetAllHotkeys))
        resetButton.translatesAutoresizingMaskIntoConstraints = false
        resetButton.controlSize = .regular
        addSubview(resetButton)
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: resetButton.topAnchor, constant: -12),
            
            resetButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            resetButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
        
        // Action column
        let actionColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("action"))
        actionColumn.title = "Action"
        actionColumn.width = 200
        tableView.addTableColumn(actionColumn)
        
        // Shortcut column
        let shortcutColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shortcut"))
        shortcutColumn.title = "Shortcut"
        shortcutColumn.width = 120
        tableView.addTableColumn(shortcutColumn)
        
        // Edit column
        let editColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("edit"))
        editColumn.title = ""
        editColumn.width = 80
        tableView.addTableColumn(editColumn)
        
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 32
    }
    
    // MARK: - NSTableViewDataSource
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        actions.count
    }
    
    // MARK: - NSTableViewDelegate
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let action = actions[row]
        
        switch tableColumn?.identifier.rawValue {
        case "action":
            let text = NSTextField(labelWithString: action.rawValue)
            text.font = DesignSystem.Typography.bodyMedium
            return text

        case "shortcut":
            if row == recordingRow {
                let text = NSTextField(labelWithString: "Press keys...")
                text.font = DesignSystem.Typography.bodyMedium
                text.textColor = .systemBlue
                return text
            } else {
                let shortcut = hotkeyManager.shortcut(for: action)
                let text = NSTextField(labelWithString: shortcut?.displayString ?? "—")
                text.font = DesignSystem.Typography.bodyMedium
                text.textColor = .secondaryLabelColor
                return text
            }
            
        case "edit":
            let button = NSButton(title: row == recordingRow ? "Cancel" : "Record", target: self, action: #selector(recordButtonClicked(_:)))
            button.tag = row
            button.bezelStyle = .rounded
            button.controlSize = .regular
            return button
            
        default:
            return nil
        }
    }
    
    @objc func recordButtonClicked(_ sender: NSButton) {
        let row = sender.tag
        
        if recordingRow == row {
            // Cancel recording
            stopRecording()
        } else {
            // Start recording for this row
            startRecording(row: row)
        }
    }
    
    private func startRecording(row: Int) {
        recordingRow = row
        tableView.reloadData()
        
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self = self, self.recordingRow >= 0 else { return event }
            
            let action = self.actions[self.recordingRow]
            var key = ""
            
            // Handle special keys
            switch event.keyCode {
            case 51: key = "Backspace"
            case 36: key = "Return"
            case 48: key = "Tab"
            case 49: key = " "
            case 53: key = "Escape"
            case 123: key = "LeftArrow"
            case 124: key = "RightArrow"
            case 125: key = "DownArrow"
            case 126: key = "UpArrow"
            default:
                if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
                    key = String(chars.first!).lowercased()
                }
            }
            
            guard !key.isEmpty else { return nil }
            
            // Build modifier flags (without function key modifiers)
            var modifiers: NSEvent.ModifierFlags = []
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
            if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
            
            let shortcut = HotkeyManager.Shortcut(key: key, modifiers: modifiers)
            self.hotkeyManager.setShortcut(shortcut, for: action)
            
            self.stopRecording()
            return nil
        }
    }
    
    private func stopRecording() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        recordingRow = -1
        tableView.reloadData()
    }
    
    @objc func resetAllHotkeys() {
        hotkeyManager.resetAllToDefaults()
        tableView.reloadData()
    }

    deinit {
        stopRecording()
    }
}
