import AppKit
import MetalKit

final class MetalShellView: NSView {
    private let mtkView: MTKView
    private let renderer: MetalShellRenderer

    override init(frame frameRect: NSRect) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            self.mtkView = MTKView(frame: .zero, device: nil)
            self.renderer = MetalShellRenderer(device: MTLCreateSystemDefaultDevice()!)
            super.init(frame: frameRect)
            return
        }

        self.mtkView = MTKView(frame: .zero, device: device)
        self.renderer = MetalShellRenderer(device: device)
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        wantsLayer = true
        layer?.backgroundColor = DesignSystem.Colors.background.nsColor.cgColor

        mtkView.translatesAutoresizingMaskIntoConstraints = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.delegate = renderer
        addSubview(mtkView)

        NSLayoutConstraint.activate([
            mtkView.topAnchor.constraint(equalTo: topAnchor),
            mtkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mtkView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
}
