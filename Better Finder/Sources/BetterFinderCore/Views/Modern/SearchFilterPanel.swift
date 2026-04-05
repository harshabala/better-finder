import AppKit

struct SearchFilter {
    let rawValue: Int

    static let images = SearchFilter(rawValue: 1 << 0)
    static let documents = SearchFilter(rawValue: 1 << 1)
    static let code = SearchFilter(rawValue: 1 << 2)
    static let media = SearchFilter(rawValue: 1 << 3)
    static let archives = SearchFilter(rawValue: 1 << 4)

    static let today = SearchFilter(rawValue: 1 << 5)
    static let thisWeek = SearchFilter(rawValue: 1 << 6)
    static let thisMonth = SearchFilter(rawValue: 1 << 7)
    static let older = SearchFilter(rawValue: 1 << 8)

    static let tiny = SearchFilter(rawValue: 1 << 9)
    static let small = SearchFilter(rawValue: 1 << 10)
    static let medium = SearchFilter(rawValue: 1 << 11)
    static let large = SearchFilter(rawValue: 1 << 12)
    static let huge = SearchFilter(rawValue: 1 << 13)

    static func fromRawValue(_ rawValue: Int) -> SearchFilter {
        SearchFilter(rawValue: rawValue)
    }

    func contains(_ other: SearchFilter) -> Bool {
        (rawValue & other.rawValue) != 0
    }

    func inserting(_ other: SearchFilter) -> SearchFilter {
        SearchFilter(rawValue: rawValue | other.rawValue)
    }

    func removing(_ other: SearchFilter) -> SearchFilter {
        SearchFilter(rawValue: rawValue & ~other.rawValue)
    }

    var isEmpty: Bool { rawValue == 0 }

    var count: Int {
        var value = rawValue
        var count = 0
        while value != 0 {
            count += 1
            value &= value - 1
        }
        return count
    }
}

protocol SearchFilterPanelDelegate: AnyObject {
    func filterPanel(_ panel: SearchFilterPanel, didChangeFilters filters: SearchFilter)
}

final class SearchFilterPanel: NSView {

    weak var delegate: SearchFilterPanelDelegate?

    private var currentFilters = SearchFilter(rawValue: 0)
    private var isExpanded = false
    private let collapseHeight: CGFloat = 0
    private let expandedHeight: CGFloat = 120

    private let containerView = NSView()
    private let headerView = NSView()
    private let titleLabel = NSTextField(labelWithString: "Filters")
    private let toggleButton = NSButton()
    private let filterCountBadge = NSTextField(labelWithString: "")

    private let fileTypeSection = NSStackView()
    private let dateSection = NSStackView()
    private let sizeSection = NSStackView()

    private var fileTypeButtons: [Int: NSButton] = [:]
    private var dateButtons: [Int: NSButton] = [:]
    private var sizeButtons: [Int: NSButton] = [:]

    private var heightConstraint: NSLayoutConstraint?

    private static let imageExtensions = Set(["jpg", "jpeg", "png", "gif", "bmp", "tiff", "svg", "webp", "heic", "heif", "ico", "raw", "psd"])
    private static let documentExtensions = Set(["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "rtf", "odt", "ods", "odp", "pages", "numbers", "keynote"])
    private static let codeExtensions = Set(["swift", "m", "h", "c", "cpp", "java", "py", "js", "ts", "html", "css", "json", "xml", "yaml", "yml", "sh", "rb", "go", "rs", "php", "pl", "sql"])
    private static let mediaExtensions = Set(["mp3", "wav", "aac", "flac", "m4a", "mp4", "mov", "avi", "mkv", "wmv", "mpg", "mpeg", "m4v", "webm"])
    private static let archiveExtensions = Set(["zip", "tar", "gz", "bz2", "xz", "rar", "7z", "dmg", "pkg", "deb", "rpm"])

    private var hasSetupViews = false
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if !hasSetupViews {
            setupViews()
            hasSetupViews = true
        }
    }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.cgColor

        setupHeader()
        setupFilterSections()
        setupConstraints()

        heightConstraint = heightAnchor.constraint(equalToConstant: collapseHeight)
        heightConstraint?.isActive = true
    }

    private func setupHeader() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true
        addSubview(headerView)

