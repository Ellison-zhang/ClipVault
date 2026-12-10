import Foundation
import AppKit
import SwiftUI
import ClipVaultCore

// Renders authentic Retina (@2x) screenshots of ClipVault's real SwiftUI views
// using strictly synthetic demo data in an isolated temporary directory.

@main
@MainActor
private enum ScreenshotRenderer {
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            fputs("Usage: render_screenshots <output-dir>\n", stderr)
            exit(1)
        }
        let outputDir = URL(fileURLWithPath: args[1], isDirectory: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        do {
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("clipvault-screenshots-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let suiteName = "com.ellison.clipvault.screenshot.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let blobStore = try BlobStore(directoryURL: tmpDir.appendingPathComponent("blobs"))
            let database = try ClipDatabase(databaseURL: tmpDir.appendingPathComponent("demo.sqlite"), blobStore: blobStore)
            let settingsStore = SettingsStore(defaults: defaults)
            settingsStore.update {
                $0.hasCompletedPasteImport = true
                $0.directPasteEnabled = true
                $0.launchAtLogin = true
                $0.maxHistoryCount = 2000
                $0.retentionDays = 90
            }

            let hotKeyManager = HotKeyManager()
            let monitor = ClipboardMonitor(database: database, blobStore: blobStore, settingsStore: settingsStore)
            let pasteEngine = PasteEngine(blobStore: blobStore, database: database, settingsStore: settingsStore)

            let demoIDs = try seedDemoItems(database: database, blobStore: blobStore)

            let vm = ClipVaultViewModel(
                database: database,
                blobStore: blobStore,
                settingsStore: settingsStore,
                pasteEngine: pasteEngine,
                hotKeyManager: hotKeyManager,
                monitor: monitor
            )
            // Show clean authorized state in demo screenshots
            vm.isAccessibilityTrusted = true
            vm.hasLegacyPasteDB = true
            vm.importStatusMessage = "扫描 1250 条，新增导入 1234 条（跳过重复/空项 16 条）"
            vm.reloadItems(resetSelection: true)

            // 1. Main Spotlight Panel — Code snippet preview (Dark Mode)
            vm.selectedFilter = .all
            vm.searchQuery = ""
            vm.selectedID = demoIDs.codeID
            try captureFramed(
                view: SpotlightPanelView(viewModel: vm).frame(width: 880, height: 560),
                contentSize: NSSize(width: 880, height: 560),
                padding: 44,
                appearance: .darkAqua,
                backdropStyle: .midnightBlue,
                to: outputDir.appendingPathComponent("panel-code.png")
            )

            // 2. Main Spotlight Panel — Color swatch & HEX/RGB/HSL copy preview (Dark Mode)
            vm.selectedID = demoIDs.colorID
            try captureFramed(
                view: SpotlightPanelView(viewModel: vm).frame(width: 880, height: 560),
                contentSize: NSSize(width: 880, height: 560),
                padding: 44,
                appearance: .darkAqua,
                backdropStyle: .auroraIndigo,
                to: outputDir.appendingPathComponent("panel-color.png")
            )

            // 3. Main Spotlight Panel — Image screenshot preview (Light Mode for visual variety)
            vm.selectedID = demoIDs.imageID
            try captureFramed(
                view: SpotlightPanelView(viewModel: vm).frame(width: 880, height: 560),
                contentSize: NSSize(width: 880, height: 560),
                padding: 44,
                appearance: .aqua,
                backdropStyle: .softSky,
                to: outputDir.appendingPathComponent("panel-image.png")
            )

            // 4. Native Settings Window (Light Mode)
            try captureSettingsWindow(
                view: SettingsView(viewModel: vm),
                windowSize: NSSize(width: 560, height: 470),
                padding: 40,
                appearance: .aqua,
                to: outputDir.appendingPathComponent("settings.png")
            )

            print("Rendered 4 screenshots cleanly into \(outputDir.path)")
        } catch {
            fputs("Screenshot render failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private struct DemoIDs {
        let codeID: String
        let colorID: String
        let imageID: String
    }

    private static func seedDemoItems(database: ClipDatabase, blobStore: BlobStore) throws -> DemoIDs {
        let now = Date()

        // Generate a crisp demo graphic image (architecture badge card)
        let demoImagePNG = makeDemoCardPNG(width: 1200, height: 760)
        let imageBlobHash = try blobStore.save(demoImagePNG)

        // Older items first, newest last
        let itemsToInsert: [(ClipItem, String?)] = [
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .file, plainText: "/Applications/ClipVault.app\n/Users/demo/Desktop/ReleaseNotes.md", blobHash: nil),
                    kind: .file,
                    title: "ClipVault.app 等 2 个文件",
                    plainText: "/Applications/ClipVault.app\n/Users/demo/Desktop/ReleaseNotes.md",
                    richUTI: "public.file-url",
                    byteSize: 64,
                    charCount: 2,
                    sourceAppName: "Finder",
                    sourceBundleID: "com.apple.finder",
                    isPinned: false,
                    createdAt: now.addingTimeInterval(-3600 * 5),
                    updatedAt: now.addingTimeInterval(-3600 * 5),
                    useCount: 2
                ), nil
            ),
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .text, plainText: "git log --oneline --graph -n 15", blobHash: nil),
                    kind: .code,
                    title: "git log --oneline --graph -n 15",
                    plainText: "git log --oneline --graph -n 15",
                    byteSize: 31,
                    charCount: 31,
                    sourceAppName: "Terminal",
                    sourceBundleID: "com.apple.Terminal",
                    isPinned: false,
                    createdAt: now.addingTimeInterval(-3600 * 2),
                    updatedAt: now.addingTimeInterval(-3600 * 2),
                    useCount: 4
                ), nil
            ),
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .link, plainText: "https://github.com/Ellison-zhang/ClipVault", blobHash: nil),
                    kind: .link,
                    title: "https://github.com/Ellison-zhang/ClipVault",
                    plainText: "https://github.com/Ellison-zhang/ClipVault",
                    byteSize: 42,
                    charCount: 42,
                    sourceAppName: "Safari",
                    sourceBundleID: "com.apple.Safari",
                    isPinned: false,
                    createdAt: now.addingTimeInterval(-2400),
                    updatedAt: now.addingTimeInterval(-2400),
                    useCount: 3
                ), nil
            ),
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .image, plainText: nil, blobHash: imageBlobHash),
                    kind: .image,
                    title: "图片 1200 × 760",
                    plainText: nil,
                    richBlobHash: imageBlobHash,
                    richUTI: "public.png",
                    imageWidth: 1200,
                    imageHeight: 760,
                    byteSize: demoImagePNG.count,
                    charCount: 0,
                    sourceAppName: "Preview",
                    sourceBundleID: "com.apple.Preview",
                    isPinned: false,
                    createdAt: now.addingTimeInterval(-720),
                    updatedAt: now.addingTimeInterval(-720),
                    useCount: 1
                ), "image"
            ),
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .color, plainText: "#3B82F6", blobHash: nil),
                    kind: .color,
                    title: "#3B82F6",
                    plainText: "#3B82F6",
                    byteSize: 7,
                    charCount: 7,
                    sourceAppName: "Figma",
                    sourceBundleID: "com.figma.Desktop",
                    isPinned: false,
                    createdAt: now.addingTimeInterval(-310),
                    updatedAt: now.addingTimeInterval(-310),
                    useCount: 5
                ), "color"
            ),
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .text, plainText: "ClipVault 使用 SQLite3 WAL + 内容寻址原子块存储，彻底避免长期运行后临时目录失效的问题。", blobHash: nil),
                    kind: .text,
                    title: "ClipVault 使用 SQLite3 WAL + 内容寻址原子块存储，彻底避免长期运行后临时目录失效的问题。",
                    plainText: "ClipVault 使用 SQLite3 WAL + 内容寻址原子块存储，彻底避免长期运行后临时目录失效的问题。\n\n支持全局快捷键 ⇧⌘V 快速搜索、分类筛选、置顶收藏、图片/颜色/文件预览，以及一键无损迁移旧版 Paste.db 历史记录。",
                    byteSize: 286,
                    charCount: 112,
                    sourceAppName: "Notes",
                    sourceBundleID: "com.apple.Notes",
                    isPinned: false,
                    createdAt: now.addingTimeInterval(-95),
                    updatedAt: now.addingTimeInterval(-95),
                    useCount: 2
                ), nil
            ),
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .code, plainText: "struct PasteResult", blobHash: nil),
                    kind: .code,
                    title: "func saveBlob(_ data: Data) throws -> String { ↵ let hash = SHA256.hash(data: data) ...",
                    plainText: """
                    /// Atomic blob write inside Application Support
                    /// (never relies on $TMPDIR cleanup)
                    public func save(_ data: Data) throws -> String {
                        let hash = ContentClassifier.sha256Hex(data)
                        let dst = fileURL(for: hash)
                        guard !fileManager.fileExists(atPath: dst.path) else {
                            return hash
                        }
                        let tmp = directoryURL.appendingPathComponent(
                            ".\\(hash).tmp"
                        )
                        try data.write(to: tmp)
                        try fileManager.moveItem(at: tmp, to: dst)
                        return hash
                    }
                    """,
                    byteSize: 512,
                    charCount: 495,
                    sourceAppName: "Xcode",
                    sourceBundleID: "com.apple.dt.Xcode",
                    isPinned: true,
                    createdAt: now.addingTimeInterval(-20),
                    updatedAt: now.addingTimeInterval(-20),
                    useCount: 8
                ), "code"
            ),
            (
                ClipItem(
                    contentHash: ContentClassifier.canonicalHash(kind: .text, plainText: "curl -sS https://api.github.com/repos/Ellison-zhang/ClipVault/releases/latest", blobHash: nil),
                    kind: .code,
                    title: "curl -sS https://api.github.com/repos/Ellison-zhang/ClipVault/releases/latest",
                    plainText: "curl -sS https://api.github.com/repos/Ellison-zhang/ClipVault/releases/latest",
                    byteSize: 77,
                    charCount: 77,
                    sourceAppName: "Terminal",
                    sourceBundleID: "com.apple.Terminal",
                    isPinned: true,
                    createdAt: now.addingTimeInterval(-600),
                    updatedAt: now.addingTimeInterval(-600),
                    useCount: 6
                ), nil
            )
        ]

        var codeID = ""
        var colorID = ""
        var imageID = ""
        for (item, tag) in itemsToInsert {
            let saved = try database.upsert(item)
            if tag == "code" { codeID = saved.id }
            if tag == "color" { colorID = saved.id }
            if tag == "image" { imageID = saved.id }
        }
        return DemoIDs(codeID: codeID, colorID: colorID, imageID: imageID)
    }

    private enum BackdropStyle {
        case midnightBlue
        case auroraIndigo
        case softSky
    }

    private static func captureFramed<V: View>(
        view: V,
        contentSize: NSSize,
        padding: CGFloat,
        appearance: NSAppearance.Name,
        backdropStyle: BackdropStyle,
        to fileURL: URL
    ) throws {
        let totalSize = NSSize(width: contentSize.width + padding * 2, height: contentSize.height + padding * 2)

        let gradientColors: [Color]
        let panelBaseTint: Color
        switch backdropStyle {
        case .midnightBlue:
            gradientColors = [
                Color(red: 0.08, green: 0.13, blue: 0.28),
                Color(red: 0.12, green: 0.25, blue: 0.48),
                Color(red: 0.19, green: 0.16, blue: 0.38)
            ]
            panelBaseTint = Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.94)
        case .auroraIndigo:
            gradientColors = [
                Color(red: 0.11, green: 0.11, blue: 0.26),
                Color(red: 0.18, green: 0.22, blue: 0.50),
                Color(red: 0.09, green: 0.34, blue: 0.46)
            ]
            panelBaseTint = Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.94)
        case .softSky:
            gradientColors = [
                Color(red: 0.78, green: 0.87, blue: 0.98),
                Color(red: 0.85, green: 0.84, blue: 0.98),
                Color(red: 0.77, green: 0.91, blue: 0.95)
            ]
            panelBaseTint = Color(red: 0.96, green: 0.97, blue: 0.98).opacity(0.95)
        }

        let framed = ZStack {
            LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(panelBaseTint)
                view
            }
            .frame(width: contentSize.width, height: contentSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(appearance == .darkAqua ? 0.50 : 0.22), radius: 28, x: 0, y: 14)
        }
        .frame(width: totalSize.width, height: totalSize.height)

        try renderSwiftUIView(framed, size: totalSize, appearance: appearance, to: fileURL)
    }

    private static func captureSettingsWindow<V: View>(
        view: V,
        windowSize: NSSize,
        padding: CGFloat,
        appearance: NSAppearance.Name,
        to fileURL: URL
    ) throws {
        let titleBarH: CGFloat = 34
        let chromeSize = NSSize(width: windowSize.width, height: windowSize.height + titleBarH)
        let totalSize = NSSize(width: chromeSize.width + padding * 2, height: chromeSize.height + padding * 2)

        let framed = ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.80, green: 0.88, blue: 0.98),
                    Color(red: 0.87, green: 0.85, blue: 0.97)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 0) {
                // Native macOS window titlebar chrome
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    HStack(spacing: 8) {
                        Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 12, height: 12)
                        Spacer()
                    }
                    .padding(.leading, 14)

                    Text("ClipVault 偏好设置")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                }
                .frame(height: titleBarH)

                Divider()

                view
                    .background(Color(nsColor: .windowBackgroundColor))
            }
            .frame(width: chromeSize.width, height: chromeSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.24), radius: 26, x: 0, y: 12)
        }
        .frame(width: totalSize.width, height: totalSize.height)

        try renderSwiftUIView(framed, size: totalSize, appearance: appearance, to: fileURL)
    }

    private static func renderSwiftUIView<V: View>(
        _ rootView: V,
        size: NSSize,
        appearance: NSAppearance.Name,
        to fileURL: URL
    ) throws {
        let nsAppearance = NSAppearance(named: appearance)
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = nsAppearance

        // Host inside an offscreen window so SwiftUI layout & focus systems initialize cleanly
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = nsAppearance
        window.isOpaque = true
        window.backgroundColor = .clear
        window.contentView = hosting
        window.layoutIfNeeded()

        // Pump run loop briefly so SwiftUI finishes initial layout & image loading
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        hosting.layoutSubtreeIfNeeded()

        let scale = 2 // Retina @2x
        let pxW = Int(size.width) * scale
        let pxH = Int(size.height) * scale

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "ScreenshotRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Bitmap creation failed"])
        }
        rep.size = size // Marks bitmap as 2x Retina

        nsAppearance?.performAsCurrentDrawingAppearance {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ScreenshotRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
        }
        try png.write(to: fileURL, options: .atomic)
        window.orderOut(nil)
    }

    private static func makeDemoCardPNG(width: Int, height: Int) -> Data {
        let w = CGFloat(width)
        let h = CGFloat(height)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let ctx = nsCtx.cgContext
        let cs = CGColorSpaceCreateDeviceRGB()

        // Clean gradient architecture visual
        let colors = [
            CGColor(red: 0.08, green: 0.14, blue: 0.30, alpha: 1.0),
            CGColor(red: 0.14, green: 0.32, blue: 0.68, alpha: 1.0),
            CGColor(red: 0.24, green: 0.56, blue: 0.92, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 0.55, 1]) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [])
        }

        // Three frosted architectural cards
        let boxes: [(x: CGFloat, title: String, sub: String)] = [
            (90, "ClipboardMonitor", "0.35s Polling · Privacy Filter"),
            (445, "SQLite3 WAL", "Dedup · CJK Search · Pin"),
            (800, "BlobStore", "SHA-256 · Zero $TMPDIR")
        ]
        for b in boxes {
            let rect = CGRect(x: b.x, y: 230, width: 310, height: 220)
            let path = CGPath(roundedRect: rect, cornerWidth: 24, cornerHeight: 24, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
            ctx.setLineWidth(2)
            ctx.strokePath()

            let titleAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 28, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let subAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 18, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.82)
            ]
            NSString(string: b.title).draw(at: NSPoint(x: b.x + 28, y: 345), withAttributes: titleAttr)
            NSString(string: b.sub).draw(at: NSPoint(x: b.x + 28, y: 295), withAttributes: subAttr)
        }

        let headerAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 48, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let taglineAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 24, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.85)
        ]
        NSString(string: "ClipVault Native Architecture").draw(at: NSPoint(x: 90, y: 610), withAttributes: headerAttr)
        NSString(string: "Pure Swift · AppKit · SwiftUI · SQLite3 · 100% Offline").draw(at: NSPoint(x: 90, y: 555), withAttributes: taglineAttr)

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }
}
