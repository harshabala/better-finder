import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class MetadataIndex {
    static let shared = MetadataIndex()

    struct IndexedEntry {
        let path: String
        let parent: String
        let name: String
        let extension_: String
        let isDirectory: Bool
        let isHidden: Bool
        let size: Int64
        let mtime: TimeInterval
    }

    private let queue = DispatchQueue(label: "BetterFinder.MetadataIndex")
    private var db: OpaquePointer?
    private var dirtyDirectories = Set<String>()

    private init() {
        queue.sync {
            openDatabase()
            createTables()
        }
    }

    func markDirty(_ path: String) {
        queue.async {
            self.dirtyDirectories.insert(path)
        }
    }

    func clearDirty(_ path: String) {
        queue.async {
            self.dirtyDirectories.remove(path)
        }
    }

    func isDirty(_ path: String) -> Bool {
        queue.sync {
            dirtyDirectories.contains(path)
        }
    }

    func directoryState(path: String) -> (mtime: TimeInterval, lastScan: TimeInterval)? {
        queue.sync {
            guard db != nil else { return nil }
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = "SELECT mtime, last_scan FROM directories WHERE path = ? LIMIT 1;"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            sqlite3_bind_text(statement, 1, (path as NSString).utf8String, -1, sqliteTransient)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            let mtime = sqlite3_column_double(statement, 0)
            let lastScan = sqlite3_column_double(statement, 1)
            return (mtime, lastScan)
        }
    }

    func listChildren(parentPath: String, includeHidden: Bool) -> [FileMetadata] {
        if let shared = SharedIndexMap.shared.entries(in: parentPath, includeHidden: includeHidden) {
            return shared
        }
        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, extension, is_dir, is_hidden, size, mtime
            FROM files
            WHERE parent = ?
            ORDER BY name COLLATE NOCASE ASC;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (parentPath as NSString).utf8String, -1, sqliteTransient)

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let ext = String(cString: sqlite3_column_text(statement, 2))
                let isDir = sqlite3_column_int(statement, 3) == 1
                let isHidden = sqlite3_column_int(statement, 4) == 1
                let size = sqlite3_column_int64(statement, 5)
                let mtime = sqlite3_column_double(statement, 6)
                if !includeHidden && isHidden { continue }

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.cachedMetadata(
                    for: url,
                    name: name,
                    extension: ext,
                    isDirectory: isDir,
                    isHidden: isHidden,
                    size: size,
                    mtime: mtime
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func listDescendants(parentPath: String, includeHidden: Bool, limit: Int = 50000) -> [FileMetadata] {
        if let shared = SharedIndexMap.shared.descendants(of: parentPath, includeHidden: includeHidden, limit: limit) {
            return shared
        }
        var base = parentPath
        if base.count > 1 && base.hasSuffix("/") {
            base.removeLast()
        }
        let escapedBase = base
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likeQuery = escapedBase == "/" ? "/%" : "\(escapedBase)/%"
        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, is_dir, is_hidden
            FROM files
            WHERE path LIKE ? ESCAPE '\\\\'
            ORDER BY name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (likeQuery as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 2, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func searchDescendants(parentPath: String, query: String, includeHidden: Bool, limit: Int = 200) -> [FileMetadata] {
        if let shared = SharedIndexMap.shared.searchDescendants(parent: parentPath, query: query, includeHidden: includeHidden, limit: limit) {
            return shared
        }
        var base = parentPath
        if base.count > 1 && base.hasSuffix("/") {
            base.removeLast()
        }
        let escapedBase = base
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let escapedQuery = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likePath = escapedBase == "/" ? "/%" : "\(escapedBase)/%"
        let likeName = "%\(escapedQuery)%"

        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, is_dir, is_hidden
            FROM files
            WHERE path LIKE ? ESCAPE '\\\\' AND name LIKE ? ESCAPE '\\\\'
            ORDER BY name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (likePath as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 2, (likeName as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 3, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func replaceChildren(parentPath: String, items: [FileMetadata], directoryMTime: TimeInterval) {
        let entries = items.map { item in
            let ext = URL(fileURLWithPath: item.url.path).pathExtension
            return IndexedEntry(
                path: item.url.path,
                parent: parentPath,
                name: item.name,
                extension_: ext,
                isDirectory: item.isDirectory,
                isHidden: item.isHidden,
                size: item.size,
                mtime: item.modificationDate.timeIntervalSince1970
            )
        }
        replaceChildren(parentPath: parentPath, entries: entries, directoryMTime: directoryMTime)
    }

    func replaceChildren(parentPath: String, entries: [IndexedEntry], directoryMTime: TimeInterval) {
        queue.async {
            guard self.db != nil else { return }
            self.execute("BEGIN TRANSACTION;")
            self.deleteChildren(parentPath: parentPath)
            self.upsertDirectoryState(path: parentPath, mtime: directoryMTime)
            self.upsertEntries(entries)
            self.execute("COMMIT;")
            self.dirtyDirectories.remove(parentPath)
        }
    }

    func searchByName(in directory: String, query: String, limit: Int = 200) -> [FileMetadata] {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likeQuery = "%\(escaped)%"
        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, is_dir, is_hidden
            FROM files
            WHERE parent = ? AND name LIKE ? ESCAPE '\\\\'
            ORDER BY name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (directory as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 2, (likeQuery as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 3, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    func searchAllByName(query: String, limit: Int = 200) -> [FileMetadata] {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let likeQuery = "%\(escaped)%"
        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT path, name, is_dir, is_hidden
            FROM files
            WHERE name LIKE ? ESCAPE '\\\\'
            ORDER BY name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (likeQuery as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 2, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let isDir = sqlite3_column_int(statement, 2) == 1
                let isHidden = sqlite3_column_int(statement, 3) == 1

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.metadata(
                    for: url,
                    fallbackName: name,
                    fallbackIsDirectory: isDir,
                    fallbackIsHidden: isHidden
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }

    // MARK: - Private
    private func openDatabase() {
        let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let appDir = supportURL?.appendingPathComponent("BetterFinder", isDirectory: true) else { return }
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        let dbURL = appDir.appendingPathComponent("metadata-index.sqlite")

        if sqlite3_open(dbURL.path, &db) != SQLITE_OK {
            db = nil
        }
    }

    private func createTables() {
        execute("PRAGMA journal_mode = WAL;")
        execute("PRAGMA synchronous = NORMAL;")
        execute("PRAGMA temp_store = MEMORY;")

        execute("""
        CREATE TABLE IF NOT EXISTS directories (
            path TEXT PRIMARY KEY,
            mtime REAL NOT NULL,
            last_scan REAL NOT NULL
        );
        """)

        execute("""
        CREATE TABLE IF NOT EXISTS files (
            path TEXT PRIMARY KEY,
            parent TEXT NOT NULL,
            name TEXT NOT NULL,
            extension TEXT NOT NULL DEFAULT '',
            is_dir INTEGER NOT NULL,
            is_hidden INTEGER NOT NULL,
            size INTEGER NOT NULL DEFAULT 0,
            mtime REAL NOT NULL DEFAULT 0
        );
        """)

        migrateFilesSchemaIfNeeded()

        execute("CREATE INDEX IF NOT EXISTS idx_files_parent ON files(parent);")
        execute("CREATE INDEX IF NOT EXISTS idx_files_name ON files(name);")

        // FTS5 for instant search
        execute("""
        CREATE VIRTUAL TABLE IF NOT EXISTS files_fts USING fts5(
            name, extension, path, content='files', content_rowid='rowid'
        );
        """)

        // Triggers to keep FTS in sync
        execute("""
        CREATE TRIGGER IF NOT EXISTS files_ai AFTER INSERT ON files BEGIN
            INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path);
        END;
        """)
        execute("""
        CREATE TRIGGER IF NOT EXISTS files_ad AFTER DELETE ON files BEGIN
            INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path);
        END;
        """)
        execute("""
        CREATE TRIGGER IF NOT EXISTS files_au AFTER UPDATE ON files BEGIN
            INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path);
            INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path);
        END;
        """)
    }

    private func migrateFilesSchemaIfNeeded() {
        guard db != nil else { return }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }

        guard sqlite3_prepare_v2(db, "PRAGMA table_info(files);", -1, &statement, nil) == SQLITE_OK else { return }
        var columns: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) {
                columns.append(String(cString: name))
            }
        }

        // Check if we need to add new columns
        if !columns.contains("extension") && columns.contains("path") {
            execute("ALTER TABLE files ADD COLUMN extension TEXT NOT NULL DEFAULT '';")
        }
        if !columns.contains("size") && columns.contains("path") {
            execute("ALTER TABLE files ADD COLUMN size INTEGER NOT NULL DEFAULT 0;")
        }
        if !columns.contains("mtime") && columns.contains("path") {
            execute("ALTER TABLE files ADD COLUMN mtime REAL NOT NULL DEFAULT 0;")
        }

        // Legacy migration: remove old columns if present
        if columns.contains("mod") || columns.contains("type") {
            execute("DROP TABLE IF EXISTS files;")
        }
    }

    private func execute(_ sql: String) {
        guard db != nil else { return }
        var error: UnsafeMutablePointer<Int8>?
        sqlite3_exec(db, sql, nil, nil, &error)
        if error != nil {
            sqlite3_free(error)
        }
    }

    private func deleteChildren(parentPath: String) {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "DELETE FROM files WHERE parent = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(statement, 1, (parentPath as NSString).utf8String, -1, sqliteTransient)
        sqlite3_step(statement)
    }

    private func upsertDirectoryState(path: String, mtime: TimeInterval) {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = """
        INSERT INTO directories (path, mtime, last_scan)
        VALUES (?, ?, ?)
        ON CONFLICT(path) DO UPDATE SET mtime=excluded.mtime, last_scan=excluded.last_scan;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(statement, 1, (path as NSString).utf8String, -1, sqliteTransient)
        sqlite3_bind_double(statement, 2, mtime)
        sqlite3_bind_double(statement, 3, Date().timeIntervalSince1970)
        sqlite3_step(statement)
    }

    private func upsertEntries(_ items: [IndexedEntry]) {
        guard !items.isEmpty else { return }
        let sql = """
        INSERT INTO files (path, parent, name, extension, is_dir, is_hidden, size, mtime)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(path) DO UPDATE SET
            parent=excluded.parent,
            name=excluded.name,
            extension=excluded.extension,
            is_dir=excluded.is_dir,
            is_hidden=excluded.is_hidden,
            size=excluded.size,
            mtime=excluded.mtime;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }

        for item in items {
            sqlite3_bind_text(statement, 1, (item.path as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 2, (item.parent as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 3, (item.name as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_text(statement, 4, (item.extension_ as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 5, item.isDirectory ? 1 : 0)
            sqlite3_bind_int(statement, 6, item.isHidden ? 1 : 0)
            sqlite3_bind_int64(statement, 7, item.size)
            sqlite3_bind_double(statement, 8, item.mtime)
            sqlite3_step(statement)
            sqlite3_reset(statement)
        }
    }

    // MARK: - FTS Search
    func ftsSearch(query: String, limit: Int = 200) -> [FileMetadata] {
        let sanitized = query
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
        guard !sanitized.isEmpty else { return [] }
        let ftsQuery = "\"\(sanitized)\"*"

        return queue.sync {
            guard db != nil else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = """
            SELECT f.path, f.name, f.extension, f.is_dir, f.is_hidden, f.size, f.mtime
            FROM files f
            WHERE f.path IN (SELECT path FROM files_fts WHERE files_fts MATCH ?)
            ORDER BY f.name COLLATE NOCASE ASC
            LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(statement, 1, (ftsQuery as NSString).utf8String, -1, sqliteTransient)
            sqlite3_bind_int(statement, 2, Int32(limit))

            while sqlite3_step(statement) == SQLITE_ROW {
                let path = String(cString: sqlite3_column_text(statement, 0))
                let name = String(cString: sqlite3_column_text(statement, 1))
                let ext = String(cString: sqlite3_column_text(statement, 2))
                let isDir = sqlite3_column_int(statement, 3) == 1
                let isHidden = sqlite3_column_int(statement, 4) == 1
                let size = sqlite3_column_int64(statement, 5)
                let mtime = sqlite3_column_double(statement, 6)

                let url = URL(fileURLWithPath: path)
                if let metadata = MetadataHotCache.shared.cachedMetadata(
                    for: url,
                    name: name,
                    extension: ext,
                    isDirectory: isDir,
                    isHidden: isHidden,
                    size: size,
                    mtime: mtime
                ) {
                    results.append(metadata)
                }
            }
            return results
        }
    }
}
