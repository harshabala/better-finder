import AppKit

/// Column view (browser-style) file list similar to Finder's column view
final class ColumnViewFileListView: NSView, FileListViewProtocol {
    weak var fileListDelegate: ModernFileListDelegate?
    
    private let scrollView = NSScrollView()
    private let browser = NSBrowser()
    private var rootDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    private var columnData: [[FileMetadata]] = []
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.cgColor
        
        browser.translatesAutoresizingMaskIntoConstraints = false
        browser.delegate = self
        browser.reusesColumns = true
        browser.hasHorizontalScroller = true
        browser.columnResizingType = .autoColumnResizing
        browser.minColumnWidth = 200
        browser.maxVisibleColumns = 6
        browser.target = self
        browser.action = #selector(browserClicked(_:))
        browser.doubleAction = #selector(browserDoubleClicked(_:))
        addSubview(browser)
        
        NSLayoutConstraint.activate([
            browser.leadingAnchor.constraint(equalTo: leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: trailingAnchor),
            browser.topAnchor.constraint(equalTo: topAnchor),
            browser.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
    
    // MARK: - FileListViewProtocol
    func setFiles(_ files: [FileMetadata]) {
        columnData = [files]
        browser.reloadColumn(0)
    }
    
    func appendFiles(_ newFiles: [FileMetadata]) {
        if columnData.isEmpty {
            columnData = [newFiles]
        } else {
            columnData[0].append(contentsOf: newFiles)
        }
        browser.reloadColumn(0)
    }
    
    func resetFiles() {
        columnData.removeAll()
        browser.loadColumnZero()
    }
    
    func setFlattened(_ enabled: Bool, baseDirectory: URL) {
        self.rootDirectory = baseDirectory
    }
    
    func setDisplayMode(_ mode: FileListDisplayMode) {
        // Column view only supports list style
    }
    
    func selectedFile() -> FileMetadata? {
        guard let indexPath = browser.selectionIndexPath else { return nil }
        let col = indexPath.section
        let row = indexPath.item
        guard col >= 0 && col < columnData.count,
              row >= 0 && row < columnData[col].count else { return nil }
        return columnData[col][row]
    }
    
    func selectedFiles() -> [FileMetadata] {
        if let file = selectedFile() {
            return [file]
        }
        return []
    }

    func selectAll() {
        guard !columnData.isEmpty else { return }
        let column = max(browser.selectedColumn, 0)
        guard column < columnData.count else { return }
        let rowCount = columnData[column].count
        guard rowCount > 0 else { return }
        browser.selectRowIndexes(IndexSet(integersIn: 0..<rowCount), inColumn: column)
        fileListDelegate?.fileListDidChangeSelection(self)
    }

    var selectedRow: Int {
        guard let indexPath = browser.selectionIndexPath else { return -1 }
        return indexPath.item
    }

    func cellView(atRow row: Int) -> NSTableCellView? {
        nil
    }

    func setSectionData(_ data: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)]) {
    }

    var sectionData: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)] {
        return []
    }
    
    // MARK: - Actions
    @objc private func browserClicked(_ sender: NSBrowser) {
        guard let indexPath = browser.selectionIndexPath else { return }
        let col = indexPath.section
        let row = indexPath.item
        
        guard col >= 0 && col < columnData.count,
              row >= 0 && row < columnData[col].count else { return }
        
        let file = columnData[col][row]
        
        // If directory, load next column
        if file.isDirectory {
            loadColumn(col + 1, for: file.url)
        } else {
            // Clear columns after current
            while columnData.count > col + 1 {
                columnData.removeLast()
            }
        }
        
        fileListDelegate?.fileListDidChangeSelection(self)
    }
    
    @objc private func browserDoubleClicked(_ sender: NSBrowser) {
        guard let file = selectedFile() else { return }
        fileListDelegate?.fileList(self, didDoubleClickFile: file)
    }
    
    private func loadColumn(_ column: Int, for directory: URL) {
        Task {
            var files: [FileMetadata] = []
            let showHidden = SettingsManager.shared.showHiddenFiles
            let stream = await AsyncFileManager.shared.contentsOfDirectory(
                at: directory,
                sort: .name,
                showHidden: showHidden
            )
            for try await batch in stream {
                files.append(contentsOf: batch)
            }
            
            await MainActor.run {
                // Trim extra columns
                while columnData.count > column {
                    columnData.removeLast()
                }
                columnData.append(files)
                browser.reloadColumn(column)
            }
        }
    }
    
    func goBack() {
        fileListDelegate?.fileListDidRequestGoBack(self)
    }
    
    func goForward() {
        fileListDelegate?.fileListDidRequestGoForward(self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return fileListDelegate?.fileList(self, menuFor: selectedFiles())
    }
}

