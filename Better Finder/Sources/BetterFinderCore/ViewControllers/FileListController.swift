import AppKit
import Combine

class FileListController: NSViewController {
    
    // MARK: - Views
    private let containerView = NSView()
    private let pathBar = ModernPathBar()
    private let filterBar = NSView()
    private let filterStack = NSStackView()
    private let filterLabel = NSTextField(labelWithString: "Filter")
    private let filterControl = NSSegmentedControl()
    private let saveSearchButton = NSButton()

    private var fileListView: (NSView & FileListViewProtocol)
    private let listContainerView = NSView()
    private let loadingOverlay = LoadingOverlay()
    private let emptyStateView = EmptyStateView()
    
    // MARK: - State
    private var currentDirectory: URL
    private var allFiles: [FileMetadata] = []
    private var loadTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var selectedFile: FileMetadata?
    private var recentDirectories: [URL] = []
    private var directoryWatcher: DispatchSourceFileSystemObject?
    private var directoryFD: CInt = -1
    private var reloadWorkItem: DispatchWorkItem?
    private var currentSearchQuery: String = ""
    private var flattenedMode: Bool = false
    private var filterBarHeight: NSLayoutConstraint?
    private var flattenedFilter: FlattenedFilter = .all
    private var displayMode: FileListDisplayMode = .list
    
    private var cancellables = Set<AnyCancellable>()
    
    // MARK: - Settings
    private var sortOption: SortOption = .name
    private var showHidden: Bool = false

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
    
    // MARK: - Init
    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.currentDirectory = directory
        
