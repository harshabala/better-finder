import AppKit

final class ModernFileListView: NSView {

    // MARK: - UI Components
    private let headerView = FileListHeaderView()
    private let scrollView = NSScrollView()
    private let collectionView = FileListCollectionView()
    private let collectionLayout = NSCollectionViewFlowLayout()

    // MARK: - Data
    private var files: [FileMetadata] = []
    weak var delegate: ModernFileListDelegate?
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

    private var sortDescriptor: NSSortDescriptor? = NSSortDescriptor(
        key: "name",
        ascending: true,
        selector: #selector(NSString.localizedStandardCompare(_:))
    )

    // MARK: - Init
    override init(frame: NSRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor

        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.setShowsPath(isFlattened)
        addSubview(headerView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        addSubview(scrollView)

        collectionLayout.scrollDirection = .vertical
        collectionLayout.minimumLineSpacing = 2
        collectionLayout.minimumInteritemSpacing = 0
        collectionLayout.sectionInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        collectionView.collectionViewLayout = collectionLayout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [DesignSystem.Colors.background.nsColor]
        collectionView.frame = scrollView.bounds
        collectionView.autoresizingMask = [.width, .height]
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(FileListItem.self, forItemWithIdentifier: FileListItem.identifier)
        collectionView.registerForDraggedTypes([.fileURL])
        collectionView.keyHandler = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        collectionView.mouseDownHandler = { [weak self] event in
            self?.handleMouseDown(event)
        }

        scrollView.documentView = collectionView

        headerHeightConstraint = headerView.heightAnchor.constraint(equalToConstant: 24)
        headerHeightConstraint?.isActive = true

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    override func layout() {
        super.layout()
        guard !isApplyingLayout else { return }
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        let width = sanitizedDimension(
            bounds.width,
            fallback: scrollView.contentSize.width,
            upperBound: 16_384
        )
        let widthChanged = abs(width - lastLayoutWidth) >= 1
        let modeChanged = displayMode != lastLayoutMode
        guard widthChanged || modeChanged else { return }
        lastLayoutWidth = width
        lastLayoutMode = displayMode

        var didChangeItemSize = false
        switch displayMode {
        case .list, .columns:
            let itemHeight = sanitizedDimension(
                DesignSystem.Layout.rowHeight,
                fallback: 44,
                upperBound: 1_024
            )
            collectionLayout.minimumLineSpacing = 2
            collectionLayout.minimumInteritemSpacing = 0
            collectionLayout.sectionInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            didChangeItemSize = applyLayoutItemSize(width: width, height: itemHeight)
        case .grid:
            let inset: CGFloat = 16
            let spacing: CGFloat = 16
            let targetWidth = min(
                512,
                max(
                    48,
                    sanitizedDimension(
                        SettingsManager.shared.gridIconSize,
                        fallback: 140,
                        upperBound: 512
                    )
                )
            )
            let available = sanitizedDimension(
                width - inset * 2,
                fallback: width,
                upperBound: 16_384
            )
            let columns = max(1, Int((available + spacing) / (targetWidth + spacing)))
            let usedSpacing = CGFloat(columns - 1) * spacing
            let actualWidth = sanitizedDimension(
                (available - usedSpacing) / CGFloat(columns),
                fallback: targetWidth,
                upperBound: 1_024
            )
            let itemHeight = sanitizedDimension(
                actualWidth + 28,
                fallback: 64,
                upperBound: 2_048
            )
            collectionLayout.minimumLineSpacing = spacing
            collectionLayout.minimumInteritemSpacing = spacing
            collectionLayout.sectionInset = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
            didChangeItemSize = applyLayoutItemSize(width: actualWidth, height: itemHeight)
        }
        if didChangeItemSize {
            requestLayoutInvalidation()
        }
    }

    // MARK: - Public API
    func setFiles(_ files: [FileMetadata]) {
        self.files = sort(files: files, descriptor: sortDescriptor)
        collectionView.reloadData()
    }

    func setFlattened(_ enabled: Bool, baseDirectory: URL) {
        isFlattened = enabled
        self.baseDirectory = baseDirectory
        headerView.setShowsPath(enabled)
        collectionView.reloadData()
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        headerView.isHidden = (mode == .grid)
        headerHeightConstraint?.constant = (mode == .grid) ? 0 : 24
        needsLayout = true
        requestLayoutInvalidation()
    }

    func selectedFile() -> FileMetadata? {
        guard let index = collectionView.selectionIndexPaths.first?.item,
              index >= 0, index < files.count else { return nil }
        return files[index]
    }

    func selectedFiles() -> [FileMetadata] {
        let indices = collectionView.selectionIndexPaths.map { $0.item }
        return indices.compactMap { idx in
            guard idx >= 0 && idx < files.count else { return nil }
            return files[idx]
        }
    }

    func resetFiles() {
        files.removeAll()
        collectionView.reloadData()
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
        let indexPaths = inserted.map { IndexPath(item: $0, section: 0) }
        collectionView.performBatchUpdates {
            collectionView.insertItems(at: Set(indexPaths))
        }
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
            delegate?.fileListDidRequestOpenSelection(self)
            return true
        }
        if event.keyCode == 51 { // Delete/Backspace
            delegate?.fileListDidRequestGoUp(self)
            return true
        }
        if event.keyCode == 49 { // Space
            if let file = selectedFile() {
                delegate?.fileList(self, didTriggerPreview: file)
                return true
            }
        }
        if event.keyCode == 34 && event.modifierFlags.contains(.command) { // ⌘I
            if let file = selectedFile() {
                delegate?.fileList(self, didRequestGetInfo: file)
                return true
            }
        }
        return false
    }

    private func handleMouseDown(_ event: NSEvent) {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift) {
            mouseSelectionTriggered = false
        } else {
            mouseSelectionTriggered = true
        }
    }