// MARK: - NSBrowserDelegate
extension ColumnViewFileListView: NSBrowserDelegate {
    func browser(_ browser: NSBrowser, numberOfRowsInColumn column: Int) -> Int {
        guard column >= 0 && column < columnData.count else { return 0 }
        return columnData[column].count
    }
    
    func browser(_ browser: NSBrowser, objectValueForItem item: Any?) -> Any? {
        return item
    }
    
    func browser(_ browser: NSBrowser, child: Int, ofItem item: Any?) -> Any {
        // This is for item-based NSBrowser, but we use index-based for now.
        // To support preview pane properly, we should ideally use item-based.
        // However, we can adapt.
        return ""
    }
    
    func browser(_ sender: NSBrowser, willDisplayCell cell: Any, atRow row: Int, column: Int) {
        guard let browserCell = cell as? NSBrowserCell,
              column >= 0 && column < columnData.count,
              row >= 0 && row < columnData[column].count else { return }
        
        let file = columnData[column][row]
        browserCell.stringValue = file.name
        browserCell.isLeaf = !file.isDirectory
        browserCell.image = IconSystem.icon(for: file, style: file.isDirectory ? .colored : .monotone)
    }
    
    func browser(_ browser: NSBrowser, isColumnValid column: Int) -> Bool {
        return column >= 0 && column < columnData.count
    }
    
    func browser(_ browser: NSBrowser, shouldSizeColumn column: Int, forUserResize: Bool, toWidth windowWidth: CGFloat) -> CGFloat {
        return 200
    }
    
    func browser(_ browser: NSBrowser, previewViewControllerForLeafItem item: Any) -> NSViewController? {
        guard let file = item as? FileMetadata else { return nil }
        return FilePreviewViewController(file: file)
    }
}

// MARK: - Preview View Controller
final class FilePreviewViewController: NSViewController {
    let file: FileMetadata
    
    init(file: FileMetadata) {
        self.file = file
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 12, bottom: 20, right: 12)
        
        let iconView = NSImageView()
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.image = IconSystem.icon(for: file, style: .colored)
        iconView.widthAnchor.constraint(equalToConstant: 128).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 128).isActive = true
        stack.addArrangedSubview(iconView)
        
        let nameLabel = NSTextField(labelWithString: file.name)
        nameLabel.font = DesignSystem.Typography.headingSmall
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        stack.addArrangedSubview(nameLabel)
        
        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 4
        
        func addInfo(label: String, value: String) {
            let row = NSStackView()
            row.orientation = .horizontal
            let l = NSTextField(labelWithString: label)
            l.font = DesignSystem.Typography.labelMedium
            l.textColor = DesignSystem.Colors.textSecondary
            l.widthAnchor.constraint(equalToConstant: 60).isActive = true
            let v = NSTextField(labelWithString: value)
            v.font = DesignSystem.Typography.captionMedium
            v.lineBreakMode = .byTruncatingTail
            row.addArrangedSubview(l)
            row.addArrangedSubview(v)
            infoStack.addArrangedSubview(row)
        }
        
        addInfo(label: "Kind:", value: file.type)
        addInfo(label: "Size:", value: file.humanSize)
        addInfo(label: "Created:", value: file.relativeDateString)
        addInfo(label: "Modified:", value: file.relativeDateString)
        
        stack.addArrangedSubview(infoStack)
        stack.addArrangedSubview(NSView()) // Spacer
        
        view = stack
    }
}

// Removed old BrowserCell
