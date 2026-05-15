import AppKit
import Combine
import Metal
import Quartz

class FileListController: NSViewController {
    
    // MARK: - Views
    private let containerView = NSView()
    private let pathBar = ModernPathBar()
    private let filterBar = NSView()
    private let filterStack = NSStackView()
    private let filterLabel = NSTextField(labelWithString: "Filter")
    private let filterControl = NSSegmentedControl()
    private let saveSearchButton = NSButton()
    private let searchFilterPanel = SearchFilterPanel()
    private var searchFilterPanelHeightConstraint: NSLayoutConstraint?

    private var fileListView: (NSView & FileListViewProtocol)
    private let listContainerView = NSView()
    private let loadingOverlay = LoadingOverlay()
    private let emptyStateView = EmptyStateView()
    private let statusBarView = NSVisualEffectView()
    
    // MARK: - State
    private(set) var currentDirectory: URL
    private var allFiles: [FileMetadata] = []
    private var cutURLs: Set<URL> = []
    private var groupOption: GroupOption = .none
    private var collapsedGroups: Set<String> = []
    private var loadTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var batchOperationTask: Task<Void, Never>?
    private var loadSafetyWorkItem: DispatchWorkItem?
    private var overlayShowWorkItem: DispatchWorkItem?
    private var loadGeneration: UInt64 = 0
    private var loadSafetyGeneration: UInt64 = 0
    private var selectedFile: FileMetadata?
    private var recentDirectories: [URL] = []
    private var directoryWatcher: DispatchSourceFileSystemObject?
    private var directoryFD: CInt = -1
    private var reloadWorkItem: DispatchWorkItem?
    private var pendingWatchURL: URL?
    private var watchingSuppressedForIndexing = false
    private var lastReloadAt = Date.distantPast
    private var currentSearchQuery: String = ""
    private var flattenedMode: Bool = false
    private var filterBarHeight: NSLayoutConstraint?
    private var flattenedFilter: FlattenedFilter = .all
    private var displayModeInternal: FileListDisplayMode = .list
    var currentDisplayMode: FileListDisplayMode {
        get { displayModeInternal }
        set { displayModeInternal = newValue }
    }
    private var pendingLayoutRefresh = false
    private var activeDirectoryLoadSpanID: UUID?
    private var activeDirectoryLoadStartTime: TimeInterval = 0
    private var didRecordDirectoryFirstPaint = false
    private var activeSearchSpanID: UUID?
    private var originalRenameURL: URL?
    private var currentInlineRenameTextField: NSTextField?
    private var originalRenameName: String = ""
    private var inlineRenameCancelled = false
    
    // MARK: - Navigation History
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    
    private var cancellables = Set<AnyCancellable>()
    private var permissionStatusLabel: NSTextField?
    private var permissionActionButton: NSButton?
    private var permissionRefreshButton: NSButton?
    private var indexingStatusLabel: NSTextField?
    private var indexingProgressIndicator: NSProgressIndicator?
    private var indexingPercentLabel: NSTextField?
    private var indexingActionButton: NSButton?
    private var truncationLabel: NSTextField?
    private var hasFullDiskAccess = false
    
    // MARK: - Settings
    private var sortOption: SortOption = .name
    private var showHidden: Bool = false
    private let liveDirectoryWatchingEnabled: Bool = {
        let env = ProcessInfo.processInfo.environment["BF_ENABLE_LIVE_RELOAD"] ?? ""
        return env == "1" || env.lowercased() == "true"
    }()

    private enum FlattenedFilter: Int {
        case all = 0
        case folders
        case files
        case media
        case docs
        case code
    }
    
    weak var delegate: FileListControllerDelegate?
    var onDirectoryChanged: ((URL) -> Void)?
    
    private let fileOperationQueue: FileOperationQueue
    