    // MARK: - Context Menu
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let collectionPoint = collectionView.convert(point, from: self)
        guard let indexPath = collectionView.indexPathForItem(at: collectionPoint) else { return nil }
        contextIndex = indexPath.item
        collectionView.selectItems(at: [indexPath], scrollPosition: [])

        let file = files[indexPath.item]
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(contextOpen), keyEquivalent: "")
        menu.addItem(withTitle: "Reveal in Finder", action: #selector(contextReveal), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Path", action: #selector(contextCopyPath), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Tags...", action: #selector(contextEditTags), keyEquivalent: "")
        if file.isDirectory {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Search in Folder", action: #selector(contextSearch), keyEquivalent: "")
            menu.addItem(withTitle: "Pin to Favorites", action: #selector(contextPin), keyEquivalent: "")
            menu.addItem(withTitle: "Pin as Flattened Root", action: #selector(contextPinFlattened), keyEquivalent: "")
        }
        menu.items.forEach { $0.target = self }
        return menu
    }

    @objc private func contextOpen() {
        delegate?.fileListDidRequestOpenSelection(self)
    }

    @objc private func contextReveal() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, revealFile: files[contextIndex])
    }

    @objc private func contextCopyPath() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, copyPathFor: files[contextIndex])
    }

    @objc private func contextSearch() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, searchInFolder: files[contextIndex])
    }

    @objc private func contextPin() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, pinFavorite: files[contextIndex])
    }

    @objc private func contextPinFlattened() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        delegate?.fileList(self, pinFlattenedRoot: files[contextIndex])
    }
    
    private var tagPopover: TagEditorPopover?
    
    @objc private func contextEditTags() {
        guard contextIndex >= 0 && contextIndex < files.count else { return }
        let file = files[contextIndex]
        
        let indexPath = IndexPath(item: contextIndex, section: 0)
        guard let itemView = collectionView.item(at: indexPath)?.view else { return }
        
        tagPopover = TagEditorPopover()
        tagPopover?.show(for: [file.url], relativeTo: itemView.bounds, of: itemView)
    }
}

extension ModernFileListView: FileListViewProtocol {}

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
                self.delegate?.fileList(self, revealFile: file)
            },
            onCopy: { [weak self] in
                guard let self else { return }
                self.delegate?.fileList(self, copyPathFor: file)
            },
            onOpenInRightPane: { [weak self] in
                guard let self else { return }
                self.delegate?.fileList(self, openInSecondaryPane: file)
            },
            onDoubleClick: { [weak self] in
                guard let self else { return }
                self.delegate?.fileList(self, didDoubleClickFile: file)
            }
        )
        fileItem.view.toolTip = tooltip(for: file)
        return fileItem
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        delegate?.fileListDidChangeSelection(self)
        if mouseSelectionTriggered && SettingsManager.shared.openOnSingleClick {
            delegate?.fileListDidRequestOpenSelection(self)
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
        case .list, .columns:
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
        let allowed = delegate?.fileList(self, validateDrop: draggingInfo) ?? []
        if allowed.isEmpty { return [] }
        proposedDropOperation.pointee = .on
        return allowed
    }

    func collectionView(_ collectionView: NSCollectionView,
                        acceptDrop draggingInfo: NSDraggingInfo,
                        indexPath: IndexPath,
                        dropOperation: NSCollectionView.DropOperation) -> Bool {
        delegate?.fileList(self, acceptDrop: draggingInfo) ?? false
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
        guard !pendingLayoutInvalidation else { return }
        pendingLayoutInvalidation = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLayoutInvalidation = false
            self.collectionView.collectionViewLayout?.invalidateLayout()
        }
    }
}

