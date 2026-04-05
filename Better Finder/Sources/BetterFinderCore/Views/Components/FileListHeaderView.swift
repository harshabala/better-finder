import AppKit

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

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.surfaceBase.cgColor

        let labels = [nameLabel, dateLabel, sizeLabel, pathLabel]
        for label in labels {
            label.font = DesignSystem.Typography.labelSmall
            label.textColor = DesignSystem.Colors.textTertiary
            label.isEditable = false
            label.isBordered = false
            label.drawsBackground = false
            addSubview(label)
        }
        pathLabel.isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        DesignSystem.Colors.surfaceBase.setFill()
        dirtyRect.fill()

        let lineColor = DesignSystem.Colors.separator
        lineColor.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 0.5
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
