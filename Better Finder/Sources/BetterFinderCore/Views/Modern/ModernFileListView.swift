import AppKit

final class ModernFileListView: NSView {

    // MARK: - UI Components
    private let listScrollView = NSScrollView()
    private let tableView = NSTableView()
    private let gridScrollView = NSScrollView()
    private let collectionView = FileListCollectionView()
    private let collectionLayout = NSCollectionViewFlowLayout()

    // MARK: - Data
    private var files: [FileMetadata] = []
    weak var fileListDelegate: ModernFileListDelegate?
    private var contextIndex: Int = -1
    private var mouseSelectionTriggered = false
    private var isFlattened = false
    private var baseDirectory: URL?
    private var displayMode: FileListDisplayMode = .list
    private var headerHeightConstraint: NSLayoutConstraint?
    private var isApplyingLayout = false
    private var pendingLayoutInvalidation = false
    private var lastLayoutWidth: CGFloat = -1
    private var lastLayoutMode: FileListDisplayMode = .list
    private var layoutDebounceItem: DispatchWorkItem?

    private var sortDescriptor: NSSortDescriptor? = NSSortDescriptor(
        key: "name",
        ascending: true,
        selector: #selector(NSString.localizedStandardCompare(_:))
    )
    
    private var tagPopover: TagEditorPopover?
    internal var sectionData: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)] = []

    // MARK: - Init
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        layoutDebounceItem?.cancel()
    }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.cgColor

        registerForDraggedTypes([.fileURL])

        setupTableView()
        setupCollectionView()
        
        // Initial visibility
        updateViewVisibility()
    }

    private func setupTableView() {
        listScrollView.translatesAutoresizingMaskIntoConstraints = false
        listScrollView.hasVerticalScroller = true
        listScrollView.hasHorizontalScroller = true
        listScrollView.autohidesScrollers = true
        listScrollView.drawsBackground = false
        addSubview(listScrollView)

        tableView.delegate = self
        tableView.dataSource = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.rowHeight = 24
        tableView.gridStyleMask = []
        tableView.backgroundColor = .clear
        
        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Name"))
        nameCol.title = "Name"
        nameCol.minWidth = 100
        nameCol.resizingMask = .autoresizingMask
        tableView.addTableColumn(nameCol)

        let dateCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("DateModified"))
        dateCol.title = "Date Modified"
        dateCol.width = 150
        dateCol.minWidth = 150
        dateCol.maxWidth = 150
        tableView.addTableColumn(dateCol)

        let kindCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Kind"))
        kindCol.title = "Kind"
        kindCol.width = 120
        kindCol.minWidth = 120
        kindCol.maxWidth = 120
        tableView.addTableColumn(kindCol)

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Size"))
        sizeCol.title = "Size"
        sizeCol.width = 80
        sizeCol.minWidth = 80
        sizeCol.maxWidth = 80
        sizeCol.headerCell.alignment = .right
        tableView.addTableColumn(sizeCol)

        listScrollView.documentView = tableView
        
        NSLayoutConstraint.activate([
            listScrollView.topAnchor.constraint(equalTo: topAnchor),
            listScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            listScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            listScrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func setupCollectionView() {
        gridScrollView.translatesAutoresizingMaskIntoConstraints = false
        gridScrollView.hasVerticalScroller = true
        gridScrollView.autohidesScrollers = true
        gridScrollView.drawsBackground = false
        addSubview(gridScrollView)

        collectionLayout.scrollDirection = .vertical
        collectionLayout.itemSize = NSSize(width: 120, height: 100)
        collectionLayout.minimumLineSpacing = 20
        collectionLayout.minimumInteritemSpacing = 16
        collectionLayout.sectionInset = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        collectionView.collectionViewLayout = collectionLayout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(FileListItem.self, forItemWithIdentifier: FileListItem.identifier)
        
        gridScrollView.documentView = collectionView

        NSLayoutConstraint.activate([
            gridScrollView.topAnchor.constraint(equalTo: topAnchor),
            gridScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            gridScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            gridScrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func updateViewVisibility() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            listScrollView.isHidden = (displayMode != .list)
            gridScrollView.isHidden = (displayMode != .grid)
            return
        }

        let showList = (displayMode == .list)
        let outgoing: NSScrollView = showList ? gridScrollView : listScrollView
        let incoming: NSScrollView = showList ? listScrollView : gridScrollView

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DesignSystem.Animation.fast
            context.allowsImplicitAnimation = true
            outgoing.animator().alphaValue = 0
        }, completionHandler: {
            outgoing.isHidden = true
            outgoing.alphaValue = 1

            incoming.alphaValue = 0
            incoming.isHidden = false
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = DesignSystem.Animation.fast
                context.allowsImplicitAnimation = true
                incoming.animator().alphaValue = 1
            })
        })
    }

    override func layout() {
        super.layout()
        guard !isApplyingLayout else { return }
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        let width = bounds.width
        guard width > 0 else { return }
        
        let modeChanged = displayMode != lastLayoutMode
        let widthChanged = abs(width - lastLayoutWidth) >= 1
        
        guard widthChanged || modeChanged else { return }
        lastLayoutWidth = width
        lastLayoutMode = displayMode

        if displayMode == .grid {
            updateGridLayout(width: width)
        }
    }

    private func updateGridLayout(width: CGFloat) {
        let inset: CGFloat = 16
        let spacing: CGFloat = 16
        let minIconSize: CGFloat = 32
        let maxIconSize: CGFloat = 512
        let clampedIconSize = max(minIconSize, min(maxIconSize, SettingsManager.shared.gridIconSize))
        let available = max(0, width - inset * 2)
        let columns = max(1, Int((available + spacing) / (clampedIconSize + spacing)))
        let actualWidth = (available - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let itemHeight = actualWidth + 28

        if collectionLayout.itemSize.width != actualWidth || collectionLayout.itemSize.height != itemHeight {
            collectionLayout.minimumLineSpacing = spacing
            collectionLayout.minimumInteritemSpacing = spacing
            collectionLayout.sectionInset = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
            collectionLayout.itemSize = NSSize(width: actualWidth, height: itemHeight)
            requestLayoutInvalidation()
        }
    }

    // MARK: - Public API
    func setFiles(_ files: [FileMetadata]) {
        self.files = sort(files: files, descriptor: sortDescriptor)
        tableView.reloadData()
        collectionView.reloadData()
    }

    func setFlattened(_ enabled: Bool, baseDirectory: URL) {
        isFlattened = enabled
        self.baseDirectory = baseDirectory
        tableView.reloadData()
        collectionView.reloadData()
    }

    func setSectionData(_ data: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)]) {
        self.sectionData = data
        tableView.reloadData()
    }

    private func makeSectionHeaderView(group: FileGroup, count: Int, isCollapsed: Bool) -> NSView {
        let view = NSTableCellView()

        let imageView = NSImageView()
        imageView.image = group.icon
        imageView.frame = NSRect(x: 8, y: 4, width: 16, height: 16)
        view.addSubview(imageView)

        let label = NSTextField(labelWithString: "\(group.displayName) (\(count))")
        label.frame = NSRect(x: 28, y: 2, width: 200, height: 20)
        label.font = DesignSystem.Typography.labelMedium
        view.addSubview(label)

        let chevronSymbol = isCollapsed ? "chevron.right" : "chevron.down"
        let chevronView = NSImageView()
        let chevronDescription = isCollapsed ? "Expand section" : "Collapse section"
        chevronView.image = NSImage(systemSymbolName: chevronSymbol, accessibilityDescription: chevronDescription)
        chevronView.frame = NSRect(x: view.bounds.width - 24, y: 4, width: 12, height: 12)
        view.addSubview(chevronView)

        return view
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        updateViewVisibility()
        needsLayout = true
        if mode == .grid {
            requestLayoutInvalidation()
        }
    }

    func selectedFile() -> FileMetadata? {
        if displayMode == .list {
            let row = tableView.selectedRow
            guard row >= 0, row < files.count else { return nil }
            return files[row]
        } else {
            guard let index = collectionView.selectionIndexPaths.first?.item,
                  index >= 0, index < files.count else { return nil }
            return files[index]
        }
    }

    func selectedFiles() -> [FileMetadata] {
        if displayMode == .list {
            let rows = tableView.selectedRowIndexes
            return rows.compactMap { idx in
                guard idx >= 0 && idx < files.count else { return nil }
                return files[idx]
            }
        } else {
            let indices = collectionView.selectionIndexPaths.map { $0.item }
            return indices.compactMap { idx in
                guard idx >= 0 && idx < files.count else { return nil }
                return files[idx]
            }
        }
    }
    
    func goBack() {
        fileListDelegate?.fileListDidRequestGoBack(self)
    }
    
    func goForward() {
        fileListDelegate?.fileListDidRequestGoForward(self)
    }

    func selectAll() {
        if displayMode == .list {
            tableView.selectAll(nil)
        } else {
            collectionView.selectAll(nil)
        }
    }

    func resetFiles() {
        files.removeAll()
        tableView.reloadData()
        collectionView.reloadData()
    }

    // MARK: - Dragging Destination
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return fileListDelegate?.fileList(self, validateDrop: sender) ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        return fileListDelegate?.fileList(self, acceptDrop: sender) ?? false
    }

    func appendFiles(_ newFiles: [FileMetadata]) {
        guard !newFiles.isEmpty else { return }
        let sortedNew = sort(files: newFiles, descriptor: sortDescriptor)

        guard !files.isEmpty else {
            files = sortedNew
            collectionView.reloadData()
            return
        }

        var merged: [FileMetadata] = []
        merged.reserveCapacity(files.count + sortedNew.count)
        var inserted = IndexSet()

        var i = 0
        var j = 0

        while i < files.count || j < sortedNew.count {
            if j >= sortedNew.count {
                merged.append(files[i])
                i += 1
                continue
            }
            if i >= files.count {
                inserted.insert(merged.count)
                merged.append(sortedNew[j])
                j += 1
                continue
            }

            if isOrderedBefore(sortedNew[j], files[i], descriptor: sortDescriptor) {
                inserted.insert(merged.count)
                merged.append(sortedNew[j])
                j += 1
            } else {
                merged.append(files[i])
                i += 1
            }
        }

        files = merged
        tableView.reloadData()
        collectionView.reloadData()
    }

    // MARK: - Sorting
    private func sort(files: [FileMetadata], descriptor: NSSortDescriptor?) -> [FileMetadata] {
        guard let descriptor else {
            return files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return files.sorted { isOrderedBefore($0, $1, descriptor: descriptor) }
    }

    private func isOrderedBefore(_ a: FileMetadata, _ b: FileMetadata, descriptor: NSSortDescriptor?) -> Bool {
        guard let descriptor else {
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        let ascending = descriptor.ascending
        switch descriptor.key {
        case "name":
            let res = a.name.localizedStandardCompare(b.name)
            return ascending ? (res == .orderedAscending) : (res == .orderedDescending)
        case "size":
            if a.size == b.size {
                let res = a.name.localizedStandardCompare(b.name)
                return res == .orderedAscending
            }
            return ascending ? (a.size < b.size) : (a.size > b.size)
        case "modificationDate":
            if a.modificationDate == b.modificationDate {
                let res = a.name.localizedStandardCompare(b.name)
                return res == .orderedAscending
            }
            return ascending ? (a.modificationDate < b.modificationDate) : (a.modificationDate > b.modificationDate)
        default:
            let res = a.name.localizedStandardCompare(b.name)
            return res == .orderedAscending
        }
    }

    // MARK: - Input Handling
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
            fileListDelegate?.fileListDidRequestOpenSelection(self)
            return true
        }
        if event.keyCode == 51 { // Delete/Backspace
            fileListDelegate?.fileListDidRequestGoUp(self)
            return true
        }
        if event.keyCode == 49 { // Space
            if let file = selectedFile() {
                fileListDelegate?.fileList(self, didTriggerPreview: file)
                return true
            }
        }
        if event.keyCode == 34 && event.modifierFlags.contains(.command) { // ⌘I
            if let file = selectedFile() {
                fileListDelegate?.fileList(self, didRequestGetInfo: file)
                return true
            }
        }
        return false
    }

    private func handleMouseDown(_ event: NSEvent) {
        mouseSelectionTriggered = true
    }

    // MARK: - TableView DataSource & Delegate
}

