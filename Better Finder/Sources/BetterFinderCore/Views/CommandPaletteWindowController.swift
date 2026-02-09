import AppKit

final class CommandPaletteWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    
    struct Command {
        let title: String
        let shortcut: String?
        let action: () -> Void
    }
    
    private let visualView = NSVisualEffectView()
    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    
    private var commands: [Command]
    private var filtered: [Command]
    private var searchProvider: ((String, @escaping ([Command]) -> Void) -> Void)?
    private var searchToken = UUID()
    
    init(commands: [Command], searchProvider: ((String, @escaping ([Command]) -> Void) -> Void)? = nil) {
        self.commands = commands
        self.filtered = commands
        self.searchProvider = searchProvider
        
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        panel.isMovableByWindowBackground = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        
        super.init(window: panel)
        setupUI()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        visualView.material = .hudWindow
        visualView.state = .active
        visualView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(visualView)
        
        searchField.placeholderString = "Search commands or files"
        searchField.font = DesignSystem.Typography.bodyMedium.nsFont
        searchField.focusRingType = .none
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(searchField)
        
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Command"))
        column.width = 480
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.delegate = self
        tableView.dataSource = self
        tableView.selectionHighlightStyle = .regular
        tableView.focusRingType = .none
        tableView.target = self
        tableView.doubleAction = #selector(runSelected)
        
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            visualView.topAnchor.constraint(equalTo: contentView.topAnchor),
            visualView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            visualView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            visualView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            
            searchField.topAnchor.constraint(equalTo: visualView.topAnchor, constant: 16),
            searchField.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -16),
            searchField.heightAnchor.constraint(equalToConstant: 28),
            
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: visualView.bottomAnchor, constant: -8)
        ])
        
        tableView.reloadData()
        if !filtered.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }
    
    func show(relativeTo window: NSWindow?) {
        guard let paletteWindow = self.window else { return }
        searchField.stringValue = ""
        applyFilter(query: "")
        if let window {
            let size = paletteWindow.frame.size
            let origin = NSPoint(
                x: window.frame.midX - size.width / 2,
                y: window.frame.midY - size.height / 2 + 80
            )
            paletteWindow.setFrameOrigin(origin)
        } else {
            paletteWindow.center()
        }
        paletteWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        paletteWindow.makeFirstResponder(searchField)
    }

    func updateCommands(_ commands: [Command], searchProvider: ((String, @escaping ([Command]) -> Void) -> Void)? = nil) {
        self.commands = commands
        if let searchProvider {
            self.searchProvider = searchProvider
        }
        applyFilter(query: searchField.stringValue)
    }
    
    // MARK: - Filtering
    
    func controlTextDidChange(_ obj: Notification) {
        applyFilter(query: searchField.stringValue)
    }
    
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            runSelected(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            tableView.window?.makeFirstResponder(tableView)
            if filtered.indices.contains(0) {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return true
        }
        return false
    }
    
    // MARK: - TableView
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        filtered.count
    }
    
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        return PaletteRowView()
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("CommandCell")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = identifier
            
            let title = NSTextField(labelWithString: "")
            title.translatesAutoresizingMaskIntoConstraints = false
            title.font = DesignSystem.Typography.bodyMedium.nsFont
            title.textColor = DesignSystem.Colors.textPrimary.nsColor
            
            let shortcut = NSTextField(labelWithString: "")
            shortcut.translatesAutoresizingMaskIntoConstraints = false
            shortcut.font = DesignSystem.Typography.bodySmall.nsFont
            shortcut.textColor = DesignSystem.Colors.textTertiary.nsColor
            shortcut.alignment = .right
            
            cell?.addSubview(title)
            cell?.addSubview(shortcut)
            cell?.textField = title
            
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 12),
                title.centerYAnchor.constraint(equalTo: cell!.centerYAnchor),
                
                shortcut.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -12),
                shortcut.centerYAnchor.constraint(equalTo: cell!.centerYAnchor)
            ])
            
            shortcut.setContentHuggingPriority(.required, for: .horizontal)
            shortcut.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        
        let command = filtered[row]
        cell?.textField?.stringValue = command.title
        if let shortcutField = cell?.subviews.compactMap({ $0 as? NSTextField }).last {
            shortcutField.stringValue = command.shortcut ?? ""
        }
        return cell
    }
    
    @objc private func runSelected(_ sender: Any?) {
        let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
        guard filtered.indices.contains(row) else { return }
        let command = filtered[row]
        close()
        command.action()
    }

    private func applyFilter(query rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            filtered = commands
            tableView.reloadData()
            if !filtered.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        if query.hasPrefix(">") {
            let trimmed = String(query.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                filtered = commands
            } else {
                filtered = commands.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            }
            tableView.reloadData()
            if !filtered.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        guard let searchProvider = searchProvider else {
            filtered = commands.filter { $0.title.localizedCaseInsensitiveContains(query) }
            tableView.reloadData()
            if !filtered.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        let token = UUID()
        searchToken = token
        filtered = []
        tableView.reloadData()
        
        searchProvider(query) { [weak self] results in
            guard let self, self.searchToken == token else { return }
            self.filtered = results.isEmpty
                ? self.commands.filter { $0.title.localizedCaseInsensitiveContains(query) }
                : results
            self.tableView.reloadData()
            if !self.filtered.isEmpty {
                self.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
        }
    }
}

final class PaletteRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        DesignSystem.Colors.selection.nsColor.setFill()
        let rect = bounds.insetBy(dx: 6, dy: 2)
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
    }
    
    override func drawBackground(in dirtyRect: NSRect) {
        DesignSystem.Colors.surfaceBase.nsColor.setFill()
        dirtyRect.fill()
    }
}