    // MARK: - Init
    init(
        directory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileOperationQueue: FileOperationQueue? = nil
    ) {
        self.currentDirectory = directory
        self.fileOperationQueue = fileOperationQueue ?? ServiceLocator.shared.resolve(FileOperationQueue.self) ?? FileOperationQueue.shared
        
        // Initial View Setup
        self.fileListView = FileListController.makeDefaultListView()
        
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    
    deinit {
        loadTask?.cancel()
        searchTask?.cancel()
        batchOperationTask?.cancel()
        loadSafetyWorkItem?.cancel()
        overlayShowWorkItem?.cancel()
        reloadWorkItem?.cancel()
        stopWatchingDirectory()
        cancellables.removeAll()
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - Lifecycle
    override func loadView() {
        view = containerView
        view.wantsLayer = true
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
        setupStatusBar()
        setupBindings()
        
        if let rawValue = UserDefaults.standard.string(forKey: "groupByOption"),
           let option = GroupOption(rawValue: rawValue) {
            groupOption = option
        }
        
        NotificationManager.shared.add(forName: .groupByChanged) { [weak self] notification in
            self?.handleGroupByChanged(notification)
        }

        NotificationManager.shared.add(forName: .toggleTreeView) { [weak self] _ in
            self?.handleToggleTreeView()
        }
        
        // Defer directory loading to next run loop to avoid blocking contentViewController assignment
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.loadDirectory(self.currentDirectory)
        }
    }
    
    private func setupViews() {
        // Path bar
        pathBar.translatesAutoresizingMaskIntoConstraints = false
        pathBar.delegate = self
        containerView.addSubview(pathBar)

        // Filter bar (flattened mode only)
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.wantsLayer = true
        filterBar.layer?.backgroundColor = DesignSystem.Colors.surfaceBase.cgColor
        containerView.addSubview(filterBar)

        filterStack.orientation = .horizontal
        filterStack.alignment = .centerY
        filterStack.spacing = DesignSystem.Spacing.sm
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterBar.addSubview(filterStack)

        filterLabel.font = DesignSystem.Typography.labelSmall
        filterLabel.textColor = DesignSystem.Colors.textTertiary
        filterStack.addArrangedSubview(filterLabel)

        filterControl.segmentCount = 6
        filterControl.setLabel("All", forSegment: 0)
        filterControl.setLabel("Folders", forSegment: 1)
        filterControl.setLabel("Files", forSegment: 2)
        filterControl.setLabel("Media", forSegment: 3)
        filterControl.setLabel("Docs", forSegment: 4)
        filterControl.setLabel("Code", forSegment: 5)
        filterControl.selectedSegment = 0
        filterControl.trackingMode = .selectOne
        filterControl.target = self
        filterControl.action = #selector(filterChanged(_:))
        filterStack.addArrangedSubview(filterControl)

        saveSearchButton.isBordered = false
        saveSearchButton.image = NSImage(systemSymbolName: "bookmark", accessibilityDescription: "Save Search")
        saveSearchButton.contentTintColor = DesignSystem.Colors.textSecondary
        saveSearchButton.target = self
        saveSearchButton.action = #selector(saveSearchTapped)
        saveSearchButton.toolTip = "Save Flattened Search"
        saveSearchButton.isHidden = true
        filterStack.addArrangedSubview(saveSearchButton)

        // Search filter panel
        searchFilterPanel.translatesAutoresizingMaskIntoConstraints = false
        searchFilterPanel.delegate = self
        searchFilterPanel.isHidden = true
        containerView.addSubview(searchFilterPanel)
        
        // File list container
        listContainerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(listContainerView)
        
        statusBarView.translatesAutoresizingMaskIntoConstraints = false
        statusBarView.material = .windowBackground
        statusBarView.blendingMode = .withinWindow
        statusBarView.state = .active
        containerView.addSubview(statusBarView)
        
        // Add current list view
        addCurrentListView()
        
        // Loading overlay
        loadingOverlay.translatesAutoresizingMaskIntoConstraints = false
        loadingOverlay.isHidden = true
        containerView.addSubview(loadingOverlay)
        
        // Empty state
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        containerView.addSubview(emptyStateView)
        
        let safeTop = containerView.safeAreaLayoutGuide.topAnchor
        filterBarHeight = filterBar.heightAnchor.constraint(equalToConstant: 0)
        searchFilterPanelHeightConstraint = searchFilterPanel.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            // List view takes the area below filter panel/search bar
            listContainerView.topAnchor.constraint(equalTo: searchFilterPanel.bottomAnchor),
            listContainerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            listContainerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            listContainerView.bottomAnchor.constraint(equalTo: pathBar.topAnchor),

            // Path bar below the list
            pathBar.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            pathBar.bottomAnchor.constraint(equalTo: statusBarView.topAnchor),
            pathBar.heightAnchor.constraint(equalToConstant: 28),
            
            // Status bar at the very bottom
            statusBarView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            statusBarView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            statusBarView.bottomAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.bottomAnchor),
            statusBarView.heightAnchor.constraint(equalToConstant: 24),

            // Filter bar (hidden for now or moved)
            filterBar.topAnchor.constraint(equalTo: safeTop),
            filterBar.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            filterBarHeight!,

            // Search filter panel (below filter bar)
            searchFilterPanel.topAnchor.constraint(equalTo: filterBar.bottomAnchor),
            searchFilterPanel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            searchFilterPanel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            searchFilterPanelHeightConstraint!,

            loadingOverlay.topAnchor.constraint(equalTo: listContainerView.topAnchor),
            loadingOverlay.leadingAnchor.constraint(equalTo: listContainerView.leadingAnchor),
            loadingOverlay.trailingAnchor.constraint(equalTo: listContainerView.trailingAnchor),
            loadingOverlay.bottomAnchor.constraint(equalTo: listContainerView.bottomAnchor),

            emptyStateView.centerXAnchor.constraint(equalTo: listContainerView.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: listContainerView.centerYAnchor),
            emptyStateView.widthAnchor.constraint(lessThanOrEqualTo: listContainerView.widthAnchor, constant: -80),
            emptyStateView.heightAnchor.constraint(equalToConstant: 200)
        ])
    }
    
    private func setupBindings() {
        // Observe settings changes
        SettingsManager.shared.$showHiddenFiles
            .sink { [weak self] show in
                self?.showHidden = show
                if let dir = self?.currentDirectory {
                    self?.loadDirectory(dir)
                }
            }
            .store(in: &cancellables)

        IndexingManager.shared.isIndexingSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isIndexing in
                guard let self else { return }
                if isIndexing {
                    self.watchingSuppressedForIndexing = true
                    self.stopWatchingDirectory()
                } else if self.watchingSuppressedForIndexing, let url = self.pendingWatchURL {
                    self.watchingSuppressedForIndexing = false
                    self.startWatchingDirectory(url)
                }
                self.indexingActionButton?.title = isIndexing ? "Indexing..." : "Start Indexing"
                self.indexingActionButton?.isEnabled = !isIndexing
                if !isIndexing,
                   self.indexingStatusLabel?.stringValue.isEmpty ?? true {
                    self.indexingStatusLabel?.stringValue = "Indexing idle"
                }
            }
            .store(in: &cancellables)

        IndexingManager.shared.progressSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snapshot in
                guard let self else { return }
                let fraction = min(max(snapshot.fractionCompleted, 0), 1)
                
                if fraction == 0 {
                    self.indexingProgressIndicator?.isIndeterminate = true
                    self.indexingProgressIndicator?.startAnimation(nil)
                } else {
                    self.indexingProgressIndicator?.isIndeterminate = false
                    self.indexingProgressIndicator?.stopAnimation(nil)
                    self.indexingProgressIndicator?.doubleValue = fraction
                }
                
                self.indexingPercentLabel?.stringValue = "\(Int((fraction * 100).rounded()))%"
                if snapshot.estimatedTotalDirectories > 0 {
                    self.indexingProgressIndicator?.toolTip = "Indexed \(snapshot.completedDirectories) of ~\(snapshot.estimatedTotalDirectories) folders"
                } else {
                    self.indexingProgressIndicator?.toolTip = nil
                }
            }
            .store(in: &cancellables)

        IndexingManager.shared.statusSubject
            .receive(on: DispatchQueue.main)
            .throttle(for: .milliseconds(150), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] status in
                self?.indexingStatusLabel?.stringValue = status
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshPermissionStatus()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .flattenedResultsTruncated)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self, self.flattenedMode else { return }
                let limit = notification.userInfo?["limit"] as? Int ?? 20_000
                self.truncationLabel?.stringValue = "Showing first \(NumberFormatter.localizedString(from: NSNumber(value: limit), number: .decimal)) items — use search to find specific files"
                self.truncationLabel?.isHidden = false
            }
            .store(in: &cancellables)

        refreshPermissionStatus()
    }

    private func directoryLoadContext(for url: URL, extra: [String: String] = [:]) -> [String: String] {
        let displayModeName: String
        switch currentDisplayMode {
        case .list:
            displayModeName = "list"
        case .grid:
            displayModeName = "grid"
        case .columns:
            displayModeName = "columns"
        case .tree:
            displayModeName = "tree"
        }
        var context: [String: String] = [
            "path": url.path,
            "display_mode": displayModeName,
            "flattened": flattenedMode ? "true" : "false",
            "show_hidden": showHidden ? "true" : "false"
        ]
        extra.forEach { context[$0.key] = $0.value }
        return context
    }

    private func searchContext(query: String, resultCount: Int? = nil, extra: [String: String] = [:]) -> [String: String] {
        var context: [String: String] = [
            "query": query,
            "path": currentDirectory.path,
            "flattened": flattenedMode ? "true" : "false"
        ]
        if let resultCount {
            context["result_count"] = "\(resultCount)"
        }
        extra.forEach { context[$0.key] = $0.value }
        return context
    }
    
    // MARK: - Loading
    func loadDirectory(_ url: URL, animated: Bool = true, isNavigating: Bool = false) {
        if !isNavigating {
            if currentDirectory != url {
                backStack.append(currentDirectory)
                forwardStack.removeAll()
            }
        }

        if let activeDirectoryLoadSpanID {
            PerformanceTelemetry.shared.cancelSpan(
                activeDirectoryLoadSpanID,
                context: ["reason": "superseded"],
                completionEventName: "directory.load.cancelled"
            )
        }
        
        // Cancel previous load
        loadTask?.cancel()
        overlayShowWorkItem?.cancel()
        cancelLoadSafetyTimeout()
        loadGeneration &+= 1
        let generation = loadGeneration
        
        currentDirectory = url
        onDirectoryChanged?(url)
        updateRecents(with: url)
        startWatchingDirectory(url)
        pathBar.setURL(url)
        pathBar.setFlattenedEnabled(flattenedMode)
        updateFilterBarVisibility()
        allFiles.removeAll()
        emptyStateView.isHidden = true
        emptyStateView.configure(title: "No Files", subtitle: "This folder is empty", iconSystemName: "folder")
        fileListView.resetFiles()
        fileListView.setFlattened(flattenedMode, baseDirectory: url)
        loadingOverlay.hide()
        activeDirectoryLoadSpanID = PerformanceTelemetry.shared.startSpan(
            "directory.load",
            context: directoryLoadContext(for: url)
        )
        activeDirectoryLoadStartTime = ProcessInfo.processInfo.systemUptime
        didRecordDirectoryFirstPaint = false
        
        // Defer loading overlay — only show if loading takes > 200ms
        overlayShowWorkItem?.cancel()
        if animated {
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.isCurrentLoad(generation, url: url) else { return }
                self.loadingOverlay.show()
            }
            overlayShowWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
            scheduleLoadSafetyTimeout(for: url, generation: generation)
        }
        
        loadTask = Task {
            var accumulated: [FileMetadata] = []
            
            do {
                let stream: AsyncThrowingStream<[FileMetadata], Error>
                if flattenedMode {
                    stream = await AsyncFileManager.shared.flattenedContents(
                        at: url,
                        sort: sortOption,
                        showHidden: showHidden
                    )
                } else {
                    stream = await AsyncFileManager.shared.contentsOfDirectory(
                        at: url,
                        sort: sortOption,
                        showHidden: showHidden
                    )
                }
                
                for try await batch in stream {
                    guard !Task.isCancelled else { return }
                    guard self.isCurrentLoad(generation, url: url) else { return }
                    
                    accumulated.append(contentsOf: batch)
                    
                    await MainActor.run {
                        guard self.isCurrentLoad(generation, url: url) else { return }
                        self.allFiles.append(contentsOf: batch)
                        self.emptyStateView.isHidden = true
                        if self.currentSearchQuery.isEmpty {
                            self.fileListView.appendFiles(batch)
                        }

                        if !self.didRecordDirectoryFirstPaint {
                            self.didRecordDirectoryFirstPaint = true
                            let durationMs = max(0, (ProcessInfo.processInfo.systemUptime - self.activeDirectoryLoadStartTime) * 1000)
                            PerformanceTelemetry.shared.recordEvent(
                                "directory.load.first_paint",
                                durationMs: durationMs,
                                context: self.directoryLoadContext(
                                    for: url,
                                    extra: [
                                        "first_batch_size": "\(batch.count)",
                                        "loaded_count": "\(self.allFiles.count)"
                                    ]
                                )
                            )
                            NotificationCenter.default.post(
                                name: .benchmarkDirectoryLoadFirstPaint,
                                object: self,
                                userInfo: [
                                    "path": url.path,
                                    "loadedCount": self.allFiles.count
                                ]
                            )
                        }
                        
                        // Hide loading after first batch
                        self.overlayShowWorkItem?.cancel()
                        if animated && !self.loadingOverlay.isHidden {
                            self.loadingOverlay.hide()
                        }
                        self.cancelLoadSafetyTimeout(for: generation)
                    }
                }
                
                await MainActor.run {
                    guard self.isCurrentLoad(generation, url: url) else { return }
                    self.allFiles = accumulated
                    if self.flattenedMode {
                        self.applyFlattenedFilter()
                    } else if self.currentSearchQuery.isEmpty {
                        self.emptyStateView.configure(title: "No Files", subtitle: "This folder is empty", iconSystemName: "folder")
                        self.emptyStateView.isHidden = !accumulated.isEmpty
                    } else {
                        self.search(query: self.currentSearchQuery)
                    }
                    self.overlayShowWorkItem?.cancel()
                    self.loadingOverlay.hide()
                    self.cancelLoadSafetyTimeout(for: generation)
                    if let activeDirectoryLoadSpanID = self.activeDirectoryLoadSpanID {
                        PerformanceTelemetry.shared.finishSpan(
                            activeDirectoryLoadSpanID,
                            context: self.directoryLoadContext(
                                for: url,
                                extra: [
                                    "file_count": "\(accumulated.count)",
                                    "search_active": self.currentSearchQuery.isEmpty ? "false" : "true"
                                ]
                            ),
                            completionEventName: "directory.load.complete"
                        )
                    }
                    self.activeDirectoryLoadSpanID = nil
                    NotificationCenter.default.post(
                        name: .benchmarkDirectoryLoadComplete,
                        object: self,
                        userInfo: [
                            "path": url.path,
                            "fileCount": accumulated.count
                        ]
                    )
                }
                guard self.isCurrentLoad(generation, url: url) else { return }
                self.prefetchForInstantFeel(files: accumulated)

            } catch {
                await MainActor.run {
                    guard self.isCurrentLoad(generation, url: url) else { return }
                    self.overlayShowWorkItem?.cancel()
                    self.loadingOverlay.hide()
                    self.cancelLoadSafetyTimeout(for: generation)
                    self.emptyStateView.configure(
                        title: "Unable to Open Folder",
                        subtitle: error.localizedDescription,
                        iconSystemName: "exclamationmark.triangle"
                    )
                    self.emptyStateView.isHidden = false
                    self.showError(error)
                    if let activeDirectoryLoadSpanID = self.activeDirectoryLoadSpanID {
                        PerformanceTelemetry.shared.finishSpan(
                            activeDirectoryLoadSpanID,
                            status: "error",
                            context: self.directoryLoadContext(
                                for: url,
                                extra: ["error": error.localizedDescription]
                            ),
                            completionEventName: "directory.load.complete"
                        )
                    }
                    self.activeDirectoryLoadSpanID = nil
                }
            }
        }
    }
    
    // MARK: - Search
    func search(query: String) {
        searchTask?.cancel()
        if let activeSearchSpanID {
            PerformanceTelemetry.shared.cancelSpan(
                activeSearchSpanID,
                context: ["reason": "superseded"],
                completionEventName: "search.local.cancelled"
            )
            self.activeSearchSpanID = nil
        }
        currentSearchQuery = query
        updateSearchFilterPanelVisibility()
        
        guard !query.isEmpty else {
            if flattenedMode {
                applyFlattenedFilter()
            } else {
                fileListView.setFiles(allFiles)
                if isGrouped {
                    let collapsedStates = Dictionary(uniqueKeysWithValues: fileListView.sectionData.map { ($0.group, $0.isCollapsed) })
                    let newSectionData = groupedFiles.map { group -> (group: FileGroup, files: [FileMetadata], isCollapsed: Bool) in
                        (group.group, group.files, collapsedStates[group.group] ?? false)
                    }
                    fileListView.setSectionData(newSectionData)
                } else {
                    fileListView.setSectionData([])
                }
            }
            return
        }

        let searchSpanID = PerformanceTelemetry.shared.startSpan(
            "search.local",
            context: searchContext(query: query)
        )
        activeSearchSpanID = searchSpanID

        if flattenedMode {
            searchTask = Task {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.applyFlattenedFilter()
                }
            }
        } else {
            searchTask = Task {
                do {
                    guard !Task.isCancelled else { return }
                    
                    // Use fuzzy search for better matching
                    let results = try await AsyncFileManager.shared.fuzzySearch(
                        in: currentDirectory,
                        query: query,
                        includeHidden: SettingsManager.shared.showHiddenFiles
                    )
                    
                    guard !Task.isCancelled else { return }
                    
                    await MainActor.run {
                        self.fileListView.setFiles(results)
                        if self.activeSearchSpanID == searchSpanID {
                            PerformanceTelemetry.shared.finishSpan(
                                searchSpanID,
                                context: self.searchContext(query: query, resultCount: results.count),
                                completionEventName: "search.local.results_visible"
                            )
                            self.activeSearchSpanID = nil
                            NotificationCenter.default.post(
                                name: .benchmarkSearchResultsVisible,
                                object: self,
                                userInfo: [
                                    "query": query,
                                    "resultCount": results.count
                                ]
                            )
                        }
                    }
                } catch {
                    if self.activeSearchSpanID == searchSpanID {
                        PerformanceTelemetry.shared.finishSpan(
                            searchSpanID,
                            status: "error",
                            context: self.searchContext(query: query, extra: ["error": error.localizedDescription]),
                            completionEventName: "search.local.results_visible"
                        )
                        self.activeSearchSpanID = nil
                    }
                    AppLogger.shared.error(
                        "Local search failed",
                        category: .search,
                        metadata: [
                            "path": self.currentDirectory.path,
                            "query": query,
                            "error": error.localizedDescription
                        ]
                    )
                    await MainActor.run {
                        self.indexingStatusLabel?.stringValue = "Search failed"
                    }
                }
            }
        }
    }
    
    // MARK: - Actions
    func goUp() {
        let parent = currentDirectory.deletingLastPathComponent()
        if parent != currentDirectory {
            loadDirectory(parent)
        }
    }
    
    func goBack() {
        guard !backStack.isEmpty else { return }
        let target = backStack.removeLast()
        forwardStack.append(currentDirectory)
        loadDirectory(target, isNavigating: true)
    }
    
    func goForward() {
        guard !forwardStack.isEmpty else { return }
        let target = forwardStack.removeLast()
        backStack.append(currentDirectory)
        loadDirectory(target, isNavigating: true)
    }
    
    func reloadCurrentDirectory() {
        loadDirectory(currentDirectory)
    }
    
    func triggerLayoutRefresh() {
        guard !pendingLayoutRefresh else { return }
        pendingLayoutRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLayoutRefresh = false
            self.fileListView.needsLayout = true
            self.fileListView.needsDisplay = true
        }
    }
    
    private func addCurrentListView() {
        fileListView.translatesAutoresizingMaskIntoConstraints = false
        fileListView.fileListDelegate = self
        listContainerView.addSubview(fileListView)
        fileListView.setDisplayMode(displayModeInternal)
        
        NSLayoutConstraint.activate([
            fileListView.topAnchor.constraint(equalTo: listContainerView.topAnchor),
            fileListView.leadingAnchor.constraint(equalTo: listContainerView.leadingAnchor),
            fileListView.trailingAnchor.constraint(equalTo: listContainerView.trailingAnchor),
            fileListView.bottomAnchor.constraint(equalTo: listContainerView.bottomAnchor)
        ])
    }
    
    func updateViewMode(_ mode: FileListDisplayMode) {
        guard mode != displayModeInternal else { return }
        
        let start = Date()
        let oldMode = displayModeInternal
        
        // Remove current view
        fileListView.removeFromSuperview()
        
        // Create new view based on mode
        // Note: columns and tree modes are disabled due to incomplete implementation
        // - ColumnView uses deprecated NSBrowser API
        // - TreeFileListView exists but tree browsing is not fully integrated
        switch mode {
        case .list:
            fileListView = FileListController.makeDefaultListView()
        case .grid:
            let gridView = ModernFileListView()
            fileListView = gridView
        case .columns, .tree:
            fileListView = FileListController.makeDefaultListView()
        }
        
        displayModeInternal = mode
        addCurrentListView()
        
        // Restore state
        fileListView.setFiles(allFiles)
        if flattenedMode {
            fileListView.setFlattened(true, baseDirectory: currentDirectory)
        }
        
        let durationMs = Date().timeIntervalSince(start) * 1000
        let modeName: String
        switch mode {
        case .list: modeName = "list"
        case .grid: modeName = "grid"
        case .columns: modeName = "columns"
        case .tree: modeName = "tree"
        }
        PerformanceTelemetry.shared.recordEvent(
            "viewMode.switch",
            durationMs: durationMs,
            context: [
                "from": "\(oldMode)", 
                "to": modeName,
                "fileCount": "\(allFiles.count)"
            ]
        )
    }

    // MARK: - API
    func currentDirectoryURL() -> URL {
        currentDirectory
    }

    func currentSelection() -> FileMetadata? {
        selectedFile
    }

    func currentSelections() -> [FileMetadata] {
        fileListView.selectedFiles()
    }

    func recentDirectories(limit: Int = 6) -> [URL] {
        Array(recentDirectories.prefix(limit))
    }

    // MARK: - Cut/Paste Support
    private var selectedFileURLs: Set<URL>? {
        let urls = fileListView.selectedFiles().map { $0.url }
        return urls.isEmpty ? nil : Set(urls)
    }

    private func fileURLRow(_ url: URL) -> Int? {
        allFiles.firstIndex { $0.url == url }
    }

    func cutSelection() {
        guard let selectedURLs = selectedFileURLs, !selectedURLs.isEmpty else { return }

        cutURLs = Set(selectedURLs)

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        pasteboard.setString("cut", forType: .string)
        pasteboard.writeObjects(Array(selectedURLs) as [NSURL])

        updateCutVisualState()
    }

    func updateCutVisualState() {
        for url in cutURLs {
            if let row = fileURLRow(url) {
                if let cellView = fileListView.cellView(atRow: row) {
                    cellView.alphaValue = 0.5
                }
            }
        }
    }

    func clearCutState() {
        cutURLs.removeAll()
        for row in 0..<allFiles.count {
            if let cellView = fileListView.cellView(atRow: row) {
                cellView.alphaValue = 1.0
            }
        }
    }

    func pasteCutFiles() {
        guard !cutURLs.isEmpty else { return }

        let destinationURL = currentDirectoryURL()
        let parentWindow = view.window
        let operations = cutURLs.map { sourceURL -> BatchOperationType in
            let destURL = destinationURL.appendingPathComponent(sourceURL.lastPathComponent)
            return .move(source: sourceURL, destination: destURL)
        }

        batchOperationTask?.cancel()
        batchOperationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.fileOperationQueue.executeWithConflictResolution(
                operations: operations,
                parallel: true,
                parentWindow: parentWindow
            )
            self.clearCutState()
            if result.successCount > 0 {
                self.reloadCurrentDirectory()
            }
        }
    }

    private func generateUniqueURL(_ url: URL) -> URL {
        let directory = url.deletingLastPathComponent()
        let baseName = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension

        var counter = 1
        var newURL = url

        while FileManager.default.fileExists(atPath: newURL.path) {
            let newName = ext.isEmpty ? "\(baseName) (\(counter))" : "\(baseName) (\(counter)).\(ext)"
            newURL = directory.appendingPathComponent(newName)
            counter += 1
        }

        return newURL
    }

    // MARK: - Batch Selection Operations
    func trashSelectedFiles() {
        guard let urls = selectedFileURLs, !urls.isEmpty else { return }
        batchOperationTask?.cancel()
        batchOperationTask = Task { [weak self] in
            guard let self else { return }
            let result = await TrashManager.shared.trashBatch(Array(urls))
            if result.successCount > 0 {
                self.reloadCurrentDirectory()
            }
        }
    }

    func moveSelectedFiles(to destination: URL) {
        guard let urls = selectedFileURLs, !urls.isEmpty else { return }
        let parentWindow = view.window

        let operations = Array(urls).map { url -> BatchOperationType in
            let dest = destination.appendingPathComponent(url.lastPathComponent)
            return .move(source: url, destination: dest)
        }

        batchOperationTask?.cancel()
        batchOperationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.fileOperationQueue.executeWithConflictResolution(
                operations: operations,
                parallel: true,
                parentWindow: parentWindow
            )
            if result.successCount > 0 {
                self.reloadCurrentDirectory()
            }
        }
    }

    func copySelectedFiles(to destination: URL) {
        guard let urls = selectedFileURLs, !urls.isEmpty else { return }
        let parentWindow = view.window

        let operations = urls.map { url -> BatchOperationType in
            let dest = destination.appendingPathComponent(url.lastPathComponent)
            return .copy(source: url, destination: dest)
        }

        batchOperationTask?.cancel()
        batchOperationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.fileOperationQueue.executeWithConflictResolution(
                operations: operations,
                parallel: true,
                parentWindow: parentWindow
            )
            if result.successCount > 0 {
                self.reloadCurrentDirectory()
            }
        }
    }
    
    func setSort(_ option: SortOption) {
        sortOption = option
        loadDirectory(currentDirectory)
    }

    func setFlattenedMode(_ enabled: Bool) {
        guard flattenedMode != enabled else { return }
        flattenedMode = enabled
        pathBar.setFlattenedEnabled(enabled)
        updateFilterBarVisibility()
        if !enabled {
            truncationLabel?.isHidden = true
        }
        loadDirectory(currentDirectory)
    }

    func setDisplayMode(_ mode: FileListDisplayMode) {
        updateViewMode(mode)
    }

    // MARK: - Flattened Filters
    private func updateFilterBarVisibility() {
        let visible = flattenedMode
        filterBar.isHidden = !visible
        filterBarHeight?.constant = visible ? 30 : 0
        filterControl.selectedSegment = flattenedFilter.rawValue
        updateSaveSearchVisibility()
    }

    private func updateSearchFilterPanelVisibility() {
        let hasSearchQuery = !currentSearchQuery.isEmpty
        searchFilterPanel.isHidden = !hasSearchQuery
        searchFilterPanelHeightConstraint?.constant = hasSearchQuery ? 120 : 0
    }

    @objc private func filterChanged(_ sender: NSSegmentedControl) {
        flattenedFilter = FlattenedFilter(rawValue: sender.selectedSegment) ?? .all
        applyFlattenedFilter()
    }

    @objc private func saveSearchTapped() {
        let query = currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        delegate?.fileListController(self, saveFlattenedSearch: query, root: currentDirectory)
    }

    private func applyFlattenedFilter() {
        guard flattenedMode else { return }
        var filtered = allFiles
        
        switch flattenedFilter {
        case .all:
            break
        case .folders:
            filtered = filtered.filter { $0.isDirectory }
        case .files:
            filtered = filtered.filter { !$0.isDirectory }
        case .media:
            filtered = filtered.filter { !$0.isDirectory && Self.mediaExtensions.contains($0.url.pathExtension.lowercased()) }
        case .docs:
            filtered = filtered.filter { !$0.isDirectory && Self.docExtensions.contains($0.url.pathExtension.lowercased()) }
        case .code:
            filtered = filtered.filter { !$0.isDirectory && Self.codeExtensions.contains($0.url.pathExtension.lowercased()) }
        }
        
        let query = currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            let lower = query.lowercased()
            filtered = filtered.filter { $0.name.lowercased().contains(lower) }
        }
        
        fileListView.setFiles(filtered)
        if !query.isEmpty, let activeSearchSpanID {
            PerformanceTelemetry.shared.finishSpan(
                activeSearchSpanID,
                context: searchContext(query: query, resultCount: filtered.count),
                completionEventName: "search.local.results_visible"
            )
            self.activeSearchSpanID = nil
            NotificationCenter.default.post(
                name: .benchmarkSearchResultsVisible,
                object: self,
                userInfo: [
                    "query": query,
                    "resultCount": filtered.count
                ]
            )
        }
        emptyStateView.isHidden = !filtered.isEmpty
        updateSaveSearchVisibility()
    }

    private func updateSaveSearchVisibility() {
        let visible = flattenedMode && !currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        saveSearchButton.isHidden = !visible
        saveSearchButton.contentTintColor = visible ? DesignSystem.Colors.primary : DesignSystem.Colors.textSecondary
    }

    private func prefetchForInstantFeel(files: [FileMetadata]) {
        // Stability mode: avoid opportunistic background warm-indexing from navigation.
        // Manual indexing via the status bar remains available.
        let candidates = files.filter { !$0.isDirectory && ThumbnailManager.shared.supportsThumbnail(for: $0.url) }
        if !candidates.isEmpty {
            let urls = candidates.prefix(40).map { $0.url }
            ThumbnailManager.shared.prefetchThumbnails(for: urls, size: CGSize(width: 320, height: 320))
        }
    }

    private func prefetchAdjacentDirectories() {
        // No-op in stability mode; avoid background warm-indexing churn while navigating.
    }
    
    private func showError(_ error: Error) {
        indexingStatusLabel?.stringValue = "Folder load error"
        AppLogger.shared.error(
            "Directory load failed",
            category: .storage,
            metadata: [
                "path": currentDirectory.path,
                "error": error.localizedDescription
            ]
        )
    }

    private func showFileOperationError(_ action: String, source: URL, destination: URL? = nil, error: Error) {
        indexingStatusLabel?.stringValue = "\(action) failed"
        var metadata: [String: String] = [
            "action": action,
            "source": source.path,
            "error": error.localizedDescription
        ]
        if let destination {
            metadata["destination"] = destination.path
        }
        AppLogger.shared.error("File operation failed", category: .fileOperations, metadata: metadata)
    }

    private static func makeDefaultListView() -> (NSView & FileListViewProtocol) {
        let env = ProcessInfo.processInfo.environment["BF_ENABLE_METAL_LIST"] ?? ""
        let metalOptIn = env == "1" || env.lowercased() == "true"
        let shouldUseMetal = metalOptIn && SettingsManager.shared.useMetalList && MTLCreateSystemDefaultDevice() != nil
        if shouldUseMetal {
            AppLogger.shared.info("Using Metal file list view", category: .ui)
            return MetalFileListView(frame: .zero)
        }
        if SettingsManager.shared.useMetalList && !metalOptIn {
            AppLogger.shared.notice(
                "Metal list requested but disabled in safe mode",
                category: .ui,
                metadata: ["env_var": "BF_ENABLE_METAL_LIST"]
            )
        }
        return ModernFileListView(frame: .zero)
    }

    // MARK: - Notification Handlers
    @objc private func handleGroupByChanged(_ notification: Notification) {
        if let option = notification.object as? GroupOption {
            groupOption = option
            UserDefaults.standard.set(option.rawValue, forKey: "groupByOption")
            reloadCurrentDirectory()
        }
    }

    @objc private func handleToggleTreeView() {
        toggleTreeView()
    }

    // MARK: - Responder Chain
    override func keyDown(with event: NSEvent) {
        let isCommand = event.modifierFlags.contains(.command)
        
        switch event.keyCode {
        case 36, 76: // Return / Enter
            fileListDidRequestOpenSelection(fileListView)
            
        case 51 where isCommand: // Cmd+Backspace (Move to Trash)
            contextMoveToTrash()
            
        case 51: // Backspace (Go Up) - Finder standard is Cmd+Up, but let's keep Backspace as well for now
            goUp()
            
        case 126 where isCommand: // Cmd+Up (Go Up)
            goUp()
            
        case 125 where isCommand: // Cmd+Down (Open)
            fileListDidRequestOpenSelection(fileListView)
            
        case 49: // Space (Quick Look)
            togglePreviewPanel()
            
        case 34 where isCommand: // Cmd+I (Get Info)
            contextGetInfo()
            
        case 8 where isCommand: // Cmd+C (Copy)
            contextCopy()
            
        case 9 where isCommand: // Cmd+V (Paste)
            contextPaste()
            
        case 0 where isCommand: // Cmd+A (Select All)
            fileListView.selectAll()
            
        default:
            super.keyDown(with: event)
        }
    }

    // MARK: - Group By
    var groupedFiles: [(group: FileGroup, files: [FileMetadata])] {
        guard groupOption != .none else { return [] }
        
        var groups: [FileGroup: [FileMetadata]] = [:]
        
        for file in allFiles {
            let group = file.group(by: groupOption)
            if groups[group] == nil {
                groups[group] = []
            }
            groups[group]?.append(file)
        }
        
        return groups.map { ($0.key, $0.value) }.sorted { $0.group.displayName < $1.group.displayName }
    }
    
    var isGrouped: Bool {
        return groupOption != .none
    }
    
    func toggleTreeView() {
        currentDisplayMode = currentDisplayMode == .tree ? .list : .tree
        updateFileListView()
    }
    
    private func updateFileListView() {
        updateViewMode(currentDisplayMode)
    }
}

