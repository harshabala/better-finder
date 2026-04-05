import AppKit

public protocol SuggestionReviewPanelDelegate: AnyObject {
    func suggestionReviewPanel(_ panel: SuggestionReviewPanel, didAccept suggestion: OrganizationSuggestion)
    func suggestionReviewPanel(_ panel: SuggestionReviewPanel, didIgnore suggestion: OrganizationSuggestion)
    func suggestionReviewPanel(_ panel: SuggestionReviewPanel, didAcceptAll suggestions: [OrganizationSuggestion])
    func suggestionReviewPanel(_ panel: SuggestionReviewPanel, didIgnoreAll suggestions: [OrganizationSuggestion])
    func suggestionReviewPanelDidRequestAnalyze(_ panel: SuggestionReviewPanel, directory: URL)
}

public final class SuggestionReviewPanel: NSPanel {

    public weak var panelDelegate: SuggestionReviewPanelDelegate?

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let headerView = NSView()
    private let titleLabel = NSTextField(labelWithString: "AI File Organization Suggestions")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let analyzeButton = NSButton(title: "Analyze Folder...", target: nil, action: nil)
    private let acceptAllButton = NSButton(title: "Accept All", target: nil, action: nil)
    private let ignoreAllButton = NSButton(title: "Ignore All", target: nil, action: nil)
    private let emptyStateLabel = NSTextField(labelWithString: "Click 'Analyze Folder' to get AI suggestions")
    private let confidenceFilter = NSTextField(labelWithString: "Min Confidence:")
    private let confidenceSlider = NSSlider()

    private var suggestions: [OrganizationSuggestion] = []
    private var filteredSuggestions: [OrganizationSuggestion] = []
    private var minConfidence: Double = 0.5

    public var currentDirectory: URL?

    public convenience init() {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        setupPanel()
    }

    private func setupPanel() {
        title = "AI File Organization"
        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = false
        center()

        setupViews()
    }

    private func setupViews() {
        guard let contentView = contentView else { return }

        setupHeader(into: contentView)
        setupConfidenceFilter(into: contentView)
        setupTableView(into: contentView)
        setupEmptyState(into: contentView)
        setupConstraints(contentView: contentView)
    }

    private func setupHeader(into contentView: NSView) {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true
        headerView.layer?.backgroundColor = DesignSystem.Colors.background.cgColor
        contentView.addSubview(headerView)

        titleLabel.font = DesignSystem.Typography.bodyLarge
        titleLabel.textColor = DesignSystem.Colors.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLabel)

        subtitleLabel.font = DesignSystem.Typography.captionMedium
        subtitleLabel.textColor = DesignSystem.Colors.textSecondary
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(subtitleLabel)

        analyzeButton.bezelStyle = .rounded
        analyzeButton.target = self
        analyzeButton.action = #selector(analyzeButtonTapped)
        analyzeButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(analyzeButton)

        acceptAllButton.bezelStyle = .rounded
        acceptAllButton.target = self
        acceptAllButton.action = #selector(acceptAllButtonTapped)
        acceptAllButton.isEnabled = false
        acceptAllButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(acceptAllButton)

