import AppKit
import Combine
import SwiftUI

/// 网页离线归档非打扰 HUD 控制器（贴靠主屏右上角，280px 宽，不抢焦点）。
@MainActor
final class WebArchiveHUDController: ObservableObject {
    static let shared = WebArchiveHUDController()

    enum Phase: Equatable {
        case hidden
        case unconfigured
        case loading
        case privateConfirm(title: String, url: String)
        case success(WebArchiveResult)
        case failure(message: String, showChangeDirectory: Bool)
    }

    @Published private(set) var phase: Phase = .hidden
    @Published private(set) var isHovered: Bool = false

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var pendingExplicitURL: String?
    private var pendingExplicitTitle: String?
    private var currentTask: Task<Void, Never>?

    private init() {}

    func triggerArchive(explicitURL: String? = nil, explicitTitle: String? = nil, allowPrivateWindow: Bool = false) {
        pendingExplicitURL = explicitURL
        pendingExplicitTitle = explicitTitle

        if WebArchiveService.archiveDirectoryURL == nil {
            phase = .unconfigured
            showPanel()
            return
        }

        currentTask?.cancel()
        phase = .loading
        showPanel()
        cancelAutoDismiss()

        currentTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await WebArchiveService.shared.archiveCurrentOrURL(
                    explicitURL: explicitURL,
                    explicitTitle: explicitTitle,
                    allowPrivateWindow: allowPrivateWindow
                )
                guard !Task.isCancelled else { return }
                self.phase = .success(result)
                self.scheduleAutoDismiss()
            } catch let error as WebArchiveError {
                guard !Task.isCancelled else { return }
                switch error {
                case .unconfiguredDirectory:
                    self.phase = .unconfigured
                case .directoryNotWritable(let path):
                    self.phase = .failure(
                        message: L10n.format("归档目录不可用：%@", path),
                        showChangeDirectory: true
                    )
                    self.scheduleAutoDismiss(after: 6)
                case .privateWindowRequiresConfirmation(let title, let url):
                    self.phase = .privateConfirm(title: title, url: url)
                default:
                    self.phase = .failure(message: error.localizedDescription, showChangeDirectory: false)
                    self.scheduleAutoDismiss()
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failure(message: error.localizedDescription, showChangeDirectory: false)
                self.scheduleAutoDismiss()
            }
        }
    }

    func chooseDirectoryAndContinue() {
        let openPanel = NSOpenPanel()
        openPanel.title = L10n.tr("选择网页离线归档目录")
        openPanel.canChooseFiles = false
        openPanel.canChooseDirectories = true
        openPanel.canCreateDirectories = true
        openPanel.allowsMultipleSelection = false
        openPanel.prompt = L10n.tr("选择")
        openPanel.directoryURL = WebArchiveService.archiveDirectoryURL ?? FileManager.default.homeDirectoryForCurrentUser

        PluginAuxiliaryWindowFocus.beginPermissionFlow(originWindow: NSApp.keyWindow)
        openPanel.begin { [weak self] response in
            guard let self else { return }
            Task { @MainActor in
                guard response == .OK, let url = openPanel.url else {
                    PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
                    return
                }
                WebArchiveService.setArchiveDirectory(url)
                PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
                self.triggerArchive(
                    explicitURL: self.pendingExplicitURL,
                    explicitTitle: self.pendingExplicitTitle
                )
            }
        }
    }

    func confirmPrivateArchive() {
        triggerArchive(
            explicitURL: pendingExplicitURL,
            explicitTitle: pendingExplicitTitle,
            allowPrivateWindow: true
        )
    }

    func previewResult(_ result: WebArchiveResult) {
        WebArchiveReaderWindowManager.shared.open(indexFileURL: result.indexFileURL)
    }

    func openBundleInFinder(_ result: WebArchiveResult) {
        NSWorkspace.shared.activateFileViewerSelecting([result.indexFileURL])
    }

    func undoResult(_ result: WebArchiveResult) {
        do {
            try WebArchiveService.shared.undoArchive(result)
            dismiss()
        } catch {
            phase = .failure(message: error.localizedDescription, showChangeDirectory: false)
            scheduleAutoDismiss()
        }
    }

    func setHovered(_ hovered: Bool) {
        isHovered = hovered
        if hovered {
            cancelAutoDismiss()
        } else {
            switch phase {
            case .success, .failure:
                scheduleAutoDismiss()
            default:
                break
            }
        }
    }

    func dismiss() {
        cancelAutoDismiss()
        currentTask?.cancel()
        currentTask = nil
        phase = .hidden
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak panel] in
            Task { @MainActor in
                panel?.orderOut(nil)
            }
        })
    }

    // MARK: - 面板管理

    private func showPanel() {
        let panel = ensurePanel()
        positionTopRight(panel)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }
        let created = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 112),
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.isFloatingPanel = true
        created.level = .statusBar
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        created.backgroundColor = .clear
        created.isOpaque = false
        created.hasShadow = true
        created.hidesOnDeactivate = false

        let hosting = NSHostingView(rootView: WebArchiveHUDView(controller: self))
        created.contentView = hosting
        self.panel = created
        return created
    }

    private func positionTopRight(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let width: CGFloat = 280
        let fittingHeight = max(panel.contentView?.fittingSize.height ?? 108, 76)
        let origin = NSPoint(
            x: visible.maxX - width - 16,
            y: visible.maxY - fittingHeight - 14
        )
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: fittingHeight)), display: true)
    }

    private func cancelAutoDismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
    }

    private func scheduleAutoDismiss(after seconds: TimeInterval = 4) {
        cancelAutoDismiss()
        guard !isHovered else { return }
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.isHovered else { return }
                self.dismiss()
            }
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }
}

