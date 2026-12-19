import AppKit
import Foundation

/// 聚合命令面板的所有数据源：内联工具、待办快建、本机应用、OneBoard 动作、剪贴板、AI 账号、网关与自然文本兜底动作。
@MainActor
final class CommandPaletteProviders {
    struct IndexedClipboardItem {
        let id: Int64
        let isImage: Bool
        let preview: String
        let singleLine: String
        let searchEntry: SearchIndexEntry
    }

    struct IndexedTemplateItem {
        let id: String
        let title: String
        let content: String
        let singleLineContent: String
        let titleEntry: SearchIndexEntry
        let contentEntry: SearchIndexEntry
    }

    struct IndexedToolItem {
        let id: String
        let title: String
        let symbol: String
        let titleEntry: SearchIndexEntry
        let idEntry: SearchIndexEntry
    }

    let appIndex: InstalledAppIndex
    let store: LauncherStore
    var cachedClipboardItems: [IndexedClipboardItem] = []
    var cachedTemplateItems: [IndexedTemplateItem] = []
    var cachedToolItems: [IndexedToolItem] = []
    var lastClipboardRefresh: Date = .distantPast
    var screenMemoryAppIcons: [String: NSImage] = [:]

    init(
        appIndex: InstalledAppIndex? = nil,
        store: LauncherStore? = nil
    ) {
        self.appIndex = appIndex ?? .shared
        self.store = store ?? .shared

        var allTools = QuickLaunchBindings.tools.filter { !QuickLaunchBindings.hiddenAliasIDs.contains($0.0) }
        allTools.append(("launchpad", L10n.tr("启动台"), "square.grid.3x3.fill"))
        allTools.append(("settings", L10n.tr("OneBoard 设置"), "gearshape.fill"))
        self.cachedToolItems = allTools.map { id, title, symbol in
            IndexedToolItem(
                id: id,
                title: title,
                symbol: symbol,
                titleEntry: SearchIndexEntry(text: title),
                idEntry: SearchIndexEntry(text: id)
            )
        }
    }

    func refreshVolatileCachesIfNeeded() async {
        guard Date().timeIntervalSince(lastClipboardRefresh) > 1.5 else { return }
        lastClipboardRefresh = Date()
        let clipRaw = InstalledPluginStore.shared.performAction(
            forPluginID: OneBoardPluginID.clipboard,
            action: "search",
            payloadJSON: "{\"query\":\"\",\"limit\":40}"
        )
        let tplRaw = InstalledPluginStore.shared.performAction(
            forPluginID: OneBoardPluginID.clipboard,
            action: "listTemplates"
        )

        let (indexedEntries, indexedTemplates) = await Task.detached(priority: .utility) {
            var entries: [IndexedClipboardItem] = []
            if let data = clipRaw?.data(using: .utf8),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = root["items"] as? [[String: Any]] {
                for item in items {
                    let id = (item["id"] as? NSNumber)?.int64Value ?? 0
                    let contentType = item["contentType"] as? String ?? "text"
                    let plainText = item["plainText"] as? String ?? ""
                    let ocrText = item["ocrText"] as? String ?? ""
                    let preview = (plainText.isEmpty ? ocrText : plainText).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !preview.isEmpty else { continue }
                    let singleLine = preview.replacingOccurrences(of: "\n", with: " ")
                    entries.append(IndexedClipboardItem(
                        id: id,
                        isImage: contentType == "image",
                        preview: preview,
                        singleLine: singleLine,
                        searchEntry: SearchIndexEntry(text: preview)
                    ))
                }
            }
            var templates: [IndexedTemplateItem] = []
            if let data = tplRaw?.data(using: .utf8),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = root["items"] as? [[String: Any]] {
                for item in items {
                    let id = item["id"] as? String ?? UUID().uuidString
                    let title = item["title"] as? String ?? ""
                    let content = item["content"] as? String ?? ""
                    templates.append(IndexedTemplateItem(
                        id: id,
                        title: title,
                        content: content,
                        singleLineContent: content.replacingOccurrences(of: "\n", with: " "),
                        titleEntry: SearchIndexEntry(text: title),
                        contentEntry: SearchIndexEntry(text: content)
                    ))
                }
            }
            return (entries, templates)
        }.value

        cachedClipboardItems = indexedEntries
        cachedTemplateItems = indexedTemplates
    }

