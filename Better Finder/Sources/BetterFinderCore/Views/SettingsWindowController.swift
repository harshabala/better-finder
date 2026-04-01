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
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupUI() {
        let grid = NSGridView(views: [])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        addSubview(grid)
        
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: centerXAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 20)
        ])
        
        // --- Appearance ---
        let themeLabel = NSTextField(labelWithString: "Appearance:")
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        themePopup.addItems(withTitles: SettingsManager.AppTheme.allCases.map { $0.rawValue })
        if let index = SettingsManager.AppTheme.allCases.firstIndex(of: manager.appTheme) {
            themePopup.selectItem(at: index)
        }
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))
        grid.addRow(with: [themeLabel, themePopup])
        
        // --- Grid Icon Size ---
        let iconSizeLabel = NSTextField(labelWithString: "Grid Icon Size:")
        let iconSizeSlider = NSSlider(value: Double(manager.gridIconSize), minValue: 64, maxValue: 256, target: self, action: #selector(iconSizeChanged(_:)))
        iconSizeSlider.isContinuous = true
        grid.addRow(with: [iconSizeLabel, iconSizeSlider])
        
        // --- Separator ---
        grid.addRow(with: [NSGridCell.emptyContentView])
        
        // --- Hidden Files ---
        let hiddenLabel = NSTextField(labelWithString: "Show Hidden Files (also searched):")
        let hiddenSwitch = NSSwitch()
        hiddenSwitch.state = manager.showHiddenFiles ? .on : .off
        hiddenSwitch.target = self
        hiddenSwitch.action = #selector(hiddenChanged(_:))
        grid.addRow(with: [hiddenLabel, hiddenSwitch])
        
        // --- Folder Sizes ---
        let sizesLabel = NSTextField(labelWithString: "Calculate Folder Sizes:")
        let sizesSwitch = NSSwitch()
        sizesSwitch.state = manager.calculateFolderSizes ? .on : .off
        sizesSwitch.target = self
        sizesSwitch.action = #selector(sizesChanged(_:))
        grid.addRow(with: [sizesLabel, sizesSwitch])
        
        // --- Single Click Open ---
        let singleClickLabel = NSTextField(labelWithString: "Open on Single Click:")
        let singleClickSwitch = NSSwitch()
        singleClickSwitch.state = manager.openOnSingleClick ? .on : .off
        singleClickSwitch.target = self
        singleClickSwitch.action = #selector(singleClickChanged(_:))
        grid.addRow(with: [singleClickLabel, singleClickSwitch])
        
        // --- Animations ---
        let animationsLabel = NSTextField(labelWithString: "Enable Animations:")
        let animationsSwitch = NSSwitch()
        animationsSwitch.state = manager.animationsEnabled ? .on : .off
        animationsSwitch.target = self
        animationsSwitch.action = #selector(animationsChanged(_:))
        grid.addRow(with: [animationsLabel, animationsSwitch])

        // --- Metal List ---
        let metalLabel = NSTextField(labelWithString: "Use Metal List:")
        let metalSwitch = NSSwitch()
        metalSwitch.state = manager.useMetalList ? .on : .off
        metalSwitch.target = self
        metalSwitch.action = #selector(metalListChanged(_:))
        grid.addRow(with: [metalLabel, metalSwitch])
        
        // --- Separator ---
        grid.addRow(with: [NSGridCell.emptyContentView])
        
        // --- Version ---
        let versionLabel = NSTextField(labelWithString: "Version:")
        let versionString = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildString = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let versionValue = NSTextField(labelWithString: "v\(versionString) (\(buildString))")
        versionValue.textColor = .secondaryLabelColor
        grid.addRow(with: [versionLabel, versionValue])
        
        // Align labels right
        grid.column(at: 0).xPlacement = .trailing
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
        tableView.rowHeight = 28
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
            text.font = .systemFont(ofSize: 13)
            return text
            
        case "shortcut":
            if row == recordingRow {
                let text = NSTextField(labelWithString: "Press keys...")
                text.font = .systemFont(ofSize: 13, weight: .medium)
                text.textColor = .systemBlue
                return text
            } else {
                let shortcut = hotkeyManager.shortcut(for: action)
                let text = NSTextField(labelWithString: shortcut?.displayString ?? "—")
                text.font = .systemFont(ofSize: 13)
                text.textColor = .secondaryLabelColor
                return text
            }
            
        case "edit":
            let button = NSButton(title: row == recordingRow ? "Cancel" : "Record", target: self, action: #selector(recordButtonClicked(_:)))
            button.tag = row
            button.bezelStyle = .rounded
            button.controlSize = .small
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
}
