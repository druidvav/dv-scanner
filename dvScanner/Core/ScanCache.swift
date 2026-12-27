import Foundation
import CryptoKit
import Darwin
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class ScanCache {
    static let maxCacheAgeSecs: Int64 = 5 * 60
    static let policyVersion: UInt32 = 10

    private var db: OpaquePointer?
    var fingerprint: String

    private init(db: OpaquePointer?, fingerprint: String) {
        self.db = db
        self.fingerprint = fingerprint
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    static func open(
        mountFingerprint: String? = nil,
        rulesData: Data = Classifier.loadDefaultYAMLData()
    ) throws -> ScanCache {
        let mFingerprint = try mountFingerprint ?? MountSnapshot.load().fingerprint
        let fp = cacheFingerprint(mounts: mFingerprint, rules: rulesData)

        let cacheBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: "/tmp")
        let dir = cacheBase.appendingPathComponent("dvScanner", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("cache.db").path

        var db: OpaquePointer?
        let rc = sqlite3_open(dbPath, &db)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let db { sqlite3_close(db) }
            throw NSError(domain: "ScanCache", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "Cannot open cache DB: \(msg)"])
        }

        let cache = ScanCache(db: db, fingerprint: fp)
        try cache.initSchema()
        return cache
    }

    static func cacheDirectoryURL() -> URL {
        let cacheBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: "/tmp")
        return cacheBase.appendingPathComponent("dvScanner", isDirectory: true)
    }

    static func cacheSizeBytes() -> UInt64 {
        let dir = cacheDirectoryURL()
        let names = ["cache.db", "cache.db-wal", "cache.db-shm"]
        var total: UInt64 = 0
        for name in names {
            let path = dir.appendingPathComponent(name).path
            var st = stat()
            if lstat(path, &st) == 0 {
                total += UInt64(max(0, st.st_blocks)) * 512
            }
        }
        return total
    }

    static func openInMemory(fingerprint: String) throws -> ScanCache {
        var db: OpaquePointer?
        let rc = sqlite3_open(":memory:", &db)
        guard rc == SQLITE_OK, let db else {
            throw NSError(domain: "ScanCache", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "Cannot open in-memory DB"])
        }
        let cache = ScanCache(db: db, fingerprint: fingerprint)
        try cache.initSchema()
        return cache
    }

    private func exec(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error \(rc)"
            if let errMsg { sqlite3_free(errMsg) }
            throw NSError(domain: "ScanCache", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func initSchema() throws {
        try exec("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous  = NORMAL;
            PRAGMA foreign_keys = ON;

            CREATE TABLE IF NOT EXISTS scans (
                id          INTEGER PRIMARY KEY,
                root_path   TEXT    NOT NULL,
                scanned_at  INTEGER NOT NULL,
                root_mtime  INTEGER NOT NULL,
                fingerprint TEXT
            );

            CREATE TABLE IF NOT EXISTS entries (
                scan_id        INTEGER NOT NULL REFERENCES scans(id) ON DELETE CASCADE,
                path           TEXT    NOT NULL,
                size           INTEGER NOT NULL,
                file_count     INTEGER NOT NULL DEFAULT 1,
                mtime          INTEGER NOT NULL,
                inode          INTEGER NOT NULL,
                category       TEXT    NOT NULL,
                cloud_provider TEXT,
                is_opaque_dir  INTEGER NOT NULL DEFAULT 0
            );

            DROP INDEX IF EXISTS entries_category;
            CREATE INDEX IF NOT EXISTS entries_scan_id
                ON entries(scan_id);
            """)

        // If an older DB was created with PRIMARY KEY (scan_id, path), migrate it to drop the duplicate path autoindex.
        if hasAutoIndexOnEntries() {
            try? exec("""
                DROP TABLE IF EXISTS entries;
                DELETE FROM scans;
                CREATE TABLE entries (
                    scan_id        INTEGER NOT NULL REFERENCES scans(id) ON DELETE CASCADE,
                    path           TEXT    NOT NULL,
                    size           INTEGER NOT NULL,
                    file_count     INTEGER NOT NULL DEFAULT 1,
                    mtime          INTEGER NOT NULL,
                    inode          INTEGER NOT NULL,
                    category       TEXT    NOT NULL,
                    cloud_provider TEXT,
                    is_opaque_dir  INTEGER NOT NULL DEFAULT 0
                );
                CREATE INDEX IF NOT EXISTS entries_scan_id ON entries(scan_id);
                """)
            optimize()
        } else {
            // Clean up any orphaned entries or old scans beyond LIMIT 1 per root_path
            try? exec("""
                DELETE FROM scans
                 WHERE id NOT IN (
                     SELECT MAX(id) FROM scans GROUP BY root_path
                 );
                DELETE FROM entries
                 WHERE scan_id NOT IN (SELECT id FROM scans);
                """)
        }
    }

    private func hasAutoIndexOnEntries() -> Bool {
        var stmt: OpaquePointer?
        let sql = "SELECT 1 FROM sqlite_master WHERE type = 'index' AND tbl_name = 'entries' AND name LIKE 'sqlite_autoindex_%' LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return false
        }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    func optimize() {
        _ = try? exec("VACUUM;")
        _ = try? exec("PRAGMA wal_checkpoint(TRUNCATE);")
    }

    func load(root: String) -> [ScanEntry]? {
        let currentMtime = Self.dirMtime(root)

        let headerSql = """
            SELECT id, root_mtime, scanned_at, fingerprint FROM scans
             WHERE root_path = ?1
             ORDER BY scanned_at DESC, id DESC LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, headerSql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, root, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            return nil
        }

        let scanId = sqlite3_column_int64(stmt, 0)
        let cachedMtime = sqlite3_column_int64(stmt, 1)
        let scannedAt = sqlite3_column_int64(stmt, 2)
        let cachedFP: String? = sqlite3_column_type(stmt, 3) == SQLITE_NULL
            ? nil
            : String(cString: sqlite3_column_text(stmt, 3))

        if currentMtime != cachedMtime
            || !Self.cacheHeaderValid(scannedAt: scannedAt, now: Self.nowSecs(), cached: cachedFP, current: fingerprint) {
            return nil
        }

        let entriesSql = """
            SELECT path, size, file_count, mtime, inode, category, cloud_provider, is_opaque_dir
              FROM entries WHERE scan_id = ?1;
            """
        var eStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, entriesSql, -1, &eStmt, nil) == SQLITE_OK, let eStmt else {
            return nil
        }
        defer { sqlite3_finalize(eStmt) }

        sqlite3_bind_int64(eStmt, 1, scanId)
        var entries: [ScanEntry] = []
        while sqlite3_step(eStmt) == SQLITE_ROW {
            guard let pathPtr = sqlite3_column_text(eStmt, 0),
                  let catPtr = sqlite3_column_text(eStmt, 5) else {
                continue
            }
            let path = String(cString: pathPtr)
            let size = UInt64(max(0, sqlite3_column_int64(eStmt, 1)))
            let fileCount = UInt64(max(0, sqlite3_column_int64(eStmt, 2)))
            let mtime = UInt64(max(0, sqlite3_column_int64(eStmt, 3)))
            let inode = UInt64(bitPattern: sqlite3_column_int64(eStmt, 4))
            let category = String(cString: catPtr)
            let cloudProvider: String? = sqlite3_column_type(eStmt, 6) == SQLITE_NULL
                ? nil
                : String(cString: sqlite3_column_text(eStmt, 6))
            let isOpaqueDir = sqlite3_column_int64(eStmt, 7) != 0

            let entry = ScanEntry(
                path: path,
                size: size,
                fileCount: fileCount,
                mtime: mtime,
                inode: inode,
                category: category,
                cloudProvider: cloudProvider,
                isOpaqueDir: isOpaqueDir
            )
            if isOpaqueDir && !Self.opaqueEntryValid(entry) {
                return nil
            }
            entries.append(entry)
        }

        return entries.isEmpty ? nil : entries
    }

    func save(root: String, entries: [ScanEntry]) throws {
        let now = Self.nowSecs()
        let rootMtime = Self.dirMtime(root)

        let insertScanSql = """
            INSERT INTO scans (root_path, scanned_at, root_mtime, fingerprint)
            VALUES (?1, ?2, ?3, ?4)
            RETURNING id;
            """
        let scanId: Int64
        do {
            var scanStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, insertScanSql, -1, &scanStmt, nil) == SQLITE_OK, let scanStmt else {
                throw NSError(domain: "ScanCache", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to prepare scan insert"])
            }
            defer { sqlite3_finalize(scanStmt) }

            sqlite3_bind_text(scanStmt, 1, root, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(scanStmt, 2, now)
            sqlite3_bind_int64(scanStmt, 3, rootMtime)
            sqlite3_bind_text(scanStmt, 4, fingerprint, -1, SQLITE_TRANSIENT)

            guard sqlite3_step(scanStmt) == SQLITE_ROW else {
                throw NSError(domain: "ScanCache", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to insert scan row"])
            }
            scanId = sqlite3_column_int64(scanStmt, 0)
        }

        try exec("BEGIN TRANSACTION;")
        do {
            do {
                let insertEntrySql = """
                    INSERT INTO entries
                        (scan_id, path, size, file_count, mtime, inode, category, cloud_provider, is_opaque_dir)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9);
                    """
                var eStmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, insertEntrySql, -1, &eStmt, nil) == SQLITE_OK, let eStmt else {
                    throw NSError(domain: "ScanCache", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to prepare entry insert"])
                }
                defer { sqlite3_finalize(eStmt) }

                for e in entries {
                    sqlite3_reset(eStmt)
                    sqlite3_bind_int64(eStmt, 1, scanId)
                    sqlite3_bind_text(eStmt, 2, e.path, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_int64(eStmt, 3, Int64(bitPattern: e.size))
                    sqlite3_bind_int64(eStmt, 4, Int64(bitPattern: e.fileCount))
                    sqlite3_bind_int64(eStmt, 5, Int64(bitPattern: e.mtime))
                    sqlite3_bind_int64(eStmt, 6, Int64(bitPattern: e.inode))
                    sqlite3_bind_text(eStmt, 7, e.category, -1, SQLITE_TRANSIENT)
                    if let cp = e.cloudProvider {
                        sqlite3_bind_text(eStmt, 8, cp, -1, SQLITE_TRANSIENT)
                    } else {
                        sqlite3_bind_null(eStmt, 8)
                    }
                    sqlite3_bind_int64(eStmt, 9, e.isOpaqueDir ? 1 : 0)

                    let stepRc = sqlite3_step(eStmt)
                    if stepRc != SQLITE_DONE {
                        throw NSError(domain: "ScanCache", code: Int(stepRc), userInfo: [NSLocalizedDescriptionKey: "Failed to insert entry"])
                    }
                }
            }
            try exec("COMMIT;")
        } catch {
            _ = try? exec("ROLLBACK;")
            throw error
        }

        // Keep only the latest scan per root and remove any orphaned entries
        let pruneSql = """
            DELETE FROM scans
             WHERE root_path = ?1
               AND id != ?2;
            """
        var pStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, pruneSql, -1, &pStmt, nil) == SQLITE_OK, let pStmt {
            defer { sqlite3_finalize(pStmt) }
            sqlite3_bind_text(pStmt, 1, root, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(pStmt, 2, scanId)
            sqlite3_step(pStmt)
        }
        _ = try? exec("DELETE FROM entries WHERE scan_id NOT IN (SELECT id FROM scans);")
    }

    static func cacheFingerprint(mounts: String, rules: Data?) -> String {
        var hasher = SHA256()
        var version = policyVersion.littleEndian
        withUnsafeBytes(of: &version) { hasher.update(data: Data($0)) }
        if let rules {
            hasher.update(data: rules)
        }
        hasher.update(data: Data(mounts.utf8))
        let digest = hasher.finalize()
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func cacheHeaderValid(scannedAt: Int64, now: Int64, cached: String?, current: String) -> Bool {
        cached == current && scannedAt <= now && (now - scannedAt) < maxCacheAgeSecs
    }

    static func opaqueEntryValid(_ entry: ScanEntry) -> Bool {
        var st = stat()
        guard lstat(entry.path, &st) == 0 else { return false }
        if st.st_ino != entry.inode { return false }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return false }
        return Int64(st.st_mtimespec.tv_sec) == Int64(bitPattern: entry.mtime)
    }

    static func dirMtime(_ path: String) -> Int64 {
        var st = stat()
        guard stat(path, &st) == 0 else { return 0 }
        return Int64(st.st_mtimespec.tv_sec)
    }

    static func nowSecs() -> Int64 {
        Int64(Date().timeIntervalSince1970)
    }
}