private struct WebArchiveHUDView: View {
    @ObservedObject var controller: WebArchiveHUDController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch controller.phase {
            case .hidden:
                EmptyView()
            case .unconfigured:
                unconfiguredView
            case .loading:
                loadingView
            case .privateConfirm(let title, _):
                privateConfirmView(title: title)
            case .success(let result):
                successView(result)
            case .failure(let message, let showChangeDirectory):
                failureView(message: message, showChangeDirectory: showChangeDirectory)
            }
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .onHover { controller.setHovered($0) }
    }

    private var unconfiguredView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.tr("设置网页归档目录"), systemImage: "folder.badge.plus")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                closeButton
            }
            Text(L10n.tr("选定目录后将自动保存当前网页并写入本地知识库"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L10n.tr("选择目录")) {
                    controller.chooseDirectoryAndContinue()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private var loadingView: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("正在去噪归档…"))
                    .font(.system(size: 12, weight: .semibold))
                Text(L10n.tr("提取正文并本地化配图"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func privateConfirmView(title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.tr("隐私窗口确认"), systemImage: "eye.slash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                Spacer()
                closeButton
            }
            Text(title.isEmpty ? L10n.tr("检测到无痕/隐私浏览窗口，确认后才执行离线归档") : title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 6) {
                Spacer()
                Button(L10n.tr("取消")) {
                    controller.dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(L10n.tr("仍要归档")) {
                    controller.confirmPrivateArchive()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private func successView(_ result: WebArchiveResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 13))
                Text(result.isUpdate ? L10n.tr("已更新离线归档") : L10n.tr("已离线归档"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                closeButton
            }
            Text(result.title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(2)
            Text(L10n.format("%@ 字 · %@ 张图", String(result.wordCount), String(result.imageCount)))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button(L10n.tr("预览")) {
                    controller.previewResult(result)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button(L10n.tr("打开目录")) {
                    controller.openBundleInFinder(result)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Button(L10n.tr("撤销")) {
                    controller.undoResult(result)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func failureView(message: String, showChangeDirectory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.tr("归档失败"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                Spacer()
                closeButton
            }
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(3)
            if showChangeDirectory {
                HStack {
                    Spacer()
                    Button(L10n.tr("更改目录")) {
                        controller.chooseDirectoryAndContinue()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
    }

    private var closeButton: some View {
        Button {
            controller.dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }
}
