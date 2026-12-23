import AppKit
import SwiftUI
import QuickLookThumbnailing

@MainActor
final class FileProcessingWindowManager: NSObject, NSWindowDelegate {
    static let shared = FileProcessingWindowManager()
    private var window: NSWindow?

    private override init() {
        super.init()
    }

    func show() {
        if let window {
            PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
            return
        }
        let window = PluginManagedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 440),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.identifier = NSUserInterfaceItemIdentifier("FileProcessingWindow")
        window.title = L10n.tr("文件处理")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 620, height: 380)
        window.contentView = NSHostingView(rootView: FileProcessingView(model: .shared))
        window.center()
        self.window = window
        PluginAuxiliaryWindowFocus.registerWindow(window, role: .persistent, windowID: "FileProcessingWindow")
        PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
    }

    func toggleFromShortcut() {
        if let window, window.isVisible, NSApp.isActive, window.isKeyWindow {
            window.orderOut(nil)
            PluginAuxiliaryWindowFocus.endPresentation(window: window, restoreFocus: true)
            return
        }
        show()
    }

    func close() {
        guard let current = window else { return }
        window = nil
        current.delegate = nil
        current.close()
        PluginAuxiliaryWindowFocus.endPresentation(window: current, restoreFocus: true)
        PluginAuxiliaryWindowFocus.unregisterWindow(current)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow, closedWindow === window else { return }
        window = nil
        closedWindow.delegate = nil
        PluginAuxiliaryWindowFocus.endPresentation(window: closedWindow, restoreFocus: true)
        PluginAuxiliaryWindowFocus.unregisterWindow(closedWindow)
    }

}