    func search(
        query rawQuery: String,
        previousFrontmostApp: NSRunningApplication?,
        fileResults: [SpotlightFileEntry] = [],
        portResults: [ListeningPortProcess] = [],
        screenMemoryHits: [ScreenMemorySearchHit] = [],
        knowledgeFacts: [ScreenMemoryFactRecord] = [],
        isPureFileMode: Bool = false,
        browserTabSnapshot: BrowserTabSnapshot = .empty,
        isPureTabMode: Bool = false,
        browserTabSearchEnabled: Bool = LauncherDefaultsKeys.isFeatureEnabled(LauncherDefaultsKeys.browserTabSearchEnabled),
        onCloseBrowserTab: ((BrowserTabEntry) -> Void)? = nil,
        fileIconProvider: ((SpotlightFileEntry) -> NSImage)? = nil,
        dismissPalette: @escaping @MainActor () -> Void,
        openLaunchpad: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let usage = store.usageMap()

        if trimmed.isEmpty {
            return buildEmptyStateItems(usage: usage, dismissPalette: dismissPalette, openLaunchpad: openLaunchpad)
        }

        if isPureFileMode {
            let fileItems = buildFileItems(
                fileResults: fileResults,
                isPureFileMode: true,
                usage: usage,
                fileIconProvider: fileIconProvider,
                dismissPalette: dismissPalette
            )
            return Array(fileItems.prefix(20))
        }

        if isPureTabMode {
            let parsedTab = Self.parseBrowserTabQuery(trimmed)
            return buildBrowserTabItems(
                snapshot: browserTabSnapshot,
                query: parsedTab.keyword,
                isPureTabMode: true,
                dismissPalette: dismissPalette,
                onCloseTab: onCloseBrowserTab
            )
        }

        var items: [CommandPaletteItem] = []

        // 1. 内联即时工具（计算器 / 时间戳 / UUID / Base64 / URL / JWT）
        for inline in InlineToolEvaluator.evaluate(trimmed) {
            items.append(CommandPaletteItem(
                id: inline.id,
                kind: .inlineTool,
                title: inline.title,
                subtitle: inline.subtitle,
                badge: CommandPaletteItemKind.inlineTool.badgeTitle,
                icon: .symbol(name: inline.symbol, colorHex: inline.colorHex),
                score: 1_000,
                fileURL: nil,
                execute: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(inline.copyValue, forType: .string)
                    dismissPalette()
                }
            ))
        }

        let plugins = FeaturePluginRegistry.shared

