import SwiftUI
import QuickLook
import QuickLookThumbnailing
import ImageIO

enum ClipboardCategory: String, CaseIterable, Identifiable {
    case favorites = "收藏", all = "全部", text = "文本", image = "图片", link = "链接", color = "颜色", file = "文件"
    var id: String { rawValue }
    func matches(_ entry: ClipboardEntry) -> Bool {
        if self == .favorites { return entry.isPinned }
        if self == .all { return true }
        if self == .image { return entry.isImage }
        if self == .file { return entry.contentTypeEnum == .fileURL }
        guard !entry.isImage, entry.contentTypeEnum != .fileURL else { return false }
        let text = String((entry.plainText ?? "").prefix(2048)).trimmingCharacters(in: .whitespacesAndNewlines)
        let isLink = !text.contains(where: { $0.isWhitespace }) && URL(string: text).map { ["https", "http"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil } == true
        let isColor = text.range(of: "^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$", options: .regularExpression) != nil
        if self == .link { return isLink }
        if self == .color { return isColor }
        return !isLink && !isColor
    }
}

struct ClipboardBrowserView: View {
    @ObservedObject var viewModel: ClipboardListViewModel
    @State private var category = ClipboardCategory.all
    @State private var selectedID: Int64?
    private var filtered: [ClipboardEntry] { viewModel.entries.filter { category.matches($0) } }
    private var selected: ClipboardEntry? { filtered.first { $0.id == selectedID } ?? filtered.first }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(ClipboardCategory.allCases) { item in
                    Button {
                        category = item; selectedID = nil
                        viewModel.favoritesOnly = item == .favorites
                        Task { await viewModel.loadEntries() }
                    } label: {
                        Text(item.rawValue)
                    }.buttonStyle(FeatureSelectionStyle(selected: category == item))
                }
                Spacer()
                Text(L10n.format("共 %@ 条", String(describing: filtered.count))).font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 14)
            HSplitView {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filtered) { entry in
                            ClipboardRowView(entry: entry, onTap: { selectedID = entry.id },
                                onPin: { Task { await viewModel.togglePin(entry) } },
                                onDelete: { Task { await viewModel.delete(entry) } },
                                onDoubleTap: { viewModel.selectAndPaste(entry) })
                            .padding(.vertical, 8)
                            .background(selected?.id == entry.id ? FeaturePalette.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                            .contextMenu {
                                Button(L10n.tr("复制")) { viewModel.copy(entry) }
                                Button(L10n.tr("粘贴到原应用")) { viewModel.selectAndPaste(entry) }
                            }
                        }
                    }.padding(10)
                }.frame(minWidth: 270, idealWidth: 330, maxWidth: 430)
                Group {
                    if let entry = selected {
                        ClipboardDetailView(entry: entry, viewModel: viewModel).id(entry.id)
                    } else {
                        FeatureEmptyState(title: L10n.tr("暂无内容"), subtitle: L10n.tr("复制内容后会自动记录，也可以切换筛选条件"), icon: "doc.on.clipboard")
                    }
                }.frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct ClipboardDetailView: View {
    let entry: ClipboardEntry
    @ObservedObject var viewModel: ClipboardListViewModel
    @State private var templateDraft: ClipboardTemplate?
    @State private var previewImage: NSImage?
    @State private var resolvedByteCount: Int?
    private var fileURL: URL? {
        guard entry.contentTypeEnum == .fileURL, let raw = String(data: entry.data, encoding: .utf8) else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.hasPrefix("file://") ? URL(string: value) : URL(fileURLWithPath: value)
    }
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(L10n.tr("预览")).font(.headline)
                Spacer()
                Button(L10n.tr("复制")) { viewModel.copy(entry) }
                Button(L10n.tr("粘贴")) { viewModel.selectAndPaste(entry) }.buttonStyle(SettingsActionStyle(prominent: true))
                FeaturePanelIconButton(icon: entry.isPinned ? "star.fill" : "star", title: entry.isPinned ? L10n.tr("取消收藏") : L10n.tr("收藏"), selected: entry.isPinned) { Task { await viewModel.togglePin(entry) } }
                FeaturePanelIconButton(icon: "trash", title: L10n.tr("删除记录")) { Task { await viewModel.delete(entry) } }
            }
            if !entry.isImage && entry.contentTypeEnum != .fileURL {
                HStack {
                    Button(L10n.tr("存为模板")) { templateDraft = ClipboardTemplate(title: String(entry.previewText.prefix(30)), content: entry.plainText ?? String(data: entry.data, encoding: .utf8) ?? "") }
                    if PluginHostBridge.isPluginEnabled("com.oneboard.plugin.text-tools"),
                       let raw = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.text-tools", action: "allTools"),
                       let data = raw.data(using: .utf8),
                       let tools = try? JSONDecoder().decode([String].self, from: data), !tools.isEmpty {
                        Menu(L10n.tr("文本工具")) {
                            ForEach(tools, id: \.self) { tool in
                                Button(tool) {
                                    let text = entry.plainText ?? String(data: entry.data, encoding: .utf8) ?? ""
                                    if let pData = try? JSONSerialization.data(withJSONObject: ["tool": tool, "text": text]),
                                       let json = String(data: pData, encoding: .utf8) {
                                        _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.text-tools", action: "openTool", payloadJSON: json)
                                    }
                                }
                            }
                        }
                    }
                    Spacer()
                }
            }
            Group {
                if entry.isImage {
                    if let image = previewImage {
                        Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                } else if let url = fileURL {
                    ClipboardFilePreview(url: url)
                } else {
                    ScrollView {
                        Text(entry.plainText ?? String(data: entry.data, encoding: .utf8) ?? L10n.tr("无法预览此内容"))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(12)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Text(entry.sourceAppBundleId?.split(separator: ".").last.map(String.init) ?? L10n.tr("剪贴板"))
                Text(entry.createdAt, style: .relative)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(resolvedByteCount ?? entry.data.count), countStyle: .file))
            }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }.padding(16).featureCardStyle().padding(10)
        .sheet(item: $templateDraft) { ClipboardTemplateEditor(template: $0) }
        .task(id: entry.id) {
            previewImage = nil
            resolvedByteCount = nil
            let data = await ClipboardRepository().resolveData(for: entry)
            guard !Task.isCancelled else { return }
            resolvedByteCount = data.count
            guard entry.isImage, !data.isEmpty else { return }
            previewImage = await ClipboardThumbnailCache.image(for: entry)
            let cg = await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1800] as CFDictionary)
            }.value
            if !Task.isCancelled, let cg { previewImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)) }
        }
    }
}