@MainActor
struct FileProcessingView: View {
    @ObservedObject var model: FileProcessingModel
    @State private var dropTargeted = false
    private var selectedURLs: [URL] { model.urls }
    private var selectedFiles: [URL] { selectedURLs.filter { !$0.hasDirectoryPath } }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 14) {
                fileStrip.disabled(model.isBatchProcessing)
                actionRow.disabled(model.isBatchProcessing)
                outputCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
        }
        .frame(minWidth: 620, minHeight: 380)
        .font(pluginThemeFont(size: 13))
        .background(PluginBackdrop())
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.isBatchProcessing, urls.allSatisfy(\.isFileURL) else { return false }
            model.add(urls)
            return true
        } isTargeted: { dropTargeted = $0 }
        .sheet(item: $model.sheet, onDismiss: { if model.sheet == nil { model.dismiss() } }) { kind in
            ProcessingOptionsView(model: model, kind: kind)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(SettingsPalette.accent.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .alert(L10n.tr("处理失败"), isPresented: Binding(
            get: { model.stagingError != nil },
            set: { if !$0 { model.stagingError = nil } }
        )) {
            Button(L10n.tr("好")) { model.stagingError = nil }
        } message: {
            Text(model.stagingError ?? "")
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 9) {
            SettingsBadgeIcon(symbol: "square.stack.3d.up.fill", color: SettingsPalette.accent, size: 28, targetID: "menuTool.files")
            Text(L10n.tr("文件处理"))
                .font(pluginThemeFont(size: 14, weight: .semibold))
            if !model.inputs.isEmpty {
                Text("\(selectedURLs.count)/\(model.inputs.count)")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .help(L10n.tr("已选中的文件数量"))
                Button(isAllSelected ? L10n.tr("取消全选") : L10n.tr("全选")) {
                    if isAllSelected { model.selection.removeAll() } else { selectAll() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsPalette.accent)
                .disabled(model.isBatchProcessing)
                Button(L10n.tr("清空列表")) { model.inputs = []; model.selection = [] }
                    .font(.system(size: 11.5)).buttonStyle(.plain).disabled(model.isBatchProcessing)
            }
            Spacer(minLength: 8)
            Button(L10n.tr("收起")) { FileProcessingWindowManager.shared.close() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    // MARK: - 文件条

    private var isAllSelected: Bool {
        !model.inputs.isEmpty && model.selection.count == model.inputs.count
    }

    private func selectAll() {
        model.selection = Set(model.inputs.compactMap(\.id))
    }

    /// 文件横排成条：一屏先看到“处理什么”，点卡片切换是否参与处理，按住可以直接拖到桌面。
    private var fileStrip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                if model.inputs.isEmpty {
                    emptyFileChip
                } else {
                    ForEach(model.inputs) { file in
                        fileChip(file)
                    }
                }
                Button { pickFiles() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 42)
                        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(SettingsPalette.border)
                        )
                }
                .buttonStyle(.plain)
                .help(L10n.tr("添加文件…"))
            }
            .padding(.vertical, 1)
        }
        .scrollIndicators(.hidden).hideAppKitScrollIndicators()
        .frame(height: 44)
    }

    private func fileChip(_ file: ProcessingInput) -> some View {
        let id = file.id
        let isOn = model.selection.contains(id)
        return Button {
            if isOn { model.selection.remove(id) } else { model.selection.insert(id) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isOn ? SettingsPalette.accent : Color.secondary.opacity(0.5))
                ProcessingThumbnail(url: file.url)
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(file.url.lastPathComponent)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(SettingsPalette.ink)
                    Text(file.url.hasDirectoryPath ? L10n.tr("文件夹") : ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(width: 172, alignment: .leading)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isOn ? SettingsPalette.accent.opacity(0.4) : SettingsPalette.border)
            )
            .opacity(isOn ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.tr("点一下切换是否处理，按住可以拖到桌面"))
        .onDrag { NSItemProvider(object: file.url as NSURL) }
        .contextMenu {
            let targets = isOn ? selectedURLs : [file.url]
            let packages = targets.filter(ArchiveSelection.isArchive)
            if targets.count > packages.count {
                Button(L10n.tr("压缩为…")) {
                    model.selection = Set(targets)
                    model.present(.pack)
                }
            }
            if !packages.isEmpty {
                Button(L10n.tr("解压…")) {
                    model.selection = Set(targets)
                    model.present(.extract)
                }
                Button(L10n.tr("查看压缩包")) {
                    model.selection = Set(targets)
                    model.present(.preview)
                }
            }
            Divider()
            Button(L10n.tr("从列表移除")) {
                model.selection.remove(id)
                model.inputs.removeAll { $0.id == id }
            }
        }
    }

    private var emptyFileChip: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(L10n.tr("拖入文件或文件夹，或点右侧加号添加"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(height: 42)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.tr("添加")
        guard panel.runModal() == .OK else { return }
        model.add(panel.urls)
    }

    // MARK: - 处理动作

    private typealias Batch = StagedFileBatchProcessor

    private func tile(_ icon: String, _ name: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ActionTile(icon: icon, title: name, tint: tint, enabled: !selectedURLs.isEmpty)
        }
        .buttonStyle(.plain)
        .disabled(selectedURLs.isEmpty)
    }

    private func menu(_ options: [(String, () -> Void)]) {
        let popup = NSMenu()
        for (name, action) in options { popup.addItem(ClosureMenuItem(title: name, handler: action)) }
        popup.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private var actionRow: some View {
        let files = selectedFiles
        let images = files.filter(Batch.isSupportedImageURL)
        let videos = files.filter(Batch.isSupportedVideoURL)
        let pdfs = files.filter(Batch.isSupportedPDFURL)
        let media = files.filter { Batch.isSupportedVideoURL($0) || Batch.isSupportedAudioURL($0) }
        let packages = model.archives
        let ordinary = selectedURLs.filter { !ArchiveSelection.isArchive($0) }
        let cleanable = images + pdfs + videos
        return ScrollView(.horizontal) {
            HStack(spacing: 7) {
                if !ordinary.isEmpty || selectedURLs.isEmpty {
                    tile("doc.zipper", packages.isEmpty ? L10n.tr("压缩为…") : L10n.tr("压缩全部"), .orange) {
                        model.present(.pack)
                    }
                }
                if !packages.isEmpty {
                    tile("folder.badge.plus", packages.count > 1 ? L10n.format("解压 %@ 个包", String(packages.count)) : L10n.tr("解压"), .teal) {
                        model.present(.extract)
                    }
                    tile("doc.text.magnifyingglass", L10n.tr("压缩包预览"), .blue) { model.present(.preview) }
                }
                if !cleanable.isEmpty || !media.isEmpty || files.contains(where: Batch.isSupportedGIFURL) {
                    tile("arrow.down.right.and.arrow.up.left", L10n.tr("压缩体积"), .blue) {
                        menu(StagedCompressionPreset.allCases.map { preset in
                            (L10n.tr(preset.rawValue), { model.process(.compress(preset), ordinary) })
                        })
                    }
                }
                if !media.isEmpty {
                    tile("waveform", L10n.tr("抽取音频"), .purple) { model.process(.audio,media) }
                }
                if !videos.isEmpty {
                    tile("film", L10n.tr("视频处理"), .indigo) {
                        var choices: [(String, () -> Void)] = [
                            (L10n.tr("转为 MP4"), { model.process(.video(.mp4),videos) }),
                            (L10n.tr("导出 GIF"), { model.process(.video(.gif),videos) })
                        ]
                        if videos.count == 1 {
                            choices.append((L10n.tr("裁剪视频…"), { model.present(.trim) }))
                        }
                        menu(choices)
                    }
                }
                if !images.isEmpty {
                    tile("photo", L10n.tr("图片转换"), .cyan) {
                        menu(StagedImageFormat.supportedFormats().map { format in
                            (format.rawValue, { model.process(.convert(format), images) })
                        })
                    }
                }
                if !images.isEmpty || !pdfs.isEmpty {
                    tile("doc.on.doc", L10n.tr("PDF 工具"), .indigo) {
                        let targets = files.filter { images.contains($0) || pdfs.contains($0) }
                        var choices: [(String, () -> Void)] = []
                        if targets.count > 1 || !images.isEmpty {
                            choices.append((L10n.tr("合并为 PDF"), { model.process(.merge,targets) }))
                        }
                        if !pdfs.isEmpty {
                            choices += [
                                (L10n.tr("按页拆分"), { model.process(.pdf(.split),pdfs) }),
                                (L10n.tr("逐页转 PNG"), { model.process(.pdf(.png),pdfs) }),
                                (L10n.tr("压缩 PDF"), { model.process(.compress(.balanced),pdfs) })
                            ]
                        }
                        menu(choices)
                    }
                }
                tile("pencil.line", L10n.tr("批量重命名"), .indigo) { model.present(.rename) }
                if !cleanable.isEmpty {
                    tile("eye.slash", L10n.tr("隐私清理"), .teal) {
                        var choices: [(String, () -> Void)] = []
                        if !images.isEmpty { choices.append((L10n.tr("清除图片 EXIF 和定位"), { model.process(.privacy,images) })) }
                        if !pdfs.isEmpty { choices.append((L10n.tr("清除 PDF 文档属性"), { model.process(.privacy,pdfs) })) }
                        if !videos.isEmpty { choices.append((L10n.tr("清除视频容器元数据"), { model.process(.privacy,videos) })) }
                        menu(choices)
                    }
                }
            }
            .frame(minWidth: 580)
        }
        .scrollIndicators(.hidden).hideAppKitScrollIndicators()
        .frame(height: 72)
    }

    // MARK: - 处理结果

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(L10n.tr("处理结果"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if !model.processingOutputs.isEmpty {
                    Text("\(model.processingOutputs.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                Spacer()
                if !model.processingOutputs.isEmpty && !model.isBatchProcessing {
                    if PluginHostBridge.isPluginEnabled("com.oneboard.plugin.file-staging") {
                        let files = model.processingOutputs.map(\.url)
                        let needsZIP = files.contains(where: \.hasDirectoryPath)
                        Button {
                            if needsZIP { model.process(.pack(.init()), files, send: true) }
                            else { model.transfer(files) }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "iphone.and.arrow.forward").font(.system(size: 10))
                                Text(needsZIP ? L10n.tr("打包传给手机") : L10n.tr("传给手机")).font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(SettingsPalette.accent)
                        }
                        .buttonStyle(.plain)
                        Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    Button(L10n.tr("保存全部…")) { saveAll() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsPalette.accent)
                    Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
                    Button(L10n.tr("清空")) { model.clearProcessingOutputs() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.4)

            if model.processingOutputs.isEmpty {
                dragHint
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.processingOutputs) { output in
                            if output.id != model.processingOutputs.first?.id { Divider().opacity(0.3).padding(.leading, 42) }
                            outputRow(output)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden).hideAppKitScrollIndicators()
                Divider().opacity(0.3)
                dragHint
                    .padding(.vertical, 7)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private var dragHint: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.draw")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Text(L10n.tr("处理完成后，把结果拖到桌面或 Finder 即可"))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 12)
    }

    private func outputRow(_ output: StagedProcessingOutput) -> some View {
        HStack(spacing: 9) {
            Image(systemName: iconName(for: output))
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsPalette.accent)
                .frame(width: 26, height: 26)
                .background(
                    SettingsPalette.accent.opacity(0.1),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            Text(output.title)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(output.url.hasDirectoryPath ? L10n.tr("文件夹") : ByteCountFormatter.string(fromByteCount: output.byteCount, countStyle: .file))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button(L10n.tr("保存到…")) { save(output) }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(SettingsPalette.accent)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([output.url])
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.tr("在 Finder 中显示"))

            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .help(L10n.tr("按住拖到桌面或 Finder"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: output.url as NSURL) }
        .disabled(model.isBatchProcessing)
    }

    private func iconName(for output: StagedProcessingOutput) -> String {
        if output.url.hasDirectoryPath { return "folder.fill" }
        if ArchiveSelection.isArchive(output.url) { return "archivebox" }
        if Batch.isSupportedAudioURL(output.url) { return "waveform" }
        if Batch.isSupportedVideoURL(output.url) { return "film" }
        if Batch.isSupportedImageURL(output.url) { return "photo" }
        return "doc"
    }

    private func save(_ output: StagedProcessingOutput) {
        if output.url.hasDirectoryPath { saveAll([output.url]); return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = output.title
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        model.save([output.url], to: destination.deletingLastPathComponent(), name: destination.lastPathComponent)
    }

    private func saveAll(_ files: [URL]? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L10n.tr("保存到")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        model.save(files ?? model.processingOutputs.map(\.url), to: folder)
    }

    // MARK: - 底部状态

    private var footer: some View {
        HStack(spacing: 8) {
            if model.isBatchProcessing {
                ProgressView().controlSize(.small)
                Text(model.batchStatusText ?? L10n.tr("正在处理…"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Button(L10n.tr("取消")) { model.cancel() }
            } else if let line = model.batchStatusText {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.green)
                Text(line)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(L10n.tr("所有处理都不会改动原文件"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(height: 36)
    }
}

/// 带闭包的 NSMenuItem：SwiftUI struct 里没法加 @objc 方法，用它承载菜单动作。
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: nil, keyEquivalent: "")
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func fire() { handler() }
}

/// 工具图标与整行浅色底共享强调色。
private struct ActionTile: View {
    let icon: String
    let title: String
    let tint: Color
    let enabled: Bool
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .frame(height: 24)
                .foregroundStyle(enabled ? tint : Color.secondary)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(enabled ? SettingsPalette.ink : Color.secondary)
                .lineLimit(1)
        }
        .frame(minWidth: 88, maxWidth: .infinity).frame(height: 69)
        .background(tint.opacity(hovered && enabled ? 0.14 : 0.075), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(hovered && enabled ? 0.38 : 0.13)))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.14), value: hovered)
    }
}

@MainActor
private final class ThumbnailRequest {
    let value: QLThumbnailGenerator.Request
    init(url: URL) {
        value = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 22, height: 22),
                                             scale: 2, representationTypes: .thumbnail)
    }
    func cancel() { QLThumbnailGenerator.shared.cancel(value) }
}

/// Only visible chips request a small preview. Cancel the Quick Look request when a chip disappears.
@MainActor
private struct ProcessingThumbnail: View {
    let url: URL
    @State private var image: NSImage?
    private static let queue = ResourceManager.BoundedTaskScheduler(capacity: ResourceManager.shared.cpu.maxBackgroundConcurrency)

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: url.hasDirectoryPath ? "folder.fill" : (ArchiveSelection.isArchive(url) ? "doc.zipper" : "doc.fill"))
                    .foregroundStyle(ArchiveSelection.isArchive(url) ? Color.orange : Color.blue)
            }
        }
        .task(id: url) {
            guard !url.hasDirectoryPath, !ArchiveSelection.isArchive(url) else { return }
            while !Self.queue.tryEnqueue(taskId: url.path) {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            defer { _ = Self.queue.dequeue() }
            guard !Task.isCancelled else { return }
            let request = ThumbnailRequest(url: url)
            let result = await withTaskCancellationHandler {
                try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request.value)
            } onCancel: {
                Task { @MainActor in request.cancel() }
            }
            if !Task.isCancelled { image = result?.nsImage }
        }
    }
}
