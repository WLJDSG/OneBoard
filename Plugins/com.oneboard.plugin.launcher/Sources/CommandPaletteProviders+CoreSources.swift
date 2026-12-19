import AppKit
import Foundation

struct ListeningPortProcess: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(pid):\(port)" }
    let port: Int
    let pid: Int32
    let processName: String
    let listenAddress: String
    let user: String
    let command: String
    let cwd: String
    let isProtected: Bool
}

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
                id: "tpl:\(item.id)",
                kind: .clipboard,
                title: item.title,
                subtitle: item.singleLineContent,
                badge: L10n.tr("模板"),
                icon: .symbol(name: "star.fill", colorHex: 0xD97706),
                score: score,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    Self.pasteText(item.content, into: previousFrontmostApp)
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
            let isImage = item.isImage
            results.append(CommandPaletteItem(
                id: "clip:\(item.id):\(item.singleLine.prefix(20))",
                kind: .clipboard,
                title: String(item.singleLine.prefix(80)),
                subtitle: isImage ? L10n.tr("回车粘贴原图到原应用") : L10n.tr("回车粘贴到原应用"),
                badge: isImage ? L10n.tr("图片 OCR") : CommandPaletteItemKind.clipboard.badgeTitle,
                icon: .symbol(name: isImage ? "photo.fill" : "doc.on.clipboard.fill", colorHex: isImage ? 0x0EA5E9 : 0x4F46E5),
                score: score,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    if item.id > 0 {
                        _ = InstalledPluginStore.shared.performAction(
                            forPluginID: OneBoardPluginID.clipboard,
                            action: "pasteEntry",
                            payloadJSON: "{\"id\":\(item.id)}"
                        )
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

        guard PluginHostBridge.isPluginEnabled(OneBoardPluginID.aiHub),
              let rawJSON = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.aiHub, action: "listPaletteItems"),
              let rawData = rawJSON.data(using: .utf8),
              let entries = try? JSONSerialization.jsonObject(with: rawData) as? [[String: Any]] else {
            return results
        }

        for entry in entries {
            let itemID = entry["id"] as? String ?? ""
            let title = entry["title"] as? String ?? ""
            let subtitle = entry["subtitle"] as? String ?? ""
            let badge = entry["badge"] as? String ?? "AI"
            let searchTerms = entry["searchTerms"] as? [String] ?? [title, subtitle, "ai"]
            let colorHex = (entry["colorHex"] as? NSNumber)?.uint32Value ?? 0x059669
            guard !itemID.isEmpty, let raw = match(searchTerms) else { continue }
            let score = FuzzyPinyinMatcher.combinedScore(matchScore: raw, useCount: usage[itemID]?.useCount ?? 0, lastUsedAt: usage[itemID]?.lastUsedAt)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .aiAccount,
                title: title,
                subtitle: subtitle,
                badge: badge,
                icon: .symbol(name: "sparkles", colorHex: colorHex),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    if let payload = try? JSONSerialization.data(withJSONObject: ["id": itemID]),
                       let json = String(data: payload, encoding: .utf8) {
                        _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.aiHub, action: "switchPaletteItem", payloadJSON: json)
                    }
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
        guard let rawJSON = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "listProfiles"),
              let data = rawJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = obj["profiles"] as? [[String: Any]] else {
            return []
        }

        let lower = query.lowercased()
        let isPrefix = lower == "gw" || lower.hasPrefix("gw ")
        let effectiveQuery = isPrefix ? String(query.dropFirst(min(query.count, 3))).trimmingCharacters(in: .whitespacesAndNewlines) : query

        var results: [CommandPaletteItem] = []
        for profile in profiles {
            guard let id = profile["id"] as? String,
                  let title = profile["title"] as? String else { continue }
            let gateway = profile["gateway"] as? String ?? ""
            let isCurrent = profile["isActive"] as? Bool ?? false

            let rawScore: Double
            if isPrefix && effectiveQuery.isEmpty {
                rawScore = 88
            } else {
                let raw = FuzzyPinyinMatcher.matchScore(
                    query: effectiveQuery,
                    against: [SearchIndexEntry(text: title), SearchIndexEntry(text: "网关 gateway \(gateway)")]
                )
                guard raw > 0 else { continue }
                rawScore = isPrefix ? raw + 20 : raw
            }
            let itemID = "gw:\(id)"
            let score = FuzzyPinyinMatcher.combinedScore(matchScore: rawScore, useCount: usage[itemID]?.useCount ?? 0, lastUsedAt: usage[itemID]?.lastUsedAt)
            results.append(CommandPaletteItem(
                id: itemID,
                kind: .gateway,
                title: L10n.format("切换网关：%@", title),
                subtitle: isCurrent ? L10n.tr("当前已激活") : (gateway.isEmpty ? L10n.tr("系统默认 DHCP") : gateway),
                badge: CommandPaletteItemKind.gateway.badgeTitle,
                icon: .symbol(name: "network", colorHex: 0x0891B2),
                score: score,
                fileURL: nil,
                execute: { [store] in
                    store.recordUsage(itemID: itemID)
                    dismissPalette()
                    let payload = (try? JSONSerialization.data(withJSONObject: ["id": id])).flatMap { String(data: $0, encoding: .utf8) }
                    _ = InstalledPluginStore.shared.performAction(
                        forPluginID: OneBoardPluginID.gateway,
                        action: "switchProfile",
                        payloadJSON: payload
                    )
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
                    if let data = try? JSONSerialization.data(withJSONObject: ["text": query]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "openTranslationPanel", payloadJSON: json)
                    }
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
                    if let data = try? JSONSerialization.data(withJSONObject: ["tool": "polish", "text": query, "autoRun": true] as [String: Any]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "openTool", payloadJSON: json)
                    }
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
                    if let data = try? JSONSerialization.data(withJSONObject: ["text": query]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.todo, action: "addTodo", payloadJSON: json)
                    }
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
                    if let data = try? JSONEncoder().encode(entry),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.systemStatus, action: "presentPortAction", payloadJSON: json)
                    }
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
                    if let data = try? JSONSerialization.data(withJSONObject: ["tool": "polish", "text": aiPrompt, "autoRun": true] as [String: Any]),
                       let json = String(data: data, encoding: .utf8) {
                        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "openTool", payloadJSON: json)
                    }
                }
            ))
        }
        return results
    }

}

