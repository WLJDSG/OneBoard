import AppKit

/// Finder Sync and the Finder service use the same command tags, preferences and icons.
enum FinderMenuBuilder {
    static func make(context: FinderMenuContext, settings: FinderContextMenuSettings,
                     enabledPluginIDs: [String]?, commands: FinderMenuCommands,
                     target: AnyObject, action: Selector, allowGrouping: Bool = true) -> NSMenu? {
        guard settings.masterEnabled else { return nil }
        func isPluginEnabled(_ id: String) -> Bool {
            guard let enabledPluginIDs else { return true }
            return enabledPluginIDs.contains(id)
        }
        let finderPluginEnabled = isPluginEnabled("com.oneboard.plugin.finder-enhancements")
        let ocrOrTranslateEnabled = isPluginEnabled("com.oneboard.plugin.screenshot") || isPluginEnabled("com.oneboard.plugin.ocr") || isPluginEnabled("com.oneboard.plugin.translation")
        let knowledgeBasePluginEnabled = isPluginEnabled("com.oneboard.plugin.local-intelligence")

        func icon(_ symbol: String) -> NSImage? {
            guard settings.showIcons else { return nil }
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        }
        var sections: [FinderActionKind: [NSMenuItem]] = [:]

        // 1. 在当前路径打开终端
        if finderPluginEnabled, settings.terminalEnabled, let directoryURL = context.directoryURL {
            let terminalTitle = settings.preferredTerminal == .terminal
                ? "在当前路径打开终端"
                : "在 \(settings.preferredTerminal.displayName) 中打开"
            let terminalItem = NSMenuItem(
                title: terminalTitle,
                action: action,
                keyEquivalent: ""
            )
            terminalItem.target = target
            let requestURL = FinderTerminalRequest(
                directoryURL: directoryURL,
                terminal: settings.preferredTerminal
            ).commandURL
            terminalItem.tag = commands.insert(requestURL)
            terminalItem.image = icon("terminal")
            sections[.terminal] = [terminalItem]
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
                action: action,
                keyEquivalent: ""
            )
            copyItem.target = target
            copyItem.tag = commands.insert(action: .copyPaths(copyTargets, settings.copyPathFormat))
            copyItem.image = icon("link")
            sections[.copyPath] = [copyItem]
        }

        // 3. 新建文件子菜单
        if finderPluginEnabled, settings.newFileEnabled, let directoryURL = context.directoryURL {
            let newFileSubmenu = NSMenu(title: "新建文件")
            let single = context.selectedItemURLs.count == 1 ? context.selectedItemURLs.first : nil
            let child = single.flatMap { $0.deletingLastPathComponent().path == directoryURL.path ? $0.lastPathComponent : nil }
            for kind in settings.enabledFileTypes.compactMap(FinderFileKind.init(rawValue:)) {
                let item = NSMenuItem(
                    title: kind.title,
                    action: action,
                    keyEquivalent: ""
                )
                item.target = target
                item.tag = commands.insert(FinderFileCreationRequest(directoryURL: directoryURL, kind: kind, selectedChild: child).commandURL)
                item.image = icon("plus.square")
                newFileSubmenu.addItem(item)
            }

            if newFileSubmenu.items.contains(where: { !$0.isSeparatorItem }) {
                let mainItem = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
                mainItem.submenu = newFileSubmenu
                mainItem.image = icon("plus.square")
                sections[.newFile] = [mainItem]
            }
        }

        // 4. OCR 识别 / 翻译图片（仅选中图片文件时显示）
        if ocrOrTranslateEnabled,
           settings.ocrEnabled,
           !context.selectedItemURLs.isEmpty,
           let imageURL = context.selectedImageURLs.first {
            let ocrItem = NSMenuItem(
                title: settings.ocrMode.menuTitle,
                action: action,
                keyEquivalent: ""
            )
            ocrItem.target = target
            ocrItem.tag = commands.insert(FinderOCRRequest(fileURL: imageURL, mode: settings.ocrMode).commandURL)
            ocrItem.image = icon("text.viewfinder")
            sections[.ocr] = [ocrItem]
        }

        if finderPluginEnabled, !context.selectedItemURLs.isEmpty,
           enabledPluginIDs?.contains("com.oneboard.plugin.file-processing") == true {
            let urls = context.selectedItemURLs
            let archives = urls.filter(ArchiveSelection.isArchive)
            for operation in ArchiveSelection.actions(for: urls) where settings.allowsArchiveAction(operation) {
                let title: String
                let symbol: String
                let targets: [URL]
                switch operation {
                case .zip:
                    let base = urls.count == 1 ? (urls[0].hasDirectoryPath ? urls[0] : urls[0].deletingPathExtension()).lastPathComponent : "Archive"
                    title = "压缩为「\(base).zip」"
                    symbol = "doc.zipper"
                    targets = urls
                case .pack:
                    title = "其他压缩格式…"
                    symbol = "slider.horizontal.3"
                    targets = urls
                case .extract:
                    title = archives.count == 1 ? "解压到同名文件夹" : "分别解压到同名文件夹"
                    symbol = "folder.badge.plus"
                    targets = archives
                case .preview:
                    title = "查看压缩包内容…"
                    symbol = "doc.text.magnifyingglass"
                    targets = archives
                }
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = target
                item.tag = commands.insert(action: .process(.init(operation: operation, urls: targets)))
                item.image = icon(symbol)
                let key: FinderActionKind = switch operation {
                case .zip, .pack: .pack
                case .extract: .extract
                case .preview: .archivePreview
                }
                sections[key, default: []].append(item)
            }
        }

        // 5. 加入本地知识库（仅选中文件/目录时显示）
        if knowledgeBasePluginEnabled,
           settings.knowledgeBaseEnabled,
           !context.selectedItemURLs.isEmpty {
            let kbItem = NSMenuItem(
                title: "加入本地知识库",
                action: action,
                keyEquivalent: ""
            )
            kbItem.target = target
            kbItem.tag = commands.insert(
                FinderKnowledgeBaseRequest(
                    urls: context.selectedItemURLs,
                    autoIndex: settings.knowledgeBaseAutoIndex
                ).commandURL
            )
            kbItem.image = icon("book.closed")
            sections[.knowledgeBase] = [kbItem]
        }

        let menu = NSMenu(title: "OneBoard")
        for kind in settings.actionOrder {
            for item in sections[kind] ?? [] { menu.addItem(item) }
        }
        guard !menu.items.isEmpty else { return nil }
        guard settings.grouped && allowGrouping else { return menu }
        let grouped = NSMenu()
        let parent = NSMenuItem(title: "OneBoard", action: nil, keyEquivalent: "")
        parent.image = icon("square.stack.3d.up")
        parent.submenu = menu
        grouped.addItem(parent)
        return grouped
    }
}