struct ClipboardFilePreview: View {
    let url: URL
    @State private var thumbnail: NSImage?
    @State private var failed = false
    @State private var previewURL: URL?
    @State private var allowedProtectedPreview = false
    private var needsAccessGuide: Bool {
        PermissionManager.isOtherAppDataURL(url) && !allowedProtectedPreview
    }
    var body: some View {
        VStack {
            if needsAccessGuide {
                Image(systemName: "lock.doc").font(.system(size: 36)).foregroundStyle(.secondary)
                Text(L10n.tr("此文件位于其他 App 的数据目录"))
                Text(L10n.tr("可先为 OneBoard 开启完全磁盘访问，重启后重试；已授权时可继续预览。"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L10n.tr("管理完全磁盘访问权限")) { PermissionManager.shared.openFullDiskAccessSettings() }
                Button(L10n.tr("继续预览")) { allowedProtectedPreview = true }
            } else if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFit() }
            else if failed { Image(systemName: "doc").font(.system(size: 54)).foregroundStyle(.secondary) }
            else { ProgressView() }
            Text(url.lastPathComponent).lineLimit(2)
            Button(L10n.tr("快速查看")) { previewURL = url }.disabled(needsAccessGuide)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .quickLookPreview($previewURL)
        .task(id: "\(url.absoluteString)|\(needsAccessGuide)") {
            thumbnail = nil; failed = false
            guard !needsAccessGuide else { return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 1000, height: 1000), scale: 1, representationTypes: .all)
            do {
                let result = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                guard !Task.isCancelled else { return }
                thumbnail = result.nsImage
            } catch {
                if !Task.isCancelled {
                    failed = true
                    PermissionManager.shared.handleFileAccessError(error)
                }
            }
        }
    }
}