        titleLabel.font = DesignSystem.Typography.bodySmall
        titleLabel.textColor = DesignSystem.Colors.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLabel)

        toggleButton.bezelStyle = .disclosure
        toggleButton.title = ""
        toggleButton.state = .off
        toggleButton.target = self
        toggleButton.action = #selector(toggleExpanded)
        toggleButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(toggleButton)

        filterCountBadge.font = DesignSystem.Typography.labelSmall
        filterCountBadge.textColor = .white
        filterCountBadge.backgroundColor = DesignSystem.Colors.primary
        filterCountBadge.isBordered = false
        filterCountBadge.isEditable = false
        filterCountBadge.drawsBackground = true
        filterCountBadge.alignment = .center
        filterCountBadge.wantsLayer = true
        filterCountBadge.layer?.cornerRadius = 6
        filterCountBadge.isHidden = true
        filterCountBadge.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(filterCountBadge)

        let clearButton = NSButton(title: "Clear", target: self, action: #selector(clearFilters))
        clearButton.bezelStyle = .inline
        clearButton.isBordered = false
        clearButton.font = DesignSystem.Typography.captionMedium
        clearButton.contentTintColor = DesignSystem.Colors.primary
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.target = self
        clearButton.action = #selector(clearFilters)
        headerView.addSubview(clearButton)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 28),

            toggleButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 8),
            toggleButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: toggleButton.trailingAnchor, constant: 4),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -8),
            clearButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            filterCountBadge.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -8),
            filterCountBadge.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            filterCountBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            filterCountBadge.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    private func setupFilterSections() {
        let mainStack = NSStackView()
        mainStack.orientation = .horizontal
        mainStack.spacing = 24
        mainStack.distribution = .fill
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.isHidden = true
        containerView.addSubview(mainStack)

        let typeSection = createSection(title: "File Type", buttons: createFileTypeButtons())
        let dateSection = createSection(title: "Date", buttons: createDateButtons())
        let sizeSection = createSection(title: "Size", buttons: createSizeButtons())

        mainStack.addArrangedSubview(typeSection)
        mainStack.addArrangedSubview(dateSection)
        mainStack.addArrangedSubview(sizeSection)

        NSLayoutConstraint.activate([
            containerView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            containerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            mainStack.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 8),
            mainStack.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 32),
            mainStack.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -16)
        ])

        self.fileTypeSection.isHidden = true
        self.dateSection.isHidden = true
        self.sizeSection.isHidden = true
    }

    private func createSection(title: String, buttons: [NSButton]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = DesignSystem.Typography.labelMedium
        titleLabel.textColor = DesignSystem.Colors.textSecondary
        stack.addArrangedSubview(titleLabel)

        let buttonsStack = NSStackView()
        buttonsStack.orientation = .horizontal
        buttonsStack.spacing = 8
        for button in buttons {
            buttonsStack.addArrangedSubview(button)
        }
        stack.addArrangedSubview(buttonsStack)

        return stack
    }

    private func createFileTypeButtons() -> [NSButton] {
        let types: [(String, Int)] = [
            ("Images", SearchFilter.images.rawValue),
            ("Documents", SearchFilter.documents.rawValue),
            ("Code", SearchFilter.code.rawValue),
            ("Media", SearchFilter.media.rawValue),
            ("Archives", SearchFilter.archives.rawValue)
        ]

        return types.map { title, rawValue in
            let button = createFilterButton(title: title)
            button.tag = rawValue
            fileTypeButtons[rawValue] = button
            return button
        }
    }

    private func createDateButtons() -> [NSButton] {
        let types: [(String, Int)] = [
            ("Today", SearchFilter.today.rawValue),
            ("This Week", SearchFilter.thisWeek.rawValue),
            ("This Month", SearchFilter.thisMonth.rawValue),
            ("Older", SearchFilter.older.rawValue)
        ]

        return types.map { title, rawValue in
            let button = createFilterButton(title: title)
            button.tag = rawValue
            dateButtons[rawValue] = button
            return button
        }
    }

    private func createSizeButtons() -> [NSButton] {
        let types: [(String, Int)] = [
            ("Tiny", SearchFilter.tiny.rawValue),
            ("Small", SearchFilter.small.rawValue),
            ("Medium", SearchFilter.medium.rawValue),
            ("Large", SearchFilter.large.rawValue),
            ("Huge", SearchFilter.huge.rawValue)
        ]

        return types.map { title, rawValue in
            let button = createFilterButton(title: title)
            button.tag = rawValue
            sizeButtons[rawValue] = button
            return button
        }
    }

    private func createFilterButton(title: String) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(filterButtonClicked(_:)))
        button.bezelStyle = .rounded
        button.setButtonType(.toggle)
        button.controlSize = .small
        return button
    }

    private func setupConstraints() {
    }

    @objc private func toggleExpanded() {
        isExpanded.toggle()
        toggleButton.state = isExpanded ? .on : .off

        if DesignSystem.prefersReducedMotion() {
            heightConstraint?.constant = isExpanded ? expandedHeight : collapseHeight
            containerView.subviews.first?.isHidden = !isExpanded
            layoutSubtreeIfNeeded()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = isExpanded ? CAMediaTimingFunction(name: .easeOut) : CAMediaTimingFunction(name: .easeIn)
            context.allowsImplicitAnimation = true
            heightConstraint?.constant = isExpanded ? expandedHeight : collapseHeight
            containerView.subviews.first?.isHidden = !isExpanded
            layoutSubtreeIfNeeded()
        }
    }

    @objc private func filterButtonClicked(_ sender: NSButton) {
        let filter = SearchFilter(rawValue: sender.tag)

        if sender.state == .on {
            currentFilters = currentFilters.inserting(filter)
        } else {
            currentFilters = currentFilters.removing(filter)
        }

        updateFilterCount()
        delegate?.filterPanel(self, didChangeFilters: currentFilters)
    }

    @objc private func clearFilters() {
        currentFilters = SearchFilter(rawValue: 0)

        for (_, button) in fileTypeButtons { button.state = .off }
        for (_, button) in dateButtons { button.state = .off }
        for (_, button) in sizeButtons { button.state = .off }

        updateFilterCount()
        delegate?.filterPanel(self, didChangeFilters: currentFilters)
    }

    private func updateFilterCount() {
        let count = currentFilters.count
        if count > 0 {
            filterCountBadge.stringValue = " \(count) "
            filterCountBadge.isHidden = false
        } else {
            filterCountBadge.isHidden = true
        }
    }

    func matchesFilter(_ file: FileMetadata) -> Bool {
        guard !currentFilters.isEmpty else { return true }

        if let typeMatch = matchesFileType(file), !typeMatch { return false }
        if let dateMatch = matchesDate(file), !dateMatch { return false }
        if let sizeMatch = matchesSize(file), !sizeMatch { return false }

        return true
    }

    // Bit layout:  bits 0–4  = file type filters (0x1F)
    //              bits 5–8  = date filters      (0x1E0)
    //              bits 9–13 = size filters       (0x3E00)
    private static let fileTypeMask = 0x1F
    private static let dateMask     = 0x1E0
    private static let sizeMask     = 0x3E00

    private func matchesFileType(_ file: FileMetadata) -> Bool? {
        let fileTypeFilters = currentFilters.rawValue & Self.fileTypeMask
        guard fileTypeFilters != 0 else { return nil }

        let ext = file.url.pathExtension.lowercased()

        if (fileTypeFilters & SearchFilter.images.rawValue) != 0 && Self.imageExtensions.contains(ext) { return true }
        if (fileTypeFilters & SearchFilter.documents.rawValue) != 0 && Self.documentExtensions.contains(ext) { return true }
        if (fileTypeFilters & SearchFilter.code.rawValue) != 0 && Self.codeExtensions.contains(ext) { return true }
        if (fileTypeFilters & SearchFilter.media.rawValue) != 0 && Self.mediaExtensions.contains(ext) { return true }
        if (fileTypeFilters & SearchFilter.archives.rawValue) != 0 && Self.archiveExtensions.contains(ext) { return true }

        return false
    }

    private func matchesDate(_ file: FileMetadata) -> Bool? {
        let dateFilters = currentFilters.rawValue & Self.dateMask
        guard dateFilters != 0 else { return nil }

        let now = Date()
        let calendar = Calendar.current
        let modDate = file.modificationDate

        if (dateFilters & SearchFilter.today.rawValue) != 0 {
            if calendar.isDateInToday(modDate) { return true }
        }
        if (dateFilters & SearchFilter.thisWeek.rawValue) != 0 {
            let weekAgo = calendar.date(byAdding: .day, value: -7, to: now)!
            if modDate >= weekAgo && modDate < now { return true }
        }
        if (dateFilters & SearchFilter.thisMonth.rawValue) != 0 {
            let monthAgo = calendar.date(byAdding: .month, value: -1, to: now)!
            if modDate >= monthAgo && modDate < now { return true }
        }
        if (dateFilters & SearchFilter.older.rawValue) != 0 {
            let monthAgo = calendar.date(byAdding: .month, value: -1, to: now)!
            if modDate < monthAgo { return true }
        }

        return false
    }

    private func matchesSize(_ file: FileMetadata) -> Bool? {
        let sizeFilters = currentFilters.rawValue & Self.sizeMask
        guard sizeFilters != 0 else { return nil }

        let sizeKB = Double(file.size) / 1024

        if (sizeFilters & SearchFilter.tiny.rawValue) != 0 && sizeKB < 10 { return true }
        if (sizeFilters & SearchFilter.small.rawValue) != 0 && sizeKB >= 10 && sizeKB < 100 { return true }
        if (sizeFilters & SearchFilter.medium.rawValue) != 0 && sizeKB >= 100 && sizeKB < 1024 { return true }
        if (sizeFilters & SearchFilter.large.rawValue) != 0 && sizeKB >= 1024 && sizeKB < 10240 { return true }
        if (sizeFilters & SearchFilter.huge.rawValue) != 0 && sizeKB >= 10240 { return true }

        return false
    }

    func applyFilters(to files: [FileMetadata]) -> [FileMetadata] {
        guard !currentFilters.isEmpty else { return files }
        return files.filter { matchesFilter($0) }
    }

    var activeFilterCount: Int {
        currentFilters.count
    }

    var hasActiveFilters: Bool {
        !currentFilters.isEmpty
    }
}
