import AppKit

final class PaneController: NSViewController {
    
    enum Position {
        case leading
        case trailing
    }
    
    private let tabController = NSTabViewController()
    private let position: Position
    private weak var fileDelegate: FileListControllerDelegate?
    private var flattenedMode: Bool = false
    private var displayMode: FileListDisplayMode = .list
    var onActivate: (() -> Void)?
    
    private let borderView = NSView()

    var debugTabViewType: NSTabView.TabType {
        tabController.tabView.tabViewType
    }

    var debugTabCount: Int {
        tabController.tabViewItems.count
    }
    
    init(position: Position, initialDirectory: URL, delegate: FileListControllerDelegate?) {
        self.position = position
        self.fileDelegate = delegate
        super.init(nibName: nil, bundle: nil)
        setupTabs(initialDirectory: initialDirectory)
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignSystem.Colors.background.cgColor
        
        borderView.translatesAutoresizingMaskIntoConstraints = false
        borderView.wantsLayer = true
        borderView.layer?.cornerRadius = 0
        borderView.layer?.borderWidth = 0
        borderView.layer?.borderColor = DesignSystem.Colors.separator.cgColor
        view.addSubview(borderView)
        
        addChild(tabController)
        tabController.view.translatesAutoresizingMaskIntoConstraints = false
        borderView.addSubview(tabController.view)
        
        NSLayoutConstraint.activate([
            borderView.topAnchor.constraint(equalTo: view.topAnchor, constant: 0),
            borderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 0),
            borderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: 0),
            borderView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: 0),
            
            tabController.view.topAnchor.constraint(equalTo: borderView.topAnchor),
            tabController.view.leadingAnchor.constraint(equalTo: borderView.leadingAnchor),
            tabController.view.trailingAnchor.constraint(equalTo: borderView.trailingAnchor),
            tabController.view.bottomAnchor.constraint(equalTo: borderView.bottomAnchor)
        ])
        
        let click = NSClickGestureRecognizer(target: self, action: #selector(didClickPane))
        view.addGestureRecognizer(click)
    }
    
    private func setupTabs(initialDirectory: URL) {
        // Stability mode: prefer classic tab rendering and hide tabs when a single tab is open.
        tabController.tabStyle = .unspecified
        tabController.canPropagateSelectedChildViewControllerTitle = false
        tabController.tabView.drawsBackground = false
        updateTabPresentation()
        openDirectory(initialDirectory, inNewTab: true)
    }
    
    func activeFileListController() -> FileListController? {
        let index = tabController.selectedTabViewItemIndex
        guard tabController.tabViewItems.indices.contains(index) else { return nil }
        return tabController.tabViewItems[index].viewController as? FileListController
    }

    func setFileDelegate(_ delegate: FileListControllerDelegate?) {
        fileDelegate = delegate
        for item in tabController.tabViewItems {
            if let controller = item.viewController as? FileListController {
                controller.delegate = delegate
                controller.onDirectoryChanged = { [weak self] newURL in
                    self?.updateActiveTabLabel(for: newURL)
                }
            }
        }
    }
    
    func setActive(_ active: Bool) {
        borderView.layer?.borderWidth = active ? 2 : 0
        borderView.layer?.borderColor = (active ? DesignSystem.Colors.primary : NSColor.clear).cgColor
    }

    func setFlattenedMode(_ enabled: Bool) {
        flattenedMode = enabled
        for item in tabController.tabViewItems {
            if let controller = item.viewController as? FileListController {
                controller.setFlattenedMode(enabled)
            }
        }
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        displayMode = mode
        for item in tabController.tabViewItems {
            if let controller = item.viewController as? FileListController {
                controller.setDisplayMode(mode)
            }
        }
    }
    
    @objc private func didClickPane() {
        onActivate?()
    }
    
    func openDirectory(_ url: URL, inNewTab: Bool) {
        if inNewTab || tabController.tabViewItems.isEmpty {
            let controller = FileListController(directory: url)
            controller.setFlattenedMode(flattenedMode)
            controller.setDisplayMode(displayMode)
            controller.delegate = fileDelegate
            controller.onDirectoryChanged = { [weak self] newURL in
                self?.updateActiveTabLabel(for: newURL)
            }
            let tab = NSTabViewItem(viewController: controller)
            tab.label = tabLabel(for: url)
            tabController.addTabViewItem(tab)
            tabController.selectedTabViewItemIndex = tabController.tabViewItems.count - 1
            updateTabPresentation()
        } else {
            activeFileListController()?.loadDirectory(url)
            updateActiveTabLabel(for: url)
        }
    }
    
    func newTab() {
        if let active = activeFileListController()?.currentDirectoryURL() {
            openDirectory(active, inNewTab: true)
        }
    }
    
    func closeTab() {
        guard tabController.tabViewItems.count > 1 else { return }
        let index = tabController.selectedTabViewItemIndex
        guard tabController.tabViewItems.indices.contains(index) else { return }
        tabController.removeTabViewItem(tabController.tabViewItems[index])
        updateTabPresentation()
    }
    
    func updateActiveTabLabel(for url: URL) {
        let index = tabController.selectedTabViewItemIndex
        guard tabController.tabViewItems.indices.contains(index) else { return }
        tabController.tabViewItems[index].label = tabLabel(for: url)
    }
    
    private func tabLabel(for url: URL) -> String {
        let name = url.lastPathComponent
        return name.isEmpty ? url.path : name
    }

    private func updateTabPresentation() {
        let tabCount = tabController.tabViewItems.count
        tabController.tabView.tabViewType = tabCount <= 1 ? .noTabsNoBorder : .topTabsBezelBorder
    }
}
