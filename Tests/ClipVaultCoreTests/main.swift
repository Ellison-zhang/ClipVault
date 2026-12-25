import Foundation
import AppKit
import ClipVaultCore

// Lightweight zero-dependency test harness (works cleanly with Command Line Tools without Xcode.app)
private var totalTests = 0
private var failedTests = 0

private func test(_ name: String, _ block: () throws -> Void) {
    totalTests += 1
    do {
        try block()
        print("  [PASS] \(name)")
    } catch {
        failedTests += 1
        fputs("  [FAIL] \(name): \(error)\n", stderr)
    }
}

private struct AssertionFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private func expect(_ condition: Bool, _ message: String = "Assertion failed", file: String = #file, line: Int = #line) throws {
    if !condition {
        throw AssertionFailure(message: "\(message) (\(URL(fileURLWithPath: file).lastPathComponent):\(line))")
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: String = #file, line: Int = #line) throws {
    if actual != expected {
        let prefix = message.isEmpty ? "" : "\(message): "
        throw AssertionFailure(message: "\(prefix)expected \(expected), got \(actual) (\(URL(fileURLWithPath: file).lastPathComponent):\(line))")
    }
}

private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("clipvault-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

// Synthetic archive encoder mimicking Paste.app's PasteCore.PasteboardItem
@objc(SyntheticPasteboardItem)
private final class SyntheticPasteboardItem: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    let types: [String]
    let data: [String: Data]

    init(types: [String], data: [String: Data]) {
        self.types = types
        self.data = data
        super.init()
    }

    required init?(coder: NSCoder) {
        self.types = (coder.decodeObject(forKey: "types") as? [String]) ?? []
        self.data = (coder.decodeObject(forKey: "data") as? [String: Data]) ?? [:]
        super.init()
    }

    func encode(with coder: NSCoder) {
        coder.encode(types, forKey: "types")
        coder.encode(data, forKey: "data")
    }
}

print("Running ClipVaultCore test suite...")

// MARK: - 1. ContentClassifier Tests

test("ContentClassifier parses HEX / RGB / RGBA / HSL colors") {
    let hex3 = ContentClassifier.parseColor("#0f8")
    try expect(hex3 != nil)
    try expectEqual(hex3?.hexString, "#00FF88")

    let hex6 = ContentClassifier.parseColor("  #3b82f6  ")
    try expectEqual(hex6?.hexString, "#3B82F6")
    try expectEqual(hex6?.rgbString, "rgb(59, 130, 246)")

    let hex8 = ContentClassifier.parseColor("#FF000080")
    try expect(hex8 != nil)
    try expectEqual(hex8?.r255, 255)
    try expectEqual(hex8?.a255, 128)

    let rgb = ContentClassifier.parseColor("rgb(255, 128, 0)")
    try expectEqual(rgb?.hexString, "#FF8000")

    let rgba = ContentClassifier.parseColor("rgba(10, 20, 30, 0.5)")
    try expect(rgba != nil)
    try expectEqual(rgba?.r255, 10)
    try expectEqual(rgba?.g255, 20)
    try expectEqual(rgba?.b255, 30)

    let hsl = ContentClassifier.parseColor("hsl(120, 100%, 50%)")
    try expectEqual(hsl?.hexString, "#00FF00")
    try expectEqual(hsl?.hslString, "hsl(120, 100%, 50%)")

    try expect(ContentClassifier.parseColor("#12345") == nil)
    try expect(ContentClassifier.parseColor("rgb(300, 0, 0)") == nil)
    try expect(ContentClassifier.parseColor("hello world") == nil)
}

test("ContentClassifier classifies links, colors, code, and prose accurately") {
    try expectEqual(ContentClassifier.classifyText("#1A2B3C"), .color)
    try expectEqual(ContentClassifier.classifyText("https://github.com/apple/swift"), .link)
    try expectEqual(ContentClassifier.classifyText("http://localhost:3000/api"), .link)
    try expectEqual(ContentClassifier.classifyText("{\"name\": \"ClipVault\", \"ok\": true}"), .code)
    try expectEqual(ContentClassifier.classifyText("func greet(name: String) -> String {\n    return \"Hi \\(name)\"\n}"), .code)
    try expectEqual(ContentClassifier.classifyText("git status --short"), .code)
    try expectEqual(ContentClassifier.classifyText("这是一段普通的中文剪贴板文本，不应该被识别为代码。"), .text)
    try expectEqual(ContentClassifier.classifyText("Check out https://example.com later"), .text)
}

test("ContentClassifier canonical hash normalizes color case and summarizes correctly") {
    let h1 = ContentClassifier.canonicalHash(kind: .color, plainText: "#ff00aa", blobHash: nil)
    let h2 = ContentClassifier.canonicalHash(kind: .color, plainText: "#FF00AA", blobHash: nil)
    try expectEqual(h1, h2)

    try expectEqual(ContentClassifier.makeSummary(kind: .image, plainText: nil, imageSize: (1920, 1080)), "图片 1920 × 1080")
    try expectEqual(ContentClassifier.makeSummary(kind: .file, plainText: nil, filePaths: ["/tmp/a.pdf"]), "a.pdf")
    try expectEqual(ContentClassifier.makeSummary(kind: .file, plainText: nil, filePaths: ["/tmp/a.pdf", "/tmp/b.pdf"]), "a.pdf 等 2 个文件")
    try expectEqual(ContentClassifier.makeSummary(kind: .text, plainText: "  第一行\n第二行  "), "第一行 ↵ 第二行")
}

// MARK: - 2. BlobStore Tests

test("BlobStore atomic write, dedup, load, and orphan prune") {
    let tmp = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let store = try BlobStore(directoryURL: tmp.appendingPathComponent("blobs"))
    let dataA = Data("hello clipvault blob".utf8)
    let dataB = Data("second blob payload".utf8)

    let hashA1 = try store.save(dataA)
    let hashA2 = try store.save(dataA)
    let hashB = try store.save(dataB)

    try expectEqual(hashA1, hashA2)
    try expect(hashA1 != hashB)
    try expectEqual(store.load(hash: hashA1), dataA)
    try expectEqual(store.load(hash: hashB), dataB)
    try expectEqual(store.totalBytes(), Int64(dataA.count + dataB.count))

    // Verify no leftover .tmp files
    let files = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
    try expect(!files.contains(where: { $0.hasSuffix(".tmp") }))

    let removed = store.pruneUnused(keeping: [hashA1])
    try expectEqual(removed, 1)
    try expect(store.exists(hash: hashA1))
    try expect(!store.exists(hash: hashB))
}

// MARK: - 3. ClipDatabase Tests

test("ClipDatabase upsert dedup preserves pin state and ordering") {
    let tmp = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let blobs = try BlobStore(directoryURL: tmp.appendingPathComponent("blobs"))
    let db = try ClipDatabase(databaseURL: tmp.appendingPathComponent("clipvault.sqlite"), blobStore: blobs)

    let t1 = Date(timeIntervalSince1970: 1_700_000_100)
    let t2 = Date(timeIntervalSince1970: 1_700_000_200)
    let t3 = Date(timeIntervalSince1970: 1_700_000_300)

    let item1 = ClipItem(
        contentHash: ContentClassifier.canonicalHash(kind: .text, plainText: "First", blobHash: nil),
        kind: .text, title: "First", plainText: "First", byteSize: 5, charCount: 5,
        sourceAppName: "Notes", sourceBundleID: "com.apple.Notes",
        isPinned: false, createdAt: t1, updatedAt: t1
    )
    let item2 = ClipItem(
        contentHash: ContentClassifier.canonicalHash(kind: .text, plainText: "Second", blobHash: nil),
        kind: .text, title: "Second", plainText: "Second", byteSize: 6, charCount: 6,
        sourceAppName: "Safari", sourceBundleID: "com.apple.Safari",
        isPinned: false, createdAt: t2, updatedAt: t2
    )

    let saved1 = try db.upsert(item1)
    _ = try db.upsert(item2)
    try db.setPinned(id: saved1.id, pinned: true)

    // Pinned item1 must appear BEFORE newer unpinned item2
    let ordered = db.fetchItems(filter: .all, query: "", limit: 10)
    try expectEqual(ordered.count, 2)
    try expectEqual(ordered[0].id, saved1.id)
    try expect(ordered[0].isPinned)

    // Re-upserting item1 with isPinned: false must preserve existing isPinned == true
    let item1Again = ClipItem(
        contentHash: item1.contentHash,
        kind: .text, title: "First", plainText: "First", byteSize: 5, charCount: 5,
        sourceAppName: "Terminal", sourceBundleID: "com.apple.Terminal",
        isPinned: false, createdAt: t3, updatedAt: t3
    )
    let deduped = try db.upsert(item1Again)
    try expectEqual(deduped.id, saved1.id)
    try expect(deduped.isPinned)
    try expectEqual(db.stats().totalCount, 2)

    // preserveExistingTimestampIfNewer should NOT downgrade timestamp to older t1
    let item1Old = ClipItem(
        contentHash: item1.contentHash,
        kind: .text, title: "First", plainText: "First", byteSize: 5, charCount: 5,
        createdAt: t1, updatedAt: t1
    )
    let keptNewer = try db.upsert(item1Old, preserveExistingTimestampIfNewer: true)
    try expect(abs(keptNewer.updatedAt.timeIntervalSince(t3)) < 1.0)
}

test("ClipDatabase multi-token CJK/Latin search, wildcard escaping, and category filters") {
    let tmp = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let blobs = try BlobStore(directoryURL: tmp.appendingPathComponent("blobs"))
    let db = try ClipDatabase(databaseURL: tmp.appendingPathComponent("clipvault.sqlite"), blobStore: blobs)

    let items: [ClipItem] = [
        ClipItem(contentHash: "h1", kind: .text, title: "剪贴板 100% 稳定工具", plainText: "剪贴板 100% 稳定工具", byteSize: 20, charCount: 12, sourceAppName: "WeChat"),
        ClipItem(contentHash: "h2", kind: .code, title: "func hello_world()", plainText: "func hello_world() { return 1 }", byteSize: 31, charCount: 31, sourceAppName: "Xcode"),
        ClipItem(contentHash: "h3", kind: .link, title: "https://apple.com", plainText: "https://apple.com", byteSize: 17, charCount: 17, sourceAppName: "Safari"),
        ClipItem(contentHash: "h4", kind: .color, title: "#FF5500", plainText: "#FF5500", byteSize: 7, charCount: 7, sourceAppName: "Figma"),
        ClipItem(contentHash: "h5", kind: .file, title: "report.pdf", plainText: "/Users/test/report.pdf", byteSize: 22, charCount: 1, sourceAppName: "Finder")
    ]
    for it in items { _ = try db.upsert(it) }

    // Multi-token CJK search
    let r1 = db.fetchItems(filter: .all, query: "剪贴板 稳定", limit: 20)
    try expectEqual(r1.count, 1)
    try expectEqual(r1[0].contentHash, "h1")

    // Escaped literal '%' and '_' should not act as wildcards matching unrelated rows
    let rPercent = db.fetchItems(filter: .all, query: "100%", limit: 20)
    try expectEqual(rPercent.count, 1)
    try expectEqual(rPercent[0].contentHash, "h1")

    let rUnderscore = db.fetchItems(filter: .all, query: "hello_world", limit: 20)
    try expectEqual(rUnderscore.count, 1)
    try expectEqual(rUnderscore[0].contentHash, "h2")

    // Category filter: .text includes both .text and .code
    let textItems = db.fetchItems(filter: .text, query: "", limit: 20)
    try expectEqual(textItems.count, 2)
    try expectEqual(db.fetchItems(filter: .link, query: "", limit: 20).count, 1)
    try expectEqual(db.fetchItems(filter: .color, query: "", limit: 20).count, 1)
    try expectEqual(db.fetchItems(filter: .file, query: "", limit: 20).count, 1)
}

test("ClipDatabase prune, delete, and clearUnpinned protect pinned items and clean orphan blobs") {
    let tmp = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let blobs = try BlobStore(directoryURL: tmp.appendingPathComponent("blobs"))
    let db = try ClipDatabase(databaseURL: tmp.appendingPathComponent("clipvault.sqlite"), blobStore: blobs)

    let pinBlob = try blobs.save(Data("pinned-image-bytes".utf8))
    let oldBlob = try blobs.save(Data("old-image-bytes".utf8))
    let recentBlob = try blobs.save(Data("recent-image-bytes".utf8))

    let oldDate = Date().addingTimeInterval(-120 * 86400)
    let midDate = Date().addingTimeInterval(-5 * 86400)
    let nowDate = Date()

    // Old pinned item MUST survive prune & clearUnpinned
    _ = try db.upsert(ClipItem(
        contentHash: "pin1", kind: .image, title: "Pinned Img",
        richBlobHash: pinBlob, richUTI: "public.png", byteSize: 18, charCount: 0,
        isPinned: true, createdAt: oldDate, updatedAt: oldDate
    ))
    // Old unpinned item should be pruned by retentionDays = 30
    _ = try db.upsert(ClipItem(
        contentHash: "old1", kind: .image, title: "Old Img",
        richBlobHash: oldBlob, richUTI: "public.png", byteSize: 15, charCount: 0,
        isPinned: false, createdAt: oldDate, updatedAt: oldDate
    ))
    // Recent unpinned item
    let recentSaved = try db.upsert(ClipItem(
        contentHash: "rec1", kind: .image, title: "Recent Img",
        richBlobHash: recentBlob, richUTI: "public.png", byteSize: 18, charCount: 0,
        isPinned: false, createdAt: nowDate, updatedAt: nowDate
    ))
    // Extra unpinned text
    _ = try db.upsert(ClipItem(
        contentHash: "mid1", kind: .text, title: "Mid Text", plainText: "Mid Text",
        byteSize: 8, charCount: 8, isPinned: false, createdAt: midDate, updatedAt: midDate
    ))

    db.prune(maxCount: 1, retentionDays: 30)
    try expectEqual(db.stats().totalCount, 2) // 1 pinned + 1 newest unpinned
    try expect(blobs.exists(hash: pinBlob))
    try expect(blobs.exists(hash: recentBlob))
    try expect(!blobs.exists(hash: oldBlob))

    // recordUse bumps useCount
    db.recordUse(id: recentSaved.id)
    let afterUse = db.fetchItems(filter: .all, query: "", limit: 10).first(where: { $0.id == recentSaved.id })
    try expectEqual(afterUse?.useCount, 1)

    // clearUnpinned removes recentSaved and its blob, keeps pinned item and its blob
    try db.clearUnpinned()
    try expectEqual(db.stats().totalCount, 1)
    try expectEqual(db.stats().pinnedCount, 1)
    try expect(blobs.exists(hash: pinBlob))
    try expect(!blobs.exists(hash: recentBlob))
}

// MARK: - 4. SettingsStore & Image Normalization Tests

test("SettingsStore persists and reloads settings cleanly") {
    let suite = "com.ellison.clipvault.test.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else {
        throw AssertionFailure(message: "Unable to create isolated UserDefaults suite")
    }
    defer { defaults.removePersistentDomain(forName: suite) }

    let store1 = SettingsStore(defaults: defaults)
    store1.update {
        $0.maxHistoryCount = 5000
        $0.plainTextByDefault = true
        $0.ignoredBundleIDs.append("com.example.secret")
    }

    let store2 = SettingsStore(defaults: defaults)
    try expectEqual(store2.settings.maxHistoryCount, 5000)
    try expectEqual(store2.settings.plainTextByDefault, true)
    try expect(store2.settings.ignoredBundleIDs.contains("com.example.secret"))
}

