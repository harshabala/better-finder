import AppKit

final class MetalShellWindowController: NSWindowController {
    static func makeOrNil() -> MetalShellWindowController? {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.minSize = NSSize(width: 800, height: 500)
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.backgroundColor = DesignSystem.Colors.background.nsColor

        guard let shellView = MetalShellView.makeOrNil(frame: window.contentView?.bounds ?? .zero) else {
            return nil
        }

        let controller = MetalShellWindowController(window: window)
        window.contentView = shellView
        return controller
    }

    override init(window: NSWindow?) {
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
}
