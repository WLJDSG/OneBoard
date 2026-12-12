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
        switch menuKind {
        case .contextualMenuForContainer, .contextualMenuForItems, .toolbarItemMenu:
            break
        default:
            return nil
        }

        let settings = FinderContextMenuSettings.load()
        guard settings.masterEnabled else { return nil }

        let enabledPluginIDs = UserDefaults(suiteName: "group.com.oneboard.shared")?.stringArray(forKey: "oneboard.plugins.enabled_ids")
        func isPluginEnabled(_ id: String) -> Bool {
            guard let enabledPluginIDs else { return true }
            return enabledPluginIDs.contains(id)
        }
        let finderPluginEnabled = isPluginEnabled("com.oneboard.plugin.finder-enhancements")
        let ocrOrTranslateEnabled = isPluginEnabled("com.oneboard.plugin.ocr") || isPluginEnabled("com.oneboard.plugin.translation")
        let knowledgeBasePluginEnabled = isPluginEnabled("com.oneboard.plugin.local-intelligence")

        let controller = FIFinderSyncController.default()
        let context = FinderMenuContext(
            targetedURL: controller.targetedURL(),
            selectedItemURLs: controller.selectedItemURLs()
        )

        let menu = NSMenu(title: "")

        // 1. 在当前路径打开终端
        if finderPluginEnabled, settings.terminalEnabled, let directoryURL = context.directoryURL {
            let terminalTitle = settings.preferredTerminal == .terminal
                ? "在当前路径打开终端"
                : "在 \(settings.preferredTerminal.displayName) 中打开"
            let terminalItem = NSMenuItem(
                title: terminalTitle,
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: ""
            )
            terminalItem.target = self
            let requestURL = FinderTerminalRequest(
                directoryURL: directoryURL,
                terminal: settings.preferredTerminal
            ).commandURL
            terminalItem.tag = commands.insert(requestURL)
            terminalItem.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
            menu.addItem(terminalItem)
        }

        // 2. 复制路径（扩展进程内直接写剪贴板，零延迟不抢焦点）
        let copyTargets = context.copyTargetURLs
        if finderPluginEnabled, settings.copyPathEnabled, !copyTargets.isEmpty {
            let copyTitle: String
            if context.selectedItemURLs.count > 1 {
                copyTitle = "复制 \(context.selectedItemURLs.count) 个路径"
            } else if !context.selectedItemURLs.isEmpty {
                copyTitle = "复制文件路径"
            } else {
                copyTitle = "复制当前目录路径"
            }
            let copyItem = NSMenuItem(
                title: copyTitle,
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: ""
            )
            copyItem.target = self
            copyItem.tag = commands.insert(action: .copyPaths(copyTargets, settings.copyPathFormat))
            copyItem.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
            menu.addItem(copyItem)
        }

        // 3. 新建文件子菜单
        if finderPluginEnabled, settings.newFileEnabled, let directoryURL = context.directoryURL {
            let newFileSubmenu = NSMenu(title: "新建文件")
            for kind in settings.enabledFileTypes.compactMap(FinderFileKind.init(rawValue:)) {
                let item = NSMenuItem(
                    title: kind.title,
                    action: #selector(handleMenuAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.tag = commands.insert(FinderFileCreationRequest(directoryURL: directoryURL, kind: kind).commandURL)
                item.image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil)
                newFileSubmenu.addItem(item)
            }

            if newFileSubmenu.items.contains(where: { !$0.isSeparatorItem }) {
                let mainItem = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
                mainItem.submenu = newFileSubmenu
                mainItem.image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil)
                menu.addItem(mainItem)
            }
        }

        // 4. OCR 识别 / 翻译图片（仅选中图片文件时显示）
        if ocrOrTranslateEnabled,
           settings.ocrEnabled,
           menuKind == .contextualMenuForItems,
           let imageURL = context.selectedImageURLs.first {
            let ocrItem = NSMenuItem(
                title: settings.ocrMode.menuTitle,
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: ""
            )
            ocrItem.target = self
            ocrItem.tag = commands.insert(FinderOCRRequest(fileURL: imageURL, mode: settings.ocrMode).commandURL)
            ocrItem.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: nil)
            menu.addItem(ocrItem)
        }

        // 5. 加入本地知识库（仅选中文件/目录时显示）
        if knowledgeBasePluginEnabled,
           settings.knowledgeBaseEnabled,
           menuKind == .contextualMenuForItems,
           !context.selectedItemURLs.isEmpty {
            let kbItem = NSMenuItem(
                title: "加入本地知识库",
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: ""
            )
            kbItem.target = self
            kbItem.tag = commands.insert(
                FinderKnowledgeBaseRequest(
                    urls: context.selectedItemURLs,
                    autoIndex: settings.knowledgeBaseAutoIndex
                ).commandURL
            )
            kbItem.image = NSImage(systemSymbolName: "books.vertical", accessibilityDescription: nil)
            menu.addItem(kbItem)
        }

        return menu.items.isEmpty ? nil : menu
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
