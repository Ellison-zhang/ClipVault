import Foundation
import AppKit
import SQLite3

public struct PasteImportReport: Equatable, Sendable {
    public let sourceExists: Bool
    public let totalScanned: Int
    public let importedCount: Int
    public let skippedCount: Int
    public let failedCount: Int

    public init(
        sourceExists: Bool,
        totalScanned: Int,
        importedCount: Int,
        skippedCount: Int,
        failedCount: Int
    ) {
        self.sourceExists = sourceExists
        self.totalScanned = totalScanned
        self.importedCount = importedCount
        self.skippedCount = skippedCount
        self.failedCount = failedCount
    }
}

/// Decodes Paste.app's archived `PasteCore.PasteboardItem` objects without requiring Paste.app classes.
@objc final class LegacyPasteboardItemStub: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }

    let types: [String]
    let data: [String: Data]

    required init?(coder: NSCoder) {
        self.types = (coder.decodeObject(forKey: "types") as? [String]) ?? []
        self.data = (coder.decodeObject(forKey: "data") as? [String: Data]) ?? [:]
        super.init()
    }

    func encode(with coder: NSCoder) {}
}

/// Strictly read-only lossless importer for legacy `~/Library/Application Support/Paste/Paste.db`.
public final class PasteImporter {
    public static func defaultPasteDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Paste", isDirectory: true)
    }

    public static func hasLegacyPasteDatabase(at pasteDir: URL = defaultPasteDirectoryURL()) -> Bool {
        FileManager.default.fileExists(atPath: pasteDir.appendingPathComponent("Paste.db").path)
    }

    public static func decodeLegacyArchive(_ rawData: Data) -> [String: Data]? {
        guard !rawData.isEmpty else { return nil }
        do {
            let unarchiver = try NSKeyedUnarchiver(forReadingFrom: rawData)
            unarchiver.requiresSecureCoding = false
            unarchiver.setClass(LegacyPasteboardItemStub.self, forClassName: "PasteCore.PasteboardItem")
            defer { unarchiver.finishDecoding() }

            guard let decoded = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) else {
                return nil
            }

            if let items = decoded as? [LegacyPasteboardItemStub] {
                var merged: [String: Data] = [:]
                for item in items {
                    for (k, v) in item.data {
                        if merged[k] == nil {
                            merged[k] = v
                        }
                    }
                }
                return merged.isEmpty ? nil : merged
            }
            if let single = decoded as? LegacyPasteboardItemStub {
                return single.data.isEmpty ? nil : single.data
            }
            return nil
        } catch {
            return nil
        }
    }

    public static func importLegacyHistory(
        from pasteDir: URL = defaultPasteDirectoryURL(),
        into database: ClipDatabase,
        blobStore: BlobStore,
        limit: Int = 5000
    ) -> PasteImportReport {
        let dbURL = pasteDir.appendingPathComponent("Paste.db")
        let externalDir = pasteDir.appendingPathComponent(".Paste_SUPPORT/_EXTERNAL_DATA", isDirectory: true)

        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return PasteImportReport(sourceExists: false, totalScanned: 0, importedCount: 0, skippedCount: 0, failedCount: 0)
        }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let handle = db else {
            if let h = db { sqlite3_close(h) }
            return PasteImportReport(sourceExists: true, totalScanned: 0, importedCount: 0, skippedCount: 0, failedCount: 1)
        }
        defer { sqlite3_close(handle) }

        // Find snippet PKs pinned to any user Pinboard (Z_ENT == 15 in ZSNIPPETLIST)
        var pinnedPKs: Set<Int64> = []
        do {
            var pinStmt: OpaquePointer?
            let pinSQL = """
            SELECT l.Z_6SNIPPETS
            FROM Z_6LISTS l
            JOIN ZSNIPPETLIST sl ON l.Z_13LISTS = sl.Z_PK
            WHERE sl.Z_ENT = 15;
            """
            if sqlite3_prepare_v2(handle, pinSQL, -1, &pinStmt, nil) == SQLITE_OK {
                while sqlite3_step(pinStmt) == SQLITE_ROW {
                    pinnedPKs.insert(sqlite3_column_int64(pinStmt, 0))
                }
                sqlite3_finalize(pinStmt)
            }
        }

        let sql = """
        SELECT s.Z_PK, s.Z_ENT, s.ZCREATEDAT, s.ZTIMESTAMP, s.ZTITLE, s.ZPATH,
               a.ZNAME, a.ZBUNDLEIDENTIFIER, d.ZPASTEBOARDITEMS
        FROM ZSNIPPET s
        LEFT JOIN ZAPPLICATION a ON s.ZSOURCEAPPLICATION = a.Z_PK
        LEFT JOIN ZSNIPPETDATA d ON s.ZDATA = d.Z_PK
        ORDER BY s.ZTIMESTAMP DESC
        LIMIT ?;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            return PasteImportReport(sourceExists: true, totalScanned: 0, importedCount: 0, skippedCount: 0, failedCount: 1)
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(max(limit, 1)))

        let coreDataEpoch: TimeInterval = 978307200.0
        var scanned = 0
        var imported = 0
        var skipped = 0
        var failed = 0

        let existingCountBefore = database.stats().totalCount

        while sqlite3_step(stmt) == SQLITE_ROW {
            scanned += 1
            let pk = sqlite3_column_int64(stmt, 0)
            let ent = Int(sqlite3_column_int(stmt, 1))
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2) + coreDataEpoch)
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3) + coreDataEpoch)
            let legacyTitle = readOptionalText(stmt, 4)
            let legacyPath = readOptionalText(stmt, 5)
            let appName = readOptionalText(stmt, 6)
            let bundleID = readOptionalText(stmt, 7)
            let rawBlob = readOptionalBlob(stmt, 8)
            let isPinned = pinnedPKs.contains(pk)

            let archiveData: Data? = resolveExternalOrInlineBlob(rawBlob, externalDir: externalDir)
            let pbMap = archiveData.flatMap { decodeLegacyArchive($0) }

            guard let clip = buildClipItem(
                entityType: ent,
                pbMap: pbMap,
                legacyTitle: legacyTitle,
                legacyPath: legacyPath,
                appName: appName,
                bundleID: bundleID,
                isPinned: isPinned,
                createdAt: createdAt,
                updatedAt: updatedAt,
                blobStore: blobStore
            ) else {
                skipped += 1
                continue
            }

            do {
                _ = try database.upsert(clip, preserveExistingTimestampIfNewer: true)
                imported += 1
            } catch {
                failed += 1
            }
        }

        let newCountAfter = database.stats().totalCount
        let newlyAdded = max(newCountAfter - existingCountBefore, 0)
        let dedupSkipped = max(imported - newlyAdded, 0)

        return PasteImportReport(
            sourceExists: true,
            totalScanned: scanned,
            importedCount: newlyAdded,
            skippedCount: skipped + dedupSkipped,
            failedCount: failed
        )
    }

    private static func resolveExternalOrInlineBlob(_ rawBlob: Data?, externalDir: URL) -> Data? {
        guard let rawBlob, rawBlob.count > 1 else { return nil }
        let prefix = rawBlob[0]
        if prefix == 0x01 {
            return Data(rawBlob.dropFirst())
        } else if prefix == 0x02 {
            let uuidBytes = rawBlob.dropFirst().prefix(while: { $0 != 0 })
            guard let uuid = String(data: Data(uuidBytes), encoding: .utf8), !uuid.isEmpty else {
                return nil
            }
            let fileURL = externalDir.appendingPathComponent(uuid)
            return try? Data(contentsOf: fileURL)
        } else {
            return rawBlob
        }
    }

    private static func buildClipItem(
        entityType: Int,
        pbMap: [String: Data]?,
        legacyTitle: String?,
        legacyPath: String?,
        appName: String?,
        bundleID: String?,
        isPinned: Bool,
        createdAt: Date,
        updatedAt: Date,
        blobStore: BlobStore
    ) -> ClipItem? {
        // Paste.app entity numbers: 7=Color, 8=File, 9=Image, 10=Link, 11=Text
        if let pbMap {
            // 1. File URLs
            if entityType == 8 || pbMap["public.file-url"] != nil {
                var paths: [String] = []
                if let fileData = pbMap["public.file-url"],
                   let urlStr = String(data: fileData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   let url = URL(string: urlStr),
                   url.isFileURL {
                    paths.append(url.path)
                }
                if paths.isEmpty, let uriList = pbMap["com.trolltech.anymime.text--uri-list"],
                   let text = String(data: uriList, encoding: .utf8) {
                    for line in text.split(separator: "\n") {
                        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let u = URL(string: s), u.isFileURL {
                            paths.append(u.path)
                        }
                    }
                }
                if paths.isEmpty, let lp = legacyPath, !lp.isEmpty {
                    paths.append(lp)
                }
                if !paths.isEmpty {
                    let joined = paths.joined(separator: "\n")
                    let hash = ContentClassifier.canonicalHash(kind: .file, plainText: joined, blobHash: nil)
                    let title = ContentClassifier.makeSummary(kind: .file, plainText: joined, filePaths: paths)
                    return ClipItem(
                        contentHash: hash,
                        kind: .file,
                        title: title,
                        plainText: joined,
                        richBlobHash: nil,
                        richUTI: "public.file-url",
                        byteSize: joined.utf8.count,
                        charCount: paths.count,
                        sourceAppName: appName,
                        sourceBundleID: bundleID,
                        isPinned: isPinned,
                        createdAt: createdAt,
                        updatedAt: updatedAt
                    )
                }
            }

            // 2. Images
            let imageUTIs = ["public.png", "public.jpeg", "com.compuserve.gif", "public.tiff"]
            if entityType == 9 || (extractPlainText(from: pbMap) == nil && imageUTIs.contains(where: { pbMap[$0] != nil })) {
                for uti in imageUTIs {
                    if let imgData = pbMap[uti], !imgData.isEmpty,
                       let normalized = ClipboardMonitor.normalizeImageData(imgData, uti: uti),
                       normalized.data.count <= ClipboardMonitor.maxImageBytes,
                       let blobHash = try? blobStore.save(normalized.data) {
                        let hash = ContentClassifier.canonicalHash(kind: .image, plainText: nil, blobHash: blobHash)
                        let title = ContentClassifier.makeSummary(
                            kind: .image,
                            plainText: nil,
                            imageSize: (normalized.width, normalized.height)
                        )
                        return ClipItem(
                            contentHash: hash,
                            kind: .image,
                            title: title,
                            plainText: nil,
                            richBlobHash: blobHash,
                            richUTI: normalized.uti,
                            imageWidth: normalized.width,
                            imageHeight: normalized.height,
                            byteSize: normalized.data.count,
                            charCount: 0,
                            sourceAppName: appName,
                            sourceBundleID: bundleID,
                            isPinned: isPinned,
                            createdAt: createdAt,
                            updatedAt: updatedAt
                        )
                    }
                }
            }

            // 3. Text / Link / Color / Code
            let plainText = extractPlainText(from: pbMap) ?? legacyTitle
            if let plain = plainText, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let kind: ClipKind
                if entityType == 7 && ContentClassifier.parseColor(plain) != nil {
                    kind = .color
                } else if entityType == 10 && ContentClassifier.isValidURL(plain) != nil {
                    kind = .link
                } else {
                    kind = ContentClassifier.classifyText(plain)
                }

                let hash = ContentClassifier.canonicalHash(kind: kind, plainText: plain, blobHash: nil)
                var blobHash: String?
                var richUTI: String?
                if kind == .text {
                    if let rtf = pbMap["public.rtf"], rtf.count <= ClipboardMonitor.maxRichTextBytes {
                        blobHash = try? blobStore.save(rtf)
                        if blobHash != nil { richUTI = "public.rtf" }
                    } else if let html = pbMap["public.html"], html.count <= ClipboardMonitor.maxRichTextBytes {
                        blobHash = try? blobStore.save(html)
                        if blobHash != nil { richUTI = "public.html" }
                    }
                }

                let title = ContentClassifier.makeSummary(kind: kind, plainText: plain)
                return ClipItem(
                    contentHash: hash,
                    kind: kind,
                    title: title,
                    plainText: plain,
                    richBlobHash: blobHash,
                    richUTI: richUTI,
                    byteSize: plain.utf8.count,
                    charCount: plain.count,
                    sourceAppName: appName,
                    sourceBundleID: bundleID,
                    isPinned: isPinned,
                    createdAt: createdAt,
                    updatedAt: updatedAt
                )
            }
        }

        // Fallback when archive could not be read but legacy path or title exists
        if let lp = legacyPath, !lp.isEmpty {
            let hash = ContentClassifier.canonicalHash(kind: .file, plainText: lp, blobHash: nil)
            return ClipItem(
                contentHash: hash,
                kind: .file,
                title: ContentClassifier.makeSummary(kind: .file, plainText: lp, filePaths: [lp]),
                plainText: lp,
                richUTI: "public.file-url",
                byteSize: lp.utf8.count,
                charCount: 1,
                sourceAppName: appName,
                sourceBundleID: bundleID,
                isPinned: isPinned,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }
        if let lt = legacyTitle, !lt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let kind = ContentClassifier.classifyText(lt)
            let hash = ContentClassifier.canonicalHash(kind: kind, plainText: lt, blobHash: nil)
            return ClipItem(
                contentHash: hash,
                kind: kind,
                title: ContentClassifier.makeSummary(kind: kind, plainText: lt),
                plainText: lt,
                byteSize: lt.utf8.count,
                charCount: lt.count,
                sourceAppName: appName,
                sourceBundleID: bundleID,
                isPinned: isPinned,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }

        return nil
    }

    private static func extractPlainText(from pbMap: [String: Data]) -> String? {
        if let data = pbMap["public.utf8-plain-text"], let s = String(data: data, encoding: .utf8), !s.isEmpty {
            return s
        }
        if let data = pbMap["public.utf16-plain-text"], let s = String(data: data, encoding: .utf16), !s.isEmpty {
            return s
        }
        if let data = pbMap["public.text"], let s = String(data: data, encoding: .utf8), !s.isEmpty {
            return s
        }
        if let data = pbMap["com.apple.traditional-mac-plain-text"], let s = String(data: data, encoding: .utf8), !s.isEmpty {
            return s
        }
        return nil
    }

    private static func readOptionalText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let stmt, sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index)
        else { return nil }
        return String(cString: ptr)
    }

    private static func readOptionalBlob(_ stmt: OpaquePointer?, _ index: Int32) -> Data? {
        guard let stmt, sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_blob(stmt, index)
        else { return nil }
        let len = Int(sqlite3_column_bytes(stmt, index))
        guard len > 0 else { return nil }
        return Data(bytes: ptr, count: len)
    }
}