extension ModernFileListView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        guard !sectionData.isEmpty else { return files.count }
        var count = sectionData.count
        for section in sectionData where !section.isCollapsed {
            count += section.files.count
        }
        return count
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0 && row < files.count else { return nil }
        return files[row].url as NSURL
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn else { return nil }

        guard !sectionData.isEmpty else {
            guard row < files.count else { return nil }
            let file = files[row]
            let identifier = NSUserInterfaceItemIdentifier("FileListTableCell")
            var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? FileListTableCellView
            if cell == nil {
                cell = FileListTableCellView()
                cell?.identifier = identifier
            }
            cell?.configure(file: file, columnId: column.identifier.rawValue)
            return cell
        }

        var currentRow = 0
        for section in sectionData {
            if currentRow == row {
                return makeSectionHeaderView(group: section.group, count: section.files.count, isCollapsed: section.isCollapsed)
            }
            currentRow += 1
            if !section.isCollapsed {
                for file in section.files {
                    if currentRow == row {
                        let identifier = NSUserInterfaceItemIdentifier("FileListTableCell")
                        var cell = tableView.makeView(withIdentifier: identifier, owner: self) as? FileListTableCellView
                        if cell == nil {
                            cell = FileListTableCellView()
                            cell?.identifier = identifier
                        }
                        cell?.configure(file: file, columnId: column.identifier.rawValue)
                        return cell
                    }
                    currentRow += 1
                }
            }
        }
        return nil
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        fileListDelegate?.fileListDidChangeSelection(self)
        if mouseSelectionTriggered && SettingsManager.shared.openOnSingleClick {
            fileListDelegate?.fileListDidRequestOpenSelection(self)
        }
        mouseSelectionTriggered = false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard !sectionData.isEmpty else { return true }

        var currentRow = 0
        for (index, section) in sectionData.enumerated() {
            if currentRow == row {
                var updatedSection = section
                updatedSection.isCollapsed = !updatedSection.isCollapsed
                sectionData[index] = updatedSection
                tableView.reloadData()
                return false
            }
            currentRow += 1
            if !section.isCollapsed {
                currentRow += section.files.count
            }
        }

        return true
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        
        if displayMode == .list {
            let row = tableView.row(at: convert(point, to: tableView))
            guard row >= 0 else { return nil }
            contextIndex = row
            if !tableView.isRowSelected(row) {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else {
            let collectionPoint = collectionView.convert(point, from: self)
            guard let indexPath = collectionView.indexPathForItem(at: collectionPoint) else { return nil }
            contextIndex = indexPath.item
            if !collectionView.selectionIndexPaths.contains(indexPath) {
                collectionView.selectItems(at: [indexPath], scrollPosition: [])
            }
        }

        return fileListDelegate?.fileList(self, menuFor: selectedFiles())
    }

    @objc private func contextOpen() {
        fileListDelegate?.fileListDidRequestOpenSelection(self)
    }

    @objc private func contextReveal() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        fileListDelegate?.fileList(self, revealFile: files[contextIndex])
    }

    @objc private func contextCopyPath() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        fileListDelegate?.fileList(self, copyPathFor: files[contextIndex])
    }

    @objc private func contextSearch() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        fileListDelegate?.fileList(self, searchInFolder: files[contextIndex])
    }

    @objc private func contextPin() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        fileListDelegate?.fileList(self, pinFavorite: files[contextIndex])
    }

    @objc private func contextPinFlattened() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        fileListDelegate?.fileList(self, pinFlattenedRoot: files[contextIndex])
    }
    
    @objc private func contextEditTags() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        let file = files[contextIndex]
        
        let indexPath = IndexPath(item: contextIndex, section: 0)
        guard let itemView = collectionView.item(at: indexPath)?.view else { return }
        
        tagPopover = TagEditorPopover()
        tagPopover?.show(for: [file.url], relativeTo: itemView.bounds, of: itemView)
    }

    private func tooltip(for file: FileMetadata) -> String {
        let sizeString = file.isDirectory ? "--" : FileListItemView.tooltipSizeFormatter.string(fromByteCount: file.size)
        let dateString = FileListItemView.tooltipDateFormatter.localizedString(for: file.modificationDate, relativeTo: Date())

        return [
            "Name: \(file.name)",
            "Kind: \(file.type)",
            "Size: \(sizeString)",
            "Modified: \(dateString)",
            "Path: \(file.url.path)"
        ].joined(separator: "\n")
    }
}

