#include <sqlite3.h>
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include <string>
#include <vector>
#include <iostream>
#include <unordered_map>
#include <algorithm>
#include <cmath>

#ifndef SQLITE_TRANSIENT
#define SQLITE_TRANSIENT ((sqlite3_destructor_type)-1)
#endif

struct Entry {
    std::string path;
    std::string parent;
    std::string name;
    std::string extension;
    bool is_dir;
    bool is_hidden;
    int64_t size;
    double mtime;
};

struct Options {
    std::vector<std::string> roots;
    std::vector<std::string> exclude_prefixes;
    std::string db_path;
    std::string map_path;
    std::string delta_path;
    std::string heartbeat_path;
    bool include_hidden = false;
    int depth = -1; // -1 means unlimited
    bool daemon = false;
    int interval = 300;
};

static double now_seconds() {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return static_cast<double>(ts.tv_sec) + (static_cast<double>(ts.tv_nsec) / 1e9);
}

static void write_heartbeat(const std::string &path) {
    if (path.empty()) return;
    FILE *fp = std::fopen(path.c_str(), "w");
    if (fp) {
        double ts = now_seconds();
        std::fprintf(fp, "%.3f\n", ts);
        std::fclose(fp);
    }
}

static double dir_mtime(const std::string &path) {
    struct stat st;
    if (stat(path.c_str(), &st) != 0) {
        return 0.0;
    }
    return static_cast<double>(st.st_mtimespec.tv_sec) + (static_cast<double>(st.st_mtimespec.tv_nsec) / 1e9);
}

static bool is_hidden_name(const char *name) {
    return name && name[0] == '.' && std::strcmp(name, ".") != 0 && std::strcmp(name, "..") != 0;
}

static std::string join_path(const std::string &dir, const std::string &name) {
    if (dir.empty() || dir == "/") {
        return "/" + name;
    }
    if (dir.back() == '/') {
        return dir + name;
    }
    return dir + "/" + name;
}

static std::string normalize_path(std::string path) {
    if (path.empty()) return path;
    while (path.size() > 1 && path.back() == '/') {
        path.pop_back();
    }
    return path;
}

static bool should_exclude(const std::string &path, const std::vector<std::string> &exclude_prefixes) {
    std::string normalized = normalize_path(path);
    for (const auto &prefix_raw : exclude_prefixes) {
        std::string prefix = normalize_path(prefix_raw);
        if (prefix.empty()) continue;
        if (normalized == prefix) return true;
        if (normalized.size() > prefix.size() &&
            normalized.compare(0, prefix.size(), prefix) == 0 &&
            normalized[prefix.size()] == '/') {
            return true;
        }
    }
    return false;
}

static void ensure_tables(sqlite3 *db) {
    const char *pragmas =
        "PRAGMA journal_mode = WAL;"
        "PRAGMA synchronous = NORMAL;"
        "PRAGMA temp_store = MEMORY;";
    sqlite3_exec(db, pragmas, nullptr, nullptr, nullptr);

    const char *dirs_sql =
        "CREATE TABLE IF NOT EXISTS directories ("
        "path TEXT PRIMARY KEY,"
        "mtime REAL NOT NULL,"
        "last_scan REAL NOT NULL"
        ");";

    const char *files_sql =
        "CREATE TABLE IF NOT EXISTS files ("
        "path TEXT PRIMARY KEY,"
        "parent TEXT NOT NULL,"
        "name TEXT NOT NULL,"
        "extension TEXT NOT NULL DEFAULT '',"
        "is_dir INTEGER NOT NULL,"
        "is_hidden INTEGER NOT NULL,"
        "size INTEGER NOT NULL DEFAULT 0,"
        "mtime REAL NOT NULL DEFAULT 0"
        ");";

    // FTS5 for instant search
    const char *fts_sql =
        "CREATE VIRTUAL TABLE IF NOT EXISTS files_fts USING fts5("
        "name, extension, path, content='files', content_rowid='rowid'"
        ");";

    // Triggers to keep FTS in sync
    const char *trigger_insert =
        "CREATE TRIGGER IF NOT EXISTS files_ai AFTER INSERT ON files BEGIN "
        "INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path); END;";
    const char *trigger_delete =
        "CREATE TRIGGER IF NOT EXISTS files_ad AFTER DELETE ON files BEGIN "
        "INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path); END;";
    const char *trigger_update =
        "CREATE TRIGGER IF NOT EXISTS files_au AFTER UPDATE ON files BEGIN "
        "INSERT INTO files_fts(files_fts, rowid, name, extension, path) VALUES ('delete', old.rowid, old.name, old.extension, old.path); "
        "INSERT INTO files_fts(rowid, name, extension, path) VALUES (new.rowid, new.name, new.extension, new.path); END;";

    sqlite3_exec(db, dirs_sql, nullptr, nullptr, nullptr);
    sqlite3_exec(db, files_sql, nullptr, nullptr, nullptr);
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_files_parent ON files(parent);", nullptr, nullptr, nullptr);
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_files_name ON files(name);", nullptr, nullptr, nullptr);
    sqlite3_exec(db, fts_sql, nullptr, nullptr, nullptr);
    sqlite3_exec(db, trigger_insert, nullptr, nullptr, nullptr);
    sqlite3_exec(db, trigger_delete, nullptr, nullptr, nullptr);
    sqlite3_exec(db, trigger_update, nullptr, nullptr, nullptr);
}

