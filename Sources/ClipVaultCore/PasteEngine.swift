import Foundation
import AppKit
import Carbon
import ApplicationServices

public enum PasteMode: Sendable {
    case directPaste
    case directPastePlainText
    case copyOnly
    case copyPlainTextOnly
}

public enum PasteOutcome: Equatable, Sendable {
    case pastedDirectly
    case copiedOnlyNeedsAccessibility
    case copiedOnly
    case failed(String)
}

public final class PasteEngine: @unchecked Sendable {
    private let pasteboard: NSPasteboard
    private let blobStore: BlobStore
    private let database: ClipDatabase
    private let settingsStore: SettingsStore
    private weak var monitor: ClipboardMonitor?
    private weak var hotKeyManager: HotKeyManager?

    public init(
        pasteboard: NSPasteboard = .general,
        blobStore: BlobStore,
        database: ClipDatabase,
        settingsStore: SettingsStore,
        monitor: ClipboardMonitor? = nil,
        hotKeyManager: HotKeyManager? = nil
    ) {
        self.pasteboard = pasteboard
        self.blobStore = blobStore
        self.database = database
        self.settingsStore = settingsStore
        self.monitor = monitor
        self.hotKeyManager = hotKeyManager
    }

    public func attach(monitor: ClipboardMonitor?, hotKeyManager: HotKeyManager?) {
        self.monitor = monitor
        self.hotKeyManager = hotKeyManager
    }

    public static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    public static func requestAccessibilityPermission(openSettings: Bool = true) {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        if openSettings,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func writeToPasteboard(_ item: ClipItem, plainTextOnly: Bool) -> Bool {
        let pb = pasteboard
        pb.clearContents()

        var wrote = false

        switch item.kind {
        case .file:
            if plainTextOnly {
                if let text = item.plainText {
                    wrote = pb.setString(text, forType: .string)
                }
            } else {
                let urls = item.filePaths.map { NSURL(fileURLWithPath: $0) }
                if !urls.isEmpty {
                    wrote = pb.writeObjects(urls)
                    if let text = item.plainText {
                        pb.setString(text, forType: .string)
                    }
                } else if let text = item.plainText {
                    wrote = pb.setString(text, forType: .string)
                }
            }

        case .image:
            if let blobHash = item.richBlobHash, let data = blobStore.load(hash: blobHash) {
                let uti = item.richUTI ?? "public.png"
                if let image = NSImage(data: data) {
                    wrote = pb.writeObjects([image])
                    pb.setData(data, forType: NSPasteboard.PasteboardType(uti))
                } else {
                    wrote = pb.setData(data, forType: NSPasteboard.PasteboardType(uti))
                }
            }

        case .text, .code, .link, .color:
            if let text = item.plainText {
                if !plainTextOnly,
                   let blobHash = item.richBlobHash,
                   let richUTI = item.richUTI,
                   let richData = blobStore.load(hash: blobHash) {
                    let pbItem = NSPasteboardItem()
                    pbItem.setString(text, forType: .string)
                    pbItem.setData(richData, forType: NSPasteboard.PasteboardType(richUTI))
                    wrote = pb.writeObjects([pbItem])
                } else {
                    wrote = pb.setString(text, forType: .string)
                }
            }
        }

        if wrote {
            monitor?.suppressNextSelfWrite(changeCount: pb.changeCount, contentHash: item.contentHash)
        }
        return wrote
    }

    public func perform(
        item: ClipItem,
        mode: PasteMode,
        targetApp: NSRunningApplication?,
        onComplete: @escaping (PasteOutcome) -> Void
    ) {
        let settings = settingsStore.settings
        let plainOnly: Bool
        switch mode {
        case .directPastePlainText, .copyPlainTextOnly:
            plainOnly = true
        case .directPaste, .copyOnly:
            plainOnly = settings.plainTextByDefault && (item.kind == .text || item.kind == .code)
        }

        guard writeToPasteboard(item, plainTextOnly: plainOnly) else {
            onComplete(.failed("写入系统剪贴板失败"))
            return
        }

        database.recordUse(id: item.id)

        if mode == .copyOnly || mode == .copyPlainTextOnly || !settings.directPasteEnabled {
            restoreTargetAppFocus(targetApp)
            onComplete(.copiedOnly)
            return
        }

        guard Self.isAccessibilityTrusted() else {
            restoreTargetAppFocus(targetApp)
            onComplete(.copiedOnlyNeedsAccessibility)
            return
        }

        // Suppress ClipVault's own hotkey briefly so held Shift+Cmd doesn't re-open panel
        hotKeyManager?.suppressTemporarily(seconds: 0.35)

        // Restore previous application focus and wait until it actually becomes active before Cmd+V
        restoreTargetAppFocus(targetApp)
        waitUntilActive(targetApp, deadline: Date().addingTimeInterval(0.28)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                Self.postCommandV { posted in
                    onComplete(posted ? .pastedDirectly : .copiedOnlyNeedsAccessibility)
                }
            }
        }
    }

    private func restoreTargetAppFocus(_ targetApp: NSRunningApplication?) {
        if let app = targetApp,
           !app.isTerminated,
           app.bundleIdentifier != Bundle.main.bundleIdentifier {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
    }

    private func waitUntilActive(
        _ targetApp: NSRunningApplication?,
        deadline: Date,
        completion: @escaping () -> Void
    ) {
        guard let app = targetApp,
              !app.isTerminated,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            completion()
            return
        }
        if app.isActive || Date() >= deadline {
            completion()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { [weak self] in
            self?.waitUntilActive(app, deadline: deadline, completion: completion)
        }
    }

    private static func postCommandV(completion: @escaping (Bool) -> Void) {
        guard let source = CGEventSource(stateID: .combinedSessionState)
                ?? CGEventSource(stateID: .hidSystemState) else {
            completion(false)
            return
        }
        let vKey = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        else {
            completion(false)
            return
        }

        // Explicitly set only Command flag (strips any lingering Shift key from Shift+Enter)
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cgSessionEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) {
            keyUp.post(tap: .cgSessionEventTap)
            completion(true)
        }
    }
}