extension ModernFileListView: FileListViewProtocol {
    var selectedRow: Int {
        self.tableView.selectedRow
    }
    
    func cellView(atRow row: Int) -> NSTableCellView? {
        self.tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView
    }
}

// MARK: - CollectionView DataSource & Delegate
extension ModernFileListView: NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        files.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: FileListItem.identifier, for: indexPath)
        guard let fileItem = item as? FileListItem else { return item }

        let file = files[indexPath.item]
        fileItem.configure(
            file: file,
            showsPath: isFlattened,
            baseDirectory: baseDirectory,
            onReveal: { [weak self] in
                guard let self else { return }
                self.fileListDelegate?.fileList(self, revealFile: file)
            },
            onCopy: { [weak self] in
                guard let self else { return }
                self.fileListDelegate?.fileList(self, copyPathFor: file)
            },
            onOpenInRightPane: { [weak self] in
                guard let self else { return }
                self.fileListDelegate?.fileList(self, openInSecondaryPane: file)
            },
            onDoubleClick: { [weak self] in
                guard let self else { return }
                self.fileListDelegate?.fileList(self, didDoubleClickFile: file)
            }
        )
        (fileItem.view as? FileListItemView)?.setDisplayMode(displayMode)
        fileItem.view.toolTip = tooltip(for: file)
        return fileItem
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        fileListDelegate?.fileListDidChangeSelection(self)
        if mouseSelectionTriggered && SettingsManager.shared.openOnSingleClick {
            fileListDelegate?.fileListDidRequestOpenSelection(self)
        }
        mouseSelectionTriggered = false
    }

    func collectionView(_ collectionView: NSCollectionView,
                        layout collectionViewLayout: NSCollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> NSSize {
        switch displayMode {
        case .grid:
            let itemSize = collectionLayout.itemSize
            let width = sanitizedDimension(itemSize.width, fallback: 120, upperBound: 1_024)
            let height = sanitizedDimension(itemSize.height, fallback: 148, upperBound: 2_048)
            return NSSize(width: width, height: height)
        case .list, .columns, .tree:
            let itemSize = collectionLayout.itemSize
            let width = sanitizedDimension(
                itemSize.width,
                fallback: collectionView.bounds.width,
                upperBound: 16_384
            )
            let height = sanitizedDimension(
                itemSize.height,
                fallback: DesignSystem.Layout.rowHeight,
                upperBound: 1_024
            )
            return NSSize(width: width, height: height)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let fileURL = files[indexPath.item].url
        return fileURL as NSURL
    }

    func collectionView(_ collectionView: NSCollectionView,
                        validateDrop draggingInfo: NSDraggingInfo,
                        proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let allowed = fileListDelegate?.fileList(self, validateDrop: draggingInfo) ?? []
        if allowed.isEmpty { return [] }
        proposedDropOperation.pointee = .on
        return allowed
    }

    func collectionView(_ collectionView: NSCollectionView,
                        acceptDrop draggingInfo: NSDraggingInfo,
                        indexPath: IndexPath,
                        dropOperation: NSCollectionView.DropOperation) -> Bool {
        fileListDelegate?.fileList(self, acceptDrop: draggingInfo) ?? false
    }
}

private extension ModernFileListView {
    func sanitizedDimension(_ value: CGFloat, fallback: CGFloat = 1, upperBound: CGFloat = 16_384) -> CGFloat {
        let safeFallback = fallback.isFinite ? fallback : 1
        let raw = value.isFinite ? value : safeFallback
        let safe = raw.isFinite ? raw : 1
        return min(upperBound, max(1, floor(safe)))
    }

    @discardableResult
    func applyLayoutItemSize(width: CGFloat, height: CGFloat) -> Bool {
        let safeWidth = sanitizedDimension(width, fallback: 1, upperBound: 16_384)
        let safeHeight = sanitizedDimension(height, fallback: 1, upperBound: 2_048)
        let safeSize = NSSize(width: safeWidth, height: safeHeight)
        
        let current = collectionLayout.itemSize
        if abs(current.width - safeSize.width) > 0.1 || abs(current.height - safeSize.height) > 0.1 {
            collectionLayout.itemSize = safeSize
            return true
        }
        return false
    }

    func requestLayoutInvalidation() {
        layoutDebounceItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.window != nil else { return }
            self.collectionView.collectionViewLayout?.invalidateLayout()
        }
        layoutDebounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: item)
    }
}

