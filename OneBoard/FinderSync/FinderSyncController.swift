import FinderSync
import Cocoa
import Darwin
import os

/// Finder Sync 扩展主控制器
@objc(FinderSyncController)
final class FinderSyncController: FIFinderSync {
    private static let logger = Logger(subsystem: "com.oneboard.mac.FinderSync", category: "FinderSync")

    private static let actualHomeURL: URL = {
        guard let user = getpwuid(getuid()), let home = user.pointee.pw_dir else {
            return FileManager.default.homeDirectoryForCurrentUser
        }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
    }()

    private static let resolvedDesktopURL = FileManager.default.urls(
        for: .desktopDirectory,
        in: .userDomainMask
    ).first

    private let commands = FinderMenuCommands()

    override init() {
        super.init()
        // 根目录覆盖所有本地卷路径，home/desktop 兼容 macOS 26 的桌面空白处菜单。
        FIFinderSyncController.default().directoryURLs = FinderFileCreationRequest.managedDirectories(
            homeURL: Self.actualHomeURL,
            desktopURL: Self.resolvedDesktopURL
        )
        Self.logger.debug("FinderSync 扩展已初始化")
    }

    // MARK: - 菜单

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let location: FinderMenuContext.Location
        switch menuKind {
        case .contextualMenuForContainer: location = .background
        case .contextualMenuForItems: location = .items
        case .contextualMenuForSidebar: location = .sidebar
        case .toolbarItemMenu: location = .toolbar
        default: return nil
        }
        let defaults = UserDefaults(suiteName: FinderContextMenuSettings.appGroupID)
        let controller = FIFinderSyncController.default()
        let context = FinderMenuContext(targetedURL: controller.targetedURL(),
                                        selectedItemURLs: controller.selectedItemURLs(), location: location)
        return FinderMenuBuilder.make(context: context, settings: .load(from: defaults),
            enabledPluginIDs: defaults?.stringArray(forKey: "oneboard.plugins.enabled_ids"),
            commands: commands, target: self, action: #selector(handleMenuAction(_:)))
    }

    // MARK: - 动作分发

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        guard let action = commands.action(for: sender.tag) else {
            showFailure("无法获取 Finder 当前目标。请关闭菜单后重新右键。")
            return
        }

        switch action {
        case .copyPaths(let urls, let format):
            let text = format.format(urls: urls)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            Self.logger.debug("已复制 \(urls.count) 条路径")
        case .process(let request):
            guard let defaults = UserDefaults(suiteName: FinderContextMenuSettings.appGroupID),
                  let url = request.issue(in: defaults) else {
                showFailure("无法传递所选文件，请减少选择后重试。")
                return
            }
            openHostCommand(url)
        case .hostCommand(let commandURL):
            openHostCommand(commandURL)
        }
    }

    private func openHostCommand(_ commandURL: URL) {
        guard let applicationURL = FinderMenuContext.hostApplication(for: Bundle.main.bundleURL) else {
            showFailure("无法定位 OneBoard 主应用，请重新安装后重试。")
            return
        }
        // 避免 LaunchServices 将 oneboard:// 交给旧安装包、开发包或拖拽缓存副本。
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([commandURL], withApplicationAt: applicationURL, configuration: configuration) { [weak self] _, error in
            if let error {
                self?.showFailure("无法唤起 OneBoard 主应用：\(error.localizedDescription)")
            }
        }
    }

    private func showFailure(_ message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "OneBoard 右键操作失败"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }
}
