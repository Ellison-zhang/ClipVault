import SwiftUI
import AppKit
import ClipVaultCore

public struct SpotlightPanelView: View {
    @ObservedObject public var viewModel: ClipVaultViewModel
    @FocusState private var isSearchFocused: Bool

    public init(viewModel: ClipVaultViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)

            VStack(spacing: 0) {
                searchBar
                Divider().opacity(0.4)
                filterBar
                Divider().opacity(0.35)

                if !viewModel.isAccessibilityTrusted && viewModel.settings.directPasteEnabled {
                    accessibilityBanner
                    Divider().opacity(0.35)
                }

                if viewModel.isImporting {
                    importingBanner
                    Divider().opacity(0.35)
                } else if viewModel.items.isEmpty && viewModel.hasLegacyPasteDB && !viewModel.settings.hasCompletedPasteImport {
                    legacyImportBanner
                    Divider().opacity(0.35)
                }

                mainSplitContent

                Divider().opacity(0.4)
                shortcutFooter
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
        )
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: viewModel.focusSearchTrigger) { _, _ in
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }

    // MARK: - Search Bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("搜索剪贴板历史、链接、代码、文件名…", text: $viewModel.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($isSearchFocused)
                .onSubmit {
                    viewModel.pasteSelected(plainTextOnly: NSEvent.modifierFlags.contains(.shift))
                }

            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空搜索")
            }

            if viewModel.settings.pauseMonitoring {
                Button {
                    viewModel.updateSettings { $0.pauseMonitoring = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pause.circle.fill")
                        Text("已暂停")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("点击恢复剪贴板记录")
            }

            Button {
                viewModel.onOpenSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(6)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("偏好设置 (⌘,)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        HStack(spacing: 6) {
            ForEach(ClipFilter.allCases) { filter in
                let isActive = viewModel.selectedFilter == filter
                Button {
                    viewModel.selectedFilter = filter
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: filter.symbolName)
                            .font(.system(size: 10.5))
                        Text(filter.displayName)
                            .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .foregroundStyle(isActive ? Color.white : Color.primary.opacity(0.78))
                    .background(
                        Capsule().fill(isActive ? Color.accentColor : Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Text(countSummaryText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var countSummaryText: String {
        if viewModel.searchQuery.isEmpty && viewModel.selectedFilter == .all {
            return "共 \(viewModel.stats.totalCount) 条"
        }
        return "\(viewModel.items.count) / \(viewModel.stats.totalCount) 条"
    }

    // MARK: - Banners

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
            Text("开启「辅助功能」权限后，按 Enter 可自动粘贴到原应用（当前将复制到剪贴板）")
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
            Spacer()
            Button("前往授权") {
                viewModel.requestAccessibility()
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.mini)

            Button {
                viewModel.refreshAccessibilityStatus()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("重新检测辅助功能权限")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.11))
    }

    private var importingBanner: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(viewModel.importStatusMessage ?? "正在导入旧版 Paste 历史记录…")
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.1))
    }

    private var legacyImportBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.and.arrow.down.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)
            Text("检测到旧版 Paste 历史数据库，可一键无损迁移所有文本、图片与收藏")
                .font(.system(size: 11.5))
            Spacer()
            Button("一键导入") {
                viewModel.importFromLegacyPaste(silentIfEmpty: false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.1))
    }

    // MARK: - Split Body

    private var mainSplitContent: some View {
        HStack(spacing: 0) {
            leftListColumn
                .frame(width: 375)

            Divider().opacity(0.4)

            rightPreviewColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var leftListColumn: some View {
        if viewModel.items.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: viewModel.searchQuery.isEmpty ? "clipboard" : "magnifyingglass")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary.opacity(0.7))
                Text(viewModel.searchQuery.isEmpty ? "暂无剪贴板记录" : "没有找到匹配项")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if !viewModel.searchQuery.isEmpty || viewModel.selectedFilter != .all {
                    Button("清除筛选条件") {
                        viewModel.searchQuery = ""
                        viewModel.selectedFilter = .all
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
                            ClipListRow(
                                item: item,
                                index: index,
                                isSelected: viewModel.selectedItem?.id == item.id,
                                blobStore: viewModel.blobStore
                            )
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                viewModel.selectedID = item.id
                                if NSApp.currentEvent?.clickCount == 2 {
                                    viewModel.paste(item: item, plainTextOnly: false)
                                }
                            }
                            .contextMenu {
                                rowContextMenu(for: item)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .onChange(of: viewModel.selectedID) { _, newID in
                    if let id = newID {
                        proxy.scrollTo(id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rowContextMenu(for item: ClipItem) -> some View {
        Button {
            viewModel.paste(item: item, plainTextOnly: false)
        } label: {
            Label("粘贴", systemImage: "doc.on.clipboard")
        }

        if item.kind == .text || item.kind == .code || item.kind == .file {
            Button {
                viewModel.paste(item: item, plainTextOnly: true)
            } label: {
                Label("粘贴纯文本", systemImage: "textformat")
            }
        }

        Button {
            viewModel.copyOnly(item: item, plainTextOnly: false)
        } label: {
            Label("仅复制到剪贴板", systemImage: "doc.on.doc")
        }

        Divider()

        Button {
            viewModel.togglePin(item: item)
        } label: {
            Label(item.isPinned ? "取消收藏" : "置顶收藏", systemImage: item.isPinned ? "pin.slash" : "pin")
        }

        if item.kind == .link, let url = item.urlValue {
            Button {
                NSWorkspace.shared.open(url)
                viewModel.onRequestDismiss?()
            } label: {
                Label("在浏览器中打开", systemImage: "safari")
            }
        }

        if item.kind == .file, let first = item.filePaths.first, FileManager.default.fileExists(atPath: first) {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) })
                viewModel.onRequestDismiss?()
            } label: {
                Label("在 Finder 中显示", systemImage: "folder")
            }
        }

        Divider()

        Button(role: .destructive) {
            viewModel.delete(item: item)
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    @ViewBuilder
    private var rightPreviewColumn: some View {
        if let selected = viewModel.selectedItem {
            PreviewPaneView(item: selected, viewModel: viewModel)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary.opacity(0.45))
                Text("复制任意文本、图片、颜色或文件后将自动记录")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Footer

    private var shortcutFooter: some View {
        HStack(spacing: 12) {
            keyHint("↵", "粘贴")
            keyHint("⇧↵", "纯文本")
            keyHint("⌘1-9", "快贴")
            keyHint("⌘P", "收藏")
            keyHint("⌘⌫", "删除")
            keyHint("Tab", "分类")
            keyHint("Esc", "关闭")

            Spacer()

            Text("ClipVault · \(viewModel.settings.shortcut.displayString)")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary.opacity(0.8))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.025))
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.75))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Row View

private struct ClipListRow: View {
    let item: ClipItem
    let index: Int
    let isSelected: Bool
    let blobStore: BlobStore

    var body: some View {
        HStack(spacing: 10) {
            leadingBadge
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                HStack(spacing: 6) {
                    Text(item.sourceAppName ?? item.kind.displayName)
                        .lineLimit(1)
                    Text("·")
                    Text(item.relativeTimeString)
                        .lineLimit(1)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(isSelected ? Color.white.opacity(0.78) : Color.secondary)
            }

            Spacer(minLength: 4)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(isSelected ? Color.white : Color.orange)
            }

            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary.opacity(0.75))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.06))
                    )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.clear)
        )
    }

    @ViewBuilder
    private var leadingBadge: some View {
        switch item.kind {
        case .image:
            if let hash = item.richBlobHash,
               let thumb = AppIconProvider.shared.thumbnail(forHash: hash, blobStore: blobStore, maxDimension: 56) {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                    )
            } else {
                fallbackIcon("photo")
            }

        case .color:
            if let c = item.parsedColor {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(red: c.red, green: c.green, blue: c.blue, opacity: c.alpha))
                    .frame(width: 24, height: 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(isSelected ? Color.white.opacity(0.6) : Color.primary.opacity(0.2), lineWidth: 1)
                    )
            } else {
                fallbackIcon("paintpalette.fill")
            }

        case .file:
            if let first = item.filePaths.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first))
                    .resizable()
                    .frame(width: 24, height: 24)
            } else {
                fallbackIcon("folder")
            }

        case .text, .code, .link:
            if let appIcon = AppIconProvider.shared.icon(forBundleID: item.sourceBundleID) {
                Image(nsImage: appIcon)
                    .resizable()
                    .frame(width: 22, height: 22)
            } else {
                fallbackIcon(item.kind.symbolName)
            }
        }
    }

    private func fallbackIcon(_ symbol: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.07))
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
        }
        .frame(width: 26, height: 26)
    }
}
