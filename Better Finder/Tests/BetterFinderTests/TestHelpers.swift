import Foundation

/// Shared test utilities to avoid duplication across test files
enum TestHelpers {
    static func makeTempDir(prefix: String = "") -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
        let name = prefix.isEmpty ? UUID().uuidString : "\(prefix)_\(UUID().uuidString)"
        let dir = base.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func writeFile(at url: URL, bytes: Int, pattern: UInt8 = 0xAB) {
        let data = Data(repeating: pattern, count: bytes)
        try! data.write(to: url, options: .atomic)
    }

    static func cleanupTempDir(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func cleanupTempDirs(withPrefix prefix: String) {
        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory())
        let fm = FileManager.default
        if let contents = try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
            for url in contents where url.lastPathComponent.hasPrefix(prefix) {
                try? fm.removeItem(at: url)
            }
        }
    }
}
