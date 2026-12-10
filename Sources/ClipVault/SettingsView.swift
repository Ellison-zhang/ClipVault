import SwiftUI
import AppKit
import Carbon
import Combine
import ClipVaultCore

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case shortcut
    case privacy
    case data

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .shortcut: return "快捷键"
        case .privacy: return "隐私与过滤"
        case .data: return "数据与迁移"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .shortcut: return "command"
        case .privacy: return "hand.raised"
        case .data: return "externaldrive"
        }
    }
}

private final class SettingsLocalState: ObservableObject {
    @Published var selectedTab: SettingsTab = .general
    @Published var isRecordingShortcut = false
    @Published var manualBundleID = ""
    @Published var showClearConfirm = false
}

public struct SettingsView: View {
    public let viewModel: ClipVaultViewModel
    @ObservedObject private var localState: SettingsLocalState

    public init(viewModel: ClipVaultViewModel) {
        self.viewModel = viewModel
        self.localState = SettingsLocalState()
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    let isSelected = localState.selectedTab == tab
                    Button {
                        localState.selectedTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 12, weight: .medium))
                            Text(tab.title)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.82))
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.05))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 14)
            .padding(.bottom, 12)

            Divider().opacity(0.45)

            Group {
                switch localState.selectedTab {
                case .general:
                    GeneralSettingsTab(viewModel: viewModel)
                case .shortcut:
                    ShortcutSettingsTab(viewModel: viewModel, localState: localState)
                case .privacy:
                    PrivacySettingsTab(viewModel: viewModel, localState: localState)
                case .data:
                    DataSettingsTab(viewModel: viewModel, localState: localState)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 560, height: 470)
    }
}

// MARK: - Tab 1: General

private struct GeneralSettingsTab: View {
    @ObservedObject var viewModel: ClipVaultViewModel
    private let axTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("启动与行为") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("登录时自动启动 ClipVault (LaunchAgent)", isOn: Binding(
                        get: { viewModel.settings.launchAtLogin },
                        set: { val in viewModel.updateSettings { $0.launchAtLogin = val } }
                    ))

                    Toggle("暂停剪贴板记录", isOn: Binding(
                        get: { viewModel.settings.pauseMonitoring },
                        set: { val in viewModel.updateSettings { $0.pauseMonitoring = val } }
                    ))

                    Divider()

                    Toggle("按 Enter / 双击时直接粘贴到原应用", isOn: Binding(
                        get: { viewModel.settings.directPasteEnabled },
                        set: { val in viewModel.updateSettings { $0.directPasteEnabled = val } }
                    ))