        // Initial View Setup
        if SettingsManager.shared.useMetalList {
            self.fileListView = MetalFileListView()
        } else {
            self.fileListView = ModernFileListView()
        }
        
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) { fatalError() }
    
    deinit {
        stopWatchingDirectory()
    }
    
    // MARK: - Lifecycle
    override func loadView() {
        view = containerView
        view.wantsLayer = true
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
        setupBindings()
        loadDirectory(currentDirectory)
    }
    
    private func setupViews() {
        // Path bar
        pathBar.translatesAutoresizingMaskIntoConstraints = false
        pathBar.delegate = self
        containerView.addSubview(pathBar)

        // Filter bar (flattened mode only)
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.wantsLayer = true
        filterBar.layer?.backgroundColor = DesignSystem.Colors.surfaceBase.nsColor.cgColor
        containerView.addSubview(filterBar)

        filterStack.orientation = .horizontal
        filterStack.alignment = .centerY
        filterStack.spacing = DesignSystem.Spacing.sm
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterBar.addSubview(filterStack)

        filterLabel.font = DesignSystem.Typography.labelSmall.nsFont
        filterLabel.textColor = DesignSystem.Colors.textTertiary.nsColor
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
        saveSearchButton.contentTintColor = DesignSystem.Colors.textSecondary.nsColor
        saveSearchButton.target = self
        saveSearchButton.action = #selector(saveSearchTapped)
        saveSearchButton.toolTip = "Save Flattened Search"
        saveSearchButton.isHidden = true
        filterStack.addArrangedSubview(saveSearchButton)
        
        // File list container
        listContainerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(listContainerView)
        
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
        NSLayoutConstraint.activate([
            pathBar.topAnchor.constraint(equalTo: safeTop),
            pathBar.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            pathBar.heightAnchor.constraint(equalToConstant: 40),
            
            filterBar.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            filterBar.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            filterBarHeight!,
            
            filterStack.leadingAnchor.constraint(equalTo: filterBar.leadingAnchor, constant: DesignSystem.Spacing.md),
            filterStack.trailingAnchor.constraint(lessThanOrEqualTo: filterBar.trailingAnchor, constant: -DesignSystem.Spacing.md),
            filterStack.centerYAnchor.constraint(equalTo: filterBar.centerYAnchor),
            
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
    }
    
    // MARK: - Loading
    func loadDirectory(_ url: URL, animated: Bool = true) {
        // Cancel previous load
        loadTask?.cancel()
        
        currentDirectory = url
        onDirectoryChanged?(url)
        updateRecents(with: url)
        startWatchingDirectory(url)
        pathBar.setURL(url)
        pathBar.setFlattenedEnabled(flattenedMode)
        updateFilterBarVisibility()
        allFiles.removeAll()
        emptyStateView.isHidden = true
        fileListView.resetFiles()
        fileListView.setFlattened(flattenedMode, baseDirectory: url)
        
        // Show loading
        if animated {
            loadingOverlay.show()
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
                    
                    accumulated.append(contentsOf: batch)
                    
                    await MainActor.run {
                        self.allFiles.append(contentsOf: batch)
                        if self.currentSearchQuery.isEmpty {
                            self.fileListView.appendFiles(batch)
                        }
                        
                        // Hide loading after first batch
                        if animated && !self.loadingOverlay.isHidden {
                            self.loadingOverlay.hide()
                        }
                    }
                }
                
                await MainActor.run {
                    self.allFiles = accumulated
                    if self.flattenedMode {
                        self.applyFlattenedFilter()
                    } else if self.currentSearchQuery.isEmpty {
                        self.emptyStateView.isHidden = !accumulated.isEmpty
                    } else {
                        self.search(query: self.currentSearchQuery)
                    }
                    self.loadingOverlay.hide()
                }
                
                self.prefetchForInstantFeel(files: accumulated)
                
            } catch {
                await MainActor.run {
                    self.loadingOverlay.hide()
                    self.showError(error)
                }
            }
        }
    }
    
    // MARK: - Search
    func search(query: String) {
        searchTask?.cancel()
        currentSearchQuery = query
        
        guard !query.isEmpty else {
            if flattenedMode {
                applyFlattenedFilter()
            } else {
                fileListView.setFiles(allFiles)
            }
            return
        }

        if flattenedMode {
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.applyFlattenedFilter()
                }
            }
        } else {
            searchTask = Task {
                do {
                    try await Task.sleep(nanoseconds: 150_000_000)
                    guard !Task.isCancelled else { return }
                    
                    let results = try await AsyncFileManager.shared.search(
                        in: currentDirectory,
                        query: query
                    )
                    
                    guard !Task.isCancelled else { return }
                    
                    await MainActor.run {
                        self.fileListView.setFiles(results)
                    }
                } catch {
                    print("Search error: \(error)")
                }
            }
        }
    }
    
    // MARK: - Actions
    func goUp() {
        let parent = currentDirectory.deletingLastPathComponent()
        loadDirectory(parent)
    }
    
    func reloadCurrentDirectory() {
        loadDirectory(currentDirectory)
    }
    
    private func addCurrentListView() {
        fileListView.translatesAutoresizingMaskIntoConstraints = false
        fileListView.delegate = self
        listContainerView.addSubview(fileListView)
        fileListView.setDisplayMode(displayMode)
        
        NSLayoutConstraint.activate([
            fileListView.topAnchor.constraint(equalTo: listContainerView.topAnchor),
            fileListView.leadingAnchor.constraint(equalTo: listContainerView.leadingAnchor),
            fileListView.trailingAnchor.constraint(equalTo: listContainerView.trailingAnchor),
            fileListView.bottomAnchor.constraint(equalTo: listContainerView.bottomAnchor)
        ])
    }
    
    func updateViewMode(_ mode: FileListDisplayMode) {
        guard mode != displayMode else { return }
        
        // Remove current view
        fileListView.removeFromSuperview()
        
        // Create new view based on mode
        switch mode {
        case .list:
            if SettingsManager.shared.useMetalList {
                fileListView = MetalFileListView()
            } else {
                fileListView = ModernFileListView()
            }
        case .grid:
            let gridView = ModernFileListView()
            fileListView = gridView
        case .columns:
            fileListView = ColumnViewFileListView()
        }
        
        displayMode = mode
        addCurrentListView()
        
        // Restore state
        fileListView.setFiles(allFiles)
        if flattenedMode {
            fileListView.setFlattened(true, baseDirectory: currentDirectory)
        }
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

    func currentDisplayMode() -> FileListDisplayMode {
        displayMode
    }

    func recentDirectories(limit: Int = 6) -> [URL] {
        Array(recentDirectories.prefix(limit))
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
        emptyStateView.isHidden = !filtered.isEmpty
        updateSaveSearchVisibility()
    }

    private func updateSaveSearchVisibility() {
        let visible = flattenedMode && !currentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        saveSearchButton.isHidden = !visible
        saveSearchButton.contentTintColor = visible ? DesignSystem.Colors.primary.nsColor : DesignSystem.Colors.textSecondary.nsColor
    }

    private func prefetchForInstantFeel(files: [FileMetadata]) {
        let directories = files.filter { $0.isDirectory }.prefix(10).map { $0.url }
        if !directories.isEmpty {
            IndexingManager.shared.warmDirectories(directories, depth: 1, includeHidden: showHidden)
        }
        
        let candidates = files.filter { !$0.isDirectory && ThumbnailManager.shared.supportsThumbnail(for: $0.url) }
        if !candidates.isEmpty {
            let urls = candidates.prefix(40).map { $0.url }
            ThumbnailManager.shared.prefetchThumbnails(for: urls, size: CGSize(width: 320, height: 320))
        }
    }

    private func prefetchAdjacentDirectories() {
        guard let selected = selectedFile, selected.isDirectory else { return }
        guard let index = allFiles.firstIndex(where: { $0.url == selected.url }) else { return }

        let offsets = [-2, -1, 1, 2]
        var neighbors: [URL] = []
        for offset in offsets {
            let idx = index + offset
            guard idx >= 0, idx < allFiles.count else { continue }
            let candidate = allFiles[idx]
            if candidate.isDirectory {
                neighbors.append(candidate.url)
            }
        }

        if !neighbors.isEmpty {
            IndexingManager.shared.warmDirectories(neighbors, depth: 1, includeHidden: showHidden)
        }
    }
    
    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Error"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }
}

