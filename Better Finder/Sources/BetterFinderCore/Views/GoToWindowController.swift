import AppKit

final class GoToWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    
    struct Suggestion {
        let title: String
        let url: URL
    }
    
    private let visualView = NSVisualEffectView()
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    
    private var suggestions: [Suggestion] = []
    private var recents: [URL] = []
    private var currentDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    private var onSelect: ((URL) -> Void)?
    
    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 300),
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
        
        super.init(window: panel)
        setupUI()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        
        visualView.material = .hudWindow
        visualView.state = .active
        visualView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(visualView)
        
        searchField.placeholderString = "Go to folder"
        searchField.focusRingType = .none
        searchField.font = DesignSystem.Typography.bodyMedium
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(searchField)
        
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GoTo"))
        column.width = 480
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.selectionHighlightStyle = .regular
        tableView.focusRingType = .none
        tableView.delegate = self
        tableView.dataSource = self
        tableView.doubleAction = #selector(openSelected)
        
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
    }
    
    func show(relativeTo window: NSWindow?, currentDirectory: URL, recents: [URL], onSelect: @escaping (URL) -> Void) {
        self.currentDirectory = currentDirectory
        self.recents = recents
        self.onSelect = onSelect
        searchField.stringValue = ""
        reloadSuggestions(query: "")
        
        guard let panel = self.window else { return }
        if let window {
            let size = panel.frame.size
            let origin = NSPoint(
                x: window.frame.midX - size.width / 2,
                y: window.frame.midY - size.height / 2 + 80
            )
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(searchField)
    }
    
    // MARK: - Suggestions
    
    func controlTextDidChange(_ obj: Notification) {
        reloadSuggestions(query: searchField.stringValue)
    }
    
    private func reloadSuggestions(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            suggestions = recents.map { Suggestion(title: $0.lastPathComponent.isEmpty ? $0.path : $0.lastPathComponent, url: $0) }
            tableView.reloadData()
            if !suggestions.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return
        }
        
        if trimmed.hasPrefix("/") {
            let url = URL(fileURLWithPath: trimmed)
            let parent = url.deletingLastPathComponent()
            let prefix = url.lastPathComponent.lowercased()
            let items: [URL]
            do {
                items = try FileManager.default.contentsOfDirectory(
                    at: parent,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
            } catch {
                AppLogger.shared.warning(
                    "Go To suggestions failed for absolute path parent",
                    category: .ui,
                    metadata: [
                        "path": parent.path,
                        "error": error.localizedDescription
                    ]
                )
                items = []
            }
            suggestions = items
                .filter { $0.lastPathComponent.lowercased().hasPrefix(prefix) }
                .map { Suggestion(title: $0.lastPathComponent, url: $0) }
        } else {
            let items: [URL]
            do {
                items = try FileManager.default.contentsOfDirectory(
                    at: currentDirectory,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
            } catch {
                AppLogger.shared.warning(
                    "Go To suggestions failed for current directory",
                    category: .ui,
                    metadata: [
                        "path": currentDirectory.path,
                        "error": error.localizedDescription
                    ]
                )
                items = []
            }
            suggestions = items
                .filter { $0.lastPathComponent.localizedCaseInsensitiveContains(trimmed) }
                .map { Suggestion(title: $0.lastPathComponent, url: $0) }
        }
        
        tableView.reloadData()
        if !suggestions.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }
    
    // MARK: - TableView
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        suggestions.count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("GoToCell")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = identifier
            
            let title = NSTextField(labelWithString: "")
            title.translatesAutoresizingMaskIntoConstraints = false
            title.font = DesignSystem.Typography.bodyMedium
            title.textColor = DesignSystem.Colors.textPrimary
            cell?.addSubview(title)
            cell?.textField = title
            
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 12),
                title.centerYAnchor.constraint(equalTo: cell!.centerYAnchor)
            ])
        }
        
        cell?.textField?.stringValue = suggestions[row].title
        return cell
    }
    
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            openSelected(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            tableView.window?.makeFirstResponder(tableView)
            if !suggestions.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return true
        }
        return false
    }
    
    @objc private func openSelected(_ sender: Any?) {
        let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
        if suggestions.indices.contains(row) {
            close()
            onSelect?(suggestions[row].url)
            return
        }
        
        let typed = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        let url = typed.hasPrefix("/") ? URL(fileURLWithPath: typed) : currentDirectory.appendingPathComponent(typed)
        close()
        onSelect?(url)
    }
}