static bool read_directory(const std::string &dir,
                           bool include_hidden,
                           const std::vector<std::string> &exclude_prefixes,
                           std::vector<Entry> &out,
                           std::vector<std::string> &subdirs) {
    if (should_exclude(dir, exclude_prefixes)) {
        return false;
    }
    DIR *dp = opendir(dir.c_str());
    if (!dp) {
        return false;
    }

    struct dirent *dent;
    while ((dent = readdir(dp)) != nullptr) {
        const char *name = dent->d_name;
        if (std::strcmp(name, ".") == 0 || std::strcmp(name, "..") == 0) {
            continue;
        }
        bool hidden = is_hidden_name(name);
        if (!include_hidden && hidden) {
            continue;
        }

        std::string full = join_path(dir, name);
        if (should_exclude(full, exclude_prefixes)) {
            continue;
        }
        bool is_dir = false;
        int64_t size = 0;
        double mtime = 0.0;

        if (dent->d_type == DT_DIR) {
            is_dir = true;
        } else if (dent->d_type == DT_LNK || dent->d_type == DT_REG || dent->d_type == DT_UNKNOWN) {
            struct stat st;
            if (lstat(full.c_str(), &st) == 0) {
                is_dir = S_ISDIR(st.st_mode);
                size = static_cast<int64_t>(st.st_size);
                mtime = static_cast<double>(st.st_mtimespec.tv_sec) + (static_cast<double>(st.st_mtimespec.tv_nsec) / 1e9);
            }
        }
        if (mtime == 0.0) {
            mtime = dir_mtime(full);
        }

        // Extract extension from filename
        std::string ext;
        const char *dot = std::strrchr(name, '.');
        if (dot && dot != name && !is_dir) {
            ext = dot + 1;
        }

        Entry entry;
        entry.path = full;
        entry.parent = dir;
        entry.name = name;
        entry.extension = ext;
        entry.is_dir = is_dir;
        entry.is_hidden = hidden;
        entry.size = size;
        entry.mtime = mtime;
        out.push_back(entry);

        if (is_dir) {
            subdirs.push_back(full);
        }
    }

    closedir(dp);
    return true;
}

