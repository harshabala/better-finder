import AppKit

final class PaneContainerController: NSViewController {
    
    enum LayoutMode: String {
        case single
        case dual
    }
    
    enum Orientation: String {
        case vertical
        case horizontal
    }
    
    private let splitController = NSSplitViewController()
    private let leadingPane: PaneController
    private let trailingPane: PaneController
    
    private enum ActivePane {
        case leading
        case trailing
    }
    private var activePane: ActivePane = .leading
    
    private var trailingItem: NSSplitViewItem?
    private var layoutMode: LayoutMode = .single
    private var orientation: Orientation = .vertical
    private var flattenedMode: Bool = false
    private var displayMode: FileListDisplayMode = .list
    private var hasRegisteredSplitResizeObserver = false
    
    init(initialDirectory: URL, delegate: FileListControllerDelegate?) {
        self.leadingPane = PaneController(position: .leading, initialDirectory: initialDirectory, delegate: delegate)
        self.trailingPane = PaneController(position: .trailing, initialDirectory: initialDirectory, delegate: delegate)
        super.init(nibName: nil, bundle: nil)
        loadSavedLayout()
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignSystem.Colors.background.cgColor
        
        addChild(splitController)
        splitController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(splitController.view)
        
        NSLayoutConstraint.activate([
            splitController.view.topAnchor.constraint(equalTo: view.topAnchor),
            splitController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        configureSplit()
        wirePaneFocus()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        registerSplitResizeObserverIfNeeded()
    }
    
    private func configureSplit() {
        splitController.splitView.isVertical = (orientation == .vertical)
        splitController.splitView.dividerStyle = .thin
        
        let leadingItem = NSSplitViewItem(viewController: leadingPane)
        leadingItem.minimumThickness = 360
        splitController.addSplitViewItem(leadingItem)
        
        if layoutMode == .dual {
            let trailing = NSSplitViewItem(viewController: trailingPane)
            trailing.minimumThickness = 360
            splitController.addSplitViewItem(trailing)
            trailingItem = trailing
        }
        
        applySavedSplit()
    }
    
    func activeFileListController() -> FileListController? {
        switch activePane {
        case .leading:
            return leadingPane.activeFileListController()
        case .trailing:
            return trailingPane.activeFileListController()
        }
    }

    func setFileDelegate(_ delegate: FileListControllerDelegate?) {
        leadingPane.setFileDelegate(delegate)
        trailingPane.setFileDelegate(delegate)
    }
    
    func openDirectory(_ url: URL, inNewTab: Bool) {
        if inNewTab {
            leadingPane.openDirectory(url, inNewTab: true)
        } else {
            activeFileListController()?.loadDirectory(url)
            if activePane == .leading {
                leadingPane.updateActiveTabLabel(for: url)
            } else {
                trailingPane.updateActiveTabLabel(for: url)
            }
        }
    }
    
    func openDirectoryInNewTab(_ url: URL) {
        leadingPane.openDirectory(url, inNewTab: true)
    }
    
    func openDirectoryInTrailingPane(_ url: URL) {
        ensureDualMode()
        setActive(.trailing)
        trailingPane.openDirectory(url, inNewTab: false)
    }

    func setFlattenedMode(_ enabled: Bool) {
        flattenedMode = enabled
        leadingPane.setFlattenedMode(enabled)
        trailingPane.setFlattenedMode(enabled)
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        leadingPane.setDisplayMode(mode)
        trailingPane.setDisplayMode(mode)
    }
    
    func newTab() {
        leadingPane.newTab()
    }
    
    func closeTab() {
        leadingPane.closeTab()
    }
    
    func toggleSecondPane() {
        layoutMode = (layoutMode == .single) ? .dual : .single
        rebuildSplit()
    }
    
    func setOrientation(_ orientation: Orientation) {
        self.orientation = orientation
        rebuildSplit()
    }
    
    func currentLayoutMode() -> LayoutMode {
        layoutMode
    }
    
    func currentOrientation() -> Orientation {
        orientation
    }
    
    private func rebuildSplit() {
        splitController.splitViewItems.forEach { splitController.removeSplitViewItem($0) }
        trailingItem = nil
        configureSplit()
        wirePaneFocus()
        saveLayout()
    }
    
    private func ensureDualMode() {
        if layoutMode != .dual {
            layoutMode = .dual
            rebuildSplit()
        }
    }

    private func wirePaneFocus() {
        leadingPane.onActivate = { [weak self] in
            self?.setActive(.leading)
        }
        trailingPane.onActivate = { [weak self] in
            self?.setActive(.trailing)
        }
        setActive(activePane)
    }
    
    private func setActive(_ pane: ActivePane) {
        activePane = pane
        leadingPane.setActive(pane == .leading)
        trailingPane.setActive(pane == .trailing && layoutMode == .dual)
    }
    
    private func loadSavedLayout() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "PaneLayoutMode"),
           let mode = LayoutMode(rawValue: raw) {
            layoutMode = mode
        }
        if let raw = defaults.string(forKey: "PaneOrientation"),
           let orient = Orientation(rawValue: raw) {
            orientation = orient
        }
    }
    
    private func applySavedSplit() {
        let defaults = UserDefaults.standard
        let ratio = defaults.double(forKey: "PaneSplitRatio")
        guard ratio > 0, ratio < 1 else { return }
        let total = splitController.splitView.bounds.width
        let pos = total * ratio
        if splitController.splitView.isVertical {
            splitController.splitView.setPosition(pos, ofDividerAt: 0)
        } else {
            let totalHeight = splitController.splitView.bounds.height
            splitController.splitView.setPosition(totalHeight * ratio, ofDividerAt: 0)
        }
    }
    
    private func saveLayout() {
        let defaults = UserDefaults.standard
        defaults.set(layoutMode.rawValue, forKey: "PaneLayoutMode")
        defaults.set(orientation.rawValue, forKey: "PaneOrientation")
        
        if splitController.splitViewItems.count > 1 {
            let total = splitController.splitView.isVertical ? splitController.splitView.bounds.width : splitController.splitView.bounds.height
            guard total > 0 else { return }
            let pos: CGFloat
            if splitController.splitView.isVertical {
                pos = splitController.splitView.subviews.first?.frame.width ?? 0
            } else {
                pos = splitController.splitView.subviews.first?.frame.height ?? 0
            }
            defaults.set(pos / total, forKey: "PaneSplitRatio")
        }
    }

    private func registerSplitResizeObserverIfNeeded() {
        guard !hasRegisteredSplitResizeObserver else { return }
        hasRegisteredSplitResizeObserver = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSplitResize),
            name: NSSplitView.didResizeSubviewsNotification,
            object: splitController.splitView
        )
    }

    @objc private func handleSplitResize(_ notification: Notification) {
        saveLayout()
    }

    deinit {
        NotificationCenter.default.removeObserver(
            self,
            name: NSSplitView.didResizeSubviewsNotification,
            object: splitController.splitView
        )
    }
}
