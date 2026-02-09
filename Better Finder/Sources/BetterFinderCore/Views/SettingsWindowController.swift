import AppKit
import Combine

class SettingsWindowController: NSWindowController {
    
    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 350, height: 200),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.center()
        self.init(window: window)
        self.contentViewController = SettingsViewController()
    }
}

class SettingsViewController: NSViewController {
    
    private let manager = SettingsManager.shared
    private var cancellables = Set<AnyCancellable>()
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 200))
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }
    
    private func setupUI() {
        let grid = NSGridView(views: [])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        view.addSubview(grid)
        
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        
        // --- Appearance ---
        let themeLabel = NSTextField(labelWithString: "Appearance:")
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        themePopup.addItems(withTitles: SettingsManager.AppTheme.allCases.map { $0.rawValue })
        
        // Select current
        if let index = SettingsManager.AppTheme.allCases.firstIndex(of: manager.appTheme) {
            themePopup.selectItem(at: index)
        }
        
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))
        
        grid.addRow(with: [themeLabel, themePopup])
        
        // --- Separator ---
        grid.addRow(with: [NSGridCell.emptyContentView])
        
        // --- Hidden Files ---
        let hiddenLabel = NSTextField(labelWithString: "Show Hidden Files:")
        let hiddenSwitch = NSSwitch()
        hiddenSwitch.state = manager.showHiddenFiles ? .on : .off
        hiddenSwitch.target = self
        hiddenSwitch.action = #selector(hiddenChanged(_:))
        
        grid.addRow(with: [hiddenLabel, hiddenSwitch])
        
        // --- Folder Sizes ---
        let sizesLabel = NSTextField(labelWithString: "Calculate Folder Sizes:")
        let sizesSwitch = NSSwitch()
        sizesSwitch.state = manager.calculateFolderSizes ? .on : .off
        sizesSwitch.target = self
        sizesSwitch.action = #selector(sizesChanged(_:))
        
        grid.addRow(with: [sizesLabel, sizesSwitch])

        // --- Single Click Open ---
        let singleClickLabel = NSTextField(labelWithString: "Open on Single Click:")
        let singleClickSwitch = NSSwitch()
        singleClickSwitch.state = manager.openOnSingleClick ? .on : .off
        singleClickSwitch.target = self
        singleClickSwitch.action = #selector(singleClickChanged(_:))
        
        grid.addRow(with: [singleClickLabel, singleClickSwitch])

        // --- Metal List ---
        let metalLabel = NSTextField(labelWithString: "Use Metal List:")
        let metalSwitch = NSSwitch()
        metalSwitch.state = manager.useMetalList ? .on : .off
        metalSwitch.target = self
        metalSwitch.action = #selector(metalListChanged(_:))

        grid.addRow(with: [metalLabel, metalSwitch])
        
        // Align labels right
        grid.column(at: 0).xPlacement = .trailing
    }
    
    @objc func themeChanged(_ sender: NSPopUpButton) {
        let selectedIndex = sender.indexOfSelectedItem
        let theme = SettingsManager.AppTheme.allCases[selectedIndex]
        manager.appTheme = theme
    }
    
    @objc func hiddenChanged(_ sender: NSSwitch) {
        manager.showHiddenFiles = (sender.state == .on)
    }
    
    @objc func sizesChanged(_ sender: NSSwitch) {
        manager.calculateFolderSizes = (sender.state == .on)
    }
    
    @objc func singleClickChanged(_ sender: NSSwitch) {
        manager.openOnSingleClick = (sender.state == .on)
    }

    @objc func metalListChanged(_ sender: NSSwitch) {
        manager.useMetalList = (sender.state == .on)
    }
}
