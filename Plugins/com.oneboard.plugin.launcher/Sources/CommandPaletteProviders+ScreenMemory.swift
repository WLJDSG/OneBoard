import AppKit
import Foundation

extension CommandPaletteProviders {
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
        if isStepGuideQuery(trimmed) { return false }
        let reservedPrefixes = ["todo ", "待办 ", "tr ", "翻译 ", "sh ", "cmd ", "cb ", "ai ", "gw ", "f "]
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

    func buildRecallSectionItems(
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

    func buildKnowledgeFactItems(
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

    func buildScreenMemoryItems(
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
            // NAS 路径可能暂时不可达。展示候选无需探测磁盘，打开失败再回到回想。
            let localFileURL = frame.urlOrPath.flatMap { path -> URL? in
                guard frame.sourceType == 1, path.hasPrefix("/") else { return nil }
                return URL(fileURLWithPath: path, isDirectory: false)
            }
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
                    if let localFileURL, NSWorkspace.shared.open(localFileURL) { return }
                    ScreenMemoryWindowManager.shared.show(initialQuery: query, focusFrameID: frame.id)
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
                    return URL(fileURLWithPath: path, isDirectory: false).lastPathComponent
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

    func screenMemoryIcon(forBundleID bundleID: String) -> NSImage? {
        if let cached = screenMemoryAppIcons[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        screenMemoryAppIcons[bundleID] = image
        return image
    }

}