final class FileListTableCellView: NSView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setup() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isEditable = false
        label.isBordered = false
        label.drawsBackground = false
        label.font = DesignSystem.Typography.bodyMedium
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
            
            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    
    func configure(file: FileMetadata, columnId: String) {
        iconView.isHidden = (columnId != "Name")
        label.alignment = (columnId == "Size") ? .right : .left
        
        switch columnId {
        case "Name":
            iconView.image = IconSystem.icon(for: file, style: file.isDirectory ? .colored : .monotone)
            label.stringValue = file.name
        case "DateModified":
            label.stringValue = file.relativeDateString
        case "Kind":
            label.stringValue = file.type
        case "Size":
            label.stringValue = file.isDirectory ? "--" : file.humanSize
        default:
            label.stringValue = ""
        }
    }
}

final class FileListItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("FileListItem")

    private var rowView: FileListItemView { view as! FileListItemView }

    override func loadView() {
        view = FileListItemView()
    }

    func configure(file: FileMetadata,
                   showsPath: Bool,
                   baseDirectory: URL?,
                   onReveal: @escaping () -> Void,
                   onCopy: @escaping () -> Void,
                   onOpenInRightPane: @escaping () -> Void,
                   onDoubleClick: @escaping () -> Void) {
        rowView.configure(file: file, showsPath: showsPath, baseDirectory: baseDirectory)
        rowView.onReveal = onReveal
        rowView.onCopy = onCopy
        rowView.onOpenInRightPane = onOpenInRightPane
        rowView.onDoubleClick = onDoubleClick
    }

    override var isSelected: Bool {
        didSet { rowView.isSelectedRow = isSelected }
    }
}

