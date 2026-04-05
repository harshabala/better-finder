import AppKit

/// Popover for editing tags on selected files
class TagEditorPopover: NSPopover {
    
    private var urls: [URL] = []
    private let contentVC = TagEditorViewController()
    
    override init() {
        super.init()
        contentViewController = contentVC
        behavior = .transient
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    func show(for urls: [URL], relativeTo rect: NSRect, of view: NSView) {
        self.urls = urls
        contentVC.configure(urls: urls)
        show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }
}

class TagEditorViewController: NSViewController {
    
    private let stackView = NSStackView()
    private let inputField = NSTextField()
    private var urls: [URL] = []
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 200))
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
    }
    
    func configure(urls: [URL]) {
        self.urls = urls
        reloadTags()
    }
    
    private func setupViews() {
        view.wantsLayer = true
        
        // Input field for new tags
        inputField.placeholderString = "Add tag..."
        inputField.focusRingType = .none
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.target = self
        inputField.action = #selector(addTag)
        view.addSubview(inputField)
        
        // Stack for color buttons
        let colorStack = NSStackView()
        colorStack.orientation = .horizontal
        colorStack.spacing = 4
        colorStack.translatesAutoresizingMaskIntoConstraints = false
        
        for color in TagsManager.TagColor.allCases where color != .none {
            let btn = NSButton()
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 8
            btn.layer?.backgroundColor = color.nsColor.cgColor
            btn.isBordered = false
            btn.tag = color.rawValue
            btn.target = self
            btn.action = #selector(colorTapped(_:))
            btn.widthAnchor.constraint(equalToConstant: 16).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 16).isActive = true
            colorStack.addArrangedSubview(btn)
        }
        view.addSubview(colorStack)
        
        // Tag list stack
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        let scrollView = NSScrollView()
        scrollView.documentView = stackView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            inputField.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            inputField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            inputField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            
            colorStack.topAnchor.constraint(equalTo: inputField.bottomAnchor, constant: 8),
            colorStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            
            scrollView.topAnchor.constraint(equalTo: colorStack.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
    }
    
    private var selectedColorIndex = 0
    
    @objc private func colorTapped(_ sender: NSButton) {
        selectedColorIndex = sender.tag
    }
    
    @objc private func addTag() {
        let name = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        
        let tag = TagsManager.Tag(name: name, colorIndex: selectedColorIndex)
        for url in urls {
            TagsManager.shared.addTag(tag, to: url)
        }
        
        inputField.stringValue = ""
        reloadTags()
    }
    
    private func reloadTags() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        
        // Show combined tags from all files
        let allTags = TagsManager.shared.allTags(in: urls)
        
        for tag in allTags {
            let row = TagRowView(tag: tag) { [weak self] in
                self?.removeTag(tag)
            }
            stackView.addArrangedSubview(row)
        }
    }
    
    private func removeTag(_ tag: TagsManager.Tag) {
        for url in urls {
            TagsManager.shared.removeTag(tag, from: url)
        }
        reloadTags()
    }
}

/// Row in tag editor showing tag name with remove button
class TagRowView: NSView {
    
    init(tag: TagsManager.Tag, onRemove: @escaping () -> Void) {
        super.init(frame: .zero)
        
        let pill = TagPillView(tag: tag)
        pill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pill)
        
        let removeBtn = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove")!, target: nil, action: nil)
        removeBtn.isBordered = false
        removeBtn.translatesAutoresizingMaskIntoConstraints = false
        removeBtn.onAction = onRemove
        addSubview(removeBtn)
        
        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(equalTo: leadingAnchor),
            pill.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeBtn.leadingAnchor.constraint(equalTo: pill.trailingAnchor, constant: 4),
            removeBtn.trailingAnchor.constraint(equalTo: trailingAnchor),
            removeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 24)
        ])
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

// Helper extension for button actions
extension NSButton {
    private struct AssociatedKeys {
        static var onActionKey: UInt8 = 0
    }
    
    var onAction: (() -> Void)? {
        get { objc_getAssociatedObject(self, &AssociatedKeys.onActionKey) as? () -> Void }
        set {
            objc_setAssociatedObject(self, &AssociatedKeys.onActionKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            target = self
            action = #selector(handleAction)
        }
    }
    
    @objc private func handleAction() {
        onAction?()
    }
}