// MARK: - ModernFileListDelegate
extension FileListController: ModernFileListDelegate {
    func fileListDidChangeSelection(_ fileList: FileListViewProtocol) {
        let start = Date()
        selectedFile = fileList.selectedFile()
        prefetchAdjacentDirectories()
        delegate?.fileListController(self, didSelectFile: selectedFile)
        
        let durationMs = Date().timeIntervalSince(start) * 1000
        let selectedCount = fileList.selectedFiles().count
        PerformanceTelemetry.shared.recordEvent(
            "selection.change",
            durationMs: durationMs,
            context: [
                "selectedCount": "\(selectedCount)",
                "path": selectedFile?.url.path ?? ""
            ]
        )
    }
    
    func fileList(_ fileList: FileListViewProtocol, didDoubleClickFile file: FileMetadata) {
        if file.isDirectory {
            loadDirectory(file.url)
        } else {
            NSWorkspace.shared.open(file.url)
        }
    }
    
    func fileList(_ fileList: FileListViewProtocol, didTriggerPreview file: FileMetadata) {
        delegate?.fileListController(self, didTriggerPreview: file)
    }

    func fileListDidRequestOpenSelection(_ fileList: FileListViewProtocol) {
        guard let file = fileList.selectedFile() else { return }
        if file.isDirectory {
            loadDirectory(file.url)
        } else {
            NSWorkspace.shared.open(file.url)
        }
    }

