import AppKit
import Combine

// MARK: - Sentinel URL

extension URL {
    static let myComputer = URL(string: "betterfinder://my-computer")!
}

// MARK: - HomepageDelegate

protocol HomepageDelegate: AnyObject {
    func homepage(_ controller: HomepageViewController, didSelectURL url: URL)
}

// MARK: - HomepageViewController

public final class HomepageViewController: NSViewController {

    weak var delegate: HomepageDelegate?

    private var refreshTimer: DispatchSourceTimer?
    private var recentsObserver: NSObjectProtocol?

    // Section views that need refreshing
    private var statsHeaderView: NSStackView?
    private var storageStackView: NSStackView?
    private var recentsStackView: NSStackView?
    private var suggestionsStackView: NSStackView?

    // MARK: - Lifecycle

    public override func loadView() {
        let root = NSView()
        root.wantsLayer = true

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        let clipView = NSClipView()
        clipView.drawsBackground = false
        scrollView.contentView = clipView

        let contentView = NSView()
        contentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = contentView

        // Main vertical stack
        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .centerX
        mainStack.spacing = DesignSystem.Spacing.xl
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.edgeInsets = NSEdgeInsets(top: 40, left: 40, bottom: 40, right: 40)
        contentView.addSubview(mainStack)

        // Build sections
        let stats = SystemStatsManager.shared.gatherStats()

        let header = buildHeader(stats: stats)
        statsHeaderView = header
        mainStack.addArrangedSubview(header)

        mainStack.addArrangedSubview(buildSectionSeparator())

        mainStack.addArrangedSubview(buildSectionLabel("Quick Access"))
        mainStack.addArrangedSubview(buildQuickAccess())

        mainStack.addArrangedSubview(buildSectionSeparator())

        mainStack.addArrangedSubview(buildSectionLabel("Recent Locations"))
        let recents = buildRecents()
        recentsStackView = recents
        mainStack.addArrangedSubview(recents)

        mainStack.addArrangedSubview(buildSectionSeparator())

        mainStack.addArrangedSubview(buildSectionLabel("Storage"))
        let storage = buildStorage(disks: stats.disk)
        storageStackView = storage
        mainStack.addArrangedSubview(storage)

        if !stats.suggestions.isEmpty {
            mainStack.addArrangedSubview(buildSectionSeparator())
            mainStack.addArrangedSubview(buildSectionLabel("Optimization Suggestions"))
            let suggestions = buildSuggestions(stats.suggestions)
            suggestionsStackView = suggestions
            mainStack.addArrangedSubview(suggestions)
        }

        // Layout
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            mainStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mainStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            mainStack.widthAnchor.constraint(lessThanOrEqualToConstant: 700),
            mainStack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
        ])

        view = root
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        startRefreshTimer()

        recentsObserver = NotificationCenter.default.addObserver(
            forName: .recentLocationsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshRecents()
        }
    }

    public override func viewDidDisappear() {
        super.viewDidDisappear()
        stopRefreshTimer()

        if let observer = recentsObserver {
            NotificationCenter.default.removeObserver(observer)
            recentsObserver = nil
        }
    }

    // MARK: - Header

    private func buildHeader(stats: SystemStats) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = DesignSystem.Spacing.xs

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: "Computer")
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 48, weight: .thin)
        icon.contentTintColor = DesignSystem.Colors.primary
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        stack.addArrangedSubview(icon)

        let nameLabel = NSTextField(labelWithString: stats.machineName)
        nameLabel.font = DesignSystem.Typography.display
        nameLabel.textColor = DesignSystem.Colors.textPrimary
        nameLabel.alignment = .center
        stack.addArrangedSubview(nameLabel)

        let detailLabel = NSTextField(labelWithString: "\(stats.osVersion)  ·  Up \(stats.uptime)")
        detailLabel.font = DesignSystem.Typography.bodyMedium
        detailLabel.textColor = DesignSystem.Colors.textSecondary
        detailLabel.alignment = .center
        stack.addArrangedSubview(detailLabel)

        return stack
    }

    // MARK: - Quick Access

    private func buildQuickAccess() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = DesignSystem.Spacing.lg
        stack.distribution = .fillEqually

        let items: [(String, String, URL)] = [
            ("folder", "Desktop", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")),
            ("doc.text", "Documents", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")),
            ("arrow.down.circle", "Downloads", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")),
            ("app.dashed", "Applications", URL(fileURLWithPath: "/Applications")),
            ("house", "Home", FileManager.default.homeDirectoryForCurrentUser),
        ]

        for (iconName, title, url) in items {
            let button = QuickAccessButton(iconName: iconName, title: title, url: url) { [weak self] selectedURL in
                guard let self else { return }
                self.delegate?.homepage(self, didSelectURL: selectedURL)
            }
            stack.addArrangedSubview(button)
        }

        return stack
    }

    // MARK: - Recents

    private func buildRecents() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.xs

        populateRecents(into: stack)
        return stack
    }

    private func populateRecents(into stack: NSStackView) {
        // Remove old views
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let recents = RecentLocationsManager.shared.recentLocations

        if recents.isEmpty {
            let empty = NSTextField(labelWithString: "No recent locations")
            empty.font = DesignSystem.Typography.bodySmall
            empty.textColor = DesignSystem.Colors.textTertiary
            stack.addArrangedSubview(empty)
            return
        }

        for url in recents.prefix(6) {
            let row = makeClickableRow(
                iconName: "folder",
                title: url.lastPathComponent,
                subtitle: abbreviatePath(url.path),
                url: url
            )
            stack.addArrangedSubview(row)
        }
    }

    private func refreshRecents() {
        guard let stack = recentsStackView else { return }
        populateRecents(into: stack)
    }

    // MARK: - Storage

    private func buildStorage(disks: [DiskUsage]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.md

        populateStorage(into: stack, disks: disks)
        return stack
    }

    private func populateStorage(into stack: NSStackView, disks: [DiskUsage]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for disk in disks {
            let row = NSStackView()
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = DesignSystem.Spacing.xs

            // Volume name + usage text
            let titleRow = NSStackView()
            titleRow.orientation = .horizontal
            titleRow.spacing = DesignSystem.Spacing.sm

            let nameLabel = NSTextField(labelWithString: disk.volumeName)
            nameLabel.font = DesignSystem.Typography.headingMedium
            nameLabel.textColor = DesignSystem.Colors.textPrimary
            titleRow.addArrangedSubview(nameLabel)

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            titleRow.addArrangedSubview(spacer)

            let usageLabel = NSTextField(labelWithString: "\(disk.usedFormatted) used of \(disk.totalFormatted)  ·  \(disk.freeFormatted) free")
            usageLabel.font = DesignSystem.Typography.bodySmall
            usageLabel.textColor = DesignSystem.Colors.textSecondary
            titleRow.addArrangedSubview(usageLabel)

            titleRow.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(titleRow)

            // Usage bar
            let barContainer = NSView()
            barContainer.wantsLayer = true
            barContainer.layer?.backgroundColor = DesignSystem.Colors.surfaceHover.cgColor
            barContainer.layer?.cornerRadius = DesignSystem.Radius.sm
            barContainer.translatesAutoresizingMaskIntoConstraints = false

            let barFill = NSView()
            barFill.wantsLayer = true
            barFill.layer?.cornerRadius = DesignSystem.Radius.sm
            barFill.translatesAutoresizingMaskIntoConstraints = false
            barContainer.addSubview(barFill)

            // Color based on usage
            let fraction = disk.usedFraction
            if fraction > 0.9 {
                barFill.layer?.backgroundColor = NSColor.systemRed.cgColor
            } else if fraction > 0.75 {
                barFill.layer?.backgroundColor = NSColor.systemOrange.cgColor
            } else {
                barFill.layer?.backgroundColor = DesignSystem.Colors.primary.cgColor
            }

            NSLayoutConstraint.activate([
                barContainer.heightAnchor.constraint(equalToConstant: 8),
                barFill.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor),
                barFill.topAnchor.constraint(equalTo: barContainer.topAnchor),
                barFill.bottomAnchor.constraint(equalTo: barContainer.bottomAnchor),
                barFill.widthAnchor.constraint(equalTo: barContainer.widthAnchor, multiplier: CGFloat(min(fraction, 1.0))),
            ])

            row.addArrangedSubview(barContainer)

            // Make title row and bar fill the width
            titleRow.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
            barContainer.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true

            row.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    // MARK: - Suggestions

    private func buildSuggestions(_ suggestions: [OptimizationSuggestion]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.Spacing.sm

        for suggestion in suggestions {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = DesignSystem.Spacing.md
            row.alignment = .centerY

            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: suggestion.iconName, accessibilityDescription: suggestion.title)
            icon.contentTintColor = DesignSystem.Colors.primary
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
            row.addArrangedSubview(icon)

            let textStack = NSStackView()
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 2

            let titleLabel = NSTextField(labelWithString: suggestion.title)
            titleLabel.font = DesignSystem.Typography.bodyMedium
            titleLabel.textColor = DesignSystem.Colors.textPrimary
            textStack.addArrangedSubview(titleLabel)

            let detailLabel = NSTextField(labelWithString: "\(suggestion.detail) (\(suggestion.estimatedFormatted))")
            detailLabel.font = DesignSystem.Typography.bodySmall
            detailLabel.textColor = DesignSystem.Colors.textSecondary
            textStack.addArrangedSubview(detailLabel)

            textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(textStack)

            let actionButton = NSButton(title: "Clean", target: nil, action: nil)
            actionButton.bezelStyle = .rounded
            actionButton.controlSize = .small
            let capturedAction = suggestion.action
            actionButton.target = self
            actionButton.tag = stack.arrangedSubviews.count
            // Store action closures
            objc_setAssociatedObject(actionButton, &AssociatedKeys.actionClosure, capturedAction, .OBJC_ASSOCIATION_RETAIN)
            actionButton.action = #selector(suggestionButtonClicked(_:))
            row.addArrangedSubview(actionButton)

            row.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        return stack
    }

    @objc private func suggestionButtonClicked(_ sender: NSButton) {
        guard let action = objc_getAssociatedObject(sender, &AssociatedKeys.actionClosure) as? () -> Void else { return }

        let alert = NSAlert()
        alert.messageText = "Are you sure?"
        alert.informativeText = "This action will permanently delete files."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Proceed")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            action()
            // Refresh after action
            refreshStats()
        }
    }

    // MARK: - Helpers

    private func buildSectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = DesignSystem.Typography.headingLarge
        label.textColor = DesignSystem.Colors.textPrimary
        return label
    }

    private func buildSectionSeparator() -> NSBox {
        let separator = NSBox()
        separator.boxType = .separator
        return separator
    }

    private func makeClickableRow(iconName: String, title: String, subtitle: String, url: URL) -> NSView {
        let button = NSButton()
        button.isBordered = false
        button.bezelStyle = .inline
        button.title = ""
        button.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = DesignSystem.Spacing.sm
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: iconName, accessibilityDescription: title)
        icon.contentTintColor = DesignSystem.Colors.primary
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
        stack.addArrangedSubview(icon)

        let nameLabel = NSTextField(labelWithString: title)
        nameLabel.font = DesignSystem.Typography.bodyMedium
        nameLabel.textColor = DesignSystem.Colors.textPrimary
        stack.addArrangedSubview(nameLabel)

        let pathLabel = NSTextField(labelWithString: subtitle)
        pathLabel.font = DesignSystem.Typography.bodySmall
        pathLabel.textColor = DesignSystem.Colors.textTertiary
        stack.addArrangedSubview(pathLabel)

        let container = HoverRowView(url: url) { [weak self] selectedURL in
            guard let self else { return }
            self.delegate?.homepage(self, didSelectURL: selectedURL)
        }
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: DesignSystem.Spacing.sm),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -DesignSystem.Spacing.sm),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: DesignSystem.Spacing.xs),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -DesignSystem.Spacing.xs),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
        ])

        return container
    }

    private func abbreviatePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    // MARK: - Refresh

    private func startRefreshTimer() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 30, repeating: 30)
        timer.setEventHandler { [weak self] in
            self?.refreshStats()
        }
        timer.resume()
        refreshTimer = timer
    }

    private func stopRefreshTimer() {
        refreshTimer?.cancel()
        refreshTimer = nil
    }

    private func refreshStats() {
        let stats = SystemStatsManager.shared.gatherStats()

        // Refresh header
        if let header = statsHeaderView {
            let views = header.arrangedSubviews
            if views.count >= 3 {
                if let nameLabel = views[1] as? NSTextField {
                    nameLabel.stringValue = stats.machineName
                }
                if let detailLabel = views[2] as? NSTextField {
                    detailLabel.stringValue = "\(stats.osVersion)  ·  Up \(stats.uptime)"
                }
            }
        }

        // Refresh storage
        if let storage = storageStackView {
            populateStorage(into: storage, disks: stats.disk)
        }
    }
}