final class FileListItemView: NSView {
    static let tooltipDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
    static let tooltipSizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var onReveal: (() -> Void)?
    var onCopy: (() -> Void)?
    var onOpenInRightPane: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let actionsStack = NSStackView()

    private var showsPath = false
    private var displayMode: FileListDisplayMode = .grid
    private var baseDirectory: URL?
    private var tracking: NSTrackingArea?
    private var isHovered: Bool = false {
        didSet { updateHoverState() }
    }

    var isSelectedRow: Bool = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func setupViews() {
        wantsLayer = true

        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        nameLabel.font = DesignSystem.Typography.bodySmall
        nameLabel.textColor = DesignSystem.Colors.textPrimary
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 2
        addSubview(nameLabel)

        dateLabel.font = DesignSystem.Typography.bodySmall
        dateLabel.textColor = DesignSystem.Colors.textTertiary
        dateLabel.lineBreakMode = .byTruncatingTail
        addSubview(dateLabel)

        sizeLabel.font = DesignSystem.Typography.bodySmall
        sizeLabel.textColor = DesignSystem.Colors.textSecondary
        sizeLabel.lineBreakMode = .byTruncatingTail
        addSubview(sizeLabel)

        pathLabel.font = DesignSystem.Typography.bodySmall
        pathLabel.textColor = DesignSystem.Colors.textTertiary
        pathLabel.lineBreakMode = .byTruncatingTail
        addSubview(pathLabel)

        actionsStack.orientation = .horizontal
        actionsStack.spacing = 6
        actionsStack.addArrangedSubview(iconButton(systemName: "arrow.up.forward.app", accessibilityDescription: "Reveal in Finder", action: #selector(revealFile)))
        actionsStack.addArrangedSubview(iconButton(systemName: "doc.on.doc", accessibilityDescription: "Copy path", action: #selector(copyPath)))
        actionsStack.addArrangedSubview(iconButton(systemName: "rectangle.split.2x1", accessibilityDescription: "Open in right pane", action: #selector(openInRightPane)))
        actionsStack.isHidden = true
        actionsStack.alphaValue = 0
        addSubview(actionsStack)
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        dateLabel.isHidden = (mode == .grid)
        sizeLabel.isHidden = (mode == .grid)
        pathLabel.isHidden = (mode == .grid) || !showsPath
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        tracking = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        if let tracking { addTrackingArea(tracking) }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isSelectedRow {
            DesignSystem.Colors.selection.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
        } else if isHovered {
            DesignSystem.Colors.surfaceHover.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
        }
    }

    override func layout() {
        super.layout()
        if displayMode == .grid {
            let iconSize: CGFloat = 64
            iconView.frame = NSRect(x: (bounds.width - iconSize) / 2, y: bounds.height - iconSize - 4, width: iconSize, height: iconSize)
            nameLabel.frame = NSRect(x: 4, y: 0, width: bounds.width - 8, height: bounds.height - iconSize - 8)
        } else {
            // Old list layout logic (though we use tableView now, this might still be used if someone uses collectionView in list mode)
            let metrics = FileListLayoutMetrics(bounds: bounds, showsPath: showsPath, includeActions: true)
            iconView.frame = metrics.iconFrame
            nameLabel.frame = metrics.nameFrame
            dateLabel.frame = metrics.dateFrame
            sizeLabel.frame = metrics.sizeFrame
            actionsStack.frame = metrics.actionsFrame
            pathLabel.frame = metrics.pathFrame
        }
    }

    func configure(file: FileMetadata, showsPath: Bool, baseDirectory: URL?) {
        self.showsPath = showsPath
        self.baseDirectory = baseDirectory

        let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
        iconView.image = IconSystem.icon(for: file, style: iconStyle)
        if iconStyle == .monotone {
            iconView.contentTintColor = DesignSystem.Colors.textSecondary
        } else {
            iconView.contentTintColor = nil
        }

        nameLabel.stringValue = file.name
        dateLabel.stringValue = file.relativeDateString
        sizeLabel.stringValue = file.isDirectory ? "--" : file.humanSize

        if showsPath {
            let parent = file.url.deletingLastPathComponent().path
            let base = baseDirectory?.path ?? ""
            var relative = parent
            if !base.isEmpty, parent.hasPrefix(base) {
                relative = String(parent.dropFirst(base.count))
                if relative.hasPrefix("/") { relative.removeFirst() }
            }
            pathLabel.stringValue = relative.isEmpty ? "—" : relative
        }
        needsLayout = true
    }

    private func updateHoverState() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            actionsStack.isHidden = !isHovered
            actionsStack.alphaValue = isHovered ? 1 : 0
            needsDisplay = true
            return
        }

        if isHovered {
            actionsStack.alphaValue = 0
            actionsStack.isHidden = false
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                actionsStack.animator().alphaValue = 1
            })
        } else {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                context.allowsImplicitAnimation = true
                actionsStack.animator().alphaValue = 0
            }, completionHandler: {
                self.actionsStack.isHidden = true
            })
        }
        needsDisplay = true
    }

