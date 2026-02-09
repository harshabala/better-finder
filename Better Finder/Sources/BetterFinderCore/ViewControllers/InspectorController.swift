import AppKit
import Quartz

class InspectorController: NSViewController {
    
    private let containerView = NSView()
    private let previewView = QLPreviewView()
    private let infoStack = NSStackView()
    
    private var currentFile: FileMetadata?
    
    override func loadView() {
        view = containerView
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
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
        
        // Info stack
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = DesignSystem.Spacing.md
        infoStack.edgeInsets = NSEdgeInsets(
            top: DesignSystem.Spacing.md,
            left: DesignSystem.Spacing.md,
            bottom: DesignSystem.Spacing.md,
            right: DesignSystem.Spacing.md
        )
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(infoStack)
        
        NSLayoutConstraint.activate([
            previewView.topAnchor.constraint(equalTo: containerView.topAnchor),
            previewView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            previewView.heightAnchor.constraint(equalTo: containerView.heightAnchor, multiplier: 0.5),
            
            infoStack.topAnchor.constraint(equalTo: previewView.bottomAnchor),
            infoStack.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            infoStack.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            infoStack.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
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
        
        addInfoRow(label: "Name", value: file.name)
        addInfoRow(label: "Size", value: file.humanSize)
        addInfoRow(label: "Modified", value: file.relativeDateString)
        addInfoRow(label: "Type", value: file.type)
    }
    
    private func addInfoRow(label: String, value: String) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = DesignSystem.Spacing.sm
        
        let labelView = NSTextField(labelWithString: label + ":")
        labelView.font = DesignSystem.Typography.labelMedium.nsFont
        labelView.textColor = DesignSystem.Colors.textSecondary.nsColor
        labelView.setContentHuggingPriority(.required, for: .horizontal)
        
        let valueView = NSTextField(labelWithString: value)
        valueView.font = DesignSystem.Typography.bodyMedium.nsFont
        valueView.textColor = DesignSystem.Colors.textPrimary.nsColor
        valueView.lineBreakMode = .byTruncatingMiddle
        
        row.addArrangedSubview(labelView)
        row.addArrangedSubview(valueView)
        
        infoStack.addArrangedSubview(row)
    }
}
