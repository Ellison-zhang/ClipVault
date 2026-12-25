import Foundation
import AppKit
import SwiftUI
import Carbon
import ClipVaultCore

private let reopenDistributedNotification = Notification.Name("com.ellison.clipvault.openPanel")

@main
enum ClipVaultEntry {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        // Single-instance guard: if already running, ask the existing instance to open its panel
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(
                    reopenDistributedNotification,
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
                return
            }
        }

        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var blobStore: BlobStore!
    private var database: ClipDatabase!
    private var settingsStore: SettingsStore!
    private var hotKeyManager: HotKeyManager!
    private var monitor: ClipboardMonitor!
    private var pasteEngine: PasteEngine!
    private var viewModel: ClipVaultViewModel!

    private var panel: FloatingPanel!
    private var hudController = HUDToastController()
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var statusMenu: NSMenu!
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            blobStore = try BlobStore(directoryURL: BlobStore.defaultDirectoryURL())
            database = try ClipDatabase(databaseURL: ClipDatabase.defaultDatabaseURL(), blobStore: blobStore)
        } catch {
            showFatalAlert(message: "无法初始化 ClipVault 数据库：\(error.localizedDescription)")
            NSApp.terminate(nil)
            return
        }

        settingsStore = SettingsStore()
        hotKeyManager = HotKeyManager()
        monitor = ClipboardMonitor(database: database, blobStore: blobStore, settingsStore: settingsStore)
        pasteEngine = PasteEngine(
            blobStore: blobStore,
            database: database,
            settingsStore: settingsStore,
            monitor: monitor,
            hotKeyManager: hotKeyManager
        )

        viewModel = ClipVaultViewModel(
            database: database,
            blobStore: blobStore,
            settingsStore: settingsStore,
            pasteEngine: pasteEngine,
            hotKeyManager: hotKeyManager,
            monitor: monitor
        )

        viewModel.onRequestDismiss = { [weak self] in
            self?.hidePanel(restorePreviousApp: false)
        }
        viewModel.onRequestDismissAndRestoreFocus = { [weak self] in
            self?.hidePanel(restorePreviousApp: true)
        }
        viewModel.onShowHUD = { [weak self] msg, symbol in
            self?.hudController.show(message: msg, symbol: symbol)
        }
        viewModel.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }

        monitor.onItemCaptured = { [weak self] item in
            Task { @MainActor in
                self?.viewModel.handleNewCapturedItem(item)
            }
        }

        setupFloatingPanel()
        setupStatusBarItem()
        setupGlobalHotKey()
        setupLocalKeyboardMonitor()
        setupReopenObserver()

        monitor.start(pollInterval: 0.35)

        // One-time automatic lossless migration from legacy Paste.db on first launch
        if viewModel.stats.totalCount == 0 && viewModel.hasLegacyPasteDB && !viewModel.settings.hasCompletedPasteImport {
            viewModel.importFromLegacyPaste(silentIfEmpty: false)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        hotKeyManager?.unregister()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: - Setup

    private func setupFloatingPanel() {
        let p = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 880, height: 560))
        p.contentView = NSHostingView(rootView: SpotlightPanelView(viewModel: viewModel))
        p.onResignKey = { [weak self] in
            self?.hidePanel(restorePreviousApp: false)
        }
        p.onCancel = { [weak self] in
            self?.hidePanel(restorePreviousApp: true)
        }
        self.panel = p
    }

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()

        statusMenu = NSMenu()
        statusMenu.delegate = self
        statusItem.menu = statusMenu
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbol = viewModel.settings.pauseMonitoring ? "doc.on.clipboard" : "doc.on.clipboard.fill"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "ClipVault") {
            img.isTemplate = true
            button.image = img
        } else {
            button.title = "CV"
        }
        button.appearsDisabled = viewModel.settings.pauseMonitoring
    }

    private func setupGlobalHotKey() {
        hotKeyManager.onHotKeyPressed = { [weak self] in
            Task { @MainActor in
                self?.togglePanel()
            }
        }

        let shortcut = settingsStore.settings.shortcut
        if !hotKeyManager.register(shortcut) {
            viewModel.shortcutRegistrationError = "快捷键 \(shortcut.displayString) 可能已被其他应用占用，请在设置中更改"
        }
    }

    private func setupReopenObserver() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleReopenNotification),
            name: reopenDistributedNotification,
            object: nil
        )
    }

    @objc private func handleReopenNotification() {
        Task { @MainActor in
            showPanel()
        }
    }

    private func setupLocalKeyboardMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handlePanelKeyDown(event)
        }
    }

    // MARK: - Panel Control

    private func togglePanel() {
        if panel.isVisible {
            hidePanel(restorePreviousApp: true)
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        let front = NSWorkspace.shared.frontmostApplication
        let previous = (front?.bundleIdentifier == Bundle.main.bundleIdentifier) ? viewModel.previousTargetApp : front
        viewModel.onPanelWillOpen(previousApp: previous)
        panel.showCenteredOnActiveScreen(width: 880, height: 560)
    }

    private func hidePanel(restorePreviousApp: Bool) {
        if panel.isVisible {
            panel.orderOut(nil)
        }
        if restorePreviousApp,
           let target = viewModel.previousTargetApp,
           !target.isTerminated,
           target.bundleIdentifier != Bundle.main.bundleIdentifier {
            NSApp.yieldActivation(to: target)
            target.activate()
        }
    }

    // MARK: - Keyboard Navigation (with IME safety)

    private func handlePanelKeyDown(_ event: NSEvent) -> NSEvent? {
        guard panel.isVisible && (panel.isKeyWindow || event.window === panel) else {
            return event
        }

        // Respect active IME composition (WeType / SogouInput / Apple Pinyin) only when marked text is non-empty
        if let inputClient = panel.firstResponder as? NSTextInputClient,
           inputClient.hasMarkedText(),
           inputClient.markedRange().length > 0 {
            return event
        }

        let keyCode = Int(event.keyCode)
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])

        switch keyCode {
        case kVK_Escape:
            hidePanel(restorePreviousApp: true)
            return nil

        case kVK_DownArrow where mods.isEmpty:
            viewModel.selectNext()
            return nil

        case kVK_UpArrow where mods.isEmpty:
            viewModel.selectPrevious()
            return nil

        case kVK_ANSI_N where mods == .control:
            viewModel.selectNext()
            return nil

        case kVK_ANSI_P where mods == .control:
            viewModel.selectPrevious()
            return nil

        case kVK_Return, kVK_ANSI_KeypadEnter:
            if mods.isEmpty || mods == .shift {
                viewModel.pasteSelected(plainTextOnly: mods.contains(.shift))
                return nil
            }
            if mods == .command {
                viewModel.copySelected(plainTextOnly: false)
                return nil
            }
            return event

        case kVK_Tab:
            if mods.isEmpty || mods == .shift {
                viewModel.cycleFilter(reverse: mods.contains(.shift))
                return nil
            }
            return event

        default:
            break
        }

        // Command shortcuts
        if mods.contains(.command) && !mods.contains(.control) && !mods.contains(.option) {
            let numberKeyCodes: [Int] = [
                kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3,
                kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6,
                kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
            ]
            if let numIdx = numberKeyCodes.firstIndex(of: keyCode) {
                viewModel.pasteAt(zeroBasedIndex: numIdx, plainTextOnly: mods.contains(.shift))
                return nil
            }

            if !mods.contains(.shift) {
                switch keyCode {
                case kVK_ANSI_P:
                    viewModel.togglePinSelected()
                    return nil

                case kVK_Delete, kVK_ForwardDelete:
                    viewModel.deleteSelected()
                    return nil

                case kVK_ANSI_C:
                    // Allow normal Cmd+C if user explicitly highlighted text in search bar or preview
                    if let tv = panel.firstResponder as? NSTextView, tv.selectedRange().length > 0 {
                        return event
                    }
                    viewModel.copySelected(plainTextOnly: false)
                    return nil

                case kVK_ANSI_Comma:
                    openSettingsWindow()
                    return nil

                case kVK_ANSI_F:
                    viewModel.focusSearchTrigger += 1
                    return nil

                default:
                    break
                }
            }
        }

        return event
    }

    // MARK: - Settings Window

    private func openSettingsWindow() {
        hidePanel(restorePreviousApp: false)
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(viewModel: viewModel))
            let win = NSWindow(contentViewController: hosting)
            win.title = "ClipVault 偏好设置"
            win.styleMask = [.titled, .closable, .miniaturizable]
            win.setContentSize(NSSize(width: 560, height: 470))
            win.isReleasedWhenClosed = false
            win.center()
            settingsWindow = win
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Status Menu (NSMenuDelegate)

    func menuWillOpen(_ menu: NSMenu) {
        updateStatusIcon()
        menu.removeAllItems()

        let openItem = NSMenuItem(
            title: "打开 ClipVault (\(viewModel.settings.shortcut.displayString))",
            action: #selector(menuOpenPanel),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let recent = database.fetchItems(filter: .all, query: "", limit: 6)
        if recent.isEmpty {
            let emptyItem = NSMenuItem(title: "暂无剪贴板记录", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            let header = NSMenuItem(title: "最近记录（点击直接复制）", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for item in recent {
                let truncated = item.title.count > 42 ? String(item.title.prefix(42)) + "…" : item.title
                let prefix = item.isPinned ? "★ " : ""
                let menuItem = NSMenuItem(title: "\(prefix)\(truncated)", action: #selector(menuCopyRecentItem(_:)), keyEquivalent: "")
                menuItem.target = self
                menuItem.representedObject = item
                menu.addItem(menuItem)
            }
        }

        menu.addItem(.separator())

        let pauseTitle = viewModel.settings.pauseMonitoring ? "恢复剪贴板记录" : "暂停剪贴板记录"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(menuTogglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        if PasteImporter.hasLegacyPasteDatabase() {
            let importItem = NSMenuItem(title: "从旧版 Paste 导入历史…", action: #selector(menuImportPaste), keyEquivalent: "")
            importItem.target = self
            menu.addItem(importItem)
        }

        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 ClipVault", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuOpenPanel() {
        DispatchQueue.main.async { [weak self] in
            self?.showPanel()
        }
    }

    @objc private func menuCopyRecentItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ClipItem else { return }
        viewModel.copyOnly(item: item, plainTextOnly: false)
    }

    @objc private func menuTogglePause() {
        viewModel.updateSettings { $0.pauseMonitoring.toggle() }
        updateStatusIcon()
        hudController.show(
            message: viewModel.settings.pauseMonitoring ? "已暂停记录剪贴板" : "已恢复记录剪贴板",
            symbol: viewModel.settings.pauseMonitoring ? "pause.circle.fill" : "play.circle.fill"
        )
    }

    @objc private func menuImportPaste() {
        viewModel.importFromLegacyPaste(silentIfEmpty: false)
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func showFatalAlert(message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "ClipVault 启动失败"
        alert.informativeText = message
        alert.runModal()
    }
}
