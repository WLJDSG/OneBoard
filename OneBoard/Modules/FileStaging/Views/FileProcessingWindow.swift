import AppKit
import SwiftUI

@MainActor
final class FileProcessingWindowManager {
    static let shared = FileProcessingWindowManager()
    private var window: NSWindow?

    private init() {}

    func show() {
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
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
        window.minSize = NSSize(width: 560, height: 340)
        window.contentView = NSHostingView(rootView: FileProcessingView(model: .shared))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func close() {
        window?.close()
        window = nil
    }

    /// 窗口是否在前台：暂存区据此决定要不要兜底弹错误框。
    var isVisible: Bool { window?.isVisible == true }
}

/// 暂存文件的批量处理工作区：选文件 → 点一个动作 → 结果直接拖出或另存。
struct FileProcessingView: View {
    @ObservedObject var model: FileStagingViewModel
    @State private var selectedIDs: Set<Int64> = []
    @State private var statusLine: String?
    @State private var statusIsError = false
    @State private var dropTargeted = false

    private var selectedURLs: [URL] {
        model.stagedFiles
            .filter { $0.id.map(selectedIDs.contains) ?? false }
            .map { URL(fileURLWithPath: $0.fileURL) }
    }

    private var selectedHasImages: Bool {
        selectedURLs.contains { StagedFileBatchProcessor.isSupportedImageURL($0) }
    }

    private var selectedHasMedia: Bool {
        selectedURLs.contains {
            StagedFileBatchProcessor.isSupportedVideoURL($0) || StagedFileBatchProcessor.isSupportedAudioURL($0)
        }
    }

