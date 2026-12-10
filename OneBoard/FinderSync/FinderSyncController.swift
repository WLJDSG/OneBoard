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
        // 在桌面/文件夹空白处、选中文件项和工具栏菜单中显示。
        switch menuKind {
        case .contextualMenuForContainer, .contextualMenuForItems, .toolbarItemMenu:
            break
        default:
            return nil
        }
        let context = FinderMenuContext(targetedURL: FIFinderSyncController.default().targetedURL())

        let menu = NSMenu(title: "")

        let terminalItem = NSMenuItem(title: "在当前路径打开终端", action: #selector(openTerminalHere(_:)), keyEquivalent: "")
        terminalItem.target = self
        terminalItem.tag = commands.insert(context.directoryURL.flatMap { FinderTerminalRequest(directoryURL: $0).commandURL })
        terminalItem.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
        menu.addItem(terminalItem)

        // 读取启用的文件类型（从共享 UserDefaults）
        let shared = UserDefaults(suiteName: "group.com.oneboard.mac")
        let enabledTypes = shared?.stringArray(forKey: "enabled_file_types") ?? ["txt", "docx", "xlsx"]

        // 新建文件子菜单
        let newFileSubmenu = NSMenu(title: "新建文件")

        for kind in enabledTypes.compactMap(FinderFileKind.init(rawValue:)) {
            let item = NSMenuItem(title: kind.title, action: #selector(createCustomFile(_:)), keyEquivalent: "")
            item.target = self
            item.tag = commands.insert(context.directoryURL.flatMap {
                FinderFileCreationRequest(directoryURL: $0, kind: kind).commandURL
            })
            item.image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil)
            newFileSubmenu.addItem(item)
        }

        if newFileSubmenu.items.contains(where: { !$0.isSeparatorItem }) {
            let mainItem = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
            mainItem.submenu = newFileSubmenu
            mainItem.image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil)
            menu.addItem(mainItem)
        }

        return menu
    }

    // MARK: - 文件创建

    @objc private func createCustomFile(_ sender: NSMenuItem) {
        openHostCommand(commands.command(for: sender.tag))
    }

    @objc private func openTerminalHere(_ sender: NSMenuItem) {
        openHostCommand(commands.command(for: sender.tag))
    }

    private func openHostCommand(_ commandURL: URL?) {
        guard let commandURL else {
            showCreationFailure("无法获取 Finder 当前目录。请关闭菜单，在目标文件夹内重新右键。")
            return
        }
        guard let applicationURL = FinderMenuContext.hostApplication(for: Bundle.main.bundleURL) else {
            showCreationFailure("无法定位 OneBoard 主应用，请重新安装后重试。")
            return
        }
        // 避免 LaunchServices 将 oneboard:// 交给旧安装包、开发包或拖拽缓存副本。
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([commandURL], withApplicationAt: applicationURL, configuration: configuration) { [weak self] _, error in
            if let error {
                self?.showCreationFailure("无法唤起 OneBoard 主应用：\(error.localizedDescription)")
            }
        }
    }

    private func showCreationFailure(_ message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "OneBoard 新建文件失败"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

}