        ignoreAllButton.bezelStyle = .rounded
        ignoreAllButton.target = self
        ignoreAllButton.action = #selector(ignoreAllButtonTapped)
        ignoreAllButton.isEnabled = false
        ignoreAllButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(ignoreAllButton)
    }

    private func setupConfidenceFilter(into contentView: NSView) {
        confidenceFilter.font = DesignSystem.Typography.captionMedium
        confidenceFilter.textColor = DesignSystem.Colors.textSecondary
        confidenceFilter.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(confidenceFilter)

        confidenceSlider.minValue = 0
        confidenceSlider.maxValue = 1
        confidenceSlider.doubleValue = 0.5
        confidenceSlider.target = self
        confidenceSlider.action = #selector(confidenceSliderChanged)
        confidenceSlider.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(confidenceSlider)
    }

    private func setupTableView(into contentView: NSView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        contentView.addSubview(scrollView)

        tableView.delegate = self
        tableView.dataSource = self
        tableView.headerView = nil
        tableView.rowHeight = 60
        tableView.selectionHighlightStyle = .regular
        tableView.allowsMultipleSelection = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SuggestionColumn"))
        column.width = 560
        tableView.addTableColumn(column)

        scrollView.documentView = tableView
    }

    private func setupEmptyState(into contentView: NSView) {
        emptyStateLabel.font = DesignSystem.Typography.bodyMedium
        emptyStateLabel.textColor = DesignSystem.Colors.textSecondary
        emptyStateLabel.alignment = .center
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateLabel.isHidden = true
        contentView.addSubview(emptyStateLabel)
    }

    private func setupConstraints(contentView: NSView) {
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 60),

            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 16),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 16),

            ignoreAllButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            ignoreAllButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -16),

            acceptAllButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            acceptAllButton.trailingAnchor.constraint(equalTo: ignoreAllButton.leadingAnchor, constant: -8),

            analyzeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            analyzeButton.trailingAnchor.constraint(equalTo: acceptAllButton.leadingAnchor, constant: -16),

            confidenceFilter.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            confidenceFilter.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 8),

            confidenceSlider.leadingAnchor.constraint(equalTo: confidenceFilter.trailingAnchor, constant: 8),
            confidenceSlider.centerYAnchor.constraint(equalTo: confidenceFilter.centerYAnchor),
            confidenceSlider.widthAnchor.constraint(equalToConstant: 150),

            scrollView.topAnchor.constraint(equalTo: confidenceFilter.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),

            emptyStateLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
    }

    public func updateSuggestions(_ newSuggestions: [OrganizationSuggestion]) {
        suggestions = newSuggestions
        applyFilters()
        updateUI()
    }

    private func applyFilters() {
        filteredSuggestions = suggestions.filter { $0.confidence >= minConfidence }
    }

    private func updateUI() {
        let hasSuggestions = !filteredSuggestions.isEmpty
        scrollView.isHidden = !hasSuggestions
        emptyStateLabel.isHidden = hasSuggestions

        acceptAllButton.isEnabled = hasSuggestions
        ignoreAllButton.isEnabled = hasSuggestions

        subtitleLabel.stringValue = "\(filteredSuggestions.count) suggestion\(filteredSuggestions.count == 1 ? "" : "s")"
        tableView.reloadData()
    }

    @objc private func analyzeButtonTapped() {
        guard let directory = currentDirectory else { return }
        panelDelegate?.suggestionReviewPanelDidRequestAnalyze(self, directory: directory)
    }

    @objc private func acceptAllButtonTapped() {
        panelDelegate?.suggestionReviewPanel(self, didAcceptAll: filteredSuggestions)
        suggestions.removeAll()
        applyFilters()
        updateUI()
    }

    @objc private func ignoreAllButtonTapped() {
        panelDelegate?.suggestionReviewPanel(self, didIgnoreAll: filteredSuggestions)
        suggestions.removeAll()
        applyFilters()
        updateUI()
    }

    @objc private func confidenceSliderChanged() {
        minConfidence = confidenceSlider.doubleValue
        applyFilters()
        updateUI()
    }
}

extension SuggestionReviewPanel: NSTableViewDataSource {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        filteredSuggestions.count
    }
}

extension SuggestionReviewPanel: NSTableViewDelegate {
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let suggestion = filteredSuggestions[row]

        let cellView = SuggestionCellView()
        cellView.configure(with: suggestion)
        cellView.onAccept = { [weak self] in
            guard let self = self else { return }
            self.panelDelegate?.suggestionReviewPanel(self, didAccept: suggestion)
            if let index = self.suggestions.firstIndex(where: { $0.id == suggestion.id }) {
                self.suggestions.remove(at: index)
            }
            self.applyFilters()
            self.updateUI()
        }
        cellView.onIgnore = { [weak self] in
            guard let self = self else { return }
            self.panelDelegate?.suggestionReviewPanel(self, didIgnore: suggestion)
            if let index = self.suggestions.firstIndex(where: { $0.id == suggestion.id }) {
                self.suggestions.remove(at: index)
            }
            self.applyFilters()
            self.updateUI()
        }
        return cellView
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        68
    }
}

final class SuggestionCellView: NSTableCellView {

    var onAccept: (() -> Void)?
    var onIgnore: (() -> Void)?

    private let sourceLabel = NSTextField(labelWithString: "")
    private let destinationLabel = NSTextField(labelWithString: "")
    private let reasonLabel = NSTextField(labelWithString: "")
    private let confidenceBadge = NSTextField(labelWithString: "")
    private let categoryBadge = NSTextField(labelWithString: "")
    private let acceptButton = NSButton(title: "Accept", target: nil, action: nil)
    private let ignoreButton = NSButton(title: "Ignore", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        sourceLabel.font = DesignSystem.Typography.bodySmall
        sourceLabel.textColor = DesignSystem.Colors.textPrimary
        sourceLabel.lineBreakMode = .byTruncatingMiddle
        sourceLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sourceLabel)

        let arrowLabel = NSTextField(labelWithString: "→")
        arrowLabel.font = DesignSystem.Typography.bodySmall
        arrowLabel.textColor = DesignSystem.Colors.textSecondary
        arrowLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(arrowLabel)

