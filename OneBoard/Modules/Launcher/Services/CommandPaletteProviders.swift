import AppKit
import Foundation

/// 聚合命令面板的所有数据源：内联工具、待办快建、本机应用、OneBoard 动作、剪贴板、AI 账号、网关与自然文本兜底动作。
@MainActor
final class CommandPaletteProviders {
    private struct IndexedClipboardItem {
        let entry: ClipboardEntry
        let preview: String
        let singleLine: String
        let searchEntry: SearchIndexEntry
    }

    private struct IndexedTemplateItem {
        let template: ClipboardTemplate
        let singleLineContent: String
        let titleEntry: SearchIndexEntry
        let contentEntry: SearchIndexEntry
    }

    private struct IndexedToolItem {
        let id: String
        let title: String
        let symbol: String
        let titleEntry: SearchIndexEntry
        let idEntry: SearchIndexEntry
    }

    private let appIndex: InstalledAppIndex
    private let store: LauncherStore
    private let clipboardRepository: ClipboardRepository
    private let templateStore: ClipboardTemplateStore
    private var cachedClipboardItems: [IndexedClipboardItem] = []
    private var cachedTemplateItems: [IndexedTemplateItem] = []
    private var cachedToolItems: [IndexedToolItem] = []
    private var lastClipboardRefresh: Date = .distantPast
    private var screenMemoryAppIcons: [String: NSImage] = [:]

