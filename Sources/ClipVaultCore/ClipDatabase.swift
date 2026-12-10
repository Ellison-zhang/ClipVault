import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum ClipDatabaseError: Error, LocalizedError {
    case openFailed(String)
    case executeFailed(String)
    case prepareFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "无法打开数据库: \(msg)"
        case .executeFailed(let msg): return "数据库执行失败: \(msg)"
        case .prepareFailed(let msg): return "数据库语句准备失败: \(msg)"
        }
    }
}

public final class ClipDatabase: @unchecked Sendable {
    public let databaseURL: URL
    public let blobStore: BlobStore

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.ellison.clipvault.database")

    public static func defaultDatabaseURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("ClipVault/clipvault.sqlite", isDirectory: false)
    }

    public init(databaseURL: URL, blobStore: BlobStore) throws {
        self.databaseURL = databaseURL
        self.blobStore = blobStore

        let dir = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(databaseURL.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let err = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let h = handle { sqlite3_close(h) }
            throw ClipDatabaseError.openFailed(err)
        }
        self.db = opened

        try queue.sync {
            try exec("PRAGMA journal_mode = WAL;")
            try exec("PRAGMA synchronous = NORMAL;")
            try exec("PRAGMA busy_timeout = 5000;")
            try exec("PRAGMA temp_store = MEMORY;")
            try createSchema()
        }
    }

    deinit {
        queue.sync {
            if let db {
                sqlite3_close(db)
            }
            db = nil
        }
    }

    private func createSchema() throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS items (
            id TEXT PRIMARY KEY,
            content_hash TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            title TEXT NOT NULL,
            plain_text TEXT,
            rich_blob_hash TEXT,
            rich_uti TEXT,
            image_width INTEGER,
            image_height INTEGER,
            byte_size INTEGER NOT NULL DEFAULT 0,
            char_count INTEGER NOT NULL DEFAULT 0,
            source_app_name TEXT,
            source_bundle_id TEXT,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            use_count INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_items_order ON items(is_pinned DESC, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_items_kind_order ON items(kind, is_pinned DESC, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_items_updated ON items(updated_at DESC);
        """
        try exec(sql)
    }

    private func exec(_ sql: String) throws {
        guard let db else { throw ClipDatabaseError.openFailed("数据库已关闭") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "code \(rc)"
            sqlite3_free(errMsg)
            throw ClipDatabaseError.executeFailed(msg)
        }
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "database closed" }
        return String(cString: sqlite3_errmsg(db))
    }

    /// Inserts a new item or updates an existing item with the same `contentHash` (deduplication).
    @discardableResult
    public func upsert(_ item: ClipItem, preserveExistingTimestampIfNewer: Bool = false) throws -> ClipItem {
        try queue.sync {
            guard let db else { throw ClipDatabaseError.openFailed("数据库已关闭") }

            if let existing = try fetchByContentHashUnlocked(item.contentHash) {
                let newUpdatedAt = preserveExistingTimestampIfNewer
                    ? max(existing.updatedAt, item.updatedAt)
                    : item.updatedAt
                let newPinned = existing.isPinned || item.isPinned
                let newBlobHash = item.richBlobHash ?? existing.richBlobHash
                let newRichUTI = item.richUTI ?? existing.richUTI
                let newSourceApp = item.sourceAppName ?? existing.sourceAppName
                let newSourceBundle = item.sourceBundleID ?? existing.sourceBundleID

                let sql = """
                UPDATE items
                SET updated_at = ?,
                    is_pinned = ?,
                    rich_blob_hash = ?,
                    rich_uti = ?,
                    source_app_name = ?,
                    source_bundle_id = ?
                WHERE id = ?;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    throw ClipDatabaseError.prepareFailed(lastErrorMessage())
                }
                defer { sqlite3_finalize(stmt) }

                sqlite3_bind_double(stmt, 1, newUpdatedAt.timeIntervalSince1970)
                sqlite3_bind_int(stmt, 2, newPinned ? 1 : 0)
                bindOptionalText(stmt, 3, newBlobHash)
                bindOptionalText(stmt, 4, newRichUTI)
                bindOptionalText(stmt, 5, newSourceApp)
                bindOptionalText(stmt, 6, newSourceBundle)
                sqlite3_bind_text(stmt, 7, existing.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)

                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw ClipDatabaseError.executeFailed(lastErrorMessage())
                }

                return ClipItem(
                    id: existing.id,
                    contentHash: existing.contentHash,
                    kind: existing.kind,
                    title: existing.title,
                    plainText: existing.plainText,
                    richBlobHash: newBlobHash,
                    richUTI: newRichUTI,
                    imageWidth: existing.imageWidth,
                    imageHeight: existing.imageHeight,
                    byteSize: existing.byteSize,
                    charCount: existing.charCount,
                    sourceAppName: newSourceApp,
                    sourceBundleID: newSourceBundle,
                    isPinned: newPinned,
                    createdAt: min(existing.createdAt, item.createdAt),
                    updatedAt: newUpdatedAt,
                    useCount: existing.useCount
                )
            }

            let sql = """
            INSERT INTO items (
                id, content_hash, kind, title, plain_text, rich_blob_hash, rich_uti,
                image_width, image_height, byte_size, char_count,
                source_app_name, source_bundle_id, is_pinned,
                created_at, updated_at, use_count
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw ClipDatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_text(stmt, 1, item.id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, item.contentHash, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 3, item.kind.rawValue, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 4, item.title, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            bindOptionalText(stmt, 5, item.plainText)
            bindOptionalText(stmt, 6, item.richBlobHash)
            bindOptionalText(stmt, 7, item.richUTI)
            bindOptionalInt(stmt, 8, item.imageWidth)
            bindOptionalInt(stmt, 9, item.imageHeight)
            sqlite3_bind_int64(stmt, 10, Int64(item.byteSize))
            sqlite3_bind_int64(stmt, 11, Int64(item.charCount))
            bindOptionalText(stmt, 12, item.sourceAppName)
            bindOptionalText(stmt, 13, item.sourceBundleID)
            sqlite3_bind_int(stmt, 14, item.isPinned ? 1 : 0)
            sqlite3_bind_double(stmt, 15, item.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 16, item.updatedAt.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 17, Int64(item.useCount))

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw ClipDatabaseError.executeFailed(lastErrorMessage())
            }

            return item
        }
    }

    public func fetchItems(filter: ClipFilter = .all, query: String = "", limit: Int = 300) -> [ClipItem] {
        queue.sync {
            guard let db else { return [] }

            var conditions: [String] = []
            var bindings: [String] = []

            switch filter {
            case .all:
                break
            case .pinned:
                conditions.append("is_pinned = 1")
            case .text:
                conditions.append("kind IN ('text', 'code')")
            case .image:
                conditions.append("kind = 'image'")
            case .file:
                conditions.append("kind = 'file'")
            case .link:
                conditions.append("kind = 'link'")
            case .color:
                conditions.append("kind = 'color'")
            }

            let tokens = query
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)

            for token in tokens {
                let escaped = escapeLike(token)
                let pattern = "%\(escaped)%"
                conditions.append("(title LIKE ? ESCAPE '\\' OR COALESCE(plain_text, '') LIKE ? ESCAPE '\\' OR COALESCE(source_app_name, '') LIKE ? ESCAPE '\\')")
                bindings.append(pattern)
                bindings.append(pattern)
                bindings.append(pattern)
            }

            let whereClause = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
            let sql = """
            SELECT id, content_hash, kind, title, plain_text, rich_blob_hash, rich_uti,
                   image_width, image_height, byte_size, char_count,
                   source_app_name, source_bundle_id, is_pinned,
                   created_at, updated_at, use_count
            FROM items
            \(whereClause)
            ORDER BY is_pinned DESC, updated_at DESC
            LIMIT ?;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return []
            }
            defer { sqlite3_finalize(stmt) }

            var idx: Int32 = 1
            for b in bindings {
                sqlite3_bind_text(stmt, idx, b, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                idx += 1
            }
            sqlite3_bind_int(stmt, idx, Int32(max(limit, 1)))

            var results: [ClipItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let item = decodeRow(stmt) {
                    results.append(item)
                }
            }
            return results
        }
    }

    public func setPinned(id: String, pinned: Bool) throws {
        try queue.sync {
            guard let db else { throw ClipDatabaseError.openFailed("数据库已关闭") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE items SET is_pinned = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                throw ClipDatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, pinned ? 1 : 0)
            sqlite3_bind_text(stmt, 2, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw ClipDatabaseError.executeFailed(lastErrorMessage())
            }
        }
    }

    public func recordUse(id: String) {
        queue.sync {
            guard let db else { return }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "UPDATE items SET use_count = use_count + 1 WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                return
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_step(stmt)
        }
    }

    public func delete(id: String) throws {
        let validHashes: Set<String> = try queue.sync {
            guard let db else { throw ClipDatabaseError.openFailed("数据库已关闭") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM items WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                throw ClipDatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw ClipDatabaseError.executeFailed(lastErrorMessage())
            }
            return fetchAllReferencedBlobHashesUnlocked()
        }
        blobStore.pruneUnused(keeping: validHashes)
    }

    public func clearUnpinned() throws {
        let validHashes: Set<String> = try queue.sync {
            try exec("DELETE FROM items WHERE is_pinned = 0;")
            return fetchAllReferencedBlobHashesUnlocked()
        }
        blobStore.pruneUnused(keeping: validHashes)
    }

    public func prune(maxCount: Int, retentionDays: Int) {
        let validHashes: Set<String>? = queue.sync {
            guard let db else { return nil }
            var didDelete = false

            if retentionDays > 0 {
                let cutoff = Date().addingTimeInterval(-Double(retentionDays) * 86400.0).timeIntervalSince1970
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM items WHERE is_pinned = 0 AND updated_at < ?;", -1, &stmt, nil) == SQLITE_OK {
                    sqlite3_bind_double(stmt, 1, cutoff)
                    if sqlite3_step(stmt) == SQLITE_DONE && sqlite3_changes(db) > 0 {
                        didDelete = true
                    }
                    sqlite3_finalize(stmt)
                }
            }

            if maxCount > 0 {
                let sql = """
                DELETE FROM items
                WHERE is_pinned = 0 AND id NOT IN (
                    SELECT id FROM items WHERE is_pinned = 0 ORDER BY updated_at DESC LIMIT ?
                );
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    sqlite3_bind_int(stmt, 1, Int32(maxCount))
                    if sqlite3_step(stmt) == SQLITE_DONE && sqlite3_changes(db) > 0 {
                        didDelete = true
                    }
                    sqlite3_finalize(stmt)
                }
            }

            return didDelete ? fetchAllReferencedBlobHashesUnlocked() : nil
        }

        if let validHashes {
            blobStore.pruneUnused(keeping: validHashes)
        }
    }

    public func stats() -> DatabaseStats {
        let (total, pinned, byKind): (Int, Int, [ClipKind: Int]) = queue.sync {
            guard let db else { return (0, 0, [:]) }
            var total = 0
            var pinned = 0
            var byKind: [ClipKind: Int] = [:]

            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT kind, COUNT(*), SUM(is_pinned) FROM items GROUP BY kind;", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let cStr = sqlite3_column_text(stmt, 0),
                       let kind = ClipKind(rawValue: String(cString: cStr)) {
                        let c = Int(sqlite3_column_int64(stmt, 1))
                        let p = Int(sqlite3_column_int64(stmt, 2))
                        byKind[kind] = c
                        total += c
                        pinned += p
                    }
                }
                sqlite3_finalize(stmt)
            }
            return (total, pinned, byKind)
        }

        let dbBytes = (try? FileManager.default.attributesOfItem(atPath: databaseURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let walBytes = (try? FileManager.default.attributesOfItem(atPath: databaseURL.path + "-wal")[.size] as? NSNumber)?.int64Value ?? 0
        let blobBytes = blobStore.totalBytes()

        return DatabaseStats(
            totalCount: total,
            pinnedCount: pinned,
            countsByKind: byKind,
            databaseBytes: dbBytes + walBytes,
            blobBytes: blobBytes
        )
    }

    // MARK: - Internal helpers

    private func fetchByContentHashUnlocked(_ hash: String) throws -> ClipItem? {
        guard let db else { return nil }
        let sql = """
        SELECT id, content_hash, kind, title, plain_text, rich_blob_hash, rich_uti,
               image_width, image_height, byte_size, char_count,
               source_app_name, source_bundle_id, is_pinned,
               created_at, updated_at, use_count
        FROM items WHERE content_hash = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw ClipDatabaseError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, hash, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return decodeRow(stmt)
        }
        return nil
    }

    private func fetchAllReferencedBlobHashesUnlocked() -> Set<String> {
        guard let db else { return [] }
        var hashes: Set<String> = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT DISTINCT rich_blob_hash FROM items WHERE rich_blob_hash IS NOT NULL;", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_text(stmt, 0) {
                    hashes.insert(String(cString: ptr))
                }
            }
            sqlite3_finalize(stmt)
        }
        return hashes
    }

    private func decodeRow(_ stmt: OpaquePointer?) -> ClipItem? {
        guard let stmt else { return nil }
        guard let idPtr = sqlite3_column_text(stmt, 0),
              let hashPtr = sqlite3_column_text(stmt, 1),
              let kindPtr = sqlite3_column_text(stmt, 2),
              let titlePtr = sqlite3_column_text(stmt, 3),
              let kind = ClipKind(rawValue: String(cString: kindPtr))
        else { return nil }

        let id = String(cString: idPtr)
        let hash = String(cString: hashPtr)
        let title = String(cString: titlePtr)
        let plainText = readOptionalText(stmt, 4)
        let richBlobHash = readOptionalText(stmt, 5)
        let richUTI = readOptionalText(stmt, 6)
        let imgW = readOptionalInt(stmt, 7)
        let imgH = readOptionalInt(stmt, 8)
        let byteSize = Int(sqlite3_column_int64(stmt, 9))
        let charCount = Int(sqlite3_column_int64(stmt, 10))
        let sourceAppName = readOptionalText(stmt, 11)
        let sourceBundleID = readOptionalText(stmt, 12)
        let isPinned = sqlite3_column_int(stmt, 13) != 0
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 14))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 15))
        let useCount = Int(sqlite3_column_int64(stmt, 16))

        return ClipItem(
            id: id,
            contentHash: hash,
            kind: kind,
            title: title,
            plainText: plainText,
            richBlobHash: richBlobHash,
            richUTI: richUTI,
            imageWidth: imgW,
            imageHeight: imgH,
            byteSize: byteSize,
            charCount: charCount,
            sourceAppName: sourceAppName,
            sourceBundleID: sourceBundleID,
            isPinned: isPinned,
            createdAt: createdAt,
            updatedAt: updatedAt,
            useCount: useCount
        )
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalInt(_ stmt: OpaquePointer?, _ index: Int32, _ value: Int?) {
        if let value {
            sqlite3_bind_int64(stmt, index, Int64(value))
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func readOptionalText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index)
        else { return nil }
        return String(cString: ptr)
    }

    private func readOptionalInt(_ stmt: OpaquePointer?, _ index: Int32) -> Int? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(stmt, index))
    }

    private func escapeLike(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
