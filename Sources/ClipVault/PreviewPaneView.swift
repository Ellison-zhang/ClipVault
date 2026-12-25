import SwiftUI
import AppKit
import ClipVaultCore

public struct PreviewPaneView: View {
    public let item: ClipItem
    @ObservedObject public var viewModel: ClipVaultViewModel

    public var body: some View {
        VStack(spacing: 0) {
            // Top action bar for current preview item
            HStack(spacing: 8) {
                Label(item.kind.displayName, systemImage: item.kind.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                if item.richUTI == "public.rtf" || item.richUTI == "public.html" {
                    Text("含富文本")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }

                Spacer()

                Button {
                    viewModel.paste(item: item, plainTextOnly: false)
                } label: {
                    let canDirectPaste = viewModel.settings.directPasteEnabled && viewModel.isAccessibilityTrusted
                    Label(canDirectPaste ? "粘贴 ↵" : "复制 ↵", systemImage: canDirectPaste ? "doc.on.clipboard" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .help("直接粘贴或复制当前选中项 (Enter)")

                Button {
                    viewModel.togglePin(item: item)
                } label: {
                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 12))
                        .foregroundStyle(item.isPinned ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain)
                .help("收藏 / 取消收藏 (⌘P)")

                Button {
                    viewModel.copyOnly(item: item, plainTextOnly: false)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("仅复制到剪贴板 (⌘C)")

                Button {
                    viewModel.delete(item: item)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("删除 (⌘⌫)")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider().opacity(0.4)

            // Main content area
            Group {
                switch item.kind {
                case .image:
                    imagePreview
                case .color:
                    colorPreview
                case .link:
                    linkPreview
                case .file:
                    filePreview
                case .code:
                    codePreview
                case .text:
                    textPreview
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().opacity(0.4)

            // Metadata footer
            metadataFooter
        }
    }

    @ViewBuilder
    private var imagePreview: some View {
        VStack(spacing: 12) {
            if let hash = item.richBlobHash,
               let nsImage = AppIconProvider.shared.fullImage(forHash: hash, blobStore: viewModel.blobStore) {
                GeometryReader { geo in
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: geo.size.width - 20, maxHeight: geo.size.height - 20)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .padding(14)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("图片数据不可用")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private var colorPreview: some View {
        let parsed = item.parsedColor
        VStack(spacing: 16) {
            if let c = parsed {
                let swiftColor = Color(red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
                let luminance = 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue
                let labelColor: Color = luminance > 0.6 ? .black : .white

                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(swiftColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                        )
                        .shadow(color: swiftColor.opacity(0.35), radius: 12, y: 4)
                    Text(c.hexString)
                        .font(.system(size: 24, weight: .bold, design: .monospaced))
                        .foregroundStyle(labelColor)
                }
                .frame(height: 150)

                VStack(spacing: 8) {
                    colorValueRow(label: "HEX", value: c.hexString)
                    colorValueRow(label: "RGB", value: c.rgbString)
                    colorValueRow(label: "HSL", value: c.hslString)
                }
            } else {
                Text(item.plainText ?? "")
                    .font(.system(size: 15, design: .monospaced))
            }
            Spacer()
        }
        .padding(18)
    }

    private func colorValueRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .leading)
            Text(value)
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
            Spacer()
            Button("复制") {
                viewModel.copyRawString(value, label: label)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var linkPreview: some View {
        let urlStr = (item.plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: urlStr)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                    Image(systemName: "globe")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 3) {
                    Text(url?.host ?? "网页链接")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(url?.scheme?.uppercased() ?? "URL")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let url {
                    Button {
                        NSWorkspace.shared.open(url)
                        viewModel.onRequestDismiss?()
                    } label: {
                        Label("在浏览器打开", systemImage: "arrow.up.right.square")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            ScrollView {
                Text(urlStr)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private var filePreview: some View {
        let paths = item.filePaths
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("共 \(paths.count) 个文件/文件夹")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if let first = paths.first, FileManager.default.fileExists(atPath: first) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
                        viewModel.onRequestDismiss?()
                    } label: {
                        Label("在 Finder 中显示", systemImage: "folder")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(paths, id: \.self) { path in
                        let exists = FileManager.default.fileExists(atPath: path)
                        let fileIcon = NSWorkspace.shared.icon(forFile: path)
                        HStack(spacing: 10) {
                            Image(nsImage: fileIcon)
                                .resizable()
                                .frame(width: 28, height: 28)
                                .opacity(exists ? 1.0 : 0.45)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(URL(fileURLWithPath: path).lastPathComponent)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(1)
                                    if !exists {
                                        Text("已移动或删除")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.14), in: Capsule())
                                    }
                                }
                                Text(path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    private var codePreview: some View {
        let text = item.plainText ?? ""
        let truncated = text.count > 20_000 ? String(text.prefix(20_000)) + "\n\n…（内容较长，预览已截断，粘贴时仍保留完整内容）" : text

        ScrollView([.vertical, .horizontal]) {
            Text(truncated)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .background(Color.primary.opacity(0.035))
    }

    @ViewBuilder
    private var textPreview: some View {
        let text = item.plainText ?? ""
        let truncated = text.count > 24_000 ? String(text.prefix(24_000)) + "\n\n…（内容较长，预览已截断，粘贴时仍保留完整内容）" : text

        ScrollView {
            Text(truncated)
                .font(.system(size: 13.5))
                .lineSpacing(4)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
    }

    private var metadataFooter: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if let appIcon = AppIconProvider.shared.icon(forBundleID: item.sourceBundleID) {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                Text(item.sourceAppName ?? "未知来源")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                Text(formattedTimestamp(item.updatedAt))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                if item.kind == .image, let w = item.imageWidth, let h = item.imageHeight {
                    metaChip("\(w) × \(h) px")
                } else if item.kind == .file {
                    metaChip("\(item.filePaths.count) 个路径")
                } else {
                    let lines = (item.plainText ?? "").split(separator: "\n", omittingEmptySubsequences: false).count
                    metaChip("\(item.charCount) 字符")
                    if lines > 1 {
                        metaChip("\(lines) 行")
                    }
                }
                metaChip(item.formattedByteSize)
                if item.useCount > 0 {
                    metaChip("使用 \(item.useCount) 次")
                }
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func metaChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
    }

    private func formattedTimestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }
}
