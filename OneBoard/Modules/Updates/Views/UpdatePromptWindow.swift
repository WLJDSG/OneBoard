import AppKit
import SwiftUI

/// 独立的新版本提示与更新进度窗口控制器（适配菜单栏 .accessory 应用）。
@MainActor
public final class UpdatePromptWindowController: NSObject, NSWindowDelegate {
    public static let shared = UpdatePromptWindowController()

    private var window: NSWindow?

    private override init() {
        super.init()
    }

    public func show(coordinator: AppUpdateCoordinator) {
        guard NSApp != nil else { return }

        if let window {
            window.contentView = NSHostingView(rootView: UpdatePromptView(coordinator: coordinator) { [weak self, weak window] in
                guard let window else { return }
                window.orderOut(nil)
                self?.notifyDidClose(window)
            })
            window.center()
            WindowSessionCoordinator.shared.beginPresentation(for: window, role: .persistent, activateApp: true)
            return
        }

        let window = OneBoardManagedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("软件更新")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: UpdatePromptView(coordinator: coordinator) { [weak self, weak window] in
            guard let window else { return }
            window.orderOut(nil)
            self?.notifyDidClose(window)
        })
        window.center()
        self.window = window
        WindowSessionCoordinator.shared.register(window: window, role: .persistent, windowID: "UpdatePromptWindow")
        WindowSessionCoordinator.shared.beginPresentation(for: window, role: .persistent, activateApp: true)
    }

    public func close() {
        let hadVisible = window?.isVisible == true
        let current = window
        current?.orderOut(nil)
        if hadVisible, let current {
            notifyDidClose(current)
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        notifyDidClose(sender)
        return false
    }

    private func notifyDidClose(_ window: NSWindow) {
        WindowSessionCoordinator.shared.endPresentation(for: window, restoreFocus: true)
    }
}

struct UpdatePromptView: View {
    @ObservedObject var coordinator: AppUpdateCoordinator
    let onDismiss: () -> Void

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            headerView

            switch coordinator.state {
            case .updateAvailable(let latest, let incremental):
                releaseNotesScroll(incremental.isEmpty ? [latest] : incremental)
                actionButtonsForPrompt(latest: latest)
            case .downloading(let version, let progress, let downloaded, let total):
                progressCard(
                    title: L10n.format("正在下载 OneBoard %@…", version.displayString),
                    detail: formatBytesProgress(downloaded: downloaded, total: total, progress: progress),
                    progress: progress,
                    indeterminate: total <= 0
                )
                HStack {
                    Spacer()
                    Button(L10n.tr("取消下载")) {
                        coordinator.cancelDownload()
                    }
                    .buttonStyle(SettingsActionStyle())
                }
            case .verifying(let version):
                progressCard(
                    title: L10n.format("正在校验安装包 (%@)…", version.displayString),
                    detail: L10n.tr("正在验证 SHA-256 与代码签名，请稍候…"),
                    progress: nil,
                    indeterminate: true
                )
            case .installing(let version):
                progressCard(
                    title: L10n.format("正在安装 OneBoard %@…", version.displayString),
                    detail: L10n.tr("正在替换应用并准备自动重启…"),
                    progress: nil,
                    indeterminate: true
                )
            case .failed(let message):
                errorCard(message: message)
                HStack {
                    Button(L10n.tr("前往发布页")) {
                        coordinator.openReleasePage()
                    }
                    .buttonStyle(SettingsActionStyle())
                    Spacer()
                    Button(L10n.tr("关闭")) {
                        onDismiss()
                    }
                    .buttonStyle(SettingsActionStyle())
                    Button(L10n.tr("重试")) {
                        Task { await coordinator.checkForUpdates(manual: true) }
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                }
            default:
                Text(L10n.format("当前已是最新版本 (%@)", coordinator.currentVersion.displayString))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button(L10n.tr("好")) { onDismiss() }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(SettingsBackdrop())
        .environment(\.locale, Locale(identifier: L10n.language))
        .tint(SettingsPalette.accent)
    }

    private var headerView: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                .resizable()
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("发现 OneBoard 新版本"))
                    .font(.system(size: 17, weight: .semibold))
                if let latest = coordinator.availableRelease {
                    HStack(spacing: 6) {
                        Text(coordinator.currentVersion.displayString)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text("→")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(latest.version.displayString)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(SettingsPalette.accent)
                        if coordinator.incrementalReleases.count > 1 {
                            Text("·")
                                .foregroundStyle(.secondary)
                            Text(L10n.format("包含 %@ 个版本更新", String(coordinator.incrementalReleases.count)))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        if let date = latest.publishedAt {
                            Text("· \(Self.dateFormatter.string(from: date))")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Spacer()
        }
    }

    private func releaseNotesScroll(_ releases: [UpdateRelease]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(releases) { release in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(release.title.isEmpty ? release.version.displayString : "\(release.version.displayString) · \(release.title)")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            if let date = release.publishedAt {
                                Text(Self.dateFormatter.string(from: date))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if release.notes.isEmpty {
                            Text(L10n.tr("暂无详细更新说明。"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            MarkdownNotesText(markdown: release.notes)
                        }
                    }
                    if release.id != releases.last?.id {
                        Divider().opacity(0.45)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 230)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func actionButtonsForPrompt(latest: UpdateRelease) -> some View {
        HStack(spacing: 10) {
            Button(L10n.tr("跳过此版本")) {
                coordinator.skipAvailableVersion()
                onDismiss()
            }
            .buttonStyle(SettingsActionStyle())
            Spacer()
            Button(L10n.tr("稍后提醒")) {
                coordinator.remindLater()
                onDismiss()
            }
            .buttonStyle(SettingsActionStyle())
            Button(L10n.tr("立即更新")) {
                coordinator.startUpdate()
            }
            .buttonStyle(SettingsActionStyle(prominent: true))
        }
    }

    private func progressCard(title: String, detail: String, progress: Double?, indeterminate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if indeterminate {
                ProgressView()
                    .progressViewStyle(.linear)
            } else if let progress {
                ProgressView(value: progress, total: 1.0)
                    .progressViewStyle(.linear)
            }
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func errorCard(message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 16))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
    }

    private func formatBytesProgress(downloaded: Int64, total: Int64, progress: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        let downloadedStr = formatter.string(fromByteCount: downloaded)
        if total > 0 {
            let totalStr = formatter.string(fromByteCount: total)
            let percent = Int((progress * 100).rounded())
            return "\(downloadedStr) / \(totalStr) (\(percent)%)"
        }
        return downloadedStr
    }
}

struct MarkdownNotesText: View {
    let markdown: String

    var body: some View {
        if let attributed = try? AttributedString(
            markdown: markdown,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(4)
                .textSelection(.enabled)
        } else {
            Text(markdown)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(4)
                .textSelection(.enabled)
        }
    }
}
