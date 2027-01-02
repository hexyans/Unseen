import Foundation
import SQLite3

enum DatabaseError: LocalizedError {
    case open(String)
    case prepare(String)
    case step(String)

    var errorDescription: String? {
        switch self {
        case .open(let m): "无法打开数据库：\(m)"
        case .prepare(let m): "SQL 编译失败：\(m)"
        case .step(let m): "SQL 执行失败：\(m)"
        }
    }
}

/// Tiny synchronous SQLite wrapper. All work is serialised on a private queue,
/// so the type is safe to hand across concurrency domains.
final class Database: @unchecked Sendable {
    private let handle: OpaquePointer
    private let isInMemory: Bool
    private let queue = DispatchQueue(label: "com.hexyans.unseen.database")
    private let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close_v2(handle)
            throw DatabaseError.open(message)
        }
        self.handle = handle
        self.isInMemory = path == ":memory:"
        try execute("PRAGMA auto_vacuum = INCREMENTAL;")
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA busy_timeout = 3000;")
        try migrate()
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    // MARK: - Low level

    private func execute(_ sql: String) throws {
        try queue.sync {
            try lockedExecute(sql)
        }
    }

    private func lockedExecute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(error)
            throw DatabaseError.step(message)
        }
    }

    private func query<T>(_ sql: String, _ values: [SQLiteStatement.Value] = [],
                          read: (SQLiteStatement) throws -> T) throws -> T {
        try queue.sync {
            try lockedQuery(sql, values, read: read)
        }
    }

    private func lockedQuery<T>(_ sql: String, _ values: [SQLiteStatement.Value] = [],
                                read: (SQLiteStatement) throws -> T) throws -> T {
        try read(SQLiteStatement(handle, sql: sql, values: values))
    }

    private func update(_ sql: String, _ values: [SQLiteStatement.Value]) throws {
        try query(sql, values) { try $0.finish() }
    }

    private func lockedAutoVacuumMode() throws -> Int {
        try lockedQuery("PRAGMA auto_vacuum;") { row in
            try row.next() ? Int(row.integer(0)) : 0
        }
    }

    private func lockedReclaimSpace(full: Bool) throws {
        let mode = try lockedAutoVacuumMode()
        if mode == 2 {
            try lockedExecute(full ? "PRAGMA incremental_vacuum;" : "PRAGMA incremental_vacuum(256);")
            if full && !isInMemory {
                try lockedExecute("PRAGMA wal_checkpoint(TRUNCATE);")
            }
        } else if full {
            try lockedExecute("PRAGMA auto_vacuum = INCREMENTAL; VACUUM;")
            if !isInMemory {
                try lockedExecute("PRAGMA wal_checkpoint(TRUNCATE);")
            }
        }
    }

    func autoVacuumMode() throws -> Int {
        try queue.sync { try lockedAutoVacuumMode() }
    }

    func freelistPageCount() throws -> Int {
        try query("PRAGMA freelist_count;") { row in
            try row.next() ? Int(row.integer(0)) : 0
        }
    }

    func reclaimSpace(full: Bool = false) throws {
        try queue.sync { try lockedReclaimSpace(full: full) }
    }

    private func migrate() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS items (
            id          INTEGER PRIMARY KEY AUTOINCREMENT,
            hash        TEXT    NOT NULL UNIQUE,
            kind        TEXT    NOT NULL,
            text        TEXT,
            fileURLs    TEXT,
            image       BLOB,
            thumb       BLOB,
            hasImage    INTEGER NOT NULL DEFAULT 0,
            byteCount   INTEGER NOT NULL DEFAULT 0,
            createdAt   REAL    NOT NULL,
            updatedAt   REAL    NOT NULL,
            sourceApp   TEXT,
            bundleID    TEXT,
            pinned      INTEGER NOT NULL DEFAULT 0,
            copyCount   INTEGER NOT NULL DEFAULT 0
        );
        """)
        try execute("CREATE INDEX IF NOT EXISTS idx_items_updatedAt ON items(updatedAt DESC);")
        try execute("CREATE INDEX IF NOT EXISTS idx_items_pinned ON items(pinned);")
    }

    // MARK: - Writes

    /// Insert, or bump an existing row with the same content hash.
    @discardableResult
    func upsert(hash: String? = nil, payload: ClipPayload, at date: Date = Date()) throws -> Int64 {
        let identity = hash.map { ClipIdentity(hash: $0) } ?? ClipIdentity(payload: payload)
        // Resolve an old compound key within the INSERT. Reuse the legacy row
        // only if the field boundaries also match, preserving its ID and pins
        // without a migration or a race between lookup and insertion.
        let sql = """
            INSERT INTO items
                (hash, kind, text, fileURLs, image, thumb, hasImage, byteCount,
                 createdAt, updatedAt, sourceApp, bundleID, pinned, copyCount)
            VALUES (
                COALESCE((
                    SELECT hash FROM items
                    WHERE hash = ?13 AND kind = ?2 AND fileURLs IS ?4
                      AND COALESCE(text, '') = COALESCE(?3, '') AND hasImage = ?7
                ), ?1),
                ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, 0, 0
            )
            ON CONFLICT(hash) DO UPDATE SET
                updatedAt = excluded.updatedAt,
                kind      = excluded.kind,
                text      = COALESCE(excluded.text, items.text),
                fileURLs  = COALESCE(excluded.fileURLs, items.fileURLs),
                image     = COALESCE(excluded.image, items.image),
                thumb     = COALESCE(excluded.thumb, items.thumb),
                hasImage  = MAX(excluded.hasImage, items.hasImage),
                byteCount = excluded.byteCount,
                sourceApp = COALESCE(excluded.sourceApp, items.sourceApp),
                bundleID  = COALESCE(excluded.bundleID, items.bundleID),
                copyCount = items.copyCount + 1
            RETURNING id;
            """
        let encodedFiles = payload.fileURLs.isEmpty
            ? nil : String(decoding: try JSONEncoder().encode(payload.fileURLs), as: UTF8.self)
        let timestamp = date.timeIntervalSince1970
        return try query(sql, [
            .text(identity.hash), .text(payload.kind.rawValue), .text(payload.text), .text(encodedFiles),
            .blob(payload.imagePNG), .blob(payload.thumbnailPNG), .integer(payload.imagePNG == nil ? 0 : 1),
            .integer(Int64(payload.byteCount)), .real(timestamp), .real(timestamp),
            .text(payload.sourceApp), .text(payload.bundleID), .text(identity.legacyHash)
        ]) { row in
            guard try row.next() else { throw DatabaseError.step("无法回读刚写入的记录") }
            let id = row.integer(0)
            // A write with RETURNING can still fail when committing the final step.
            try row.finish()
            return id
        }
    }

    func setPinned(id: Int64, pinned: Bool) throws {
        try update("UPDATE items SET pinned = ? WHERE id = ?;", [.integer(pinned ? 1 : 0), .integer(id)])
    }

    func bumpCopyCount(id: Int64) throws {
        try update("UPDATE items SET copyCount = copyCount + 1 WHERE id = ?;", [.integer(id)])
    }

    func delete(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        try update("DELETE FROM items WHERE id IN (\(placeholders));", ids.map(SQLiteStatement.Value.integer))
    }

    func clearAll(keepingPinned: Bool) throws {
        try queue.sync {
            try lockedExecute(keepingPinned ? "DELETE FROM items WHERE pinned = 0;" : "DELETE FROM items;")
            try lockedReclaimSpace(full: true)
        }
    }

    /// Trim unpinned rows only, using the same ordering as the history list.
    func trim(maxItems: Int) throws {
        try queue.sync {
            try lockedQuery("""
                DELETE FROM items WHERE id IN (
                    SELECT id FROM items WHERE pinned = 0 ORDER BY updatedAt DESC, id DESC LIMIT -1 OFFSET ?
                );
                """, [.integer(Int64(max(0, maxItems)))]) { try $0.finish() }
            if sqlite3_changes(handle) > 0, try lockedAutoVacuumMode() == 2 {
                try lockedExecute("PRAGMA incremental_vacuum(256);")
            }
        }
    }

    func prune(olderThanDays days: Int, now: Date = Date()) throws {
        guard days > 0 else { return }
        try queue.sync {
            try lockedQuery("DELETE FROM items WHERE pinned = 0 AND updatedAt < ?;", [.real(cutoff(days, now))]) {
                try $0.finish()
            }
            if sqlite3_changes(handle) > 0, try lockedAutoVacuumMode() == 2 {
                try lockedExecute("PRAGMA incremental_vacuum(256);")
            }
        }
    }

    private func cutoff(_ days: Int, _ now: Date) -> Double {
        now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970
    }

    // MARK: - Reads

    // Keep the projection and decoder together. The image blobs are fetched lazily.
    private static let selectItems = """
        SELECT id, kind, text, fileURLs, hasImage, byteCount,
               createdAt, updatedAt, sourceApp, bundleID, pinned, copyCount
        FROM items
        """

    private func item(from row: SQLiteStatement) -> ClipItem {
        let files = row.text(3).flatMap {
            try? JSONDecoder().decode([String].self, from: Data($0.utf8))
        } ?? []
        return ClipItem(
            id: row.integer(0),
            kind: ClipKind(rawValue: row.text(1) ?? "") ?? .text,
            text: row.text(2),
            fileURLs: files,
            hasImage: row.integer(4) != 0,
            byteCount: Int(row.integer(5)),
            createdAt: Date(timeIntervalSince1970: row.real(6)),
            updatedAt: Date(timeIntervalSince1970: row.real(7)),
            sourceApp: row.text(8),
            bundleID: row.text(9),
            pinned: row.integer(10) != 0,
            copyCount: Int(row.integer(11))
        )
    }

    /// Lookups for album records are independent of the visible history window.
    func item(id: Int64) throws -> ClipItem? {
        try query(Self.selectItems + " WHERE id = ?;", [.integer(id)]) { row in
            try row.next() ? item(from: row) : nil
        }
    }

    func fetch(limit: Int = 500, retentionDays: Int = 0, now: Date = Date()) throws -> [ClipItem] {
        let threshold = retentionDays > 0 ? cutoff(retentionDays, now) : 0
        let sql = """
            \(Self.selectItems)
            WHERE pinned = 1 OR updatedAt >= ?
            ORDER BY pinned DESC, updatedAt DESC, id DESC
            LIMIT ?;
            """
        return try query(sql, [.real(threshold), .integer(Int64(limit))]) { row in
            var items: [ClipItem] = []
            while try row.next() { items.append(item(from: row)) }
            return items
        }
    }

    /// Mirror fetch's retention and stable sort without materialising older text or blobs.
    func historyIndex(after offset: Int, retentionDays: Int, now: Date) throws -> HistoryIndex {
        let threshold = retentionDays > 0 ? cutoff(retentionDays, now) : 0
        return try query("""
            SELECT id, kind, hasImage, fileURLs IS NOT NULL AND fileURLs != '[]'
            FROM items WHERE pinned = 1 OR updatedAt >= ?
            ORDER BY pinned DESC, updatedAt DESC, id DESC LIMIT -1 OFFSET ?;
            """, [.real(threshold), .integer(Int64(offset))]) { row in
            var result = HistoryIndex()
            while try row.next() {
                result.append(id: row.integer(0), kind: ClipKind(rawValue: row.text(1) ?? "") ?? .text,
                              image: row.integer(2) != 0, file: row.integer(3) != 0)
            }
            return result
        }
    }

    func historyPage(_ ids: ArraySlice<Int64>) throws -> [ClipItem] {
        guard !ids.isEmpty else { return [] }
        let parameters = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let sql = Self.selectItems + " WHERE id IN (\(parameters)) ORDER BY pinned DESC, updatedAt DESC, id DESC;"
        return try query(sql, ids.map(SQLiteStatement.Value.integer)) { row in
            var items: [ClipItem] = []
            while try row.next() { items.append(item(from: row)) }
            return items
        }
    }

    /// Pre-filter ASCII queries in SQLite with escaped LIKE wildcards. Non-ASCII
    /// queries skip LIKE so Unicode canonical equivalence and localized kind
    /// names still match identically in Swift.
    func historySearchPage(
        _ ids: ArraySlice<Int64>,
        asciiNeedle: String?,
        matchingKinds: [ClipKind]
    ) throws -> [ClipItem] {
        guard let asciiNeedle, !asciiNeedle.isEmpty else {
            return try historyPage(ids)
        }
        guard !ids.isEmpty else { return [] }
        func likePattern(_ value: String) -> String {
            let escaped = value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            return "%\(escaped)%"
        }
        let pattern = likePattern(asciiNeedle)
        // JSONEncoder escapes "/", "\"" and "\\" by default in stored fileURLs.
        let jsonEscaped = asciiNeedle
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "/", with: "\\/")
        let filePattern = likePattern(jsonEscaped)
        let idPlaceholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        var values = ids.map(SQLiteStatement.Value.integer)
        var clauses = [
            "text LIKE ? ESCAPE '\\'",
            "fileURLs LIKE ? ESCAPE '\\'",
            "sourceApp LIKE ? ESCAPE '\\'"
        ]
        values.append(contentsOf: [.text(pattern), .text(pattern), .text(pattern)])
        if filePattern != pattern {
            clauses.append("fileURLs LIKE ? ESCAPE '\\'")
            values.append(.text(filePattern))
        }
        if !matchingKinds.isEmpty {
            let kindPlaceholders = Array(repeating: "?", count: matchingKinds.count).joined(separator: ",")
            clauses.append("kind IN (\(kindPlaceholders))")
            values.append(contentsOf: matchingKinds.map { .text($0.rawValue) })
        }
        let sql = Self.selectItems
            + " WHERE id IN (\(idPlaceholders)) AND (\(clauses.joined(separator: " OR ")))"
            + " ORDER BY pinned DESC, updatedAt DESC, id DESC;"
        return try query(sql, values) { row in
            var items: [ClipItem] = []
            while try row.next() { items.append(item(from: row)) }
            return items
        }
    }

    func newestImage(retentionDays: Int, now: Date = Date()) throws -> ClipItem? {
        let threshold = retentionDays > 0 ? cutoff(retentionDays, now) : 0
        let sql = """
            \(Self.selectItems)
            WHERE hasImage = 1 AND (pinned = 1 OR updatedAt >= ?)
            ORDER BY updatedAt DESC, id DESC LIMIT 1;
            """
        return try query(sql, [.real(threshold)]) { row in
            try row.next() ? item(from: row) : nil
        }
    }

    func loadImage(id: Int64, thumbnail: Bool = false) throws -> Data? {
        let column = thumbnail ? "thumb" : "image"
        return try query("SELECT \(column) FROM items WHERE id = ?;", [.integer(id)]) { row in
            try row.next() ? row.data(0) : nil
        }
    }

    func dailyCounts(days: Int, now: Date = Date()) throws -> [Date: Int] {
        try query("""
            SELECT date(updatedAt, 'unixepoch', 'localtime') AS day, COUNT(*)
            FROM items WHERE updatedAt >= ?
            GROUP BY day;
            """, [.real(cutoff(days, now))]) { row in
            dayFormatter.timeZone = .current
            let calendar = Calendar.current
            var result: [Date: Int] = [:]
            while try row.next() {
                guard let raw = row.text(0), let date = dayFormatter.date(from: raw) else { continue }
                result[calendar.startOfDay(for: date)] = Int(row.integer(1))
            }
            return result
        }
    }

    func count() throws -> Int {
        try query("SELECT COUNT(*) FROM items;") { row in
            try row.next() ? Int(row.integer(0)) : 0
        }
    }
}