        destinationLabel.font = DesignSystem.Typography.bodySmall
        destinationLabel.textColor = DesignSystem.Colors.textSecondary
        destinationLabel.lineBreakMode = .byTruncatingMiddle
        destinationLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(destinationLabel)

        reasonLabel.font = DesignSystem.Typography.labelSmall
        reasonLabel.textColor = DesignSystem.Colors.textTertiary
        reasonLabel.lineBreakMode = .byTruncatingTail
        reasonLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(reasonLabel)

        confidenceBadge.font = NSFont.systemFont(ofSize: 9, weight: .medium)
        confidenceBadge.textColor = .white
        confidenceBadge.backgroundColor = DesignSystem.Colors.primary
        confidenceBadge.isBordered = false
        confidenceBadge.drawsBackground = true
        confidenceBadge.wantsLayer = true
        confidenceBadge.layer?.cornerRadius = 4
        confidenceBadge.alignment = .center
        confidenceBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(confidenceBadge)

        categoryBadge.font = NSFont.systemFont(ofSize: 9, weight: .medium)
        categoryBadge.textColor = DesignSystem.Colors.textSecondary
        categoryBadge.backgroundColor = .quaternaryLabelColor
        categoryBadge.isBordered = false
        categoryBadge.drawsBackground = true
        categoryBadge.wantsLayer = true
        categoryBadge.layer?.cornerRadius = 4
        categoryBadge.alignment = .center
        categoryBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(categoryBadge)

        acceptButton.bezelStyle = .rounded
        acceptButton.controlSize = .small
        acceptButton.target = self
        acceptButton.action = #selector(acceptTapped)
        acceptButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(acceptButton)

        ignoreButton.bezelStyle = .rounded
        ignoreButton.controlSize = .small
        ignoreButton.target = self
        ignoreButton.action = #selector(ignoreTapped)
        ignoreButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ignoreButton)

        NSLayoutConstraint.activate([
            sourceLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            sourceLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            sourceLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 200),

            arrowLabel.centerYAnchor.constraint(equalTo: sourceLabel.centerYAnchor),
            arrowLabel.leadingAnchor.constraint(equalTo: sourceLabel.trailingAnchor, constant: 4),

            destinationLabel.centerYAnchor.constraint(equalTo: sourceLabel.centerYAnchor),
            destinationLabel.leadingAnchor.constraint(equalTo: arrowLabel.trailingAnchor, constant: 4),
            destinationLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 200),

            confidenceBadge.topAnchor.constraint(equalTo: sourceLabel.bottomAnchor, constant: 6),
            confidenceBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            confidenceBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 50),
            confidenceBadge.heightAnchor.constraint(equalToConstant: 16),

            categoryBadge.centerYAnchor.constraint(equalTo: confidenceBadge.centerYAnchor),
            categoryBadge.leadingAnchor.constraint(equalTo: confidenceBadge.trailingAnchor, constant: 6),
            categoryBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
            categoryBadge.heightAnchor.constraint(equalToConstant: 16),

            reasonLabel.centerYAnchor.constraint(equalTo: confidenceBadge.centerYAnchor),
            reasonLabel.leadingAnchor.constraint(equalTo: categoryBadge.trailingAnchor, constant: 8),
            reasonLabel.trailingAnchor.constraint(lessThanOrEqualTo: acceptButton.leadingAnchor, constant: -8),

            ignoreButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            ignoreButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            ignoreButton.widthAnchor.constraint(equalToConstant: 60),

            acceptButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            acceptButton.trailingAnchor.constraint(equalTo: ignoreButton.leadingAnchor, constant: -6),
            acceptButton.widthAnchor.constraint(equalToConstant: 60),

            bottomAnchor.constraint(greaterThanOrEqualTo: reasonLabel.bottomAnchor, constant: 8)
        ])
    }

    func configure(with suggestion: OrganizationSuggestion) {
        sourceLabel.stringValue = suggestion.sourceURL.lastPathComponent
        destinationLabel.stringValue = suggestion.suggestedDestination.lastPathComponent
        reasonLabel.stringValue = suggestion.reason

        confidenceBadge.stringValue = " \(Int(suggestion.confidence * 100))% "
        confidenceBadge.layer?.backgroundColor = confidenceColor(for: suggestion.confidence).cgColor

        categoryBadge.stringValue = " \(suggestion.category.rawValue) "
    }

    private func confidenceColor(for confidence: Double) -> NSColor {
        if confidence >= 0.8 {
            return .systemGreen
        } else if confidence >= 0.6 {
            return .systemBlue
        } else {
            return .systemOrange
        }
    }

    @objc private func acceptTapped() {
        onAccept?()
    }

    @objc private func ignoreTapped() {
        onIgnore?()
    }
}