test("ClipboardMonitor normalizes TIFF image data to PNG with pixel dimensions") {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 4,
        pixelsHigh: 6,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let tiff = rep.tiffRepresentation else {
        throw AssertionFailure(message: "Failed to construct synthetic TIFF bitmap")
    }

    let normalized = ClipboardMonitor.normalizeImageData(tiff, uti: "public.tiff")
    try expect(normalized != nil)
    try expectEqual(normalized?.uti, "public.png")
    try expectEqual(normalized?.width, 4)
    try expectEqual(normalized?.height, 6)
}

test("PasteEngine writes plain text, rich text, and copyOnly outcome cleanly using isolated pasteboard") {
    let tmp = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tmp) }

    let pbName = NSPasteboard.Name("com.ellison.clipvault.test.pb.\(UUID().uuidString)")
    let pb = NSPasteboard(name: pbName)
    defer { pb.releaseGlobally() }

    let suite = "com.ellison.clipvault.test.pe.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let blobs = try BlobStore(directoryURL: tmp.appendingPathComponent("blobs"))
    let db = try ClipDatabase(databaseURL: tmp.appendingPathComponent("pe.sqlite"), blobStore: blobs)
    let settings = SettingsStore(defaults: defaults)
    let monitor = ClipboardMonitor(pasteboard: pb, database: db, blobStore: blobs, settingsStore: settings)
    let engine = PasteEngine(pasteboard: pb, blobStore: blobs, database: db, settingsStore: settings, monitor: monitor)

    let rtfData = Data("{\\rtf1 Hello Rich}".utf8)
    let rtfHash = try blobs.save(rtfData)
    let item = try db.upsert(ClipItem(
        contentHash: "pe-rich-1",
        kind: .text,
        title: "Hello Rich",
        plainText: "Hello Rich",
        richBlobHash: rtfHash,
        richUTI: "public.rtf",
        byteSize: 10,
        charCount: 10
    ))

    // Rich write includes both plain string and RTF
    try expect(engine.writeToPasteboard(item, plainTextOnly: false))
    try expectEqual(pb.string(forType: .string), "Hello Rich")
    try expectEqual(pb.data(forType: .rtf), rtfData)

    // Plain-text-only write strips RTF
    try expect(engine.writeToPasteboard(item, plainTextOnly: true))
    try expectEqual(pb.string(forType: .string), "Hello Rich")
    try expect(pb.data(forType: .rtf) == nil)

    // Perform copyOnly records use count
    var receivedOutcome: PasteOutcome?
    engine.perform(item: item, mode: .copyOnly, targetApp: nil) { outcome in
        receivedOutcome = outcome
    }
    try expectEqual(receivedOutcome, .copiedOnly)
    let updated = db.fetchItems(filter: .all, query: "", limit: 5).first(where: { $0.id == item.id })
    try expectEqual(updated?.useCount, 1)
}

