import AppKit

class TreeFileListView: NSOutlineView, FileListViewProtocol {
    
    weak var fileListDelegate: ModernFileListDelegate?
    
    private var rootNodes: [TreeNode] = []
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    
    private func setup() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("TreeColumn"))
        column.title = "Name"
        column.width = 300
        addTableColumn(column)
        outlineTableColumn = column
        
        delegate = self
        dataSource = self
        
        indentationPerLevel = 16
        rowHeight = 24
    }
    
    // MARK: - FileListViewProtocol
    
    func setFiles(_ files: [FileMetadata]) {
        rootNodes = buildTree(from: files)
        reloadData()
        expandItem(nil, expandChildren: true)
    }
    
    func appendFiles(_ newFiles: [FileMetadata]) {
        let newNodes = buildTree(from: newFiles)
        rootNodes.append(contentsOf: newNodes)
        reloadData()
    }
    
    func resetFiles() {
        rootNodes = []
        reloadData()
    }
    
    func setFlattened(_ enabled: Bool, baseDirectory: URL) {
        // Tree view is never flattened
    }
    
    func setDisplayMode(_ mode: FileListDisplayMode) {
        // Handle display mode changes
    }
    
    func selectedFile() -> FileMetadata? {
        guard selectedRow >= 0 else { return nil }
        guard let node = self.item(atRow: selectedRow) as? TreeNode else { return nil }
        return node.file
    }
    
    func goForward() {
        // Not applicable for tree view
    }
    
    func selectedFiles() -> [FileMetadata] {
        var files: [FileMetadata] = []
        for row in selectedRowIndexes {
            if let node = self.item(atRow: row) as? TreeNode {
                files.append(node.file)
            }
        }
        return files
    }
    
    func selectAll() {
        selectRowIndexes(IndexSet(0..<numberOfRows), byExtendingSelection: true)
    }
    
    override var selectedRow: Int {
        return super.selectedRow
    }
    
    func cellView(atRow row: Int) -> NSTableCellView? {
        return view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView
    }
    
    func refresh() {
        reloadData()
    }

    var sectionData: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)] {
        return []
    }

    func setSectionData(_ data: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)]) {
    }

    // MARK: - Tree Building
    
    struct TreeNode {
        let file: FileMetadata
        var children: [TreeNode]
        var isExpanded: Bool = false
    }
    
    private func buildTree(from files: [FileMetadata]) -> [TreeNode] {
        var rootNodes: [TreeNode] = []
        // Use arrays of children keyed by URL, then build TreeNode at the end.
        var childrenMap: [URL: [URL]] = [:]
        var fileMap: [URL: FileMetadata] = [:]

        let directories = files.filter { $0.isDirectory }
        let regularFiles = files.filter { !$0.isDirectory }

        for dir in directories {
            fileMap[dir.url] = dir
            childrenMap[dir.url] = []
        }

        // Assign directory children to their parents
        var rootDirURLs: [URL] = []
        for dir in directories {
            let parentURL = dir.url.deletingLastPathComponent()
            if childrenMap[parentURL] != nil {
                childrenMap[parentURL]!.append(dir.url)
            } else {
                rootDirURLs.append(dir.url)
            }
        }

        // Assign regular files to their parent directories
        for file in regularFiles {
            fileMap[file.url] = file
            let parentURL = file.url.deletingLastPathComponent()
            if childrenMap[parentURL] != nil {
                childrenMap[parentURL]!.append(file.url)
            }
        }

        // Build tree recursively from the maps
        func buildNode(for url: URL) -> TreeNode? {
            guard let file = fileMap[url] else { return nil }
            let children = (childrenMap[url] ?? []).compactMap { buildNode(for: $0) }
            return TreeNode(file: file, children: children)
        }

        rootNodes = rootDirURLs.compactMap { buildNode(for: $0) }

        if rootNodes.isEmpty && fileMap.isEmpty {
            return regularFiles.map { TreeNode(file: $0, children: []) }
        }

        if rootNodes.isEmpty {
            // All directories are roots (no parent relationship found)
            return directories.compactMap { buildNode(for: $0.url) }
        }

        return rootNodes
    }
}

// MARK: - NSOutlineViewDataSource

extension TreeFileListView: NSOutlineViewDataSource {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            return rootNodes.count
        }
        if let node = item as? TreeNode {
            return node.children.count
        }
        return 0
    }
    
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return rootNodes[index]
        }
        if let node = item as? TreeNode {
            return node.children[index]
        }
        return rootNodes[index]
    }
    
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if let node = item as? TreeNode {
            return !node.children.isEmpty
        }
        return false
    }
}

// MARK: - NSOutlineViewDelegate

extension TreeFileListView: NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? TreeNode else { return nil }

        let identifier = NSUserInterfaceItemIdentifier("TreeCell")
        let cellView: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cellView = reused
        } else {
            cellView = NSTableCellView()
            cellView.identifier = identifier

            let imageView = NSImageView()
            imageView.frame = NSRect(x: 4, y: 4, width: 16, height: 16)
            cellView.addSubview(imageView)
            cellView.imageView = imageView

            let textField = NSTextField(labelWithString: "")
            textField.frame = NSRect(x: 24, y: 2, width: 250, height: 20)
            cellView.addSubview(textField)
            cellView.textField = textField
        }

        cellView.imageView?.image = NSWorkspace.shared.icon(forFile: node.file.url.path)
        cellView.textField?.stringValue = node.file.name

        return cellView
    }
    
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard selectedRow >= 0 else { return }
        let item = self.item(atRow: selectedRow)
        if item is TreeNode {
            fileListDelegate?.fileListDidChangeSelection(self)
        }
    }
}