// MARK: - Quick Access Button

private final class QuickAccessButton: NSView {
    private let url: URL
    private let action: (URL) -> Void

    init(iconName: String, title: String, url: URL, action: @escaping (URL) -> Void) {
        self.url = url
        self.action = action
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.lg

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = DesignSystem.Spacing.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: iconName, accessibilityDescription: title)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
        icon.contentTintColor = DesignSystem.Colors.primary
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 36).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 36).isActive = true
        stack.addArrangedSubview(icon)

        let label = NSTextField(labelWithString: title)
        label.font = DesignSystem.Typography.bodySmall
        label.textColor = DesignSystem.Colors.textSecondary
        label.alignment = .center
        stack.addArrangedSubview(label)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: DesignSystem.Spacing.sm),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -DesignSystem.Spacing.sm),
            heightAnchor.constraint(equalToConstant: 90),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
        ])

        // Click gesture
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        addGestureRecognizer(click)

        // Tracking area for hover
        let trackingArea = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(trackingArea)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func clicked() { action(url) }

    override func mouseEntered(with event: NSEvent) {
        if DesignSystem.prefersReducedMotion() { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DesignSystem.Animation.fast
            animator().layer?.backgroundColor = DesignSystem.Colors.surfaceHover.cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        if DesignSystem.prefersReducedMotion() { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DesignSystem.Animation.fast
            animator().layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

// MARK: - Hover Row View

private final class HoverRowView: NSView {
    private let url: URL
    private let action: (URL) -> Void

    init(url: URL, action: @escaping (URL) -> Void) {
        self.url = url
        self.action = action
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = DesignSystem.Radius.sm

        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        addGestureRecognizer(click)

        let trackingArea = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(trackingArea)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func clicked() { action(url) }

    override func mouseEntered(with event: NSEvent) {
        if DesignSystem.prefersReducedMotion() { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DesignSystem.Animation.fast
            animator().layer?.backgroundColor = DesignSystem.Colors.surfaceHover.cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        if DesignSystem.prefersReducedMotion() { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DesignSystem.Animation.fast
            animator().layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

// MARK: - Associated Keys

private struct AssociatedKeys {
    static var actionClosure = "actionClosureKey"
}
