import AppKit

/// Column view (browser-style) file list similar to Finder's column view
final class ColumnViewFileListView: NSView, FileListViewProtocol {
    weak var delegate: ModernFileListDelegate?
    
    private let scrollView = NSScrollView()
    private let browser = NSBrowser()
    private var rootDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    private var columnData: [[FileMetadata]] = []
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor
        
        browser.translatesAutoresizingMaskIntoConstraints = false
        browser.delegate = self
        browser.cellPrototype = BrowserCell(textCell: "")
        browser.reusesColumns = true
        browser.hasHorizontalScroller = true
        browser.columnResizingType = .autoColumnResizing
        browser.minColumnWidth = 180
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
        
        delegate?.fileListDidChangeSelection(self)
    }
    
    @objc private func browserDoubleClicked(_ sender: NSBrowser) {
        guard let file = selectedFile() else { return }
        delegate?.fileList(self, didDoubleClickFile: file)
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
}

// MARK: - NSBrowserDelegate
extension ColumnViewFileListView: NSBrowserDelegate {
    func browser(_ browser: NSBrowser, numberOfRowsInColumn column: Int) -> Int {
        guard column >= 0 && column < columnData.count else { return 0 }
        return columnData[column].count
    }
    
    func browser(_ sender: NSBrowser, willDisplayCell cell: Any, atRow row: Int, column: Int) {
        guard let browserCell = cell as? BrowserCell,
              column >= 0 && column < columnData.count,
              row >= 0 && row < columnData[column].count else { return }
        
        let file = columnData[column][row]
        browserCell.stringValue = file.name
        browserCell.isLeaf = !file.isDirectory
        browserCell.image = IconManager.shared.icon(for: file.url, isDirectory: file.isDirectory)
    }
    
    func browser(_ browser: NSBrowser, isColumnValid column: Int) -> Bool {
        return column >= 0 && column < columnData.count
    }
}

// MARK: - Browser Cell
private class BrowserCell: NSBrowserCell {
    override init(textCell string: String) {
        super.init(textCell: string)
    }
    
    required init(coder: NSCoder) { fatalError() }
    
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawInterior(withFrame: cellFrame, in: controlView)
    }
}