    func fileListDidRequestGoBack(_ fileList: FileListViewProtocol) {
        goBack()
    }
    
    func fileListDidRequestGoForward(_ fileList: FileListViewProtocol) {
        goForward()
    }

    func fileListDidRequestGoUp(_ fileList: FileListViewProtocol) {
        goUp()
    }
    
    func fileList(_ fileList: FileListViewProtocol, revealFile file: FileMetadata) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
    
    func fileList(_ fileList: FileListViewProtocol, copyPathFor file: FileMetadata) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(file.url.path, forType: .string)
    }
    
    func fileList(_ fileList: FileListViewProtocol, openInSecondaryPane file: FileMetadata) {
        delegate?.fileListController(self, openInSecondaryPane: file)
    }

    func fileList(_ fileList: FileListViewProtocol, searchInFolder file: FileMetadata) {
        delegate?.fileListController(self, searchInFolder: file)
    }

    func fileList(_ fileList: FileListViewProtocol, pinFavorite file: FileMetadata) {
        delegate?.fileListController(self, pinFavorite: file)
    }
    
    func fileList(_ fileList: FileListViewProtocol, pinFlattenedRoot file: FileMetadata) {
        delegate?.fileListController(self, pinFlattenedRoot: file)
    }
    
    func fileList(_ fileList: FileListViewProtocol, didRequestGetInfo file: FileMetadata) {
        delegate?.fileListController(self, didRequestGetInfo: file)
    }
    
    func fileList(_ fileList: FileListViewProtocol, menuFor files: [FileMetadata]) -> NSMenu? {
        return contextMenu(for: files)
    }
    
    // MARK: - Drag & Drop Support
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation {
        return .copy
    }
    
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool {
        guard let items = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else { return false }

        let parentWindow = view.window
        let operations = items.compactMap { srcURL -> BatchOperationType? in
            let destURL = currentDirectory.appendingPathComponent(srcURL.lastPathComponent)
            guard srcURL != destURL else { return nil }
            return .copy(source: srcURL, destination: destURL)
        }

        guard !operations.isEmpty else { return false }

        batchOperationTask?.cancel()
        batchOperationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.fileOperationQueue.executeWithConflictResolution(
                operations: operations,
                parallel: true,
                parentWindow: parentWindow
            )
            if result.successCount > 0 {
                await MainActor.run {
                    self.reloadCurrentDirectory()
                }
            }
        }

        return true
    }
    
    // MARK: - Context Menu
    func contextMenu(for files: [FileMetadata]) -> NSMenu {
        let menu = NSMenu()
        guard !files.isEmpty else { return menu }
        
        selectedFile = files.first
        
        menu.addItem(withTitle: "Open", action: #selector(contextOpen), keyEquivalent: "")
        
        let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
        let openWithMenu = NSMenu()
        populateOpenWithMenu(openWithMenu, for: files.first?.url)
        openWith.submenu = openWithMenu
        menu.addItem(openWith)
        
        menu.addItem(.separator())
        menu.addItem(withTitle: "Get Info", action: #selector(contextGetInfo), keyEquivalent: "")
        menu.addItem(withTitle: "Rename", action: #selector(contextRename), keyEquivalent: "")
        menu.addItem(withTitle: "Duplicate", action: #selector(contextDuplicate), keyEquivalent: "")
        menu.addItem(withTitle: "Move to Trash", action: #selector(contextMoveToTrash), keyEquivalent: "")
        
        menu.addItem(.separator())
        menu.addItem(withTitle: "Copy", action: #selector(contextCopy), keyEquivalent: "")
        menu.addItem(withTitle: "Paste", action: #selector(contextPaste), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Path", action: #selector(contextCopyPath), keyEquivalent: "")
        menu.addItem(withTitle: "New Folder", action: #selector(contextNewFolder), keyEquivalent: "")
        
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show in Finder", action: #selector(contextShowInFinder), keyEquivalent: "")
        
        menu.addItem(.separator())
        menu.addItem(withTitle: "Share...", action: #selector(contextShare(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Tags...", action: #selector(contextEditTags(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Quick Look", action: #selector(contextQuickLook), keyEquivalent: "")
        
        menu.items.forEach { $0.target = self }
        return menu
    }
    
    private func populateOpenWithMenu(_ menu: NSMenu, for url: URL?) {
        guard let url = url else { return }
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
        for app in apps {
            let item = NSMenuItem(title: app.lastPathComponent.replacingOccurrences(of: ".app", with: ""), action: #selector(openWithApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app
            if let icon = NSWorkspace.shared.icon(forFile: app.path) as NSImage? {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            menu.addItem(item)
        }
    }
    
    @objc private func openWithApp(_ sender: NSMenuItem) {
        guard let appURL = sender.representedObject as? URL,
              let fileURL = selectedFile?.url else { return }
        NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }
    
    @objc private func contextOpen() {
        if let file = selectedFile {
            fileList(fileListView, didDoubleClickFile: file)
        }
    }
    
    @objc private func contextGetInfo() {
        if let file = selectedFile {
            delegate?.fileListController(self, didRequestGetInfo: file)
        }
    }
    
    @objc private func contextRename() {
        guard let selectedURL = selectedFile?.url else { return }
        
        let row = fileListView.selectedRow
        guard row >= 0 else { return }
        
        guard let cellView = fileListView.cellView(atRow: row),
              let textField = cellView.textField else { return }
        
        let renameField = EscapeCancelTextField(frame: textField.frame)
        renameField.stringValue = selectedURL.lastPathComponent
        renameField.delegate = self
        renameField.tag = 999
        
        originalRenameURL = selectedURL
        originalRenameName = selectedURL.lastPathComponent
        inlineRenameCancelled = false
        
        renameField.onEscapeKey = { [weak self] in
            self?.cancelInlineRename()
        }
        
        textField.isHidden = true
        cellView.addSubview(renameField)
        renameField.selectText(renameField)
        
        currentInlineRenameTextField = renameField
    }
    
    private func cancelInlineRename() {
        guard let textField = currentInlineRenameTextField else { return }
        
        let row = fileListView.selectedRow
        textField.removeFromSuperview()
        
        if row >= 0,
           let cellView = fileListView.cellView(atRow: row) {
            cellView.textField?.isHidden = false
        }
        
        inlineRenameCancelled = true
        currentInlineRenameTextField = nil
        originalRenameURL = nil
        originalRenameName = ""
    }
    
    @objc private func contextDuplicate() {
        guard let url = selectedFile?.url else { return }
        let dest = url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + " copy").appendingPathExtension(url.pathExtension)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
        } catch {
            showFileOperationError("Duplicate", source: url, destination: dest, error: error)
        }
        loadDirectory(currentDirectory)
    }
    
    @objc private func contextMoveToTrash() {
        let urls = fileListView.selectedFiles().map { $0.url }
        guard !urls.isEmpty else { return }
        
        batchOperationTask?.cancel()
        batchOperationTask = Task { [weak self] in
            guard let self else { return }
            let result = await TrashManager.shared.trashBatch(urls)
            if result.successCount > 0 {
                await MainActor.run {
                    self.loadDirectory(self.currentDirectory)
                }
            }
        }
    }
    
    @objc private func contextCopy() {
        let urls = fileListView.selectedFiles().map { $0.url }
        guard !urls.isEmpty else { return }
        
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }
    
    @objc private func contextPaste() {
        guard let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else { return }
        let parentWindow = view.window
        let operations = urls.compactMap { srcURL -> BatchOperationType? in
            let destURL = currentDirectory.appendingPathComponent(srcURL.lastPathComponent)
            guard srcURL != destURL else { return nil }
            return .copy(source: srcURL, destination: destURL)
        }

        guard !operations.isEmpty else { return }

        batchOperationTask?.cancel()
        batchOperationTask = Task { [weak self] in
            guard let self else { return }
            let result = await fileOperationQueue.executeWithConflictResolution(
                operations: operations,
                parallel: true,
                parentWindow: parentWindow
            )
            if result.successCount > 0 {
                await MainActor.run {
                    self.loadDirectory(self.currentDirectory)
                }
            }
        }
    }
    
    @objc private func contextShare(_ sender: NSMenuItem) {
        guard let file = selectedFile else { return }
        let picker = NSSharingServicePicker(items: [file.url])
        // Need a view to anchor the picker
        picker.show(relativeTo: .zero, of: view, preferredEdge: .minY)
    }
    
    @objc private func contextEditTags(_ sender: NSMenuItem) {
        guard selectedFile != nil else { return }
        // This usually triggers a popover from the view
    }
    
    @objc private func contextQuickLook() {
        if let file = selectedFile {
            delegate?.fileListController(self, didTriggerPreview: file)
        }
    }
    
    @objc private func contextCopyPath() {
        guard let file = selectedFile else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(file.url.path, forType: .string)
    }
    
    @objc private func contextNewFolder() {
        let baseName = "New Folder"
        var newFolderURL = currentDirectory.appendingPathComponent(baseName)
        var counter = 1
        
        while FileManager.default.fileExists(atPath: newFolderURL.path) {
            newFolderURL = currentDirectory.appendingPathComponent("\(baseName) \(counter)")
            counter += 1
        }
        
        do {
            try FileManager.default.createDirectory(at: newFolderURL, withIntermediateDirectories: false, attributes: nil)
            reloadCurrentDirectory()
        } catch {
            showFileOperationError("New Folder", source: newFolderURL, error: error)
        }
    }
    
    @objc private func contextShowInFinder() {
        guard let file = selectedFile else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}

// MARK: - Path Bar Delegate
extension FileListController: ModernPathBarDelegate {
    func pathBar(_ pathBar: ModernPathBar, didSelectURL url: URL) {
        loadDirectory(url)
    }
    
    func pathBarDidToggleFlattened(_ pathBar: ModernPathBar, enabled: Bool) {
        delegate?.fileListController(self, didToggleFlattened: enabled)
    }
}

// MARK: - Delegate Protocol
protocol FileListControllerDelegate: AnyObject {
    func fileListController(_ controller: FileListController, didTriggerPreview file: FileMetadata)
    func fileListController(_ controller: FileListController, openInSecondaryPane file: FileMetadata)
    func fileListController(_ controller: FileListController, searchInFolder file: FileMetadata)
    func fileListController(_ controller: FileListController, pinFavorite file: FileMetadata)
    func fileListController(_ controller: FileListController, pinFlattenedRoot file: FileMetadata)
    func fileListController(_ controller: FileListController, didToggleFlattened enabled: Bool)
    func fileListController(_ controller: FileListController, saveFlattenedSearch query: String, root: URL)
    func fileListController(_ controller: FileListController, didRequestGetInfo file: FileMetadata)
    func fileListController(_ controller: FileListController, didSelectFile file: FileMetadata?)
}

extension FileListControllerDelegate {
    func fileListController(_ controller: FileListController, openInSecondaryPane file: FileMetadata) {}
    func fileListController(_ controller: FileListController, searchInFolder file: FileMetadata) {}
    func fileListController(_ controller: FileListController, pinFavorite file: FileMetadata) {}
    func fileListController(_ controller: FileListController, pinFlattenedRoot file: FileMetadata) {}
    func fileListController(_ controller: FileListController, didToggleFlattened enabled: Bool) {}
    func fileListController(_ controller: FileListController, saveFlattenedSearch query: String, root: URL) {}
    func fileListController(_ controller: FileListController, didRequestGetInfo file: FileMetadata) {}
    func fileListController(_ controller: FileListController, didSelectFile file: FileMetadata?) {}
}

// MARK: - Recents
private extension FileListController {
    static let mediaExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "bmp", "svg",
        "mp4", "mov", "m4v", "avi", "mkv", "webm",
        "mp3", "wav", "m4a", "flac", "aac", "ogg"
    ]
    
    static let docExtensions: Set<String> = [
        "pdf", "txt", "rtf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "md", "csv"
    ]
    
    static let codeExtensions: Set<String> = [
        "swift", "js", "ts", "tsx", "jsx", "py", "go", "rb", "rs", "c", "cpp", "h", "hpp",
        "m", "mm", "java", "kt", "cs", "php", "html", "css", "json", "yaml", "yml", "toml",
        "sh", "zsh", "bash", "sql", "lua", "pl"
    ]
    
    func updateRecents(with url: URL) {
        recentDirectories.removeAll { $0.path == url.path }
        recentDirectories.insert(url, at: 0)
        if recentDirectories.count > 20 {
            recentDirectories = Array(recentDirectories.prefix(20))
        }
        // Also update global recents manager
        RecentLocationsManager.shared.recordVisit(to: url)
    }
    
    func startWatchingDirectory(_ url: URL) {
        pendingWatchURL = url
        guard liveDirectoryWatchingEnabled else {
            stopWatchingDirectory()
            return
        }
        if IndexingManager.shared.isIndexingSubject.value {
            watchingSuppressedForIndexing = true
            return
        }
        stopWatchingDirectory()
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: directoryFD,
            eventMask: [.write, .delete, .rename],
            queue: DispatchQueue.global(qos: .utility)
        )
        
        source.setEventHandler { [weak self] in
            self?.scheduleReload()
        }
        
        source.setCancelHandler { [weak self] in
            if let fd = self?.directoryFD, fd >= 0 {
                close(fd)
            }
            self?.directoryFD = -1
        }
        
        directoryWatcher = source
        source.resume()
    }
    
    func stopWatchingDirectory() {
        if let watcher = directoryWatcher {
            watcher.cancel()
            directoryWatcher = nil
        } else if directoryFD >= 0 {
            // No watcher to trigger cancel handler — close fd directly
            close(directoryFD)
            directoryFD = -1
        }
        reloadWorkItem?.cancel()
        reloadWorkItem = nil
    }
    
    func scheduleReload() {
        guard liveDirectoryWatchingEnabled else { return }
        if IndexingManager.shared.isIndexingSubject.value { return }
        let now = Date()
        if now.timeIntervalSince(lastReloadAt) < 1.0 { return }
        reloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if IndexingManager.shared.isIndexingSubject.value { return }
                self.lastReloadAt = Date()
                self.reloadCurrentDirectory()
            }
        }
        reloadWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    // MARK: - Status Bar UI
    private func setupStatusBar() {
        let contentStack = NSStackView()
        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        statusBarView.addSubview(contentStack)

        let permissionLabel = NSTextField(labelWithString: "Full Disk Access: checking...")
        permissionLabel.font = DesignSystem.Typography.labelSmall
        permissionLabel.textColor = .secondaryLabelColor
        self.permissionStatusLabel = permissionLabel
        contentStack.addArrangedSubview(permissionLabel)

        let refreshButton = NSButton(title: "Re-check", target: self, action: #selector(refreshPermissionsTapped))
        refreshButton.bezelStyle = .inline
        refreshButton.controlSize = .small
        self.permissionRefreshButton = refreshButton
        contentStack.addArrangedSubview(refreshButton)

        let permissionButton = NSButton(title: "Open Settings", target: self, action: #selector(openPermissionSettingsTapped))
        permissionButton.bezelStyle = .rounded
        permissionButton.controlSize = .small
        self.permissionActionButton = permissionButton
        contentStack.addArrangedSubview(permissionButton)

        let truncationInfo = NSTextField(labelWithString: "")
        truncationInfo.font = DesignSystem.Typography.labelSmall
        truncationInfo.textColor = .systemOrange
        truncationInfo.isHidden = true
        self.truncationLabel = truncationInfo
        contentStack.addArrangedSubview(truncationInfo)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(spacer)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        contentStack.setHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let indexingLabel = NSTextField(labelWithString: "Indexing idle")
        indexingLabel.font = DesignSystem.Typography.labelSmall
        indexingLabel.textColor = .secondaryLabelColor
        indexingLabel.alignment = .right
        self.indexingStatusLabel = indexingLabel
        contentStack.addArrangedSubview(indexingLabel)

        let progressIndicator = NSProgressIndicator()
        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.doubleValue = 0
        progressIndicator.controlSize = .small
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator.widthAnchor.constraint(equalToConstant: 180).isActive = true
        self.indexingProgressIndicator = progressIndicator
        contentStack.addArrangedSubview(progressIndicator)

        let percentLabel = NSTextField(labelWithString: "0%")
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        percentLabel.textColor = .tertiaryLabelColor
        percentLabel.alignment = .right
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        percentLabel.widthAnchor.constraint(equalToConstant: 30).isActive = true
        self.indexingPercentLabel = percentLabel
        contentStack.addArrangedSubview(percentLabel)

        let indexingButton = NSButton(title: "Start Indexing", target: self, action: #selector(startIndexingTapped))
        indexingButton.bezelStyle = .rounded
        indexingButton.controlSize = .small
        self.indexingActionButton = indexingButton
        contentStack.addArrangedSubview(indexingButton)

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: statusBarView.leadingAnchor, constant: 8),
            contentStack.trailingAnchor.constraint(equalTo: statusBarView.trailingAnchor, constant: -8),
            contentStack.topAnchor.constraint(equalTo: statusBarView.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: statusBarView.bottomAnchor)
        ])
    }

    @objc private func refreshPermissionsTapped() {
        refreshPermissionStatus()
    }

    @objc private func openPermissionSettingsTapped() {
        if PermissionsManager.shared.requestFullDiskAccess() {
            permissionStatusLabel?.stringValue = "System Settings opened. Grant access, then click Re-check."
            permissionStatusLabel?.textColor = DesignSystem.Colors.textSecondary
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                self?.refreshPermissionStatus()
            }
        } else {
            permissionStatusLabel?.stringValue = "Unable to open System Settings"
            permissionStatusLabel?.textColor = NSColor.systemRed
        }
    }

    @objc private func startIndexingTapped() {
        guard !IndexingManager.shared.isIndexingSubject.value else { return }
        let hasAccess = PermissionsManager.shared.hasFullDiskAccess
        hasFullDiskAccess = hasAccess
        guard hasAccess else {
            indexingStatusLabel?.stringValue = "Indexing paused: Full Disk Access required"
            permissionStatusLabel?.stringValue = "Full Disk Access: missing (limited mode)"
            permissionStatusLabel?.textColor = NSColor.systemOrange
            return
        }
        let config = IndexingPaths.current(defaults: .standard)
        let roots = config.roots.isEmpty ? [currentDirectory] : config.roots
        guard !roots.isEmpty else {
            indexingStatusLabel?.stringValue = "No index roots configured"
            return
        }
        indexingStatusLabel?.stringValue = "Indexing requested..."
        IndexingManager.shared.statusSubject.send("Indexing requested...")
        indexingProgressIndicator?.doubleValue = 0
        indexingPercentLabel?.stringValue = "0%"
        indexingActionButton?.isEnabled = false
        IndexingManager.shared.startGlobalIndexing(roots: roots, includeHidden: false)
    }

    private func refreshPermissionStatus() {
        permissionStatusLabel?.stringValue = "Full Disk Access: checking..."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let hasAccess = PermissionsManager.shared.hasFullDiskAccess
            DispatchQueue.main.async {
                self.hasFullDiskAccess = hasAccess
                if hasAccess {
                    self.permissionStatusLabel?.stringValue = "Full Disk Access: granted"
                    self.permissionStatusLabel?.textColor = NSColor.systemGreen
                } else {
                    self.permissionStatusLabel?.stringValue = "Full Disk Access: missing (limited mode)"
                    self.permissionStatusLabel?.textColor = NSColor.systemOrange
                }
            }
        }
    }

    private func scheduleLoadSafetyTimeout(for url: URL, generation: UInt64) {
        cancelLoadSafetyTimeout()
        loadSafetyGeneration = generation
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.loadSafetyGeneration == generation else { return }
            guard self.currentDirectory.path == url.path else { return }
            guard !self.loadingOverlay.isHidden else { return }

            self.loadingOverlay.hide()
            guard self.allFiles.isEmpty else { return }

            let folderName = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            self.emptyStateView.configure(
                title: "Loading Is Taking Longer Than Expected",
                subtitle: "Scanning \(folderName). Files will appear as soon as they are discovered.",
                iconSystemName: "hourglass"
            )
            self.emptyStateView.isHidden = false
        }
        loadSafetyWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: workItem)
    }

    private func cancelLoadSafetyTimeout(for generation: UInt64? = nil) {
        if let generation = generation, generation != loadSafetyGeneration {
            return
        }
        loadSafetyWorkItem?.cancel()
        loadSafetyWorkItem = nil
    }

    private func isCurrentLoad(_ generation: UInt64, url: URL) -> Bool {
        loadGeneration == generation && currentDirectory.path == url.path
    }
}

// MARK: - Quick Look support
extension FileListController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func togglePreviewPanel() {
        if QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        } else {
            let panel = QLPreviewPanel.shared()!
            panel.dataSource = self
            panel.delegate = self
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        return fileListView.selectedFiles().count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let selected = fileListView.selectedFiles()
        guard index >= 0 && index < selected.count else { return nil }
        return selected[index].url as NSURL
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        return true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.delegate = self
        panel.dataSource = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        // No-op
    }
}

private final class EscapeCancelTextField: NSTextField {
    var onEscapeKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape key
            onEscapeKey?()
        } else {
            super.keyDown(with: event)
        }
    }
}

