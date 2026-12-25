import Foundation
import AppKit
import Combine
import ClipVaultCore

@MainActor
public final class ClipVaultViewModel: ObservableObject {
    @Published public var items: [ClipItem] = []
    @Published public var selectedID: String?
    @Published public var searchQuery: String = "" {
        didSet {
            if oldValue != searchQuery {
                reloadItems(resetSelection: true)
            }
        }
    }
    @Published public var selectedFilter: ClipFilter = .all {
        didSet {
            if oldValue != selectedFilter {
                reloadItems(resetSelection: true)
            }
        }
    }
    @Published public var isAccessibilityTrusted: Bool = false
    @Published public var settings: AppSettings
    @Published public var stats: DatabaseStats
    @Published public var isImporting: Bool = false
    @Published public var importStatusMessage: String?
    @Published public var hasLegacyPasteDB: Bool = false
    @Published public var focusSearchTrigger: Int = 0
    @Published public var shortcutRegistrationError: String?

    public let database: ClipDatabase
    public let blobStore: BlobStore
    public let settingsStore: SettingsStore
    public let pasteEngine: PasteEngine
    public let hotKeyManager: HotKeyManager
    public let monitor: ClipboardMonitor

    public var onRequestDismiss: (() -> Void)?
    public var onRequestDismissAndRestoreFocus: (() -> Void)?
    public var onShowHUD: ((String, String) -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var previousTargetApp: NSRunningApplication?

    public init(
        database: ClipDatabase,
        blobStore: BlobStore,
        settingsStore: SettingsStore,
        pasteEngine: PasteEngine,
        hotKeyManager: HotKeyManager,
        monitor: ClipboardMonitor
    ) {
        self.database = database
        self.blobStore = blobStore
        self.settingsStore = settingsStore
        self.pasteEngine = pasteEngine
        self.hotKeyManager = hotKeyManager
        self.monitor = monitor
        self.settings = settingsStore.settings
        self.stats = database.stats()
        self.isAccessibilityTrusted = PasteEngine.isAccessibilityTrusted()
        self.hasLegacyPasteDB = PasteImporter.hasLegacyPasteDatabase()

        reloadItems(resetSelection: true)
    }

    public var selectedItem: ClipItem? {
        guard let selectedID else { return items.first }
        return items.first(where: { $0.id == selectedID }) ?? items.first
    }

    public var selectedIndex: Int? {
        guard let id = selectedItem?.id else { return nil }
        return items.firstIndex(where: { $0.id == id })
    }

    public func onPanelWillOpen(previousApp: NSRunningApplication?) {
        self.previousTargetApp = previousApp
        refreshAccessibilityStatus()
        hasLegacyPasteDB = PasteImporter.hasLegacyPasteDatabase()
        reloadItems(resetSelection: true)
        focusSearchTrigger += 1
    }

    public func refreshAccessibilityStatus() {
        isAccessibilityTrusted = PasteEngine.isAccessibilityTrusted()
    }

    public func reloadItems(resetSelection: Bool = false) {
        let fetched = database.fetchItems(filter: selectedFilter, query: searchQuery, limit: 350)
        self.items = fetched
        self.stats = database.stats()

        if resetSelection || selectedID == nil || !fetched.contains(where: { $0.id == selectedID }) {
            self.selectedID = fetched.first?.id
        }
    }

    public func handleNewCapturedItem(_ item: ClipItem) {
        reloadItems(resetSelection: false)
    }

    public func selectNext() {
        guard !items.isEmpty else { return }
        guard let idx = selectedIndex else {
            selectedID = items.first?.id
            return
        }
        let nextIdx = min(idx + 1, items.count - 1)
        selectedID = items[nextIdx].id
    }

    public func selectPrevious() {
        guard !items.isEmpty else { return }
        guard let idx = selectedIndex else {
            selectedID = items.first?.id
            return
        }
        let prevIdx = max(idx - 1, 0)
        selectedID = items[prevIdx].id
    }

    public func cycleFilter(reverse: Bool = false) {
        let all = ClipFilter.allCases
        guard let currentIdx = all.firstIndex(of: selectedFilter) else { return }
        let nextIdx = reverse
            ? (currentIdx - 1 + all.count) % all.count
            : (currentIdx + 1) % all.count
        selectedFilter = all[nextIdx]
    }

    public func pasteSelected(plainTextOnly: Bool = false) {
        guard let item = selectedItem else { return }
        paste(item: item, plainTextOnly: plainTextOnly)
    }

    public func pasteAt(zeroBasedIndex: Int, plainTextOnly: Bool = false) {
        guard zeroBasedIndex >= 0 && zeroBasedIndex < items.count else { return }
        paste(item: items[zeroBasedIndex], plainTextOnly: plainTextOnly)
    }

    public func paste(item: ClipItem, plainTextOnly: Bool = false) {
        let target = previousTargetApp
        onRequestDismiss?()
        let mode: PasteMode = plainTextOnly ? .directPastePlainText : .directPaste
        pasteEngine.perform(item: item, mode: mode, targetApp: target) { [weak self] outcome in
            Task { @MainActor in
                guard let self else { return }
                self.reloadItems(resetSelection: false)
                switch outcome {
                case .pastedDirectly:
                    break
                case .copiedOnlyNeedsAccessibility:
                    self.isAccessibilityTrusted = false
                    self.onShowHUD?("已复制到剪贴板，按 ⌘V 粘贴（开启辅助功能可自动粘贴）", "doc.on.clipboard")
                case .copiedOnly:
                    self.onShowHUD?(plainTextOnly ? "已复制纯文本" : "已复制到剪贴板", "checkmark.circle.fill")
                case .failed(let msg):
                    self.onShowHUD?(msg, "exclamationmark.triangle.fill")
                }
            }
        }
    }

    public func copySelected(plainTextOnly: Bool = false) {
        guard let item = selectedItem else { return }
        copyOnly(item: item, plainTextOnly: plainTextOnly)
    }

    public func copyOnly(item: ClipItem, plainTextOnly: Bool = false) {
        let mode: PasteMode = plainTextOnly ? .copyPlainTextOnly : .copyOnly
        pasteEngine.perform(item: item, mode: mode, targetApp: nil) { [weak self] outcome in
            Task { @MainActor in
                guard let self else { return }
                self.onRequestDismissAndRestoreFocus?()
                switch outcome {
                case .copiedOnly, .pastedDirectly, .copiedOnlyNeedsAccessibility:
                    self.onShowHUD?(plainTextOnly ? "已复制纯文本到剪贴板" : "已复制到剪贴板", "checkmark.circle.fill")
                case .failed(let msg):
                    self.onShowHUD?(msg, "exclamationmark.triangle.fill")
                }
            }
        }
    }

    public func copyRawString(_ text: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        monitor.suppressNextSelfWrite(changeCount: pb.changeCount, contentHash: nil)
        onShowHUD?("已复制 \(label): \(text)", "checkmark.circle.fill")
    }

    public func togglePinSelected() {
        guard let item = selectedItem else { return }
        togglePin(item: item)
    }

    public func togglePin(item: ClipItem) {
        do {
            try database.setPinned(id: item.id, pinned: !item.isPinned)
            reloadItems(resetSelection: false)
            onShowHUD?(item.isPinned ? "已取消收藏" : "已置顶收藏", item.isPinned ? "pin.slash" : "pin.fill")
        } catch {
            onShowHUD?("更新收藏状态失败", "exclamationmark.triangle")
        }
    }

    public func deleteSelected() {
        guard let item = selectedItem else { return }
        let idx = selectedIndex ?? 0
        delete(item: item, fallbackIndex: idx)
    }

    public func delete(item: ClipItem, fallbackIndex: Int? = nil) {
        do {
            try database.delete(id: item.id)
            let fetched = database.fetchItems(filter: selectedFilter, query: searchQuery, limit: 350)
            items = fetched
            stats = database.stats()
            if let fallbackIndex, !fetched.isEmpty {
                let nextIdx = min(fallbackIndex, fetched.count - 1)
                selectedID = fetched[nextIdx].id
            } else {
                selectedID = fetched.first?.id
            }
        } catch {
            onShowHUD?("删除失败", "exclamationmark.triangle")
        }
    }

    public func clearUnpinnedHistory() {
        do {
            try database.clearUnpinned()
            reloadItems(resetSelection: true)
            onShowHUD?("已清空未收藏历史", "trash")
        } catch {
            onShowHUD?("清空失败", "exclamationmark.triangle")
        }
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        settingsStore.update(mutate)
        let updated = settingsStore.settings
        settings = updated

        LaunchAgentManager.setEnabled(updated.launchAtLogin)

        if !hotKeyManager.register(updated.shortcut) {
            shortcutRegistrationError = "快捷键 \(updated.shortcut.displayString) 可能与其他应用冲突，请换一个组合键"
        } else {
            shortcutRegistrationError = nil
        }

        database.prune(maxCount: updated.maxHistoryCount, retentionDays: updated.retentionDays)
        reloadItems(resetSelection: false)
    }

    public func requestAccessibility() {
        PasteEngine.requestAccessibilityPermission(openSettings: true)
    }

    public func importFromLegacyPaste(silentIfEmpty: Bool = false) {
        guard !isImporting else { return }
        guard PasteImporter.hasLegacyPasteDatabase() else {
            if !silentIfEmpty {
                importStatusMessage = "未找到旧版 Paste 数据库"
            }
            return
        }

        isImporting = true
        importStatusMessage = "正在从旧版 Paste.db 无损迁移历史记录…"

        let db = self.database
        let blobs = self.blobStore
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = PasteImporter.importLegacyHistory(into: db, blobStore: blobs)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isImporting = false
                self.settingsStore.update { $0.hasCompletedPasteImport = true }
                self.settings = self.settingsStore.settings
                self.reloadItems(resetSelection: true)
                self.importStatusMessage = "扫描 \(report.totalScanned) 条，新增导入 \(report.importedCount) 条（跳过重复/空项 \(report.skippedCount) 条）"
                if !silentIfEmpty {
                    self.onShowHUD?("已导入 \(report.importedCount) 条 Paste 历史", "square.and.arrow.down.fill")
                }
            }
        }
    }

    public func openDataFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([database.databaseURL])
    }
}
