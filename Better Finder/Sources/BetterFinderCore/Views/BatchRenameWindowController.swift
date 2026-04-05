import AppKit

final class BatchRenameWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    
    struct RenameItem {
        let url: URL
        let original: String
        let proposed: String
    }
    
    private let visualView = NSVisualEffectView()
    private let findField = NSTextField()
    private let replaceField = NSTextField()
    private let prefixField = NSTextField()
    private let suffixField = NSTextField()
    private let startField = NSTextField()
    
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let applyButton = NSButton(title: "Apply", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    
    private var items: [URL] = []
    private var preview: [RenameItem] = []
    
    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        panel.isMovableByWindowBackground = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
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
        
        let grid = NSGridView(views: [
            [label("Find"), findField],
            [label("Replace"), replaceField],
            [label("Prefix"), prefixField],
            [label("Suffix"), suffixField],
            [label("Start #"), startField]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(grid)
        
        startField.stringValue = "1"
        
        for field in [findField, replaceField, prefixField, suffixField, startField] {
            field.target = self
            field.action = #selector(fieldsChanged)
        }
        
        let oldCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Old"))
        oldCol.title = "Current"
        oldCol.width = 300
        let newCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("New"))
        newCol.title = "New"
        newCol.width = 300
        tableView.addTableColumn(oldCol)
        tableView.addTableColumn(newCol)
        tableView.headerView = nil
        tableView.rowHeight = 24
        tableView.dataSource = self
        tableView.delegate = self
        tableView.selectionHighlightStyle = .none
        
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(scrollView)
        
        applyButton.target = self
        applyButton.action = #selector(applyRename)
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        
        applyButton.bezelStyle = .rounded
        cancelButton.bezelStyle = .rounded
        
        let buttonStack = NSStackView(views: [cancelButton, applyButton])
        buttonStack.spacing = 8
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        visualView.addSubview(buttonStack)
        
        NSLayoutConstraint.activate([
            visualView.topAnchor.constraint(equalTo: contentView.topAnchor),
            visualView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            visualView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            visualView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            
            grid.topAnchor.constraint(equalTo: visualView.topAnchor, constant: 16),
            grid.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -16),
            
            scrollView.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: visualView.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: buttonStack.topAnchor, constant: -12),
            
            buttonStack.trailingAnchor.constraint(equalTo: visualView.trailingAnchor, constant: -16),
            buttonStack.bottomAnchor.constraint(equalTo: visualView.bottomAnchor, constant: -12)
        ])
    }
    
    func show(relativeTo window: NSWindow?, items: [URL]) {
        self.items = items
        reloadPreview()
        
        guard let panel = self.window else { return }
        if let window {
            let size = panel.frame.size
            let origin = NSPoint(x: window.frame.midX - size.width / 2, y: window.frame.midY - size.height / 2 + 60)
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(findField)
    }
    
    @objc private func fieldsChanged() {
        reloadPreview()
    }
    
    private func reloadPreview() {
        let find = findField.stringValue
        let replace = replaceField.stringValue
        let prefix = prefixField.stringValue
        let suffix = suffixField.stringValue
        let start = Int(startField.stringValue) ?? 1
        
        preview = items.enumerated().map { idx, url in
            let name = url.lastPathComponent
            let base = (find.isEmpty ? name : name.replacingOccurrences(of: find, with: replace))
            let numbered = "\(prefix)\(base)\(suffix)"
            let numberedWithIndex = items.count > 1 ? numberedWithSequence(numbered, index: start + idx) : numbered
            return RenameItem(url: url, original: name, proposed: numberedWithIndex)
        }
        
        let proposedNames = Set(preview.map { $0.proposed })
        applyButton.isEnabled = proposedNames.count == preview.count
        tableView.reloadData()
    }
    
    private func numberedWithSequence(_ name: String, index: Int) -> String {
        if name.contains("{n}") {
            return name.replacingOccurrences(of: "{n}", with: "\(index)")
        }
        return name
    }
    
    @objc private func applyRename() {
        let fm = FileManager.default
        for item in preview {
            let dest = item.url.deletingLastPathComponent().appendingPathComponent(item.proposed)
            do {
                if item.url != dest {
                    try fm.moveItem(at: item.url, to: dest)
                }
            } catch {
                showError(error)
                return
            }
        }
        close()
    }
    
    @objc private func cancel() {
        close()
    }
    
    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Rename Error"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }
    
    private func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = DesignSystem.Typography.bodySmall
        label.textColor = DesignSystem.Colors.textSecondary
        return label
    }
    
    // MARK: - TableView
    
    func numberOfRows(in tableView: NSTableView) -> Int {
        preview.count
    }
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("PreviewCell")
        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = identifier
            let text = NSTextField(labelWithString: "")
            text.translatesAutoresizingMaskIntoConstraints = false
            text.font = DesignSystem.Typography.bodySmall
            text.textColor = DesignSystem.Colors.textPrimary
            cell?.addSubview(text)
            cell?.textField = text
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 8),
                text.centerYAnchor.constraint(equalTo: cell!.centerYAnchor)
            ])
        }
        let item = preview[row]
        if tableColumn?.identifier.rawValue == "Old" {
            cell?.textField?.stringValue = item.original
        } else {
            cell?.textField?.stringValue = item.proposed
        }
        return cell
    }
}