    private var selectedHasPDFOrImages: Bool {
        selectedURLs.contains {
            StagedFileBatchProcessor.isSupportedPDFURL($0) || StagedFileBatchProcessor.isSupportedImageURL($0)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 14) {
                fileStrip
                actionRow
                outputCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
        }
        .frame(minWidth: 560, minHeight: 340)
        .background(SettingsPalette.canvas)
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL else { return }
                    Task { @MainActor in model.addFile(url: url) }
                }
            }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(SettingsPalette.accent.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onAppear { selectAll() }
        .onChange(of: model.stagedFiles.map(\.id)) { _, ids in
            let valid = Set(ids.compactMap { $0 })
            let added = valid.subtracting(selectedIDs)
            selectedIDs = selectedIDs.intersection(valid).union(added)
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
            SettingsBadgeIcon(symbol: "wand.and.stars", color: .orange, size: 26)
            Text(L10n.tr("文件处理"))
                .font(.system(size: 14, weight: .semibold))
            if !model.stagedFiles.isEmpty {
                Text("\(selectedURLs.count)/\(model.stagedFiles.count)")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .help(L10n.tr("已选中的文件数量"))
                Button(isAllSelected ? L10n.tr("取消全选") : L10n.tr("全选")) {
                    if isAllSelected { selectedIDs.removeAll() } else { selectAll() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsPalette.accent)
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
        !model.stagedFiles.isEmpty && selectedIDs.count == model.stagedFiles.count
    }

    private func selectAll() {
        selectedIDs = Set(model.stagedFiles.compactMap(\.id))
    }

    /// 文件横排成条：一屏先看到“处理什么”，点卡片切换是否参与处理，按住可以直接拖到桌面。
    private var fileStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if model.stagedFiles.isEmpty {
                    emptyFileChip
                } else {
                    ForEach(model.stagedFiles) { file in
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
        .scrollIndicators(.hidden)
        .frame(height: 44)
    }

    private func fileChip(_ file: StagedFile) -> some View {
        let id = file.id ?? -1
        let isOn = selectedIDs.contains(id)
        return Button {
            if isOn { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isOn ? SettingsPalette.accent : Color.secondary.opacity(0.5))
                FileStagingImage(file: file, usesThumbnail: true)
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(file.fileName)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(SettingsPalette.ink)
                    Text(ByteCountFormatter.string(fromByteCount: file.fileSize, countStyle: .file))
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
        .onDrag {
            let url = URL(fileURLWithPath: file.fileURL)
            guard FileManager.default.fileExists(atPath: url.path) else { return NSItemProvider() }
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        }
    }

    private var emptyFileChip: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(L10n.tr("把文件拖到屏幕顶部暂存区，或直接拖进本窗口"))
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
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.tr("添加")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { model.addFile(url: url) }
    }

    // MARK: - 处理动作

    private var canRun: Bool {
        !model.isBatchProcessing && !selectedURLs.isEmpty
    }

    /// 五个动作并排：图标在上、标题在下，不再带一句解释，说明放到悬停提示里。
    private var actionRow: some View {
        HStack(spacing: 6) {
            // 不能用 Menu + borderlessButton：macOS 会丢掉 label 的卡片背景，只剩图标浮在画布上。
            Button { showCompressionMenu() } label: {
                ActionTile(
                    icon: "arrow.down.right.and.arrow.up.left",
                    title: L10n.tr("压缩体积"),
                    tint: .blue,
                    enabled: canRun
                )
            }
            .buttonStyle(.plain)
            .disabled(!canRun)
            .help(L10n.tr("图片、视频、PDF 一起变小"))

            actionButton(icon: "waveform", title: L10n.tr("抽取音频"), tint: .purple,
                         hint: L10n.tr("把视频里的声音存成 M4A"),
                         enabled: canRun && selectedHasMedia) { urls in
                model.extractAudioFromStagedMedia(urls: urls)
            }

            actionButton(icon: "doc.on.doc", title: L10n.tr("合并 PDF"), tint: .indigo,
                         hint: L10n.tr("多张图片或 PDF 合成一份"),
                         enabled: canRun && selectedHasPDFOrImages && selectedURLs.count >= 2) { urls in
                model.mergeStagedToPDF(urls: urls)
            }

            actionButton(icon: "archivebox", title: L10n.tr("打包 ZIP"), tint: .orange,
                         hint: L10n.tr("把选中的文件收进一个压缩包"),
                         enabled: canRun) { urls in
                model.packStagedFilesAsZip(urls: urls)
            }

            actionButton(icon: "eye.slash", title: L10n.tr("清除 EXIF"), tint: .teal,
                         hint: L10n.tr("去掉照片里的位置与拍摄信息"),
                         enabled: canRun && selectedHasImages) { urls in
                model.stripStagedImagesMetadata(urls: urls)
            }
        }
    }

    private func actionButton(
        icon: String,
        title: String,
        tint: Color,
        hint: String,
        enabled: Bool,
        perform: @escaping ([URL]) -> Void
    ) -> some View {
        Button {
            run(perform)
        } label: {
            ActionTile(icon: icon, title: title, tint: tint, enabled: enabled)
        }
        .disabled(!enabled)
        .buttonStyle(.plain)
        .help(hint)
    }

    private func run(_ perform: @escaping ([URL]) -> Void) {
        let urls = selectedURLs
        guard !urls.isEmpty else { return }
        statusLine = nil
        statusIsError = false
        perform(urls)
    }

    /// 压缩分三档，用原生菜单在鼠标处弹出，样式不受 Menu 的 label 剥离影响。
    private func showCompressionMenu() {
        let menu = NSMenu()
        for preset in StagedCompressionPreset.allCases {
            menu.addItem(ClosureMenuItem(title: L10n.tr(preset.rawValue)) {
                run { model.compressStagedFiles(preset: preset, urls: $0) }
            })
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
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
                if !model.processingOutputs.isEmpty {
                    Button {
                        LanDropWindowManager.shared.show(files: model.processingOutputs.map(\.url))
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "iphone.and.arrow.forward").font(.system(size: 10))
                            Text(L10n.tr("传给手机")).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(SettingsPalette.accent)
                    }
                    .buttonStyle(.plain)
                    Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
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
                    VStack(spacing: 0) {
                        ForEach(Array(model.processingOutputs.enumerated()), id: \.element.id) { index, output in
                            if index > 0 { Divider().opacity(0.3).padding(.leading, 42) }
                            outputRow(output)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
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
            Text(ByteCountFormatter.string(fromByteCount: output.byteCount, countStyle: .file))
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
        .onDrag {
            guard FileManager.default.fileExists(atPath: output.url.path) else { return NSItemProvider() }
            return NSItemProvider(contentsOf: output.url) ?? NSItemProvider()
        }
    }

    private func iconName(for output: StagedProcessingOutput) -> String {
        switch output.url.pathExtension.lowercased() {
        case "zip", "xz": return "archivebox"
        case "m4a", "mp3", "wav": return "waveform"
        case "pdf": return "doc.richtext"
        case "mp4", "mov": return "film"
        case "gif": return "photo.stack"
        default: return "photo"
        }
    }

    private func save(_ output: StagedProcessingOutput) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = output.title
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: output.url, to: destination)
            statusIsError = false
            statusLine = L10n.format("已保存到 %@", destination.lastPathComponent)
        } catch {
            statusIsError = true
            statusLine = error.localizedDescription
        }
    }

    /// 结果只有一两份时逐个另存太慢，批量落到用户选的文件夹里。
    private func saveAll() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("保存到")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        var saved = 0
        for output in model.processingOutputs {
            let destination = uniqueURL(in: folder, name: output.title)
            do {
                try FileManager.default.copyItem(at: output.url, to: destination)
                saved += 1
            } catch {
                statusIsError = true
                statusLine = error.localizedDescription
                return
            }
        }
        statusIsError = false
        statusLine = L10n.format("已保存 %@ 个文件到「%@」", String(saved), folder.lastPathComponent)
    }

    private func uniqueURL(in folder: URL, name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let fileName = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = folder.appendingPathComponent(fileName)
            index += 1
        }
        return candidate
    }

    // MARK: - 底部状态

    private var footer: some View {
        HStack(spacing: 8) {
            if model.isBatchProcessing {
                ProgressView().controlSize(.small)
                Text(model.batchStatusText ?? L10n.tr("正在处理…"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else if let line = statusLine ?? model.batchStatusText {
                Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(statusIsError ? Color.orange : Color.green)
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

/// 动作按钮：40pt 圆角底 + 图标，标题在下方，五个并排时不挤。
private struct ActionTile: View {
    let icon: String
    let title: String
    let tint: Color
    let enabled: Bool
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tint.opacity(enabled ? 0.13 : 0.07))
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(enabled ? tint : Color.secondary.opacity(0.55))
            }
            .frame(width: 40, height: 40)

            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(enabled ? SettingsPalette.ink : Color.secondary.opacity(0.7))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(hovered && enabled ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.14), value: hovered)
    }
}
