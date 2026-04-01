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
        var directoryMap: [URL: TreeNode] = [:]
        
        let directories = files.filter { $0.isDirectory }
        let regularFiles = files.filter { !$0.isDirectory }
        
        for dir in directories {
            directoryMap[dir.url] = TreeNode(file: dir, children: [])
        }
        
        for dir in directories {
            let parentURL = dir.url.deletingLastPathComponent()
            if var parent = directoryMap[parentURL] {
                parent.children.append(directoryMap[dir.url]!)
                directoryMap[parentURL] = parent
            } else {
                if let node = directoryMap[dir.url] {
                    rootNodes.append(node)
                }
            }
        }
        
        for file in regularFiles {
            let parentURL = file.url.deletingLastPathComponent()
            if var parent = directoryMap[parentURL] {
                parent.children.append(TreeNode(file: file, children: []))
                directoryMap[parentURL] = parent
            }
        }
        
        if rootNodes.isEmpty && directoryMap.isEmpty {
            return regularFiles.map { TreeNode(file: $0, children: []) }
        }
        
        return rootNodes.isEmpty ? Array(directoryMap.values) : rootNodes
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
        
        let cellView = NSTableCellView()
        
        let imageView = NSImageView()
        imageView.frame = NSRect(x: 4, y: 4, width: 16, height: 16)
        imageView.image = NSWorkspace.shared.icon(forFile: node.file.url.path)
        cellView.addSubview(imageView)
        
        let textField = NSTextField(labelWithString: node.file.name)
        textField.frame = NSRect(x: 24, y: 2, width: 250, height: 20)
        cellView.addSubview(textField)
        
        return cellView
    }
    
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard selectedRow >= 0 else { return }
        let item = self.item(atRow: selectedRow)
        if let node = item as? TreeNode {
            fileListDelegate?.fileListDidChangeSelection(self)
        }
    }
}