// MARK: - 5. PasteImporter Tests

test("PasteImporter decodes synthetic PasteCore.PasteboardItem NSKeyedArchive") {
    let archiver = NSKeyedArchiver(requiringSecureCoding: false)
    archiver.setClassName("PasteCore.PasteboardItem", for: SyntheticPasteboardItem.self)
    let stub = SyntheticPasteboardItem(
        types: ["public.utf8-plain-text"],
        data: ["public.utf8-plain-text": Data("Hello from legacy Paste!".utf8)]
    )
    archiver.encode([stub], forKey: NSKeyedArchiveRootObjectKey)
    archiver.finishEncoding()

    let decoded = PasteImporter.decodeLegacyArchive(archiver.encodedData)
    try expect(decoded != nil)
    let text = decoded?["public.utf8-plain-text"].flatMap { String(data: $0, encoding: .utf8) }
    try expectEqual(text, "Hello from legacy Paste!")
}

if PasteImporter.hasLegacyPasteDatabase() {
    test("PasteImporter read-only smoke test on live Paste.db (isolated temp target, idempotent)") {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let blobs = try BlobStore(directoryURL: tmp.appendingPathComponent("blobs"))
        let db = try ClipDatabase(databaseURL: tmp.appendingPathComponent("smoke.sqlite"), blobStore: blobs)

        let report1 = PasteImporter.importLegacyHistory(into: db, blobStore: blobs)
        try expect(report1.sourceExists)
        try expect(report1.totalScanned > 0, "Expected non-empty Paste.db")
        try expect(report1.importedCount > 0, "Expected imported items > 0")
        try expectEqual(report1.failedCount, 0, "Expected 0 failed inserts")

        let stats = db.stats()
        print("    [INFO] Live Paste.db smoke test -> scanned: \(report1.totalScanned), imported: \(report1.importedCount), skipped: \(report1.skippedCount), pinned: \(stats.pinnedCount), kinds: \(stats.countsByKind.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: ", "))")

        // Verify idempotency: importing a second time adds 0 new items
        let report2 = PasteImporter.importLegacyHistory(into: db, blobStore: blobs)
        try expectEqual(report2.importedCount, 0, "Second import must be idempotent")
        try expectEqual(db.stats().totalCount, stats.totalCount)
    }
}

print("\nClipVaultCoreTests finished: \(totalTests - failedTests)/\(totalTests) passed.")
if failedTests > 0 {
    exit(1)
}
