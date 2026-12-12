import AppKit
import Foundation
import OneBoardCore

extension CommandPaletteProviders {
    // MARK: - Providers

    func buildFileItems(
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

    func buildAppItems(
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

    func buildOneBoardActionItems(
        query: String,
        usage: [String: LauncherUsageRecord],
        dismissPalette: @escaping @MainActor () -> Void,
        openLaunchpad: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        var results: [CommandPaletteItem] = []
        for tool in cachedToolItems where QuickLaunchBindings.isToolEnabled(tool.id) {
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

    func buildClipboardItems(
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

    func buildAIItems(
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

    func buildGatewayItems(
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

    func buildFallbackItems(
        query: String,
        dismissPalette: @escaping @MainActor () -> Void
    ) -> [CommandPaletteItem] {
        let plugins = FeaturePluginRegistry.shared
        var results: [CommandPaletteItem] = []
        if plugins.isEnabled(OneBoardPluginID.translation) {
            results.append(CommandPaletteItem(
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
            ))
        }
        if plugins.isEnabled(OneBoardPluginID.textTools) {
            results.append(CommandPaletteItem(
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
            ))
        }
        if plugins.isEnabled(OneBoardPluginID.todo) {
            results.append(CommandPaletteItem(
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
            ))
        }
        results.append(CommandPaletteItem(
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
        ))
        return results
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


    func buildPortProcessItems(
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


    func buildShellCommandItems(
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

        if !query.isEmpty, FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.textTools) {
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

}