    private func iconButton(systemName: String, accessibilityDescription: String, action: Selector) -> NSButton {
        let button = NSButton()
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.image = NSImage(systemSymbolName: systemName, accessibilityDescription: accessibilityDescription)
        button.contentTintColor = DesignSystem.Colors.textTertiary
        button.target = self
        button.action = action
        return button
    }

    @objc private func revealFile() { onReveal?() }
    @objc private func copyPath() { onCopy?() }
    @objc private func openInRightPane() { onOpenInRightPane?() }
}

// Removed duplicate FileListLayoutMetrics

// MARK: - Delegate Protocol
protocol ModernFileListDelegate: AnyObject {
    func fileListDidChangeSelection(_ fileList: FileListViewProtocol)
    func fileList(_ fileList: FileListViewProtocol, didDoubleClickFile file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, didTriggerPreview file: FileMetadata)
    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol)
    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol)
    func fileListDidRequestGoBack(_ fileList: FileListViewProtocol)
    func fileListDidRequestGoForward(_ fileList: FileListViewProtocol)
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, didToggleFlattened enabled: Bool)
    func fileList(_ fileList: FileListViewProtocol, saveFlattenedSearch query: String, root: URL)
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, menuFor files: [FileMetadata]) -> NSMenu?
    // Drag & Drop
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool
}

extension ModernFileListDelegate {
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation { return [] }
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool { return false }
    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol) {}
    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol) {}
    func fileListDidRequestGoBack(_ fileList: FileListViewProtocol) {}
    func fileListDidRequestGoForward(_ fileList: FileListViewProtocol) {}
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, didToggleFlattened enabled: Bool) {}
    func fileList(_ fileList: FileListViewProtocol, saveFlattenedSearch query: String, root: URL) {}
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, menuFor files: [FileMetadata]) -> NSMenu? { return nil }
}

// MARK: - CollectionView Subclass
final class FileListCollectionView: NSCollectionView {
    override func menu(for event: NSEvent) -> NSMenu? {
        // Delegate menu handling to the parent view
        guard let modernView = self.enclosingScrollView?.superview as? ModernFileListView else {
            return super.menu(for: event)
        }
        return modernView.menu(for: event)
    }
}