extension FileListController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField.tag == 999 else { return }
        
        let newName = textField.stringValue
        let originalName = originalRenameName
        
        textField.removeFromSuperview()
        
        let row = fileListView.selectedRow
        if row >= 0,
           let cellView = fileListView.cellView(atRow: row) {
            cellView.textField?.isHidden = false
        }
        currentInlineRenameTextField = nil
        
        if inlineRenameCancelled {
            inlineRenameCancelled = false
            originalRenameURL = nil
            originalRenameName = ""
            return
        }
        
        if newName == originalName || newName.isEmpty {
            originalRenameURL = nil
            originalRenameName = ""
            return
        }
        
        guard let originalURL = originalRenameURL else { return }
        
        let newURL = originalURL.deletingLastPathComponent().appendingPathComponent(newName)
        
        let startTime = Date()
        do {
            try FileManager.default.moveItem(at: originalURL, to: newURL)
            let durationMs = Date().timeIntervalSince(startTime) * 1000
            
            undoManager?.registerUndo(withTarget: self) { target in
                target.performInlineRenameUndo(originalURL: newURL, newName: originalName)
            }
            undoManager?.setActionName("Rename")
            
            FileOperationHistory.shared.record(.rename(original: originalURL, renamed: newURL))
            OperationTelemetry.shared.record(
                type: .rename,
                success: true,
                durationMs: durationMs,
                sourcePath: originalURL.path,
                destPath: newURL.path
            )
            
            loadDirectory(currentDirectory)
        } catch {
            let durationMs = Date().timeIntervalSince(startTime) * 1000
            OperationTelemetry.shared.record(
                type: .rename,
                success: false,
                durationMs: durationMs,
                sourcePath: originalURL.path,
                destPath: newURL.path
            )
            AppLogger.shared.error("Rename failed: \(error)", category: .fileOperations)
        }
        
        originalRenameURL = nil
        originalRenameName = ""
    }
    
    private func performInlineRenameUndo(originalURL: URL, newName: String) {
        let newURL = originalURL.deletingLastPathComponent().appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: originalURL, to: newURL)
            FileOperationHistory.shared.record(.rename(original: originalURL, renamed: newURL))
            loadDirectory(currentDirectory)
        } catch {
            AppLogger.shared.error("Undo rename failed: \(error)", category: .fileOperations)
        }
    }
    
    private func isValidFilename(_ name: String) -> Bool {
        !name.isEmpty &&
        name.range(of: "[\\\\/:*?\"<>|]", options: .regularExpression) == nil &&
        name.count <= 255 &&
        name != "."
    }
}

// MARK: - SearchFilterPanelDelegate
extension FileListController: SearchFilterPanelDelegate {
    func filterPanel(_ panel: SearchFilterPanel, didChangeFilters filters: SearchFilter) {
        applySearchFilters()
    }

    private func applySearchFilters() {
        guard !currentSearchQuery.isEmpty else {
            fileListView.setFiles(allFiles)
            return
        }

        let filtered = searchFilterPanel.applyFilters(to: allFiles)
        let query = currentSearchQuery.lowercased()
        let results = filtered.filter { $0.name.lowercased().contains(query) }
        fileListView.setFiles(results)
    }
}
