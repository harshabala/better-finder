import AppKit

final class MetalShellWindowController: NSWindowController {
    convenience init() {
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

        self.init(window: window)
        let shellView = MetalShellView(frame: window.contentView?.bounds ?? .zero)
        window.contentView = shellView
    }
}