// MARK: - ModernFileListDelegate
extension FileListController: ModernFileListDelegate {
    func fileListDidChangeSelection(_ fileList: FileListViewProtocol) {
        selectedFile = fileList.selectedFile()
        prefetchAdjacentDirectories()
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
    
    // MARK: - Drag & Drop Support
    func fileList(_ fileList: FileListViewProtocol, validateDrop info: NSDraggingInfo) -> NSDragOperation {
        // Only allow moving for now to keep it safe
        return .move
    }
    
    func fileList(_ fileList: FileListViewProtocol, acceptDrop info: NSDraggingInfo) -> Bool {
        guard let items = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else { return false }
        
        let fileManager = FileManager.default
        var success = true
        var count = 0
        
        for srcURL in items {
            let destURL = currentDirectory.appendingPathComponent(srcURL.lastPathComponent)
            
            // Skip if same location
            if srcURL.deletingLastPathComponent() == currentDirectory { continue }
            
            do {
                try fileManager.moveItem(at: srcURL, to: destURL)
                count += 1
            } catch {
                print("Failed to move \(srcURL.lastPathComponent): \(error)")
                success = false
            }
        }
        
        if count > 0 {
            // Refresh directory to show new files
            loadDirectory(currentDirectory)
        }
        
        return success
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
}

extension FileListControllerDelegate {
    func fileListController(_ controller: FileListController, openInSecondaryPane file: FileMetadata) {}
    func fileListController(_ controller: FileListController, searchInFolder file: FileMetadata) {}
    func fileListController(_ controller: FileListController, pinFavorite file: FileMetadata) {}
    func fileListController(_ controller: FileListController, pinFlattenedRoot file: FileMetadata) {}
    func fileListController(_ controller: FileListController, didToggleFlattened enabled: Bool) {}
    func fileListController(_ controller: FileListController, saveFlattenedSearch query: String, root: URL) {}
    func fileListController(_ controller: FileListController, didRequestGetInfo file: FileMetadata) {}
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
    }
    
    func startWatchingDirectory(_ url: URL) {
        stopWatchingDirectory()
        directoryFD = open(url.path, O_EVTONLY)
        guard directoryFD >= 0 else { return }
        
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
        directoryWatcher?.cancel()
        directoryWatcher = nil
    }
    
    func scheduleReload() {
        reloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async {
                self?.reloadCurrentDirectory()
            }
        }
        reloadWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25, execute: item)
    }
}
