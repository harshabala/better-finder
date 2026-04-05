import AppKit

/// Window controller for displaying file information (Get Info)
public final class GetInfoWindowController: NSWindowController {
    
    private var fileURLs: [URL]?
    private let scrollView = NSScrollView()
    private let contentStack = NSStackView()
    
    public init() {
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Get Info"
        window.minSize = NSSize(width: 280, height: 300)
        window.center()
        
        super.init(window: window)
        setupViews()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    private func setupViews() {
        guard let contentView = window?.contentView else { return }
        
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        contentView.addSubview(scrollView)
        
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = DesignSystem.Spacing.md
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = contentStack
        
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: contentView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor, constant: 16),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32)
        ])
    }
    
    public func show(for urls: [URL], relativeTo parentWindow: NSWindow?) {
        self.fileURLs = urls
        if urls.count == 1 {
            window?.title = "\(urls[0].lastPathComponent) — Info"
        } else {
            window?.title = "\(urls.count) Items — Info"
        }
        populateInfo(for: urls)
        
        if let parent = parentWindow {
            window?.setFrameOrigin(NSPoint(
                x: parent.frame.midX - (window?.frame.width ?? 320) / 2,
                y: parent.frame.midY - (window?.frame.height ?? 480) / 2
            ))
        }
        showWindow(nil)
    }
    
    private func populateInfo(for urls: [URL]) {
        // Clear existing
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        guard !urls.isEmpty else { return }
        
        if urls.count == 1 {
            populateSingleInfo(for: urls[0])
        } else {
            populateBatchInfo(for: urls)
        }
    }
    
    private func populateSingleInfo(for url: URL) {
        let fm = FileManager.default
        
        // Icon + Name
        let iconView = NSImageView()
        iconView.image = NSWorkspace.shared.icon(forFile: url.path)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64)
        ])
        
        let nameLabel = NSTextField(labelWithString: url.lastPathComponent)
        nameLabel.font = DesignSystem.Typography.headingMedium
        nameLabel.lineBreakMode = .byTruncatingMiddle

        let headerStack = NSStackView(views: [iconView, nameLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = DesignSystem.Spacing.md
        contentStack.addArrangedSubview(headerStack)

        addSeparator()

        // General Info Section
        addSectionHeader("General")
        
        addInfoRow("Kind:", getFileKind(url))
        addInfoRow("Location:", url.deletingLastPathComponent().path)
        
        if let attrs = attributes(for: url) {
            if let size = attrs[.size] as? Int64 {
                addInfoRow("Size:", formatBytes(size))
            }
            if let created = attrs[.creationDate] as? Date {
                addInfoRow("Created:", formatDate(created))
            }
            if let modified = attrs[.modificationDate] as? Date {
                addInfoRow("Modified:", formatDate(modified))
            }
        }
        
        addSeparator()
        
        // Permissions Section
        addSectionHeader("Permissions")
        
        if let attrs = attributes(for: url) {
            if let posix = attrs[.posixPermissions] as? NSNumber {
                addInfoRow("Permissions:", String(format: "%o", posix.intValue))
            }
            if let owner = attrs[.ownerAccountName] as? String {
                addInfoRow("Owner:", owner)
            }
            if let group = attrs[.groupOwnerAccountName] as? String {
                addInfoRow("Group:", group)
            }
        }
        
        let readable = fm.isReadableFile(atPath: url.path) ? "Yes" : "No"
        let writable = fm.isWritableFile(atPath: url.path) ? "Yes" : "No"
        let executable = fm.isExecutableFile(atPath: url.path) ? "Yes" : "No"
        
        addInfoRow("Readable:", readable)
        addInfoRow("Writable:", writable)
        addInfoRow("Executable:", executable)
    }
    
    private func populateBatchInfo(for urls: [URL]) {
        // Multiple Selection Interface
        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Multiple Items")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = .labelColor
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64)
        ])
        
        let nameLabel = NSTextField(labelWithString: "\(urls.count) items selected")
        nameLabel.font = DesignSystem.Typography.headingMedium

        let headerStack = NSStackView(views: [iconView, nameLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = DesignSystem.Spacing.md
        contentStack.addArrangedSubview(headerStack)
        
        addSeparator()
        
        addSectionHeader("General")
        
        // Calculate total size
        var totalSize: Int64 = 0
        var kinds = Set<String>()
        for url in urls {
            if let attrs = attributes(for: url),
               let size = attrs[.size] as? Int64 {
                totalSize += size
            }
            kinds.insert(getFileKind(url))
        }
        
        let kindString = kinds.count == 1 ? kinds.first! : "Various"
        addInfoRow("Kind:", kindString)
        addInfoRow("Size:", formatBytes(totalSize))
        
        // Location
        let parent = urls[0].deletingLastPathComponent()
        let allSameParent = urls.allSatisfy { $0.deletingLastPathComponent() == parent }
        if allSameParent {
            addInfoRow("Location:", parent.path)
        } else {
            addInfoRow("Location:", "Multiple locations")
        }
    }
    
    private func addSectionHeader(_ title: String) {
        let label = NSTextField(labelWithString: title)
        label.font = DesignSystem.Typography.labelMedium
        label.textColor = DesignSystem.Colors.textSecondary
        contentStack.addArrangedSubview(label)
    }
    
    private func addInfoRow(_ label: String, _ value: String) {
        let labelField = NSTextField(labelWithString: label)
        labelField.font = DesignSystem.Typography.captionMedium
        labelField.textColor = DesignSystem.Colors.textSecondary
        labelField.setContentHuggingPriority(.required, for: .horizontal)

        let valueField = NSTextField(labelWithString: value)
        valueField.font = DesignSystem.Typography.captionMedium
        valueField.textColor = DesignSystem.Colors.textPrimary
        valueField.lineBreakMode = .byTruncatingMiddle

        let row = NSStackView(views: [labelField, valueField])
        row.orientation = .horizontal
        row.spacing = DesignSystem.Spacing.sm
        row.alignment = .firstBaseline
        contentStack.addArrangedSubview(row)
    }
    
    private func addSeparator() {
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(sep)
        sep.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func attributes(for url: URL) -> [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            AppLogger.shared.warning(
                "Failed to read file attributes for Get Info",
                category: .ui,
                metadata: [
                    "path": url.path,
                    "error": error.localizedDescription
                ]
            )
            return nil
        }
    }
    
    private func getFileKind(_ url: URL) -> String {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        
        if isDir.boolValue {
            return "Folder"
        }
        
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "swift": return "Swift Source"
        case "py": return "Python Script"
        case "js": return "JavaScript"
        case "html": return "HTML Document"
        case "css": return "CSS Stylesheet"
        case "json": return "JSON Document"
        case "txt": return "Plain Text"
        case "md": return "Markdown Document"
        case "pdf": return "PDF Document"
        case "png", "jpg", "jpeg", "gif", "webp": return "Image"
        case "mp4", "mov", "avi", "mkv": return "Video"
        case "mp3", "wav", "aac", "flac": return "Audio"
        case "zip", "tar", "gz": return "Archive"
        case "app": return "Application"
        case "dmg": return "Disk Image"
        default: return ext.isEmpty ? "Document" : "\(ext.uppercased()) File"
        }
    }
    
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