                    Toggle("文本条目默认以纯文本粘贴（去除字体样式）", isOn: Binding(
                        get: { viewModel.settings.plainTextByDefault },
                        set: { val in viewModel.updateSettings { $0.plainTextByDefault = val } }
                    ))
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("辅助功能权限（自动粘贴必需）") {
                HStack(spacing: 12) {
                    Image(systemName: viewModel.isAccessibilityTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(viewModel.isAccessibilityTrusted ? .green : .orange)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(viewModel.isAccessibilityTrusted ? "已获得辅助功能授权" : "尚未获得辅助功能授权")
                            .font(.system(size: 13, weight: .semibold))
                        Text(viewModel.isAccessibilityTrusted
                             ? "选择历史记录后，ClipVault 会自动切回原应用并执行 ⌘V 直接粘贴。"
                             : "未授权时仍可正常记录、搜索和复制，但按 Enter 后需手动按 ⌘V。请在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 ClipVault。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    VStack(spacing: 6) {
                        Button("打开系统设置") {
                            viewModel.requestAccessibility()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("重新检测") {
                            viewModel.refreshAccessibilityStatus()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(8)
            }

            Spacer()
        }
        .onAppear {
            viewModel.refreshAccessibilityStatus()
        }
        .onReceive(axTimer) { _ in
            viewModel.refreshAccessibilityStatus()
        }
    }
}

// MARK: - Tab 2: Shortcuts

private struct ShortcutSettingsTab: View {
    @ObservedObject var viewModel: ClipVaultViewModel
    @ObservedObject var localState: SettingsLocalState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("全局唤起快捷键") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("当前快捷键：")
                            .font(.system(size: 13))
                        Text(viewModel.settings.shortcut.displayString)
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                        Spacer()

                        ShortcutRecorderButton(isRecording: $localState.isRecordingShortcut) { newConfig in
                            viewModel.updateSettings { $0.shortcut = newConfig }
                        }
                    }

                    HStack(spacing: 8) {
                        Text("常用预设：")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        ForEach(ShortcutConfig.presets, id: \.config.displayString) { preset in
                            let isCurrent = viewModel.settings.shortcut == preset.config
                            Button(preset.config.displayString) {
                                localState.isRecordingShortcut = false
                                viewModel.updateSettings { $0.shortcut = preset.config }
                            }
                            .buttonStyle(.bordered)
                            .tint(isCurrent ? .accentColor : nil)
                            .controlSize(.small)
                        }
                    }

                    if let error = viewModel.shortcutRegistrationError {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("面板内键盘操作") {
                VStack(spacing: 6) {
                    shortcutDocRow("↑ / ↓", "上下切换历史条目")
                    shortcutDocRow("Enter / 双击", "直接粘贴到原应用")
                    shortcutDocRow("⇧ + Enter", "以纯文本直接粘贴")
                    shortcutDocRow("⌘1 ~ ⌘9", "快速粘贴前 9 条记录（加 ⇧ 为纯文本）")
                    shortcutDocRow("⌘C", "仅复制到剪贴板（有选中文本时复制选中片段）")
                    shortcutDocRow("⌘P", "置顶收藏 / 取消收藏")
                    shortcutDocRow("⌘⌫", "删除当前条目")
                    shortcutDocRow("Tab / ⇧Tab", "切换分类筛选（全部/收藏/文本/图片/文件/链接/颜色）")
                    shortcutDocRow("Esc", "关闭浮动面板")
                }
                .padding(8)
            }

            Spacer()
        }
    }

    private func shortcutDocRow(_ keys: String, _ desc: String) -> some View {
        HStack {
            Text(keys)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .frame(width: 115, alignment: .leading)
            Text(desc)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}

private struct ShortcutRecorderButton: View {
    @Binding var isRecording: Bool
    let onCaptured: (ShortcutConfig) -> Void

    var body: some View {
        ZStack {
            if isRecording {
                KeyCaptureRepresentable(
                    onCaptured: { cfg in
                        isRecording = false
                        onCaptured(cfg)
                    },
                    onCancel: {
                        isRecording = false
                    }
                )
                .frame(width: 140, height: 26)
            }

            Button(isRecording ? "请按下组合键… (Esc取消)" : "自定义录制") {
                isRecording.toggle()
            }
            .buttonStyle(.borderedProminent)
            .tint(isRecording ? .orange : .accentColor)
            .controlSize(.small)
        }
    }
}

private struct KeyCaptureRepresentable: NSViewRepresentable {
    let onCaptured: (ShortcutConfig) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let view = KeyCaptureNSView()
        view.onCaptured = onCaptured
        view.onCancel = onCancel
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.onCaptured = onCaptured
        nsView.onCancel = onCancel
        DispatchQueue.main.async {
            nsView.window?.makeFirstResponder(nsView)
        }
    }
}

private final class KeyCaptureNSView: NSView {
    var onCaptured: ((ShortcutConfig) -> Void)?
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        let keyCode = UInt32(event.keyCode)
        if keyCode == UInt32(kVK_Escape) {
            onCancel?()
            return
        }

        // Ignore pure modifier keys
        let modifierOnlyCodes: Set<UInt32> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        if modifierOnlyCodes.contains(keyCode) { return }

        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Require at least one of Command / Option / Control
        guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
            NSSound.beep()
            return
        }

        var carbonMods: UInt32 = 0
        if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
        if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
        if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
        if flags.contains(.control) { carbonMods |= UInt32(controlKey) }

        onCaptured?(ShortcutConfig(keyCode: keyCode, carbonModifiers: carbonMods))
    }
}

// MARK: - Tab 3: Privacy & Filtering