    init(
        appIndex: InstalledAppIndex? = nil,
        store: LauncherStore? = nil,
        clipboardRepository: ClipboardRepository = ClipboardRepository(),
        templateStore: ClipboardTemplateStore = ClipboardTemplateStore()
    ) {
        self.appIndex = appIndex ?? .shared
        self.store = store ?? .shared
        self.clipboardRepository = clipboardRepository
        self.templateStore = templateStore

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
        async let entriesTask = try? clipboardRepository.fetchAll(limit: 40)
        async let templatesTask = try? templateStore.all()
        let rawEntries = (await entriesTask) ?? []
        let rawTemplates = (await templatesTask) ?? []

        let (indexedEntries, indexedTemplates) = await Task.detached(priority: .utility) {
            let entries: [IndexedClipboardItem] = rawEntries.compactMap { entry in
                let preview = (entry.searchableText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !preview.isEmpty else { return nil }
                let singleLine = preview.replacingOccurrences(of: "\n", with: " ")
                return IndexedClipboardItem(
                    entry: entry,
                    preview: preview,
                    singleLine: singleLine,
                    searchEntry: SearchIndexEntry(text: preview)
                )
            }
            let templates: [IndexedTemplateItem] = rawTemplates.map { template in
                IndexedTemplateItem(
                    template: template,
                    singleLineContent: template.content.replacingOccurrences(of: "\n", with: " "),
                    titleEntry: SearchIndexEntry(text: template.title),
                    contentEntry: SearchIndexEntry(text: template.content)
                )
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

        // 2. todo / 待办 快速创建
        if let todoText = extractTodoPrefix(trimmed) {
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
                    TodoListViewModel.shared.addTodo(text: todoText, showsFeedback: true)
                    dismissPalette()
                }
            ))
        }

        // 2.2 mem / 回忆 / 回想 快捷入口
        if let memQuery = Self.extractScreenMemoryPrefix(trimmed) {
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
        if let kbQuery = Self.extractKnowledgePrefix(trimmed) {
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
        if let askQuery = Self.extractDirectAskPrefix(trimmed) {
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
        if trimmed.lowercased().hasPrefix("step") || trimmed.contains("步骤") {
            let recording = StepGuideRecorder.shared.isRecording
            items.append(CommandPaletteItem(
                id: "stepGuide.toggle",
                kind: .oneboardAction,
                title: recording ? L10n.tr("停止步骤指南录制并编辑导出") : L10n.tr("开始录制带标注的操作步骤指南"),
                subtitle: L10n.tr("自动捕获点击与控件名称，一键导出 Markdown / 图文 PDF"),
                badge: L10n.tr("步骤指南"),
                icon: .symbol(name: "list.number", colorHex: recording ? 0xDC2626 : 0x2563EB),
                score: 985,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    if recording {
                        StepGuideRecorder.shared.stopRecordingAndOpenEditor()
                    } else {
                        StepGuideRecorder.shared.startRecording()
                    }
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
        if let translateText = extractTranslatePrefix(trimmed) {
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
                    TranslationPanelWindowManager.shared.show(sourceText: translateText)
                }
            ))
        }
        if let askText = extractAskPrefix(trimmed) {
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
                    TextToolsWindowManager.shared.show(tool: .polish, text: askText, autoRun: true)
                }
            ))
        }

        // 3. 本机应用（使用原生图标，不展示运行状态）
        let appItems = buildAppItems(query: trimmed, usage: usage, dismissPalette: dismissPalette)
        items.append(contentsOf: appItems)

        // 4. OneBoard 工具动作
        items.append(contentsOf: buildOneBoardActionItems(query: trimmed, usage: usage, dismissPalette: dismissPalette, openLaunchpad: openLaunchpad))

        // 5. AI 账号 / 供应商切换（已按要求在 Command+Space 搜索中屏蔽剪贴板与截图记录）
        items.append(contentsOf: buildAIItems(query: trimmed, usage: usage, dismissPalette: dismissPalette))

        // 7. 网关方案切换
        items.append(contentsOf: buildGatewayItems(query: trimmed, usage: usage, dismissPalette: dismissPalette))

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

    private func buildEmptyStateItems(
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

        for action in defaultActions {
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

    // MARK: - Providers

    private func buildFileItems(
        fileResults: [SpotlightFileEntry],
        isPureFileMode: Bool,
        usage: [String: LauncherUsageRecord],
        fileIconProvider: ((SpotlightFileEntry) -> NSImage)?,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        var results: [CommandPaletteItem] = []
        results.reserveCapacity(fileResults.count)

        for (index, entry) in fileResults.enumerated() {
            let itemID = "file:\(entry.url.path)"
            let stat = usage[itemID]
            let frecency = FuzzyPinyinMatcher.frecencyBonus(
                useCount: stat?.useCount ?? 0,
                lastUsedAt: stat?.lastUsedAt
            )
            let baseOrderScore = max(50.0, 95.0 - Double(index) * 1.5)
            let score: Double = isPureFileMode
                ? baseOrderScore + frecency
                : min(82.0, baseOrderScore * 0.72) + min(8.0, frecency * 0.3)

            let iconImage = fileIconProvider?(entry) ?? NSWorkspace.shared.icon(forFile: entry.url.path)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .file,
                title: entry.displayName,
                subtitle: entry.relativePath,
                badge: entry.typeBadge,
                icon: .appIcon(iconImage),
                score: score,
                fileURL: entry.url,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    NSWorkspace.shared.open(entry.url)
                }
            ))
        }

        if isPureFileMode {
            results.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
        return results
    }

    private func buildAppItems(
        query: String,
        usage: [String: LauncherUsageRecord],
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        var results: [CommandPaletteItem] = []
        for app in appIndex.apps {
            let rawScore = FuzzyPinyinMatcher.matchScore(query: query, against: [app.searchEntry, app.englishSearchEntry])
            guard rawScore > 0 else { continue }
            let itemID = "app:\(app.bundleID)"
            let stat = usage[itemID]
            let score = FuzzyPinyinMatcher.combinedScore(
                matchScore: rawScore,
                useCount: stat?.useCount ?? 0,
                lastUsedAt: stat?.lastUsedAt
            )
            let icon = appIndex.icon(for: app.appURL)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .app,
                title: app.localizedName,
                subtitle: app.englishName == app.localizedName ? "" : app.englishName,
                badge: CommandPaletteItemKind.app.badgeTitle,
                icon: .appIcon(icon),
                score: score,
                fileURL: app.appURL,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    NSWorkspace.shared.open(app.appURL)
                }
            ))
        }
        return results
    }

    private func buildOneBoardActionItems(
        query: String,
        usage: [String: LauncherUsageRecord],
        dismissPalette: @escaping @MainActor () -> Void,
        openLaunchpad: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        var results: [CommandPaletteItem] = []
        for tool in cachedToolItems {
            let rawScore = FuzzyPinyinMatcher.matchScore(query: query, against: [tool.titleEntry, tool.idEntry])
            guard rawScore > 0 else { continue }
            let itemID = "action:\(tool.id)"
            let stat = usage[itemID]
            let score = FuzzyPinyinMatcher.combinedScore(
                matchScore: rawScore,
                useCount: stat?.useCount ?? 0,
                lastUsedAt: stat?.lastUsedAt
            )
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .oneboardAction,
                title: tool.title,
                subtitle: "OneBoard",
                badge: CommandPaletteItemKind.oneboardAction.badgeTitle,
                icon: .symbol(name: tool.symbol, colorHex: 0x385CE0),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    if tool.id == "launchpad" {
                        openLaunchpad()
                    } else if tool.id == "settings" {
                        SettingsWindowManager.shared.show()
                    } else {
                        QuickLaunchBindings.run(QuickLaunchBinding(kind: "tool", target: tool.id, title: tool.title))
                    }
                }
            ))
        }
        return results
    }

    private func buildClipboardItems(
        query: String,
        previousFrontmostApp: NSRunningApplication?,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let lower = query.lowercased()
        let isPrefix = lower.hasPrefix("cb ") || lower == "cb"
        let effectiveQuery = isPrefix ? String(query.dropFirst(min(query.count, 3))).trimmingCharacters(in: .whitespacesAndNewlines) : query

        var results: [CommandPaletteItem] = []
        for item in cachedTemplateItems.prefix(15) {
            let template = item.template
            let score: Double
            if isPrefix && effectiveQuery.isEmpty {
                score = 86
            } else {
                let raw = FuzzyPinyinMatcher.matchScore(
                    query: effectiveQuery,
                    against: [item.titleEntry, item.contentEntry]
                )
                guard raw > 0 else { continue }
                score = isPrefix ? raw + 25 : raw * 0.85
            }
            results.append(CommandPaletteItem(
                id: "tpl:\(template.id)",
                kind: .clipboard,
                title: template.title,
                subtitle: item.singleLineContent,
                badge: L10n.tr("模板"),
                icon: .symbol(name: "star.fill", colorHex: 0xD97706),
                score: score,
                fileURL: nil,
                execute: {
                    let rendered = (try? template.render(values: [:])) ?? template.content
                    dismissPalette()
                    Self.pasteText(rendered, into: previousFrontmostApp)
                }
            ))
        }

        for item in cachedClipboardItems.prefix(30) {
            let score: Double
            if isPrefix && effectiveQuery.isEmpty {
                score = 84
            } else {
                let raw = FuzzyPinyinMatcher.matchScore(query: effectiveQuery, against: [item.searchEntry])
                guard raw > 0 else { continue }
                score = isPrefix ? raw + 20 : raw * 0.8
            }
            let isImage = item.entry.isImage
            results.append(CommandPaletteItem(
                id: "clip:\(item.entry.id ?? 0):\(item.singleLine.prefix(20))",
                kind: .clipboard,
                title: String(item.singleLine.prefix(80)),
                subtitle: isImage ? L10n.tr("回车粘贴原图到原应用") : L10n.tr("回车粘贴到原应用"),
                badge: isImage ? L10n.tr("图片 OCR") : CommandPaletteItemKind.clipboard.badgeTitle,
                icon: .symbol(name: isImage ? "photo.fill" : "doc.on.clipboard.fill", colorHex: isImage ? 0x0EA5E9 : 0x4F46E5),
                score: score,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    if isImage {
                        let imageData = ClipboardRepository().resolveDataSync(for: item.entry)
                        Self.pasteImage(imageData, into: previousFrontmostApp)
                    } else {
                        Self.pasteText(item.preview, into: previousFrontmostApp)
                    }
                }
            ))
        }
        return results
    }

    private func buildAIItems(
        query: String,
        usage: [String: LauncherUsageRecord],
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let lower = query.lowercased()
        let isPrefix = lower == "ai" || lower.hasPrefix("ai ")
        let effectiveQuery = isPrefix ? String(query.dropFirst(min(query.count, 3))).trimmingCharacters(in: .whitespacesAndNewlines) : query

        var results: [CommandPaletteItem] = []

        func match(_ texts: [String]) -> Double? {
            if isPrefix && effectiveQuery.isEmpty { return 88 }
            let raw = FuzzyPinyinMatcher.matchScore(query: effectiveQuery, against: texts.map { SearchIndexEntry(text: $0) })
            guard raw > 0 else { return nil }
            return isPrefix ? raw + 20 : raw
        }

        for profile in AIModelSwitcherViewModel.shared.profiles {
            guard let raw = match([profile.title, profile.client.title, profile.model, "ai", "model"]) else { continue }
            let itemID = "ai.profile:\(profile.id.uuidString)"
            let score = FuzzyPinyinMatcher.combinedScore(matchScore: raw, useCount: usage[itemID]?.useCount ?? 0, lastUsedAt: usage[itemID]?.lastUsedAt)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .aiAccount,
                title: L10n.format("切换 AI 供应商：%@", profile.title),
                subtitle: "\(profile.client.title) · \(profile.model)",
                badge: CommandPaletteItemKind.aiAccount.badgeTitle,
                icon: .symbol(name: "sparkles", colorHex: 0x059669),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    Task { @MainActor in _ = await AIModelSwitcherViewModel.shared.switchProfile(id: profile.id) }
                }
            ))
        }

        for account in CodexAccountViewModel.shared.profiles {
            let activeTag = CodexAccountViewModel.shared.activeAccountID == account.id ? L10n.tr("当前使用中") : L10n.tr("点击切换")
            let accountEmail = account.email ?? account.title
            guard let raw = match([account.title, accountEmail, "codex", "chatgpt", "ai"]) else { continue }
            let itemID = "ai.codex:\(account.id.uuidString)"
            let score = FuzzyPinyinMatcher.combinedScore(matchScore: raw, useCount: usage[itemID]?.useCount ?? 0, lastUsedAt: usage[itemID]?.lastUsedAt)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .aiAccount,
                title: "Codex · \(accountEmail)",
                subtitle: activeTag,
                badge: "Codex",
                icon: .symbol(name: "terminal.fill", colorHex: 0x10B981),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    Task { @MainActor in _ = await CodexAccountViewModel.shared.requestSwitch(id: account.id) }
                }
            ))
        }

        for account in GeminiAccountViewModel.shared.profiles {
            let activeTag = GeminiAccountViewModel.shared.activeAccountID == account.id ? L10n.tr("当前使用中") : L10n.tr("点击切换")
            guard let raw = match([account.title, account.email, "gemini", "antigravity", "agy", "ai"]) else { continue }
            let itemID = "ai.gemini:\(account.id.uuidString)"
            let score = FuzzyPinyinMatcher.combinedScore(matchScore: raw, useCount: usage[itemID]?.useCount ?? 0, lastUsedAt: usage[itemID]?.lastUsedAt)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .aiAccount,
                title: "Antigravity / Gemini · \(account.email.isEmpty ? account.title : account.email)",
                subtitle: activeTag,
                badge: "Gemini",
                icon: .symbol(name: "sparkles", colorHex: 0x2563EB),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    Task { @MainActor in _ = await GeminiAccountViewModel.shared.switchAccount(id: account.id) }
                }
            ))
        }

        for account in WorkBuddyAccountViewModel.shared.profiles {
            let activeTag = WorkBuddyAccountViewModel.shared.activeAccountID == account.id ? L10n.tr("当前使用中") : L10n.tr("点击切换")
            guard let raw = match([account.title, account.email ?? "", account.uid ?? "", "workbuddy", "ai"]) else { continue }
            let itemID = "ai.workbuddy:\(account.id.uuidString)"
            let score = FuzzyPinyinMatcher.combinedScore(matchScore: raw, useCount: usage[itemID]?.useCount ?? 0, lastUsedAt: usage[itemID]?.lastUsedAt)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .aiAccount,
                title: "WorkBuddy · \(account.title)",
                subtitle: activeTag,
                badge: "WorkBuddy",
                icon: .symbol(name: "person.crop.circle.fill", colorHex: 0x0D9488),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    Task { @MainActor in _ = await WorkBuddyAccountViewModel.shared.switchAccount(id: account.id) }
                }
            ))
        }

        return results
    }

    private func buildGatewayItems(
        query: String,
        usage: [String: LauncherUsageRecord],
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let lower = query.lowercased()
        let isPrefix = lower == "gw" || lower.hasPrefix("gw ")
        let effectiveQuery = isPrefix ? String(query.dropFirst(min(query.count, 3))).trimmingCharacters(in: .whitespacesAndNewlines) : query

        var results: [CommandPaletteItem] = []
        let activeID = GatewayViewModel.shared.activeProfile?.id
        for profile in GatewayViewModel.shared.profiles {
            let rawScore: Double
            if isPrefix && effectiveQuery.isEmpty {
                rawScore = 88
            } else {
                let raw = FuzzyPinyinMatcher.matchScore(
                    query: effectiveQuery,
                    against: [SearchIndexEntry(text: profile.title), SearchIndexEntry(text: "网关 gateway \(profile.gateway)")]
                )
                guard raw > 0 else { continue }
                rawScore = isPrefix ? raw + 20 : raw
            }
            let itemID = "gw:\(profile.id.uuidString)"
            let score = FuzzyPinyinMatcher.combinedScore(matchScore: rawScore, useCount: usage[itemID]?.useCount ?? 0, lastUsedAt: usage[itemID]?.lastUsedAt)
            let isCurrent = profile.id == activeID
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .gateway,
                title: L10n.format("切换网关：%@", profile.title),
                subtitle: isCurrent ? L10n.tr("当前已激活") : (profile.gateway.isEmpty ? L10n.tr("系统默认 DHCP") : profile.gateway),
                badge: CommandPaletteItemKind.gateway.badgeTitle,
                icon: .symbol(name: "network", colorHex: 0x0891B2),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    GatewayViewModel.shared.switchGateway(to: profile)
                }
            ))
        }
        return results
    }

    // MARK: - Fallback Actions（翻译 → 用 AI 润色/问答 → 添加到待办 → 浏览器搜索）

    private func buildFallbackItems(
        query: String,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        [
            CommandPaletteItem(
                id: "fallback.translate",
                kind: .fallback,
                title: L10n.format("翻译「%@」", query),
                subtitle: L10n.tr("使用 OneBoard 翻译"),
                badge: L10n.tr("翻译"),
                icon: .symbol(name: "character.bubble.fill", colorHex: 0x0D9488),
                score: 40,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    TranslationPanelWindowManager.shared.show(sourceText: query)
                }
            ),
            CommandPaletteItem(
                id: "fallback.ai",
                kind: .fallback,
                title: L10n.format("用 AI 润色 / 问答「%@」", query),
                subtitle: L10n.tr("发送到 OneBoard 文本工具"),
                badge: "AI",
                icon: .symbol(name: "wand.and.stars", colorHex: 0x6366F1),
                score: 30,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    TextToolsWindowManager.shared.show(tool: .polish, text: query, autoRun: true)
                }
            ),
            CommandPaletteItem(
                id: "fallback.todo",
                kind: .fallback,
                title: L10n.format("添加到待办「%@」", query),
                subtitle: L10n.tr("立即记为新待办"),
                badge: L10n.tr("待办"),
                icon: .symbol(name: "plus.circle.fill", colorHex: 0x16A34A),
                score: 20,
                fileURL: nil,
                execute: {
                    TodoListViewModel.shared.addTodo(text: query, showsFeedback: true)
                    dismissPalette()
                }
            ),
            CommandPaletteItem(
                id: "fallback.web",
                kind: .fallback,
                title: L10n.format("使用默认浏览器搜索「%@」", query),
                subtitle: L10n.tr("调用系统默认搜索引擎"),
                badge: L10n.tr("网页搜索"),
                icon: .symbol(name: "safari.fill", colorHex: 0x2563EB),
                score: 10,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    Self.performSystemWebSearch(query)
                }
            ),
        ]
    }

    private static func performSystemWebSearch(_ query: String) {
        let pb = NSPasteboard.withUniqueName()
        pb.declareTypes([.string], owner: nil)
        pb.setString(query, forType: .string)
        if NSPerformService("Search With %WebSearchProvider@", pb) {
            return
        }
        if let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "https://www.google.com/search?q=\(encoded)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func extractTodoPrefix(_ query: String) -> String? {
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

    private func extractTranslatePrefix(_ query: String) -> String? {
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

    private func buildPortProcessItems(
        ports: [ListeningPortProcess],
        query: String,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let lower = query.lowercased()
        let isExplicitPrefix = lower == "port" || lower.hasPrefix("port ") || query == "端口" || query.hasPrefix("端口 ")
        let baseScore: Double = isExplicitPrefix ? 990 : 88
        return ports.prefix(12).enumerated().map { idx, entry in
            let protectedTag = entry.isProtected ? " · " + L10n.tr("受保护") : ""
            let subtitle = "PID \(entry.pid)\(protectedTag) · \(entry.command)"
            return CommandPaletteItem(
                id: "port.\(entry.pid).\(entry.port)",
                kind: .inlineTool,
                title: ":\(entry.port)  \(entry.processName)",
                subtitle: subtitle,
                badge: entry.isProtected ? L10n.tr("受保护") : L10n.tr("端口"),
                icon: .symbol(name: "network.badge.shield.half.filled", colorHex: entry.isProtected ? 0xD97706 : 0x2563EB),
                score: baseScore - Double(idx),
                fileURL: entry.cwd.isEmpty ? nil : URL(fileURLWithPath: entry.cwd),
                execute: {
                    dismissPalette()
                    PortInspectorService.presentActionDialog(for: entry)
                }
            )
        }
    }

    // MARK: - Screen Memory & Knowledge Base Inline Results

    /// 显式前缀命令、端口查询与短词不参与画面召回，避免干扰原有命中。
    static func shouldSearchScreenMemoryInline(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        if extractScreenMemoryPrefix(trimmed) != nil { return false }
        if extractKnowledgePrefix(trimmed) != nil { return false }
        if extractDirectAskPrefix(trimmed) != nil { return false }
        if extractPortFilter(trimmed) != nil { return false }
        if trimmed.hasPrefix("?") || trimmed.hasPrefix("？") { return false }

        let lower = trimmed.lowercased()
        let reservedPrefixes = ["todo ", "待办 ", "tr ", "翻译 ", "sh ", "cmd ", "cb ", "ai ", "gw ", "f ", "step", "步骤"]
        if reservedPrefixes.contains(where: { lower.hasPrefix($0) }) { return false }
        if ["ai", "gw", "cb", "sh", "cmd"].contains(lower) { return false }
        return true
    }

    /// 判断输入是否为自然语言问句或时间回溯提问（如「wine怎么用」「刚才和谁聊过天」）。
    static func isQuestionQuery(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return false }
        if trimmed.hasSuffix("?") || trimmed.hasSuffix("？") { return true }

        let cnMarkers = [
            "怎么", "怎样", "如何", "为什么", "为啥", "什么", "哪里", "哪儿", "哪个", "哪些",
            "谁", "多少", "有没有", "是不是", "能不能", "吗", "呢",
            "刚才", "昨天", "前天", "上周", "上个月"
        ]
        if cnMarkers.contains(where: { trimmed.contains($0) }) { return true }

        let lower = trimmed.lowercased()
        let enPrefixes = ["how ", "what ", "why ", "where ", "when ", "who "]
        return enPrefixes.contains(where: { lower.hasPrefix($0) })
    }

    private func buildRecallSectionItems(
        query: String,
        isQuestion: Bool,
        canInlineRecall: Bool,
        facts: [ScreenMemoryFactRecord],
        hits: [ScreenMemorySearchHit],
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let keywords = ScreenMemoryQueryParser.parse(query).keywords
        let filteredHits = Self.filterAndRankInlineMemoryHits(
            hits,
            rawQuery: query,
            keywords: keywords,
            isQuestion: isQuestion
        )
        let factLimit = 2
        let memoryLimit = isQuestion ? 2 : 3

        var results: [CommandPaletteItem] = []

        if isQuestion && canInlineRecall {
            let linkedCount = facts.count + filteredHits.count
            let askSubtitle = linkedCount > 0
                ? L10n.format("已关联 %@ 条记忆 · 回车直接回答", String(linkedCount))
                : L10n.tr("结合知识库、文件与画面直接生成答案")
            results.append(CommandPaletteItem(
                id: "screenMemory.askInline",
                kind: .screenMemory,
                title: L10n.format("直接问回想「%@」", query),
                subtitle: askSubtitle,
                badge: L10n.tr("回想问答"),
                icon: .symbol(name: "sparkles", colorHex: 0x4F46E5),
                score: 92,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    ScreenMemoryWindowManager.shared.show(initialQuery: query, autoAsk: true)
                },
                sectionHeader: L10n.tr("回想问答")
            ))
        }

        let factItems = buildKnowledgeFactItems(
            facts: Array(facts.prefix(factLimit)),
            totalCount: facts.count,
            query: query,
            dismissPalette: dismissPalette
        )
        results.append(contentsOf: factItems)

        let memoryItems = buildScreenMemoryItems(
            hits: Array(filteredHits.prefix(memoryLimit)),
            totalCount: filteredHits.count,
            rawHitCount: hits.count,
            keywords: keywords,
            query: query,
            includeBottomAskRow: !isQuestion,
            dismissPalette: dismissPalette
        )
        results.append(contentsOf: memoryItems)
        return results
    }

    /// 过滤弱匹配噪音并按直达价值排序：文件记忆 > 剪贴板记忆 > 画面记忆。
    /// 问句模式下隐藏零碎画面记忆（交由后台问答 RAG 使用），只保留高置信度文件/剪贴板直达；
    /// 连续短语查询（如「物理常数」）要求完整短语或高占比 bigram 命中，剔除只命中单个子词（如仅含「物理」）的无效截图。
    private static func filterAndRankInlineMemoryHits(
        _ hits: [ScreenMemorySearchHit],
        rawQuery: String,
        keywords: [String],
        isQuestion: Bool
    ) -> [ScreenMemorySearchHit] {
        guard !hits.isEmpty else { return [] }
        let trimmedPhrase = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let isContiguousPhrase = trimmedPhrase.count >= 3 && !trimmedPhrase.contains(where: \.isWhitespace)

        func haystack(for hit: ScreenMemorySearchHit) -> String {
            [
                hit.matchedSnippet ?? "",
                hit.frame.windowTitle,
                hit.frame.urlOrPath ?? "",
                hit.frame.ocrText ?? "",
                hit.sessionSummary ?? ""
            ].joined(separator: " ")
        }

        let candidates = hits.filter { hit in
            // Command+Space 搜索只保留文件记忆（sourceType == 1），屏蔽画面截图与剪贴板记录。
            guard hit.frame.sourceType == 1 else {
                return false
            }
            guard !keywords.isEmpty || !trimmedPhrase.isEmpty else { return true }
            let text = haystack(for: hit)
            if !trimmedPhrase.isEmpty && text.localizedCaseInsensitiveContains(trimmedPhrase) {
                return true
            }
            guard !keywords.isEmpty else { return false }
            let matchedCount = keywords.filter { text.localizedCaseInsensitiveContains($0) }.count
            if isContiguousPhrase && keywords.count >= 2 {
                // 连续复合词（如「物理常数」被切为 3 个 bigram）：禁止仅靠 1 个子词蒙混过关
                let minRequired = hit.frame.sourceType == 0
                    ? max(2, (keywords.count * 2 + 2) / 3)
                    : max(2, (keywords.count + 1) / 2)
                return matchedCount >= minRequired
            }
            return matchedCount >= 1
        }
        return candidates.sorted { lhs, rhs in
            let lExact = !trimmedPhrase.isEmpty && haystack(for: lhs).localizedCaseInsensitiveContains(trimmedPhrase)
            let rExact = !trimmedPhrase.isEmpty && haystack(for: rhs).localizedCaseInsensitiveContains(trimmedPhrase)
            if lExact != rExact { return lExact }
            let lp = memorySourcePriority(lhs.frame.sourceType)
            let rp = memorySourcePriority(rhs.frame.sourceType)
            if lp != rp { return lp > rp }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.frame.capturedAt > rhs.frame.capturedAt
        }
    }

    private static func memorySourcePriority(_ sourceType: Int) -> Int {
        switch sourceType {
        case 1: return 3 // 文件记忆
        case 2: return 2 // 剪贴板记忆
        default: return 1 // 画面记忆
        }
    }

    private func buildKnowledgeFactItems(
        facts: [ScreenMemoryFactRecord],
        totalCount: Int,
        query: String,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        guard !facts.isEmpty else { return [] }
        return facts.enumerated().map { index, fact in
            let cat = fact.categoryEnum
            return CommandPaletteItem(
                id: "screenMemory.fact.\(fact.id)",
                kind: .screenMemory,
                title: "\(fact.subject)：\(fact.fact)",
                subtitle: L10n.format("%@ · 印证 %@ 次", L10n.tr(cat.displayName), String(fact.evidenceCount)),
                badge: L10n.tr("个人知识"),
                icon: .symbol(name: cat.symbolName, colorHex: 0x7C3AED),
                score: 89 - Double(index) * 0.4,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    ScreenMemoryWindowManager.shared.show(initialQuery: query, initialTab: .knowledge)
                },
                sectionHeader: index == 0 ? L10n.format("个人知识库 · 命中 %@ 条", String(totalCount)) : nil
            )
        }
    }

    private func buildScreenMemoryItems(
        hits: [ScreenMemorySearchHit],
        totalCount: Int,
        rawHitCount: Int,
        keywords: [String],
        query: String,
        includeBottomAskRow: Bool,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        guard !hits.isEmpty || (includeBottomAskRow && rawHitCount > 0) else { return [] }
        var results: [CommandPaletteItem] = []

        for (index, hit) in hits.enumerated() {
            let frame = hit.frame
            let timeLabel = Self.screenMemoryTimeLabel(frame.capturedAt)
            let snippet = Self.screenMemorySnippet(for: hit, keywords: keywords)
            let imageURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(frame.imageRelPath)
            let hasImage = !frame.imageRelPath.isEmpty && FileManager.default.fileExists(atPath: imageURL.path)
            let localFileURL: URL? = (frame.sourceType == 1 && frame.urlOrPath.map { FileManager.default.fileExists(atPath: $0) } == true)
                ? URL(fileURLWithPath: frame.urlOrPath!)
                : nil
            let (title, subtitle) = Self.screenMemoryDisplayTitleAndSubtitle(
                frame: frame,
                timeLabel: timeLabel,
                snippet: snippet
            )
            let badgeText: String
            let fallbackIcon: CommandPaletteIcon
            switch frame.sourceType {
            case 1:
                badgeText = L10n.tr("文件记忆")
                fallbackIcon = .symbol(name: "doc.text.fill", colorHex: 0x2563EB)
            case 2:
                badgeText = L10n.tr("剪贴板记忆")
                fallbackIcon = .symbol(name: "doc.on.clipboard.fill", colorHex: 0x0D9488)
            default:
                badgeText = L10n.tr("画面记忆")
                fallbackIcon = screenMemoryIcon(forBundleID: frame.appBundleID)
                    .map { CommandPaletteIcon.appIcon($0) }
                    ?? .symbol(name: "clock.arrow.trianglehead.counterclockwise.rotate.90", colorHex: 0x4F46E5)
            }
            results.append(CommandPaletteItem(
                id: "screenMemory.frame.\(frame.id)",
                kind: .screenMemory,
                title: title,
                subtitle: subtitle,
                badge: badgeText,
                icon: fallbackIcon,
                score: 88 - Double(index) * 0.5,
                fileURL: localFileURL ?? (hasImage ? imageURL : nil),
                execute: {
                    dismissPalette()
                    if let localFileURL {
                        NSWorkspace.shared.open(localFileURL)
                    } else {
                        ScreenMemoryWindowManager.shared.show(initialQuery: query, focusFrameID: frame.id)
                    }
                },
                sectionHeader: index == 0 ? L10n.format("回想记忆 · 命中 %@ 条", String(totalCount)) : nil
            ))
        }

        if includeBottomAskRow && rawHitCount > 0 {
            results.append(CommandPaletteItem(
                id: "screenMemory.showAll",
                kind: .screenMemory,
                title: L10n.format("在回想中查看全部或直接提问（%@ 条）", String(rawHitCount)),
                subtitle: L10n.tr("支持多轮追问、文件筛选与个人知识库"),
                badge: L10n.tr("回想"),
                icon: .symbol(name: "sparkles", colorHex: 0x4F46E5),
                score: 80,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    ScreenMemoryWindowManager.shared.show(initialQuery: query, autoAsk: true)
                },
                sectionHeader: results.isEmpty ? L10n.tr("回想问答") : nil
            ))
        }
        return results
    }

    /// 主标题优先展示实际内容/文件名，副标题展示时间与来源，避免多条剪贴板主标题完全雷同。
    private static func screenMemoryDisplayTitleAndSubtitle(
        frame: ScreenMemoryFrameRecord,
        timeLabel: String,
        snippet: String
    ) -> (title: String, subtitle: String) {
        switch frame.sourceType {
        case 1: // 文件记忆
            let fileName: String = {
                if let path = frame.urlOrPath, !path.isEmpty {
                    return URL(fileURLWithPath: path).lastPathComponent
                }
                return frame.windowTitle.isEmpty ? frame.appName : frame.windowTitle
            }()
            let subtitle = snippet.isEmpty ? timeLabel : "\(timeLabel) · \(snippet)"
            return (fileName, subtitle)
        case 2: // 剪贴板记忆
            let fallbackTitle = frame.windowTitle.isEmpty ? frame.appName : frame.windowTitle
            let title = snippet.isEmpty ? fallbackTitle : snippet
            let source = frame.appName.isEmpty ? L10n.tr("剪贴板") : frame.appName
            return (title, "\(timeLabel) · \(source)")
        default: // 画面记忆
            let appHeader = frame.windowTitle.isEmpty ? frame.appName : "\(frame.appName) · \(frame.windowTitle)"
            if !snippet.isEmpty {
                return (snippet, "\(timeLabel) · \(appHeader)")
            }
            return (appHeader, timeLabel)
        }
    }

    /// 命中片段：优先取 OCR 中包含关键词的那一行，其次回落到后台分析摘要。
    private static func screenMemorySnippet(for hit: ScreenMemorySearchHit, keywords: [String]) -> String {
        if let matched = hit.matchedSnippet {
            return String(matched.prefix(72))
        }
        let ocrLines = (hit.frame.ocrText ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if !keywords.isEmpty,
           let matched = ocrLines.first(where: { line in
               keywords.contains { line.localizedCaseInsensitiveContains($0) }
           }) {
            return String(matched.prefix(72))
        }
        if let summary = hit.sessionSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return String(summary.prefix(72))
        }
        return ocrLines.first.map { String($0.prefix(72)) } ?? ""
    }

    private static func screenMemoryTimeLabel(_ timestamp: TimeInterval) -> String {
        let date = Date(timeIntervalSince1970: timestamp)
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return L10n.format("今天 %@", time) }
        if Calendar.current.isDateInYesterday(date) { return L10n.format("昨天 %@", time) }
        return "\(date.formatted(.dateTime.month().day())) \(time)"
    }

    private func screenMemoryIcon(forBundleID bundleID: String) -> NSImage? {
        if let cached = screenMemoryAppIcons[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        screenMemoryAppIcons[bundleID] = image
        return image
    }

    private func extractShellPrefix(_ query: String) -> String? {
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

    private func buildShellCommandItems(
        query: String,
        previousFrontmostApp: NSRunningApplication?,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let matches = ShellCommandCatalog.search(query)
        var results: [CommandPaletteItem] = matches.enumerated().map { idx, entry in
            let risk = ShellCommandRiskAnalyzer.analyze(entry.command)
            let riskSuffix = risk.reason.isEmpty ? entry.description : "\(entry.description) · \(risk.reason)"
            return CommandPaletteItem(
                id: "shell.tpl.\(entry.id)",
                kind: .inlineTool,
                title: entry.command,
                subtitle: "\(entry.title) — \(riskSuffix)",
                badge: risk.badgeTitle,
                icon: .symbol(name: "terminal.fill", colorHex: risk.colorHex),
                score: 995 - Double(idx),
                fileURL: nil,
                execute: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.command, forType: .string)
                    dismissPalette()
                    // 仅当原应用为终端时粘贴且绝不自动发送回车，把执行确认权留给用户
                    if let app = previousFrontmostApp, ShellCommandRiskAnalyzer.isTerminalApp(app) {
                        Self.pasteText(entry.command, into: app)
                    }
                }
            )
        }

        if !query.isEmpty {
            let directRisk = ShellCommandRiskAnalyzer.analyze(query)
            let aiPrompt = "请针对 macOS zsh 为以下需求生成一行终端命令，并逐项解释每个参数含义与潜在破坏性风险（高危操作请额外给出安全预览命令）：\n\(query)"
            results.append(CommandPaletteItem(
                id: "shell.ai.\(query)",
                kind: .oneboardAction,
                title: L10n.format("AI 生成并解释命令：「%@」", query),
                subtitle: directRisk.level == .safe
                    ? L10n.tr("输出 macOS zsh 单行命令、参数拆解与风险等级")
                    : L10n.format("静态规则提示：%@", directRisk.reason),
                badge: directRisk.level == .danger ? L10n.tr("高危") : "AI Shell",
                icon: .symbol(name: "wand.and.stars", colorHex: directRisk.level == .danger ? 0xDC2626 : 0x6366F1),
                score: matches.isEmpty ? 996 : 970,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    TextToolsWindowManager.shared.show(tool: .polish, text: aiPrompt, autoRun: true)
                }
            ))
        }
        return results
    }

    private func extractAskPrefix(_ query: String) -> String? {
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

    private static func pasteText(_ text: String, into targetApp: NSRunningApplication?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        activateAndSimulatePaste(into: targetApp)
    }

    private static func pasteImage(_ data: Data, into targetApp: NSRunningApplication?) {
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

// MARK: - 终端命令速查库与静态高危风险分析器

enum ShellCommandRiskLevel: String, Sendable, Equatable {
    case safe
    case caution
    case danger
}

struct ShellCommandRiskReport: Sendable, Equatable {
    let level: ShellCommandRiskLevel
    let reason: String

    var badgeTitle: String {
        switch level {
        case .safe: return L10n.tr("安全")
        case .caution: return L10n.tr("需确认")
        case .danger: return L10n.tr("高危")
        }
    }

    var colorHex: UInt32 {
        switch level {
        case .safe: return 0x16A34A
        case .caution: return 0xD97706
        case .danger: return 0xDC2626
        }
    }
}

enum ShellCommandRiskAnalyzer {
    private static let dangerRules: [(pattern: String, reason: String)] = [
        (#"\brm\s+-[a-zA-Z]*[rf][a-zA-Z]*[rf]"#, "递归强制删除文件"),
        (#"\s-delete\b"#, "直接删除匹配文件"),
        (#"\bgit\s+push\b.*(--force|-f\b)"#, "强制推送覆盖远端提交"),
        (#"\bgit\s+reset\s+--hard\b"#, "丢弃未提交改动"),
        (#"\bchmod\s+-R\s+777\b"#, "递归开放全部权限"),
        (#"\b(curl|wget)\b.*\|\s*(sudo\s+)?(ba)?sh\b"#, "管道直接执行远程脚本"),
        (#"\bdd\s+if="#, "底层磁盘块写入"),
        (#"\bkill\s+-9\b"#, "强制终止进程"),
    ]

    private static let cautionRules: [(pattern: String, reason: String)] = [
        (#"\brm\s+"#, "包含删除操作"),
        (#"\bdocker\s+(rm|rmi|system\s+prune)\b"#, "清理 Docker 资源"),
        (#"\bsed\s+-i\b"#, "原地修改文件内容"),
        (#"\bsudo\s+"#, "需要管理员权限"),
    ]

    static func analyze(_ command: String) -> ShellCommandRiskReport {
        for rule in dangerRules where command.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return ShellCommandRiskReport(level: .danger, reason: L10n.tr(rule.reason))
        }
        for rule in cautionRules where command.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return ShellCommandRiskReport(level: .caution, reason: L10n.tr(rule.reason))
        }
        return ShellCommandRiskReport(level: .safe, reason: "")
    }

    static func isTerminalApp(_ app: NSRunningApplication) -> Bool {
        guard let bid = app.bundleIdentifier?.lowercased() else { return false }
        let known = [
            "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable",
            "com.mitchellh.ghostty", "org.alacritty", "com.github.wez.wezterm",
            "com.microsoft.vscode", "com.todesktop.230313mzl4w4u92",
        ]
        return known.contains(bid)
    }
}

struct ShellCommandEntry: Sendable {
    let id: String
    let title: String
    let command: String
    let description: String
    let keywords: String
}

enum ShellCommandCatalog {
    static let builtIn: [ShellCommandEntry] = [
        .init(id: "lsof.port", title: "查看端口占用", command: "lsof -i :3000", description: "排查本地 3000 端口监听进程", keywords: "port lsof 端口 占用"),
        .init(id: "find.large", title: "查找大文件（安全预览）", command: "find . -type f -size +100M -print", description: "列出当前目录大于 100MB 的文件", keywords: "find size 大文件 空间"),
        .init(id: "du.top", title: "统计目录体积排行", command: "du -sh * | sort -hr | head -n 20", description: "按体积倒序查看前 20 项", keywords: "du sort 体积 磁盘"),
        .init(id: "tar.gz", title: "打包压缩 tar.gz", command: "tar -czvf archive.tar.gz ./folder", description: "创建 gzip 归档包", keywords: "tar 压缩 打包 gz"),
        .init(id: "tar.xz", title: "高压缩 tar.xz", command: "tar -cJvf archive.tar.xz ./folder", description: "使用 LZMA 高压缩率打包", keywords: "tar xz lzma 高压缩"),
        .init(id: "git.log", title: "简洁 Git 提交图", command: "git log --oneline --graph --decorate -n 20", description: "查看最近 20 条分支提交历史", keywords: "git log graph 分支"),
        .init(id: "git.undo", title: "撤销最近一次提交（保留改动）", command: "git reset --soft HEAD~1", description: "回退提交但保留工作区与暂存区", keywords: "git reset soft 撤销"),
        .init(id: "git.stash", title: "暂存当前改动", command: "git stash push -u -m \"wip\"", description: "包含未跟踪文件一起暂存", keywords: "git stash 暂存"),
        .init(id: "docker.ps", title: "查看运行中容器", command: "docker ps --format \"table {{.Names}}\\t{{.Status}}\\t{{.Ports}}\"", description: "精简列出容器名、状态与端口", keywords: "docker ps 容器"),
        .init(id: "docker.prune", title: "清理无用 Docker 镜像与缓存", command: "docker system prune -af", description: "释放悬空镜像与构建缓存", keywords: "docker prune 清理"),
        .init(id: "ssh.tunnel", title: "SSH 本地端口转发", command: "ssh -N -L 8080:127.0.0.1:80 user@host", description: "将远端 80 端口映射到本地 8080", keywords: "ssh tunnel 转发 隧道"),
        .init(id: "rsync.copy", title: "断点续传同步目录", command: "rsync -avh --progress ./src/ ./dest/", description: "增量同步并显示传输进度", keywords: "rsync 同步 复制"),
    ]

    static func search(_ query: String) -> [ShellCommandEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return Array(builtIn.prefix(8)) }
        return builtIn.filter { entry in
            entry.title.lowercased().contains(trimmed)
                || entry.command.lowercased().contains(trimmed)
                || entry.description.lowercased().contains(trimmed)
                || entry.keywords.lowercased().contains(trimmed)
        }
    }
}
