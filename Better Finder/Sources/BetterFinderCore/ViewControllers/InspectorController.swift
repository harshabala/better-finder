import AppKit
import Quartz
import UniformTypeIdentifiers

class InspectorController: NSViewController {

    private let containerView = NSView()
    private let previewView = QLPreviewView()
    private let scrollView = NSScrollView()
    private let infoStack = NSStackView()

    private var currentFile: FileMetadata?

    private let effectView = NSVisualEffectView()

    override func loadView() {
        view = containerView
        view.wantsLayer = true

        effectView.material = .sidebar
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        effectView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(effectView, positioned: .below, relativeTo: nil)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
    }

    private func setupViews() {
        // Preview
        previewView.translatesAutoresizingMaskIntoConstraints = false
        previewView.autostarts = true
        containerView.addSubview(previewView)

        // Scrollable info area
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(scrollView)

        let clipView = NSClipView()
        clipView.drawsBackground = false
        scrollView.contentView = clipView

        let documentView = NSView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        // Info stack
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = DesignSystem.Spacing.sm
        infoStack.edgeInsets = NSEdgeInsets(
            top: DesignSystem.Spacing.md,
            left: DesignSystem.Spacing.md,
            bottom: DesignSystem.Spacing.md,
            right: DesignSystem.Spacing.md
        )
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(infoStack)

        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: containerView.topAnchor),
            effectView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

            previewView.topAnchor.constraint(equalTo: containerView.topAnchor),
            previewView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            previewView.heightAnchor.constraint(equalTo: containerView.heightAnchor, multiplier: 0.4),

            scrollView.topAnchor.constraint(equalTo: previewView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

            infoStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            infoStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            infoStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),

            documentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),
        ])
    }

    func preview(file: FileMetadata) {
        currentFile = file

        // Update preview
        previewView.previewItem = file.url as QLPreviewItem

        // Update info
        rebuildInfo()
    }

    private func rebuildInfo() {
        guard let file = currentFile else { return }

        infoStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        // Section: General
        addSectionHeader("General")
        addInfoRow(label: "Name", value: file.name)

        let ext = file.url.pathExtension
        if !ext.isEmpty {
            addInfoRow(label: "Extension", value: ext.uppercased())
        }

        addInfoRow(label: "Type", value: file.type)
        addInfoRow(label: "Size", value: file.humanSize)
        addInfoRow(label: "Modified", value: file.relativeDateString)

        // Creation date
        if let creationDate = try? file.url.resourceValues(forKeys: [.creationDateKey]).creationDate {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            addInfoRow(label: "Created", value: formatter.string(from: creationDate))
        }

        // Path
        let path = file.url.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let displayPath = path.hasPrefix(homePath) ? "~" + path.dropFirst(homePath.count) : path
        addInfoRow(label: "Path", value: String(displayPath))

        // Section: Permissions
        addSeparator()
        addSectionHeader("Permissions")

        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.url.path) {
            if let posix = attrs[.posixPermissions] as? Int {
                addInfoRow(label: "Permissions", value: String(format: "%o", posix))
            }
            if let owner = attrs[.ownerAccountName] as? String {
                addInfoRow(label: "Owner", value: owner)
            }
            if let group = attrs[.groupOwnerAccountName] as? String {
                addInfoRow(label: "Group", value: group)
            }
        }

        // Section: Tags
        let tags = TagsManager.shared.tags(for: file.url)
        if !tags.isEmpty {
            addSeparator()
            addSectionHeader("Tags")
            let tagNames = tags.map { $0.name }.joined(separator: ", ")
            addInfoRow(label: "Tags", value: tagNames)
        }

        // Section: Actions
        addSeparator()
        addActionButtons(for: file)

        // Directory: compute item count async
        if file.isDirectory {
            addSeparator()
            addSectionHeader("Contents")
            let countLabel = NSTextField(labelWithString: "Calculating...")
            countLabel.font = DesignSystem.Typography.bodySmall
            countLabel.textColor = DesignSystem.Colors.textSecondary
            infoStack.addArrangedSubview(countLabel)

            let dirURL = file.url
            Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                var files = 0
                var folders = 0
                if let contents = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: [.isDirectoryKey]) {
                    for item in contents {
                        if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                            folders += 1
                        } else {
                            files += 1
                        }
                    }
                }
                let fileCount = files
                let folderCount = folders
                await MainActor.run {
                    countLabel.stringValue = "\(folderCount) folders, \(fileCount) files"
                }
            }
        }
    }

    private func addSectionHeader(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = DesignSystem.Typography.headingMedium
        label.textColor = DesignSystem.Colors.textPrimary
        infoStack.addArrangedSubview(label)
    }

    private func addSeparator() {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        infoStack.addArrangedSubview(separator)
        separator.widthAnchor.constraint(equalTo: infoStack.widthAnchor, constant: -2 * DesignSystem.Spacing.md).isActive = true
    }

    private func addInfoRow(label: String, value: String) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = DesignSystem.Spacing.sm

        let labelView = NSTextField(labelWithString: label + ":")
        labelView.font = DesignSystem.Typography.labelMedium
        labelView.textColor = DesignSystem.Colors.textSecondary
        labelView.setContentHuggingPriority(.required, for: .horizontal)

        let valueView = NSTextField(labelWithString: value)
        valueView.font = DesignSystem.Typography.bodyMedium
        valueView.textColor = DesignSystem.Colors.textPrimary
        valueView.lineBreakMode = .byTruncatingMiddle
        valueView.isSelectable = true

        row.addArrangedSubview(labelView)
        row.addArrangedSubview(valueView)

        infoStack.addArrangedSubview(row)
    }

    private func addActionButtons(for file: FileMetadata) {
        let buttonStack = NSStackView()
        buttonStack.orientation = .horizontal
        buttonStack.spacing = DesignSystem.Spacing.sm

        let finderButton = NSButton(title: "Show in Finder", target: self, action: #selector(showInFinder))
        finderButton.bezelStyle = .rounded
        finderButton.controlSize = .small
        buttonStack.addArrangedSubview(finderButton)

        if !file.isDirectory {
            let openWithButton = NSButton(title: "Open With...", target: self, action: #selector(openWith))
            openWithButton.bezelStyle = .rounded
            openWithButton.controlSize = .small
            buttonStack.addArrangedSubview(openWithButton)
        }

        infoStack.addArrangedSubview(buttonStack)
    }

    @objc private func showInFinder() {
        guard let file = currentFile else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    @objc private func openWith() {
        guard let file = currentFile else { return }
        // Show the system "Open With" service picker
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Open With"
        panel.message = "Choose an application to open \"\(file.name)\""
        if panel.runModal() == .OK, let appURL = panel.url {
            NSWorkspace.shared.open([file.url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