private struct PrivacySettingsTab: View {
    @ObservedObject var viewModel: ClipVaultViewModel
    @ObservedObject var localState: SettingsLocalState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.green)
                Text("已内置自动忽略密码管理器私密剪贴板（ConcealedType）及临时/自动生成剪贴板（PopClip 等 TransientType）。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            GroupBox("忽略的应用（Bundle ID 黑名单）") {
                VStack(spacing: 8) {
                    List {
                        ForEach(viewModel.settings.ignoredBundleIDs, id: \.self) { bid in
                            HStack {
                                if let icon = AppIconProvider.shared.icon(forBundleID: bid) {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: "app")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                Text(bid)
                                    .font(.system(size: 12, design: .monospaced))
                                Spacer()
                                Button {
                                    viewModel.updateSettings { settings in
                                        settings.ignoredBundleIDs.removeAll { $0 == bid }
                                    }
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    HStack(spacing: 8) {
                        TextField("输入 Bundle ID，例如 com.example.app", text: $localState.manualBundleID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))

                        Button("添加") {
                            let trimmed = localState.manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            viewModel.updateSettings { settings in
                                if !settings.ignoredBundleIDs.contains(trimmed) {
                                    settings.ignoredBundleIDs.append(trimmed)
                                }
                            }
                            localState.manualBundleID = ""
                        }
                        .disabled(localState.manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Menu("从运行中应用添加") {
                            let running = runningAppCandidates()
                            if running.isEmpty {
                                Text("无更多可添加应用")
                            } else {
                                ForEach(running, id: \.bundleID) { app in
                                    Button("\(app.name) (\(app.bundleID))") {
                                        viewModel.updateSettings { settings in
                                            if !settings.ignoredBundleIDs.contains(app.bundleID) {
                                                settings.ignoredBundleIDs.append(app.bundleID)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .frame(width: 140)
                    }

                    HStack {
                        Spacer()
                        Button("恢复默认列表") {
                            viewModel.updateSettings { $0.ignoredBundleIDs = AppSettings.defaultIgnoredBundleIDs }
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11.5))
                    }
                }
                .padding(6)
            }
        }
    }

    private func runningAppCandidates() -> [(name: String, bundleID: String)] {
        let existing = Set(viewModel.settings.ignoredBundleIDs)
        let own = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let bid = app.bundleIdentifier, bid != own, !existing.contains(bid) else { return nil }
                return (app.localizedName ?? bid, bid)
            }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }
}

// MARK: - Tab 4: Data & Migration

private struct DataSettingsTab: View {
    @ObservedObject var viewModel: ClipVaultViewModel
    @ObservedObject var localState: SettingsLocalState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("存储统计") {
                HStack(spacing: 16) {
                    statCard("历史总计", "\(viewModel.stats.totalCount) 条")
                    statCard("置顶收藏", "\(viewModel.stats.pinnedCount) 条")
                    statCard("数据库", formatBytes(viewModel.stats.databaseBytes))
                    statCard("图片/富文本", formatBytes(viewModel.stats.blobBytes))
                }
                .padding(8)
                .frame(maxWidth: .infinity)
            }

            GroupBox("容量与清理策略（收藏项永不自动清理）") {
                HStack(spacing: 24) {
                    Picker("最大保存条数", selection: Binding(
                        get: { viewModel.settings.maxHistoryCount },
                        set: { val in viewModel.updateSettings { $0.maxHistoryCount = val } }
                    )) {
                        Text("500 条").tag(500)
                        Text("1,000 条").tag(1000)
                        Text("2,000 条").tag(2000)
                        Text("5,000 条").tag(5000)
                        Text("10,000 条").tag(10000)
                    }
                    .frame(width: 220)

                    Picker("保留天数", selection: Binding(
                        get: { viewModel.settings.retentionDays },
                        set: { val in viewModel.updateSettings { $0.retentionDays = val } }
                    )) {
                        Text("30 天").tag(30)
                        Text("90 天").tag(90)
                        Text("180 天").tag(180)
                        Text("365 天").tag(365)
                        Text("永久保留").tag(0)
                    }
                    .frame(width: 200)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("从旧版 Paste.app 无损迁移") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(viewModel.hasLegacyPasteDB ? "已检测到本地 Paste.db 数据库" : "未检测到旧版 Paste.db 数据库")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("只读扫描 ~/Library/Application Support/Paste/Paste.db，保留时间戳、来源应用与收藏状态，重复执行自动去重。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            viewModel.importFromLegacyPaste(silentIfEmpty: false)
                        } label: {
                            if viewModel.isImporting {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("从 Paste 导入")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!viewModel.hasLegacyPasteDB || viewModel.isImporting)
                    }

                    if let status = viewModel.importStatusMessage {
                        Text(status)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(8)
            }

            HStack {
                Button {
                    viewModel.openDataFolder()
                } label: {
                    Label("在 Finder 中打开数据目录", systemImage: "folder")
                }

                Spacer()

                Button(role: .destructive) {
                    localState.showClearConfirm = true
                } label: {
                    Label("清空未收藏历史", systemImage: "trash")
                }
                .confirmationDialog("确定要清空所有未收藏的剪贴板记录吗？", isPresented: $localState.showClearConfirm) {
                    Button("清空未收藏历史", role: .destructive) {
                        viewModel.clearUnpinnedHistory()
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("已置顶收藏的条目将被保留，此操作不可撤销。")
                }
            }

            Spacer()
        }
    }

    private func statCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(bytes, 0), countStyle: .file)
    }
}
