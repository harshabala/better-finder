import AppKit

protocol FileListViewProtocol: AnyObject {
    var fileListDelegate: ModernFileListDelegate? { get set }
    func setFiles(_ files: [FileMetadata])
    func appendFiles(_ newFiles: [FileMetadata])
    func resetFiles()
    func setFlattened(_ enabled: Bool, baseDirectory: URL)
    func setDisplayMode(_ mode: FileListDisplayMode)
    func selectedFile() -> FileMetadata?
    func goForward()
    func selectedFiles() -> [FileMetadata]
    func selectAll()
    var selectedRow: Int { get }
    func cellView(atRow row: Int) -> NSTableCellView?
    func setSectionData(_ data: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)])
    var sectionData: [(group: FileGroup, files: [FileMetadata], isCollapsed: Bool)] { get }
}