// MARK: - Support Views
final class FileListCollectionView: NSCollectionView {
    var keyHandler: ((NSEvent) -> Bool)?
    var mouseDownHandler: ((NSEvent) -> Void)?

    override func keyDown(with event: NSEvent) {
        if let handled = keyHandler?(event), handled {
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownHandler?(event)
        super.mouseDown(with: event)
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

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        wantsLayer = true

        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        nameLabel.font = DesignSystem.Typography.bodyMedium.nsFont
        nameLabel.textColor = DesignSystem.Colors.textPrimary.nsColor
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        dateLabel.font = DesignSystem.Typography.bodySmall.nsFont
        dateLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        dateLabel.lineBreakMode = .byTruncatingTail
        addSubview(dateLabel)

        sizeLabel.font = DesignSystem.Typography.bodySmall.nsFont
        sizeLabel.textColor = DesignSystem.Colors.textSecondary.nsColor
        sizeLabel.lineBreakMode = .byTruncatingTail
        addSubview(sizeLabel)

        pathLabel.font = DesignSystem.Typography.bodySmall.nsFont
        pathLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
        pathLabel.lineBreakMode = .byTruncatingTail
        addSubview(pathLabel)

        actionsStack.orientation = .horizontal
        actionsStack.spacing = 6
        actionsStack.addArrangedSubview(iconButton(systemName: "arrow.up.forward.app", action: #selector(revealFile)))
        actionsStack.addArrangedSubview(iconButton(systemName: "doc.on.doc", action: #selector(copyPath)))
        actionsStack.addArrangedSubview(iconButton(systemName: "rectangle.split.2x1", action: #selector(openInRightPane)))
        actionsStack.isHidden = true
        addSubview(actionsStack)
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
            DesignSystem.Colors.selection.nsColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
        } else if isHovered {
            DesignSystem.Colors.surfaceHover.nsColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
        }
    }

    override func layout() {
        super.layout()
        let metrics = FileListLayoutMetrics(bounds: bounds, showsPath: showsPath, includeActions: true)

        iconView.frame = metrics.iconFrame
        nameLabel.frame = metrics.nameFrame
        dateLabel.frame = metrics.dateFrame
        sizeLabel.frame = metrics.sizeFrame
        actionsStack.frame = metrics.actionsFrame
        pathLabel.frame = metrics.pathFrame
        pathLabel.isHidden = !showsPath
    }

    func configure(file: FileMetadata, showsPath: Bool, baseDirectory: URL?) {
        self.showsPath = showsPath
        self.baseDirectory = baseDirectory

        let iconStyle: IconSystem.IconStyle = file.isDirectory ? .colored : .monotone
        iconView.image = IconSystem.icon(for: file, style: iconStyle)
        if iconStyle == .monotone {
            iconView.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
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
        actionsStack.isHidden = !isHovered
        needsDisplay = true
    }

    private func iconButton(systemName: String, action: Selector) -> NSButton {
        let button = NSButton()
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.image = NSImage(systemSymbolName: systemName, accessibilityDescription: nil)
        button.contentTintColor = DesignSystem.Colors.textTertiary.nsColor
        button.target = self
        button.action = action
        return button
    }

    @objc private func revealFile() { onReveal?() }
    @objc private func copyPath() { onCopy?() }
    @objc private func openInRightPane() { onOpenInRightPane?() }
}

final class FileListHeaderView: NSView {
    private let nameLabel = NSTextField(labelWithString: "NAME")
    private let dateLabel = NSTextField(labelWithString: "DATE MODIFIED")
    private let sizeLabel = NSTextField(labelWithString: "SIZE")
    private let pathLabel = NSTextField(labelWithString: "PATH")
    private var showsPath = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor

        let labels = [nameLabel, dateLabel, sizeLabel, pathLabel]
        for label in labels {
            label.font = DesignSystem.Typography.labelSmall.nsFont
            label.textColor = DesignSystem.Colors.textTertiary.nsColor
            addSubview(label)
        }
        pathLabel.isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        DesignSystem.Colors.surfaceBase.nsColor.setFill()
        dirtyRect.fill()

        let lineColor = DesignSystem.Colors.separator.nsColor
        lineColor.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        path.move(to: NSPoint(x: 0, y: 0.5))
        path.line(to: NSPoint(x: bounds.width, y: 0.5))
        path.stroke()
    }

    override func layout() {
        super.layout()
        let metrics = FileListLayoutMetrics(bounds: bounds, showsPath: showsPath, includeActions: false)
        nameLabel.frame = metrics.nameFrame
        dateLabel.frame = metrics.dateFrame
        sizeLabel.frame = metrics.sizeFrame
        pathLabel.frame = metrics.pathFrame
        pathLabel.isHidden = !showsPath
    }

    func setShowsPath(_ show: Bool) {
        showsPath = show
        needsLayout = true
        needsDisplay = true
    }
}

struct FileListLayoutMetrics {
    let bounds: CGRect
    let showsPath: Bool
    let includeActions: Bool

    let iconFrame: CGRect
    let nameFrame: CGRect
    let dateFrame: CGRect
    let sizeFrame: CGRect
    let pathFrame: CGRect
    let actionsFrame: CGRect

    init(bounds: CGRect, showsPath: Bool, includeActions: Bool) {
        self.bounds = bounds
        self.showsPath = showsPath
        self.includeActions = includeActions

        let leftPadding: CGFloat = 10
        let rightPadding: CGFloat = 10
        let iconSize: CGFloat = DesignSystem.Layout.iconSizeMedium
        let iconSpacing: CGFloat = 8
        let columnSpacing: CGFloat = 12
        let dateWidth: CGFloat = 140
        let sizeWidth: CGFloat = 90
        let pathWidth: CGFloat = showsPath ? 220 : 0
        let actionsWidth: CGFloat = includeActions ? 60 : 0

        var rightX = bounds.width - rightPadding
        if showsPath {
            let x = rightX - pathWidth
            pathFrame = CGRect(x: x, y: 0, width: pathWidth, height: bounds.height)
            rightX = x - columnSpacing
        } else {
            pathFrame = .zero
        }

        let sizeX = rightX - sizeWidth
        sizeFrame = CGRect(x: sizeX, y: 0, width: sizeWidth, height: bounds.height)
        rightX = sizeX - columnSpacing

        let dateX = rightX - dateWidth
        dateFrame = CGRect(x: dateX, y: 0, width: dateWidth, height: bounds.height)
        rightX = dateX - columnSpacing

        let actionsX = rightX - actionsWidth
        actionsFrame = CGRect(x: actionsX, y: 0, width: actionsWidth, height: bounds.height)
        rightX = actionsX - columnSpacing

        let iconX = leftPadding
        iconFrame = CGRect(x: iconX, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)

        let nameX = iconX + iconSize + iconSpacing
        let nameWidth = max(80, rightX - nameX)
        nameFrame = CGRect(x: nameX, y: 0, width: nameWidth, height: bounds.height)
    }
}

// MARK: - Delegate Protocol
protocol ModernFileListDelegate: AnyObject {
    func fileListDidChangeSelection(_ fileList: FileListViewProtocol)
    func fileList(_ fileList: FileListViewProtocol, didDoubleClickFile file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, didTriggerPreview file: FileMetadata)
    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol)
    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol)
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata)
    func fileList(_ fileList: FileListViewProtocol, didToggleFlattened enabled: Bool)
    func fileList(_ fileList: FileListViewProtocol, saveFlattenedSearch query: String, root: URL)
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata)
    // Drag & Drop
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool
}

extension ModernFileListDelegate {
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation { return [] }
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool { return false }
    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol) {}
    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol) {}
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata) {}
    func fileList(_ fileList: FileListViewProtocol, didToggleFlattened enabled: Bool) {}
    func fileList(_ fileList: FileListViewProtocol, saveFlattenedSearch query: String, root: URL) {}
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata) {}
}
