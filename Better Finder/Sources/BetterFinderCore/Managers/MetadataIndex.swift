import Foundation
import AppKit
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
    private var dbPath: String?
    private var dirtyDirectories = Set<String>()
    private var writeOperationCount = 0
    private let walCheckpointInterval = 64
    private let walHardLimitBytes: UInt64 = 512 * 1024 * 1024

    private init() {
        queue.sync {
            openDatabase()
            createTables()
        }
    }
    
    // For testing
    func reopen(at path: String? = nil) {
        queue.sync {
            if db != nil {
                maybeCheckpointWal(forceTruncate: true)
                sqlite3_close(db)
                db = nil
            }
            if let path = path {
                setenv("BF_INDEX_DB_PATH", path, 1)
            }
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

    func reset() {
        queue.sync {
            execute("DELETE FROM directories;")
            execute("DELETE FROM files;")
            execute("DELETE FROM files_fts;")
            maybeCheckpointWal(afterWrite: true, forceTruncate: true)
            dirtyDirectories.removeAll()
        }
    }

    func isDirty(_ path: String) -> Bool {
        let path = IndexingPaths.normalize(path)
        return queue.sync {
            dirtyDirectories.contains(path)
        }
    }


    func wait() {
        queue.sync { }
    }




    func directoryState(path: String) -> (mtime: TimeInterval, lastScan: TimeInterval)? {
        let path = IndexingPaths.normalize(path)
        return queue.sync {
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
        let parentPath = IndexingPaths.normalize(parentPath)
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
            WHERE path LIKE ? ESCAPE '\\'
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
        let parentPath = IndexingPaths.normalize(parentPath)
        if let shared = SharedIndexMap.shared.searchDescendants(parent: parentPath, query: query, includeHidden: includeHidden, limit: limit) {
            return shared
        }
        let base = parentPath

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
            WHERE path LIKE ? ESCAPE '\\' AND name LIKE ? ESCAPE '\\'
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
        let parentPath = IndexingPaths.normalize(parentPath)
        let entries = items.map { item in
            let path = IndexingPaths.normalize(item.url.path)
            let ext = URL(fileURLWithPath: path).pathExtension
            return IndexedEntry(
                path: path,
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
        let parentPath = IndexingPaths.normalize(parentPath)
        let normalizedEntries = entries.map { entry in
            IndexedEntry(
                path: IndexingPaths.normalize(entry.path),
                parent: parentPath,
                name: entry.name,
                extension_: entry.extension_,
                isDirectory: entry.isDirectory,
                isHidden: entry.isHidden,
                size: entry.size,
                mtime: entry.mtime
            )
        }
        queue.async {
            guard self.db != nil else { return }
            
            var success = false
            var retries = 0
            while !success && retries < 5 {
                if self.execute("BEGIN IMMEDIATE TRANSACTION;") == SQLITE_OK {
                    self.deleteChildren(parentPath: parentPath)
                    self.upsertDirectoryState(path: parentPath, mtime: directoryMTime)
                    self.upsertEntries(normalizedEntries)
                    
                    if self.execute("COMMIT;") == SQLITE_OK {
                        success = true
                        self.dirtyDirectories.remove(parentPath)
                    } else {
                         _ = self.execute("ROLLBACK;")
                    }
                } else {
                    DebugLogger.shared.log("MetadataIndex: Busy/Locked, retrying \(retries + 1)/5")
                    Thread.sleep(forTimeInterval: 0.1 * Double(retries + 1))
                }
                retries += 1
            }
            if !success {
                let msg = "MetadataIndex: Failed to update children for \(parentPath) after retries"
                DebugLogger.shared.log(msg)
                print(msg)
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "Indexing Error"
                    alert.informativeText = "The application couldn't write to the index due to a database lock. Please restart the app if this persists.\nPath: \(parentPath)"
                    alert.alertStyle = .critical
                    alert.runModal()
                }
            }
        }
    }


    func searchByName(in directory: String, query: String, limit: Int = 200) -> [FileMetadata] {
        let directory = IndexingPaths.normalize(directory)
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
            WHERE parent = ? AND name LIKE ? ESCAPE '\\'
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
            guard let db = db else { return [] }
            var results: [FileMetadata] = []
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql: String
            if query.isEmpty {
                sql = "SELECT path, name, is_dir, is_hidden FROM files ORDER BY name COLLATE NOCASE ASC LIMIT ?;"
            } else {
                sql = """
                SELECT path, name, is_dir, is_hidden
                FROM files
                WHERE name LIKE ? ESCAPE '\\'
                ORDER BY name COLLATE NOCASE ASC
                LIMIT ?;
                """
            }
            
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            
            if query.isEmpty {
                sqlite3_bind_int(statement, 1, Int32(limit))
            } else {
                sqlite3_bind_text(statement, 1, (likeQuery as NSString).utf8String, -1, sqliteTransient)
                sqlite3_bind_int(statement, 2, Int32(limit))
            }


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
        let dbPath: String
        if let _ = getenv("BF_TEST_DB_IN_MEMORY") {
            dbPath = ":memory:"
        } else if let envPath = getenv("BF_INDEX_DB_PATH") {
            dbPath = String(cString: envPath)
        } else {
            let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            guard let appDir = supportURL?.appendingPathComponent("BetterFinder", isDirectory: true) else { return }
            try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
            dbPath = appDir.appendingPathComponent("metadata-index.sqlite").path
        }

        self.dbPath = dbPath
        if sqlite3_open(dbPath, &db) != SQLITE_OK {
            db = nil
            print("MetadataIndex: openDatabase failed for \(dbPath)")
        } else {
            print("MetadataIndex: openDatabase success for \(dbPath), db handle: \(db!)")
            // Enable WAL mode for better concurrency (only for file-based DBs)
            if dbPath != ":memory:" {
                execute("PRAGMA journal_mode = WAL;")
                execute("PRAGMA busy_timeout = 5000;")
                // Limit WAL to ~64MB to trigger faster checkpoints if autorelease fails
                execute("PRAGMA journal_size_limit = 67108864;")
            }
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

    @discardableResult
    private func execute(_ sql: String) -> Int32 {
        guard let db = db else { 
            print("MetadataIndex: execute failed - db is nil")
            return SQLITE_ERROR
        }
        var error: UnsafeMutablePointer<Int8>?
        let result = sqlite3_exec(db, sql, nil, nil, &error)
        if result != SQLITE_OK {
            let msg = error != nil ? String(cString: error!) : "unknown error"
            if result != SQLITE_BUSY && result != SQLITE_LOCKED {
                print("MetadataIndex: SQL error executing \(sql): \(msg)")
            }
            if error != nil { sqlite3_free(error) }
        }
        return result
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
        guard !items.isEmpty else { 
            print("MetadataIndex: upsertEntries called with empty list")
            return 
        }
        print("MetadataIndex: upserting \(items.count) entries")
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
        let preRes = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        if preRes != SQLITE_OK {
            let msg = String(cString: sqlite3_errmsg(db))
            print("MetadataIndex: upsert prepare failed: \(msg) (\(preRes))")
            return
        }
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
            
            let res = sqlite3_step(statement)
            if res != SQLITE_DONE {
                print("MetadataIndex: upsert step failed for \(item.path): \(res)")
            }
            sqlite3_reset(statement)
        }
        print("MetadataIndex: upserted \(items.count) entries successfully")
        maybeCheckpointWal(afterWrite: true)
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
    private func maybeCheckpointWal(afterWrite: Bool = false, forceTruncate: Bool = false) {
        if forceTruncate {
            execute("PRAGMA wal_checkpoint(TRUNCATE);")
            return
        }
        if afterWrite {
            writeOperationCount += 1
            if writeOperationCount >= walCheckpointInterval {
                writeOperationCount = 0
                // If WAL is huge (over hard limit), force TRUNCATE to reclaim disk space immediately
                if let dbPath = self.dbPath, 
                   let attrs = try? FileManager.default.attributesOfItem(atPath: dbPath + "-wal"),
                   let size = attrs[.size] as? UInt64, 
                   size > walHardLimitBytes {
                     print("MetadataIndex: WAL size \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) exceeds limit, forcing TRUNCATE")
                     execute("PRAGMA wal_checkpoint(TRUNCATE);")
                } else {
                     execute("PRAGMA wal_checkpoint(PASSIVE);")
                }
            }
        }
    }
}
