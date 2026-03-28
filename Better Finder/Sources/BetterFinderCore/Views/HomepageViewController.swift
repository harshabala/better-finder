import AppKit
import Combine

// MARK: - Sentinel URL

extension URL {
    static let myComputer = URL(string: "betterfinder://my-computer")!
}

// MARK: - HomepageViewController

public final class HomepageViewController: NSViewController {
    public override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignSystem.Colors.background.cgColor
        
        let label = NSTextField(labelWithString: "Better Finder Homepage")
        label.font = DesignSystem.Typography.display
        label.textColor = DesignSystem.Colors.textPrimary
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }
}