        // 2. todo / 待办 快速创建
        if plugins.isEnabled(OneBoardPluginID.todo), let todoText = extractTodoPrefix(trimmed) {
            items.append(CommandPaletteItem(
                id: "todo.quick.\(todoText)",
                kind: .todoCreate,
                title: L10n.format("创建待办：「%@」", todoText),
                subtitle: L10n.tr("立即写入 OneBoard 待办列表"),
                badge: CommandPaletteItemKind.todoCreate.badgeTitle,
                icon: .symbol(name: "checkmark.circle.fill", colorHex: 0x16A34A),
                score: 950,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: "action:todo")
                    if let data = try? JSONSerialization.data(withJSONObject: ["text": todoText]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.todo, action: "addTodo", payloadJSON: json)
                    }
                    dismissPalette()
                }
            ))
        }

        // 2.2 mem / 回忆 / 回想 快捷入口
        if plugins.isEnabled(OneBoardPluginID.localIntelligence), let memQuery = Self.extractScreenMemoryPrefix(trimmed) {
            items.append(CommandPaletteItem(
                id: "screenMemory.open.\(memQuery)",
                kind: .oneboardAction,
                title: memQuery.isEmpty ? L10n.tr("打开回想") : L10n.format("在回想中找回「%@」", memQuery),
                subtitle: L10n.tr("检索画面、全盘文件、剪贴板与个人知识库"),
                badge: L10n.tr("回想"),
                icon: .symbol(name: "clock.arrow.trianglehead.counterclockwise.rotate.90", colorHex: 0x4F46E5),
                score: 992,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    ScreenMemoryWindowManager.shared.show(initialQuery: memQuery)
                }
            ))
        }
        // 2.25 kb / 知识库 / 关于我 直达个人知识库标签
        if plugins.isEnabled(OneBoardPluginID.localIntelligence), let kbQuery = Self.extractKnowledgePrefix(trimmed) {
            items.append(CommandPaletteItem(
                id: "screenMemory.kb.\(kbQuery)",
                kind: .oneboardAction,
                title: kbQuery.isEmpty ? L10n.tr("打开个人知识库（关于我）") : L10n.format("在知识库中查找「%@」", kbQuery),
                subtitle: L10n.tr("查看、编辑或补充回想沉淀的长期个人知识"),
                badge: L10n.tr("知识库"),
                icon: .symbol(name: "brain.head.profile", colorHex: 0x7C3AED),
                score: 994,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    ScreenMemoryWindowManager.shared.show(initialQuery: kbQuery, initialTab: .knowledge)
                }
            ))
        }
        // 2.3 mem: / 问： 直达问答：打开窗口后自动提问并生成带证据的答案
        if plugins.isEnabled(OneBoardPluginID.localIntelligence), let askQuery = Self.extractDirectAskPrefix(trimmed) {
            items.append(CommandPaletteItem(
                id: "screenMemory.ask.\(askQuery)",
                kind: .oneboardAction,
                title: askQuery.isEmpty ? L10n.tr("打开回想问答") : L10n.format("直接问回想：「%@」", askQuery),
                subtitle: L10n.tr("结合个人知识库、全盘文件与画面直接生成答案"),
                badge: L10n.tr("回想问答"),
                icon: .symbol(name: "sparkles", colorHex: 0x4F46E5),
                score: 993,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    ScreenMemoryWindowManager.shared.show(initialQuery: askQuery, autoAsk: true)
                }
            ))
        }
        if plugins.isEnabled(OneBoardPluginID.screenshot), trimmed.lowercased().hasPrefix("step") || trimmed.contains("步骤") {
            items.append(CommandPaletteItem(
                id: "stepGuide.toggle",
                kind: .oneboardAction,
                title: L10n.tr("开始录制带标注的操作步骤指南"),
                subtitle: L10n.tr("自动捕获点击与控件名称，一键导出 Markdown / 图文 PDF"),
                badge: L10n.tr("步骤指南"),
                icon: .symbol(name: "list.number", colorHex: 0x2563EB),
                score: 985,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    _ = InstalledPluginStore.shared.performAction(
                        forPluginID: OneBoardPluginID.screenshot,
                        action: "startStepGuide"
                    )
                }
            ))
        }

        // 2.3 port / 端口 监听进程急救箱
        if !portResults.isEmpty {
            items.append(contentsOf: buildPortProcessItems(
                ports: portResults,
                query: trimmed,
                dismissPalette: dismissPalette
            ))
        }

        // 2.4 sh / cmd 终端命令速查与静态/AI 双层风险解释
        if let shellQuery = extractShellPrefix(trimmed) {
            items.append(contentsOf: buildShellCommandItems(
                query: shellQuery,
                previousFrontmostApp: previousFrontmostApp,
                dismissPalette: dismissPalette
            ))
        }

        // 2.5 tr / 翻译 与 ask / ? 显式快捷入口
        if plugins.isEnabled(OneBoardPluginID.translation), let translateText = extractTranslatePrefix(trimmed) {
            items.append(CommandPaletteItem(
                id: "quick.translate.\(translateText)",
                kind: .oneboardAction,
                title: L10n.format("翻译「%@」", translateText),
                subtitle: L10n.tr("使用 OneBoard 翻译并立即展示译文"),
                badge: L10n.tr("翻译"),
                icon: .symbol(name: "character.bubble.fill", colorHex: 0x0D9488),
                score: 980,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: "action:translate")
                    dismissPalette()
                    if let data = try? JSONSerialization.data(withJSONObject: ["text": translateText]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "openTranslationPanel", payloadJSON: json)
                    }
                }
            ))
        }
        if plugins.isEnabled(OneBoardPluginID.textTools), let askText = extractAskPrefix(trimmed) {
            items.append(CommandPaletteItem(
                id: "quick.ask.\(askText)",
                kind: .oneboardAction,
                title: L10n.format("AI 快问「%@」", askText),
                subtitle: L10n.tr("使用当前默认模型立即回答"),
                badge: "AI",
                icon: .symbol(name: "wand.and.stars", colorHex: 0x6366F1),
                score: 980,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: "action:polish")
                    dismissPalette()
                    if let data = try? JSONSerialization.data(withJSONObject: ["tool": "polish", "text": askText, "autoRun": true] as [String: Any]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "openTool", payloadJSON: json)
                    }
                }
            ))
        }
        if plugins.isEnabled(OneBoardPluginID.localIntelligence), let clipArg = Self.extractClipCommandURL(trimmed) {
            items.append(CommandPaletteItem(
                id: "quick.webarchive",
                kind: .oneboardAction,
                title: clipArg.isEmpty ? L10n.tr("归档当前网页到知识库") : L10n.format("归档网页「%@」", clipArg),
                subtitle: L10n.tr("去噪提取正文并本地化配图，写入本地知识库"),
                badge: L10n.tr("网页归档"),
                icon: .symbol(name: "doc.richtext.fill", colorHex: 0x0D9488),
                score: 986,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    WebArchiveHUDController.shared.triggerArchive(explicitURL: clipArg.isEmpty ? nil : clipArg)
                }
            ))
        }
        if plugins.isEnabled(OneBoardPluginID.fileStaging), Self.isLanDropCommand(trimmed) {
            items.append(CommandPaletteItem(
                id: "quick.landrop",
                kind: .oneboardAction,
                title: L10n.tr("开启局域网扫码互传桥"),
                subtitle: L10n.tr("自动带入剪贴板或暂存区文件，支持跨机双向无损互传"),
                badge: L10n.tr("扫码互传"),
                icon: .symbol(name: "qrcode", colorHex: 0x0D9488),
                score: 985,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    let clipText = NSPasteboard.general.string(forType: .string) ?? ""
                    if let data = try? JSONSerialization.data(withJSONObject: ["text": clipText]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.fileStaging, action: "openLanDrop", payloadJSON: json)
                    }
                }
            ))
        }

        // 3. 本机应用（使用原生图标，不展示运行状态）
        let appItems = buildAppItems(query: trimmed, usage: usage, dismissPalette: dismissPalette)
        items.append(contentsOf: appItems)
        items.append(contentsOf: Self.systemSettingsItems(query: trimmed, dismissPalette: dismissPalette))

        // 4. OneBoard 工具动作与已安装外部插件命令
        items.append(contentsOf: buildOneBoardActionItems(query: trimmed, usage: usage, dismissPalette: dismissPalette, openLaunchpad: openLaunchpad))
        items.append(contentsOf: buildInstalledPluginCommandItems(query: trimmed, usage: usage, dismissPalette: dismissPalette))

        // 5. AI 账号 / 供应商切换（已按要求在 Command+Space 搜索中屏蔽剪贴板与截图记录）
        if plugins.isEnabled(OneBoardPluginID.aiModels) || plugins.isEnabled(OneBoardPluginID.aiAccounts) {
            items.append(contentsOf: buildAIItems(query: trimmed, usage: usage, dismissPalette: dismissPalette))
        }

        // 7. 网关方案切换
        if plugins.isEnabled(OneBoardPluginID.gateway) {
            items.append(contentsOf: buildGatewayItems(query: trimmed, usage: usage, dismissPalette: dismissPalette))
        }

        // 7.5 跨浏览器标签页混合召回（最多 3 条，权重低于精确应用）
        if browserTabSearchEnabled, !browserTabSnapshot.tabs.isEmpty {
            items.append(contentsOf: buildBrowserTabItems(
                snapshot: browserTabSnapshot,
                query: trimmed,
                isPureTabMode: false,
                dismissPalette: dismissPalette,
                onCloseTab: onCloseBrowserTab
            ))
        }

        // 8. 本机文件（Spotlight 异步结果，权重低于精确应用/工具命中）
        if !fileResults.isEmpty {
            items.append(contentsOf: buildFileItems(
                fileResults: Array(fileResults.prefix(10)),
                isPureFileMode: false,
                usage: usage,
                fileIconProvider: fileIconProvider,
                dismissPalette: dismissPalette
            ))
        }

        items.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        // 过滤空标题并按 id 去重，避免 SwiftUI 列表出现空白占位行。
        var seenIDs: Set<String> = []
        items = items.filter { item in
            let hasTitle = !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasTitle else { return false }
            return seenIDs.insert(item.id).inserted
        }

        // 9. 个人知识库与回想内联结果：问句优先置顶直接问答并收敛噪音记忆；短词紧跟精确命中之后
        let isQuestion = Self.isQuestionQuery(trimmed)
        let canInlineRecall = Self.shouldSearchScreenMemoryInline(trimmed)
        let inlineKnowledgeAndMemory = buildRecallSectionItems(
            query: trimmed,
            isQuestion: isQuestion,
            canInlineRecall: canInlineRecall,
            facts: knowledgeFacts,
            hits: screenMemoryHits,
            dismissPalette: dismissPalette
        )
        if !inlineKnowledgeAndMemory.isEmpty {
            let threshold: Double = isQuestion ? 95 : 86
            let strongCount = items.prefix(while: { $0.score >= threshold }).count
            items.insert(contentsOf: inlineKnowledgeAndMemory, at: min(strongCount, items.count))
        }

        // 10. 自然文本兜底快捷动作：当没有高置信度本地命中时，自动追加 4 项兜底动作（翻译 -> AI 润色 -> 添加待办 -> 浏览器搜索）
        let hasStrongMatch = items.contains { $0.score >= 85 }
        if !hasStrongMatch {
            items.append(contentsOf: buildFallbackItems(query: trimmed, dismissPalette: dismissPalette))
        }

        return Array(items.prefix(24))
    }

    // MARK: - Empty State (Top 6–8 Frecency Items)

    func buildEmptyStateItems(
        usage: [String: LauncherUsageRecord],
        dismissPalette: @escaping @MainActor () -> Void,
        openLaunchpad: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        var candidates: [CommandPaletteItem] = []

        for app in appIndex.apps {
            let itemID = "app:\(app.bundleID)"
            let stat = usage[itemID]
            let bonus = FuzzyPinyinMatcher.frecencyBonus(useCount: stat?.useCount ?? 0, lastUsedAt: stat?.lastUsedAt)
            guard bonus > 0 else { continue }
            let icon = appIndex.icon(for: app.appURL)
            candidates.append(CommandPaletteItem(
                id: itemID,
                kind: .app,
                title: app.localizedName,
                subtitle: app.englishName == app.localizedName ? "" : app.englishName,
                badge: CommandPaletteItemKind.app.badgeTitle,
                icon: .appIcon(icon),
                score: 50 + bonus,
                fileURL: app.appURL,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    NSWorkspace.shared.open(app.appURL)
                }
            ))
        }

        let defaultActions: [(id: String, title: String, symbol: String, color: UInt32, baseScore: Double)] = [
            ("launchpad", L10n.tr("启动台"), "square.grid.3x3.fill", 0x4F46E5, 48),
            ("screenshot", L10n.tr("截图"), "viewfinder", 0x2563EB, 46),
            ("clipboard", L10n.tr("剪贴板"), "doc.on.clipboard.fill", 0x4F46E5, 44),
            ("translate", L10n.tr("翻译"), "character.bubble.fill", 0x0D9488, 42),
            ("todo", L10n.tr("日程"), "calendar.badge.clock", 0x16A34A, 40),
            ("gateway", L10n.tr("网关"), "network", 0x0891B2, 38),
            ("textTools", L10n.tr("文本与开发工具"), "wrench.and.screwdriver.fill", 0x2563EB, 36),
            ("screenRecording", L10n.tr("录屏"), "record.circle.fill", 0xDC2626, 34),
        ]

        for action in defaultActions where QuickLaunchBindings.isToolEnabled(action.id) {
            let itemID = "action:\(action.id)"
            let stat = usage[itemID]
            let bonus = FuzzyPinyinMatcher.frecencyBonus(useCount: stat?.useCount ?? 0, lastUsedAt: stat?.lastUsedAt)
            candidates.append(CommandPaletteItem(
                id: itemID,
                kind: .oneboardAction,
                title: action.title,
                subtitle: "OneBoard",
                badge: CommandPaletteItemKind.oneboardAction.badgeTitle,
                icon: .symbol(name: action.symbol, colorHex: action.color),
                score: action.baseScore + bonus,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    if action.id == "launchpad" {
                        openLaunchpad()
                    } else {
                        QuickLaunchBindings.run(QuickLaunchBinding(kind: "tool", target: action.id, title: action.title))
                    }
                }
            ))
        }

        candidates.sort { $0.score > $1.score }
        return Array(candidates.prefix(8))
    }


    func buildInstalledPluginCommandItems(
        query: String,
        usage: [String: LauncherUsageRecord],
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let lower = query.lowercased()
        let isExplicitPluginPrefix = lower == "p" || lower.hasPrefix("p ") || query == "插件" || query.hasPrefix("插件 ")
        let filterQuery: String
        if lower.hasPrefix("p ") {
            filterQuery = String(query.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if query.hasPrefix("插件 ") {
            filterQuery = String(query.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if lower == "p" || query == "插件" {
            filterQuery = ""
        } else {
            filterQuery = query
        }

        let registry = FeaturePluginRegistry.shared
        var results: [CommandPaletteItem] = []
        for record in InstalledPluginStore.shared.installedPlugins where registry.isEnabled(record.id) {
            for cmd in record.commands {
                let keyword = (cmd.keyword ?? cmd.id).lowercased()
                var matched = isExplicitPluginPrefix && filterQuery.isEmpty
                var commandInput = ""
                var baseScore: Double = 88

                if !filterQuery.isEmpty {
                    let filterLower = filterQuery.lowercased()
                    if filterLower == keyword {
                        matched = true
                        baseScore = 96
                    } else if filterLower.hasPrefix(keyword + " ") {
                        matched = true
                        baseScore = 97
                        commandInput = String(filterQuery.dropFirst(keyword.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else if cmd.title.localizedCaseInsensitiveContains(filterQuery)
                        || record.manifest.name.localizedCaseInsensitiveContains(filterQuery)
                        || keyword.contains(filterLower) {
                        matched = true
                        baseScore = 90
                    }
                }

                guard matched else { continue }
                let itemID = "plugin:\(record.id):\(cmd.id)"
                let stat = usage[itemID]
                let bonus = FuzzyPinyinMatcher.frecencyBonus(useCount: stat?.useCount ?? 0, lastUsedAt: stat?.lastUsedAt)
                let pluginID = record.id
                let commandID = cmd.id
                results.append(CommandPaletteItem(
                    id: itemID,
                    kind: .oneboardAction,
                    title: cmd.title,
                    subtitle: record.manifest.name,
                    badge: L10n.tr("插件"),
                    icon: .symbol(name: cmd.icon ?? record.manifest.icon ?? "puzzlepiece.extension.fill", colorHex: 0x7C3AED),
                    score: baseScore + bonus,
                    fileURL: nil,
                    execute: { [store] in
                        store.recordUsage(itemID: itemID)
                        dismissPalette()
                        Task { @MainActor in
                            if let output = try? await InstalledPluginStore.shared.invokeCommandAsync(pluginID: pluginID, commandID: commandID, input: commandInput),
                               !output.isEmpty {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(output, forType: .string)
                            }
                        }
                    }
                ))
            }
        }
        return results
    }

    func extractTodoPrefix(_ query: String) -> String? {
        let lower = query.lowercased()
        if lower.hasPrefix("todo ") {
            let text = String(query.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        if query.hasPrefix("待办 ") {
            let text = String(query.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    func extractTranslatePrefix(_ query: String) -> String? {
        let lower = query.lowercased()
        if lower.hasPrefix("tr ") {
            let text = String(query.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        if query.hasPrefix("翻译 ") {
            let text = String(query.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    static func extractScreenMemoryPrefix(_ query: String) -> String? {
        let lower = query.lowercased()
        if lower == "mem" || query == "回忆" || query == "回想" || query == "时光机" { return "" }
        if lower.hasPrefix("mem ") {
            return String(query.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if query.hasPrefix("回忆 ") || query.hasPrefix("回想 ") {
            return String(query.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// kb / 知识库 / 关于我 前缀 = 直达个人知识库标签页。
    static func extractKnowledgePrefix(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == "kb" || trimmed == "知识库" || trimmed == "关于我" { return "" }
        if lower.hasPrefix("kb ") {
            return String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.hasPrefix("知识库 ") || trimmed.hasPrefix("关于我 ") {
            return String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// mem: / 问： 前缀 = 直达问答：打开回想窗口后自动提问并生成带证据的答案。
    static func extractDirectAskPrefix(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == "mem:" { return "" }
        if lower.hasPrefix("mem:") {
            return String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.hasPrefix("问：") || trimmed.hasPrefix("问:") {
            return String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    static func extractPortFilter(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == "port" || trimmed == "端口" { return "" }
        if lower.hasPrefix("port ") {
            return String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.hasPrefix("端口 ") {
            return String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.count >= 4, trimmed.count <= 5, let num = Int(trimmed), (1024...65535).contains(num) {
            return trimmed
        }
        return nil
    }


    func extractShellPrefix(_ query: String) -> String? {
        let lower = query.lowercased()
        if lower == "sh" || lower == "cmd" { return "" }
        if lower.hasPrefix("sh ") {
            return String(query.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if lower.hasPrefix("cmd ") {
            return String(query.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }


    nonisolated static func extractClipCommandURL(_ rawQuery: String) -> String? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == "clip" || trimmed == "归档" {
            return ""
        }
        if lower.hasPrefix("clip ") {
            return String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.hasPrefix("归档 ") {
            return String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    nonisolated static func isLanDropCommand(_ rawQuery: String) -> Bool {
        let lower = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "drop" || lower.hasPrefix("drop ")
            || lower == "传手机" || lower == "扫码互传" || lower == "传给手机"
    }

    func extractAskPrefix(_ query: String) -> String? {
        let lower = query.lowercased()
        if lower.hasPrefix("ask ") {
            let text = String(query.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        if query.hasPrefix("? ") || query.hasPrefix("？ ") {
            let text = String(query.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    static func pasteText(_ text: String, into targetApp: NSRunningApplication?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        activateAndSimulatePaste(into: targetApp)
    }

    static func pasteImage(_ data: Data, into targetApp: NSRunningApplication?) {
        guard let image = NSImage(data: data) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        activateAndSimulatePaste(into: targetApp)
    }

    private static func activateAndSimulatePaste(into targetApp: NSRunningApplication?) {
        guard let targetApp, !targetApp.isTerminated else { return }
        targetApp.activate()
        guard PermissionManager.shared.hasAccessibilityPermission else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let source = CGEventSource(stateID: .combinedSessionState)
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
            keyDown?.flags = .maskCommand
            keyDown?.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
                keyUp?.flags = .maskCommand
                keyUp?.post(tap: .cghidEventTap)
            }
        }
    }
}
