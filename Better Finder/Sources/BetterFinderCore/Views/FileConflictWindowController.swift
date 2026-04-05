import AppKit

/// Resolution choice for a file conflict
public enum ConflictResolution {
    case replace
    case skip
    case keepBoth
    case cancel
}

/// Result of a file conflict resolution dialog
public struct ConflictResult {
    public let resolution: ConflictResolution
    public let applyToAll: Bool

    public init(resolution: ConflictResolution, applyToAll: Bool) {
        self.resolution = resolution
        self.applyToAll = applyToAll
    }
}

/// Modal dialog shown when a copy/move encounters an existing file at the destination.
/// Displays source and destination file info and offers Replace, Skip, Keep Both, or Cancel.
public final class FileConflictWindowController: NSWindowController {

    private let sourceURL: URL
    private let destinationURL: URL
    private var completion: ((ConflictResult) -> Void)?
    private var applyToAllCheckbox: NSButton!

    public init(source: URL, destination: URL, completion: @escaping (ConflictResult) -> Void) {
        self.sourceURL = source
        self.destinationURL = destination
        self.completion = completion

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 450, height: 280),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "File Already Exists"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    // MARK: - UI Setup

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let filename = destinationURL.lastPathComponent

        // File icon (48x48)
        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSWorkspace.shared.icon(forFile: destinationURL.path)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        contentView.addSubview(iconView)

        // Title label
        let titleLabel = NSTextField(wrappingLabelWithString:
            "An item named \"\(filename)\" already exists in this location.")
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = DesignSystem.Typography.bodyMedium
        titleLabel.textColor = DesignSystem.Colors.textPrimary
        titleLabel.isSelectable = false
        contentView.addSubview(titleLabel)

        // Subtitle label
        let subtitleLabel = NSTextField(wrappingLabelWithString:
            "Do you want to replace it with the one you\u{2019}re moving?")
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = DesignSystem.Typography.captionMedium
        subtitleLabel.textColor = DesignSystem.Colors.textSecondary
        subtitleLabel.isSelectable = false
        contentView.addSubview(subtitleLabel)

        // File info section
        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 6
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(infoStack)

        let sourceInfo = fileInfoString(label: "Source", url: sourceURL)
        let sourceLabel = NSTextField(wrappingLabelWithString: sourceInfo)
        sourceLabel.font = DesignSystem.Typography.captionMedium
        sourceLabel.textColor = DesignSystem.Colors.textSecondary
        sourceLabel.isSelectable = false
        infoStack.addArrangedSubview(sourceLabel)

        let destInfo = fileInfoString(label: "Destination", url: destinationURL)
        let destLabel = NSTextField(wrappingLabelWithString: destInfo)
        destLabel.font = DesignSystem.Typography.captionMedium
        destLabel.textColor = DesignSystem.Colors.textSecondary
        destLabel.isSelectable = false
        infoStack.addArrangedSubview(destLabel)

        // Separator
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(separator)

        // Apply to all checkbox
        applyToAllCheckbox = NSButton(checkboxWithTitle: "Apply to all", target: nil, action: nil)
        applyToAllCheckbox.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(applyToAllCheckbox)

        // Buttons
        let replaceButton = NSButton(title: "Replace", target: self, action: #selector(replaceClicked))
        replaceButton.keyEquivalent = "\r"
        replaceButton.translatesAutoresizingMaskIntoConstraints = false

        let keepBothButton = NSButton(title: "Keep Both", target: self, action: #selector(keepBothClicked))
        keepBothButton.translatesAutoresizingMaskIntoConstraints = false

        let skipButton = NSButton(title: "Skip", target: self, action: #selector(skipClicked))
        skipButton.translatesAutoresizingMaskIntoConstraints = false

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        let buttonStack = NSStackView(views: [cancelButton, skipButton, keepBothButton, replaceButton])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 8
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(buttonStack)

        // Layout constraints
        NSLayoutConstraint.activate([
            // Icon
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),

            // Title
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),

            // Subtitle
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),

            // Info stack
            infoStack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            infoStack.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),

            // Separator
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            separator.topAnchor.constraint(equalTo: infoStack.bottomAnchor, constant: 12),

            // Apply to all
            applyToAllCheckbox.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            applyToAllCheckbox.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),

            // Button stack
            buttonStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            buttonStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
        ])
    }

    // MARK: - Helpers

    private func fileInfoString(label: String, url: URL) -> String {
        let fm = FileManager.default
        var size: String = "unknown size"
        var date: String = "unknown date"

        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            if let bytes = attrs[.size] as? Int64 {
                size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            }
            if let modified = attrs[.modificationDate] as? Date {
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                formatter.timeStyle = .short
                date = formatter.string(from: modified)
            }
        }

        return "\(label): \(size), modified \(date)"
    }

    private func finish(resolution: ConflictResolution) {
        let result = ConflictResult(
            resolution: resolution,
            applyToAll: applyToAllCheckbox.state == .on
        )
        window?.close()
        completion?(result)
        completion = nil
    }

    // MARK: - Actions

    @objc private func replaceClicked() {
        finish(resolution: .replace)
    }

    @objc private func skipClicked() {
        finish(resolution: .skip)
    }

    @objc private func keepBothClicked() {
        finish(resolution: .keepBoth)
    }

    @objc private func cancelClicked() {
        finish(resolution: .cancel)
    }

    // MARK: - Async Convenience

    /// Presents the conflict resolution dialog and returns the user's choice.
    /// If `parentWindow` is provided, runs as a sheet; otherwise runs as a modal dialog.
    @MainActor
    public static func resolveConflict(source: URL, destination: URL, from parentWindow: NSWindow?) async -> ConflictResult {
        await withCheckedContinuation { continuation in
            let controller = FileConflictWindowController(source: source, destination: destination) { result in
                continuation.resume(returning: result)
            }

            // Prevent the controller from being deallocated before the user responds
            _retainedController = controller

            if let parentWindow = parentWindow {
                guard let sheet = controller.window else {
                    continuation.resume(returning: ConflictResult(resolution: .cancel, applyToAll: false))
                    return
                }
                parentWindow.beginSheet(sheet) { _ in
                    _retainedController = nil
                }
            } else {
                controller.showWindow(nil)
                controller.window?.makeKeyAndOrderFront(nil)
                if let window = controller.window {
                    NSApp.runModal(for: window)
                }
                _retainedController = nil
            }
        }
    }
}

// Prevents the controller from being deallocated while the dialog is open
private var _retainedController: FileConflictWindowController?