// macOS 面板使用固定的系统扩展标识，查询文本不参与构造 URL。
extension CommandPaletteProviders {
    private struct Pane {
        let name: String
        let identifier: String
        let entries: [SearchIndexEntry]

        init(_ name: String, _ english: String, _ identifier: String, _ aliases: [String] = []) {
            self.name = name
            self.identifier = identifier
            entries = ([name, english] + aliases).map(SearchIndexEntry.init(text:))
        }
    }

    private static let panes = [
        Pane("蓝牙", "Bluetooth", "com.apple.BluetoothSettings"),
        Pane("Wi-Fi", "Wi-Fi", "com.apple.wifi-settings-extension", ["wifi", "无线局域网", "无线网络"]),
        Pane("网络", "Network", "com.apple.Network-Settings.extension", ["以太网", "DNS"]),
        Pane("显示器", "Displays", "com.apple.Displays-Settings.extension", ["屏幕分辨率", "亮度", "刷新率"]),
        Pane("声音", "Sound", "com.apple.Sound-Settings.extension", ["音量", "音频输出"]),
        Pane("键盘", "Keyboard", "com.apple.Keyboard-Settings.extension", ["输入法", "快捷键"]),
        Pane("鼠标", "Mouse", "com.apple.Mouse-Settings.extension"),
        Pane("触控板", "Trackpad", "com.apple.Trackpad-Settings.extension", ["触摸板", "手势"]),
        Pane("隐私与安全性", "Privacy & Security", "com.apple.settings.PrivacySecurity.extension", ["权限", "安全性"]),
        Pane("辅助功能", "Accessibility", "com.apple.Accessibility-Settings.extension"),
        Pane("通知", "Notifications", "com.apple.Notifications-Settings.extension"),
        Pane("专注模式", "Focus", "com.apple.Focus-Settings.extension", ["勿扰"]),
        Pane("屏幕使用时间", "Screen Time", "com.apple.Screen-Time-Settings.extension"),
        Pane("外观", "Appearance", "com.apple.Appearance-Settings.extension", ["深色模式", "暗黑模式"]),
        Pane("桌面与程序坞", "Desktop & Dock", "com.apple.Desktop-Settings.extension", ["dock", "台前调度"]),
        Pane("墙纸", "Wallpaper", "com.apple.Wallpaper-Settings.extension", ["壁纸"]),
        Pane("锁定屏幕", "Lock Screen", "com.apple.Lock-Screen-Settings.extension", ["锁屏"]),
        Pane("电池", "Battery", "com.apple.Battery-Settings.extension", ["电源", "低电量"]),
        Pane("通用", "General", "com.apple.systempreferences.GeneralSettings"),
        Pane("关于本机", "About", "com.apple.SystemProfiler.AboutExtension", ["关于这台电脑"]),
        Pane("软件更新", "Software Update", "com.apple.Software-Update-Settings.extension", ["系统更新"]),
        Pane("储存空间", "Storage", "com.apple.settings.Storage", ["存储空间", "磁盘空间"]),
        Pane("登录项与扩展", "Login Items & Extensions", "com.apple.LoginItems-Settings.extension", ["开机启动", "启动项"]),
        Pane("日期与时间", "Date & Time", "com.apple.Date-Time-Settings.extension", ["时区"]),
        Pane("语言与地区", "Language & Region", "com.apple.Localization-Settings.extension"),
        Pane("隔空投送与接力", "AirDrop & Handoff", "com.apple.AirDrop-Handoff-Settings.extension"),
        Pane("共享", "Sharing", "com.apple.Sharing-Settings.extension", ["文件共享", "屏幕共享"]),
        Pane("时间机器", "Time Machine", "com.apple.Time-Machine-Settings.extension", ["时间机器备份"]),
        Pane("用户与群组", "Users & Groups", "com.apple.Users-Groups-Settings.extension", ["用户和群组"]),
        Pane("打印机与扫描仪", "Printers & Scanners", "com.apple.Print-Scan-Settings.extension"),
        Pane("聚焦", "Spotlight", "com.apple.Spotlight-Settings.extension"),
        Pane("触控 ID 与密码", "Touch ID & Password", "com.apple.Touch-ID-Settings.extension", ["指纹"]),
        Pane("互联网账户", "Internet Accounts", "com.apple.Internet-Accounts-Settings.extension"),
    ]

    static func systemSettingsItems(query: String, dismissPalette: @escaping @MainActor () -> Void) -> [CommandPaletteItem] {
        var term = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["系统设置", "system settings"] where term.hasPrefix(prefix) {
            term = term.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        // 单字母会命中过多拼音首字母。系统设置本身由应用索引提供。
        guard !term.isEmpty, term.count > 1 || !term.utf8.allSatisfy({ $0 < 128 }) else { return [] }
        return panes.compactMap { pane -> CommandPaletteItem? in
            let score = FuzzyPinyinMatcher.matchScore(query: term, against: pane.entries)
            guard score >= 84, let url = URL(string: "x-apple.systempreferences:" + pane.identifier) else { return nil }
            return CommandPaletteItem(
                id: "system-settings:" + pane.identifier,
                kind: .oneboardAction,
                title: L10n.tr(pane.name),
                subtitle: "",
                badge: L10n.tr("系统设置"),
                icon: .symbol(name: "gearshape.fill", colorHex: 0x758294),
                score: score == 120 ? 155 : score,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    if !NSWorkspace.shared.open(url),
                       let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
                        NSWorkspace.shared.open(app)
                    }
                }
            )
        }
    }
}