static void index_directory(sqlite3 *db,
                            sqlite3_stmt *delete_stmt,
                            sqlite3_stmt *insert_stmt,
                            sqlite3_stmt *dir_stmt,
                            const std::string &dir,
                            bool include_hidden,
                            const std::vector<std::string> &exclude_prefixes) {
    if (should_exclude(dir, exclude_prefixes)) {
        return;
    }
    std::vector<Entry> entries;
    std::vector<std::string> ignored;
    read_directory(dir, include_hidden, exclude_prefixes, entries, ignored);

    sqlite3_exec(db, "BEGIN TRANSACTION;", nullptr, nullptr, nullptr);

    sqlite3_bind_text(delete_stmt, 1, dir.c_str(), -1, SQLITE_TRANSIENT);
    sqlite3_step(delete_stmt);
    sqlite3_reset(delete_stmt);

    for (const auto &entry : entries) {
        sqlite3_bind_text(insert_stmt, 1, entry.path.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(insert_stmt, 2, entry.parent.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(insert_stmt, 3, entry.name.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(insert_stmt, 4, entry.extension.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_int(insert_stmt, 5, entry.is_dir ? 1 : 0);
        sqlite3_bind_int(insert_stmt, 6, entry.is_hidden ? 1 : 0);
        sqlite3_bind_int64(insert_stmt, 7, entry.size);
        sqlite3_bind_double(insert_stmt, 8, entry.mtime);
        sqlite3_step(insert_stmt);
        sqlite3_reset(insert_stmt);
    }

    double mtime = dir_mtime(dir);
    sqlite3_bind_text(dir_stmt, 1, dir.c_str(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_double(dir_stmt, 2, mtime);
    sqlite3_bind_double(dir_stmt, 3, now_seconds());
    sqlite3_step(dir_stmt);
    sqlite3_reset(dir_stmt);

    sqlite3_exec(db, "COMMIT;", nullptr, nullptr, nullptr);
}

static void index_tree(sqlite3 *db,
                       sqlite3_stmt *delete_stmt,
                       sqlite3_stmt *insert_stmt,
                       sqlite3_stmt *dir_stmt,
                       const std::string &root,
                       int depth,
                       bool include_hidden,
                       const std::vector<std::string> &exclude_prefixes,
                       std::vector<Entry> &all_entries) {
    struct Task { std::string path; int depth; };
    std::vector<Task> stack;
    stack.push_back({root, depth});

    while (!stack.empty()) {
        Task task = stack.back();
        stack.pop_back();
        if (should_exclude(task.path, exclude_prefixes)) {
            continue;
        }

        std::vector<Entry> entries;
        std::vector<std::string> subdirs;
        read_directory(task.path, include_hidden, exclude_prefixes, entries, subdirs);
        for (const auto &entry : entries) {
            all_entries.push_back(entry);
        }

        sqlite3_exec(db, "BEGIN TRANSACTION;", nullptr, nullptr, nullptr);

        sqlite3_bind_text(delete_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_step(delete_stmt);
        sqlite3_reset(delete_stmt);

        for (const auto &entry : entries) {
            sqlite3_bind_text(insert_stmt, 1, entry.path.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(insert_stmt, 2, entry.parent.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(insert_stmt, 3, entry.name.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(insert_stmt, 4, entry.extension.c_str(), -1, SQLITE_TRANSIENT);
            sqlite3_bind_int(insert_stmt, 5, entry.is_dir ? 1 : 0);
            sqlite3_bind_int(insert_stmt, 6, entry.is_hidden ? 1 : 0);
            sqlite3_bind_int64(insert_stmt, 7, entry.size);
            sqlite3_bind_double(insert_stmt, 8, entry.mtime);
            sqlite3_step(insert_stmt);
            sqlite3_reset(insert_stmt);
        }

        double mtime = dir_mtime(task.path);
        sqlite3_bind_text(dir_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
        sqlite3_bind_double(dir_stmt, 2, mtime);
        sqlite3_bind_double(dir_stmt, 3, now_seconds());
        sqlite3_step(dir_stmt);
        sqlite3_reset(dir_stmt);

        sqlite3_exec(db, "COMMIT;", nullptr, nullptr, nullptr);

        if (task.depth == 0) {
            continue;
        }
        int next_depth = task.depth > 0 ? task.depth - 1 : -1;
        for (const auto &subdir : subdirs) {
            stack.push_back({subdir, next_depth});
        }
    }
}

static std::string default_db_path() {
    const char *home = std::getenv("HOME");
    if (!home) {
        return "/tmp/BetterFinder/metadata-index.sqlite";
    }
    std::string path = std::string(home) + "/Library/Application Support/BetterFinder/metadata-index.sqlite";
    return path;
}

static std::string default_map_path() {
    const char *home = std::getenv("HOME");
    if (!home) {
        return "/tmp/BetterFinder/index-map.bin";
    }
    std::string path = std::string(home) + "/Library/Application Support/BetterFinder/index-map.bin";
    return path;
}

static std::string default_delta_path() {
    const char *home = std::getenv("HOME");
    if (!home) {
        return "/tmp/BetterFinder/index-map.delta";
    }
    std::string path = std::string(home) + "/Library/Application Support/BetterFinder/index-map.delta";
    return path;
}

static Options parse_args(int argc, char **argv) {
    Options opt;
    opt.db_path = default_db_path();
    opt.map_path = default_map_path();
    opt.delta_path = default_delta_path();

    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg == "--root" && i + 1 < argc) {
            opt.roots.push_back(argv[++i]);
        } else if (arg == "--db" && i + 1 < argc) {
            opt.db_path = argv[++i];
        } else if (arg == "--map" && i + 1 < argc) {
            opt.map_path = argv[++i];
        } else if (arg == "--delta" && i + 1 < argc) {
            opt.delta_path = argv[++i];
        } else if (arg == "--exclude" && i + 1 < argc) {
            opt.exclude_prefixes.push_back(argv[++i]);
        } else if (arg == "--include-hidden") {
            opt.include_hidden = true;
        } else if (arg == "--depth" && i + 1 < argc) {
            opt.depth = std::atoi(argv[++i]);
        } else if (arg == "--daemon") {
            opt.daemon = true;
        } else if (arg == "--interval" && i + 1 < argc) {
            opt.interval = std::atoi(argv[++i]);
        } else if (arg == "--heartbeat" && i + 1 < argc) {
            opt.heartbeat_path = argv[++i];
        }
    }

    const char *map_env = std::getenv("BF_INDEX_MAP_PATH");
    if (map_env && std::strlen(map_env) > 0) {
        opt.map_path = map_env;
    }
    const char *delta_env = std::getenv("BF_INDEX_DELTA_PATH");
    if (delta_env && std::strlen(delta_env) > 0) {
        opt.delta_path = delta_env;
    }
    const char *interval_env = std::getenv("BF_INDEX_INTERVAL");
    if (interval_env && std::strlen(interval_env) > 0) {
        opt.interval = std::atoi(interval_env);
    }
    const char *exclude_env = std::getenv("BF_INDEX_EXCLUDES");
    if (exclude_env && std::strlen(exclude_env) > 0) {
        std::string joined = exclude_env;
        size_t start = 0;
        while (start <= joined.size()) {
            size_t end = joined.find(';', start);
            std::string token = (end == std::string::npos)
                ? joined.substr(start)
                : joined.substr(start, end - start);
            if (!token.empty()) {
                opt.exclude_prefixes.push_back(token);
            }
            if (end == std::string::npos) break;
            start = end + 1;
        }
    }
    for (auto &prefix : opt.exclude_prefixes) {
        prefix = normalize_path(prefix);
    }
    std::sort(opt.exclude_prefixes.begin(), opt.exclude_prefixes.end());
    opt.exclude_prefixes.erase(std::unique(opt.exclude_prefixes.begin(), opt.exclude_prefixes.end()), opt.exclude_prefixes.end());
    if (opt.interval <= 5) {
        opt.interval = 5;
    }

    return opt;
}

static uint64_t hash_string(const std::string &s) {
    // FNV-1a 64-bit hash
    uint64_t hash = 14695981039346656037ULL;
    for (char c : s) {
        hash ^= static_cast<uint64_t>(static_cast<unsigned char>(c));
        hash *= 1099511628211ULL;
    }
    return hash;
}

struct ParentBlock {
    uint64_t parent_hash;
    uint64_t offset;
    uint32_t count;
    uint32_t reserved;
};

// Stream writer to handle direct file output
class IndexWriter {
public:
    IndexWriter(const std::string &path) : path_(path) {
        // Ensure parent directory exists
        std::string dir = path;
        auto pos = dir.find_last_of('/');
        if (pos != std::string::npos) {
            dir = dir.substr(0, pos);
            if (!dir.empty()) {
                std::string cmd = "mkdir -p \"" + dir + "\"";
                std::system(cmd.c_str());
            }
        }
    }

    bool open() {
        tmp_path_ = path_ + ".tmp";
        fp_ = std::fopen(tmp_path_.c_str(), "wb");
        if (!fp_) return false;

        // Write Header placeholder
        char magic[8] = {'B','F','I','M','A','P','0','2'};
        uint32_t version = 2;
        uint32_t count_placeholder = 0;
        uint64_t offset_placeholder = 0;
        
        std::fwrite(magic, 1, sizeof(magic), fp_);
        std::fwrite(&version, sizeof(version), 1, fp_);
        std::fwrite(&count_placeholder, sizeof(count_placeholder), 1, fp_);
        header_offset_pos_ = std::ftell(fp_);
        std::fwrite(&offset_placeholder, sizeof(offset_placeholder), 1, fp_);
        
        return true;
    }

    void write_directory_entries(const std::string &parent, std::vector<Entry> &entries) {
        if (entries.empty()) return;

        // 1. Sort entries by name
        std::sort(entries.begin(), entries.end(), [](const Entry &a, const Entry &b) {
            return a.name < b.name;
        });

        // 2. Record parent block start
        uint64_t block_start = static_cast<uint64_t>(std::ftell(fp_));
        
        // 3. Write entries
        for (const auto &entry : entries) {
            write_entry(entry);
        }
        
        // 4. Save block info
        parent_blocks_.push_back({
            hash_string(parent),
            block_start,
            static_cast<uint32_t>(entries.size()),
            0
        });
        
        total_entries_ += entries.size();
    }

    void close() {
        if (!fp_) return;

        // Write Parent Table
        uint64_t parent_table_offset = static_cast<uint64_t>(std::ftell(fp_));
        uint32_t parent_block_count = static_cast<uint32_t>(parent_blocks_.size());
        
        std::fwrite(&parent_block_count, sizeof(parent_block_count), 1, fp_);
        for (const auto &block : parent_blocks_) {
            std::fwrite(&block.parent_hash, sizeof(block.parent_hash), 1, fp_);
            std::fwrite(&block.offset, sizeof(block.offset), 1, fp_);
            std::fwrite(&block.count, sizeof(block.count), 1, fp_);
            std::fwrite(&block.reserved, sizeof(block.reserved), 1, fp_);
        }

        // Update Header
        std::fseek(fp_, 8, SEEK_SET); // Skip magic (8)
        // Write version (4 - skipped), count (4), offset (8)
        // Actually structure is: Magic(8) Version(4) Count(4) Offset(8)
        // Pos 8 is Version. Pos 12 is Count.
        std::fseek(fp_, 12, SEEK_SET);
        std::fwrite(&total_entries_, sizeof(total_entries_), 1, fp_);
        // Pos 16 is Offset (header_offset_pos_ points here)
        std::fseek(fp_, header_offset_pos_, SEEK_SET);
        std::fwrite(&parent_table_offset, sizeof(parent_table_offset), 1, fp_);

        std::fflush(fp_);
        std::fclose(fp_);
        fp_ = nullptr;

        std::rename(tmp_path_.c_str(), path_.c_str());
    }

private:
    std::string path_;
    std::string tmp_path_;
    FILE *fp_ = nullptr;
    long header_offset_pos_ = 0;
    uint32_t total_entries_ = 0;
    std::vector<ParentBlock> parent_blocks_;

    void write_entry(const Entry &entry) {
        uint32_t pathLen = static_cast<uint32_t>(entry.path.size());
        uint32_t parentLen = static_cast<uint32_t>(entry.parent.size());
        uint32_t nameLen = static_cast<uint32_t>(entry.name.size());
        uint8_t flags = 0;
        if (entry.is_dir) flags |= 0x1;
        if (entry.is_hidden) flags |= 0x2;
        uint8_t padding[7] = {0};
        
        std::fwrite(&pathLen, sizeof(pathLen), 1, fp_);
        std::fwrite(&parentLen, sizeof(parentLen), 1, fp_);
        std::fwrite(&nameLen, sizeof(nameLen), 1, fp_);
        std::fwrite(&flags, sizeof(flags), 1, fp_);
        std::fwrite(padding, sizeof(padding), 1, fp_);
        std::fwrite(&entry.size, sizeof(entry.size), 1, fp_);
        std::fwrite(&entry.mtime, sizeof(entry.mtime), 1, fp_);
        std::fwrite(entry.path.data(), 1, pathLen, fp_);
        std::fwrite(entry.parent.data(), 1, parentLen, fp_);
        std::fwrite(entry.name.data(), 1, nameLen, fp_);
    }
};




static void index_tree_streaming(sqlite3 *db,
                                 sqlite3_stmt *delete_stmt,
                                 sqlite3_stmt *insert_stmt,
                                 sqlite3_stmt *dir_stmt,
                                 const std::string &root,
                                 int depth,
                                 bool include_hidden,
                                 const std::vector<std::string> &exclude_prefixes,
                                 IndexWriter &writer) {
    struct Task { std::string path; int depth; };
    std::vector<Task> stack;
    stack.push_back({root, depth});

    while (!stack.empty()) {
        Task task = stack.back();
        stack.pop_back();
        if (should_exclude(task.path, exclude_prefixes)) {
            continue;
        }

        std::vector<Entry> entries;
        std::vector<std::string> subdirs;
        read_directory(task.path, include_hidden, exclude_prefixes, entries, subdirs);
        
        // STREAMING WRITE: Write entries immediately
        // No need to accumulate in a giant vector
        writer.write_directory_entries(task.path, entries);

        bool success = false;
        int retries = 0;
        while (!success && retries < 5) {
            if (sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nullptr, nullptr, nullptr) == SQLITE_OK) {
                sqlite3_bind_text(delete_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
                if (sqlite3_step(delete_stmt) != SQLITE_DONE) {
                    // Error handling?
                }
                sqlite3_reset(delete_stmt);

                for (const auto &entry : entries) {
                    sqlite3_bind_text(insert_stmt, 1, entry.path.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_text(insert_stmt, 2, entry.parent.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_text(insert_stmt, 3, entry.name.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_text(insert_stmt, 4, entry.extension.c_str(), -1, SQLITE_TRANSIENT);
                    sqlite3_bind_int(insert_stmt, 5, entry.is_dir ? 1 : 0);
                    sqlite3_bind_int(insert_stmt, 6, entry.is_hidden ? 1 : 0);
                    sqlite3_bind_int64(insert_stmt, 7, entry.size);
                    sqlite3_bind_double(insert_stmt, 8, entry.mtime);
                    sqlite3_step(insert_stmt);
                    sqlite3_reset(insert_stmt);
                }

                double mtime = dir_mtime(task.path);
                sqlite3_bind_text(dir_stmt, 1, task.path.c_str(), -1, SQLITE_TRANSIENT);
                sqlite3_bind_double(dir_stmt, 2, mtime);
                sqlite3_bind_double(dir_stmt, 3, now_seconds());
                sqlite3_step(dir_stmt);
                sqlite3_reset(dir_stmt);

                if (sqlite3_exec(db, "COMMIT;", nullptr, nullptr, nullptr) == SQLITE_OK) {
                    success = true;
                } else {
                    // unexpected commit fail, rollback
                    sqlite3_exec(db, "ROLLBACK;", nullptr, nullptr, nullptr);
                }
            } else {
                // BEGIN failed, wait and retry
                usleep(100000 * (retries + 1)); // 100ms * retry
            }
            retries++;
        }

        if (task.depth == 0) {
            continue;
        }
        int next_depth = task.depth > 0 ? task.depth - 1 : -1;
        for (const auto &subdir : subdirs) {
            stack.push_back({subdir, next_depth});
        }
    }
}

static bool equivalent_entry(const Entry &lhs, const Entry &rhs) {
    return lhs.parent == rhs.parent &&
           lhs.name == rhs.name &&
           lhs.is_dir == rhs.is_dir &&
           lhs.is_hidden == rhs.is_hidden &&
           lhs.size == rhs.size &&
           std::fabs(lhs.mtime - rhs.mtime) < 0.0001;
}

static void write_delta_map(const std::string &path, const std::vector<Entry> &upserts, const std::vector<std::string> &deletes) {
    std::string dir = path;
    auto pos = dir.find_last_of('/');
    if (pos != std::string::npos) {
        dir = dir.substr(0, pos);
        if (!dir.empty()) {
            std::string cmd = "mkdir -p \"" + dir + "\"";
            std::system(cmd.c_str());
        }
    }

    std::string tmp = path + ".tmp";
    FILE *fp = std::fopen(tmp.c_str(), "wb");
    if (!fp) {
        return;
    }

    char magic[8] = {'B','F','I','D','E','L','T','A'};
    uint32_t version = 1;
    uint32_t upsertCount = static_cast<uint32_t>(upserts.size());
    uint32_t deleteCount = static_cast<uint32_t>(deletes.size());
    std::fwrite(magic, 1, sizeof(magic), fp);
    std::fwrite(&version, sizeof(version), 1, fp);
    std::fwrite(&upsertCount, sizeof(upsertCount), 1, fp);
    std::fwrite(&deleteCount, sizeof(deleteCount), 1, fp);

    for (const auto &entry : upserts) {
        uint32_t pathLen = static_cast<uint32_t>(entry.path.size());
        uint32_t parentLen = static_cast<uint32_t>(entry.parent.size());
        uint32_t nameLen = static_cast<uint32_t>(entry.name.size());
        uint8_t flags = 0;
        if (entry.is_dir) flags |= 0x1;
        if (entry.is_hidden) flags |= 0x2;
        uint8_t padding[7] = {0};
        std::fwrite(&pathLen, sizeof(pathLen), 1, fp);
        std::fwrite(&parentLen, sizeof(parentLen), 1, fp);
        std::fwrite(&nameLen, sizeof(nameLen), 1, fp);
        std::fwrite(&flags, sizeof(flags), 1, fp);
        std::fwrite(padding, sizeof(padding), 1, fp);
        std::fwrite(&entry.size, sizeof(entry.size), 1, fp);
        std::fwrite(&entry.mtime, sizeof(entry.mtime), 1, fp);
        std::fwrite(entry.path.data(), 1, pathLen, fp);
        std::fwrite(entry.parent.data(), 1, parentLen, fp);
        std::fwrite(entry.name.data(), 1, nameLen, fp);
    }

    for (const auto &deletedPath : deletes) {
        uint32_t pathLen = static_cast<uint32_t>(deletedPath.size());
        std::fwrite(&pathLen, sizeof(pathLen), 1, fp);
        std::fwrite(deletedPath.data(), 1, pathLen, fp);
    }

    std::fflush(fp);
    std::fclose(fp);
    std::rename(tmp.c_str(), path.c_str());
}

int main(int argc, char **argv) {
    Options opt = parse_args(argc, argv);
    if (opt.roots.empty()) {
        std::fprintf(stderr, "No roots provided. Use --root <path>...\n");
        return 1;
    }

    sqlite3 *db = nullptr;
    if (sqlite3_open(opt.db_path.c_str(), &db) != SQLITE_OK) {
        std::fprintf(stderr, "Failed to open DB: %s\n", opt.db_path.c_str());
        return 2;
    }

    ensure_tables(db);
    sqlite3_busy_timeout(db, 2000);

    sqlite3_stmt *delete_stmt = nullptr;
    sqlite3_stmt *insert_stmt = nullptr;
    sqlite3_stmt *dir_stmt = nullptr;

    const char *delete_sql = "DELETE FROM files WHERE parent = ?;";
    const char *insert_sql =
        "INSERT INTO files (path, parent, name, extension, is_dir, is_hidden, size, mtime) VALUES (?, ?, ?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(path) DO UPDATE SET parent=excluded.parent, name=excluded.name, extension=excluded.extension, is_dir=excluded.is_dir, is_hidden=excluded.is_hidden, size=excluded.size, mtime=excluded.mtime;";
    const char *dir_sql =
        "INSERT INTO directories (path, mtime, last_scan) VALUES (?, ?, ?) "
        "ON CONFLICT(path) DO UPDATE SET mtime=excluded.mtime, last_scan=excluded.last_scan;";

    sqlite3_prepare_v2(db, delete_sql, -1, &delete_stmt, nullptr);
    sqlite3_prepare_v2(db, insert_sql, -1, &insert_stmt, nullptr);
    sqlite3_prepare_v2(db, dir_sql, -1, &dir_stmt, nullptr);

    // Legacy Delta logic removed for memory optimization
    // We now always write a full fresh map for simplicity and speed
    // Ideally, delta logic would also be streaming, but for now we focus on the initial index memory usage.

    auto run_pass = [&](void) {
        sqlite3_exec(db, "PRAGMA optimize;", nullptr, nullptr, nullptr);
        
        IndexWriter writer(opt.map_path);
        if (!writer.open()) {
             std::fprintf(stderr, "Failed to open map file: %s\n", opt.map_path.c_str());
             return;
        }

        for (const auto &root : opt.roots) {
            index_tree_streaming(db,
                                 delete_stmt,
                                 insert_stmt,
                                 dir_stmt,
                                 root,
                                 opt.depth,
                                 opt.include_hidden,
                                 opt.exclude_prefixes,
                                 writer);
        }
        
        writer.close();
        write_heartbeat(opt.heartbeat_path);
    };

    if (opt.daemon) {
        while (true) {
            run_pass();
            sleep(opt.interval);
        }
    } else {
        run_pass();
    }

    sqlite3_finalize(delete_stmt);
    sqlite3_finalize(insert_stmt);
    sqlite3_finalize(dir_stmt);
    sqlite3_close(db);

    return 0;
}

