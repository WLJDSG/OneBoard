import AppKit
import Foundation

struct ParsedBrowserTabQuery: Equatable, Sendable {
    let isPureTabMode: Bool
    let keyword: String
}

extension CommandPaletteProviders {
    nonisolated static func parseBrowserTabQuery(_ rawQuery: String) -> ParsedBrowserTabQuery {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower == "tab" {
            return ParsedBrowserTabQuery(isPureTabMode: true, keyword: "")
        }
        if lower.hasPrefix("tab ") {
            let kw = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedBrowserTabQuery(isPureTabMode: true, keyword: kw)
        }
        if lower.hasPrefix("t ") {
            let kw = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedBrowserTabQuery(isPureTabMode: true, keyword: kw)
        }
        if trimmed == "标签" {
            return ParsedBrowserTabQuery(isPureTabMode: true, keyword: "")
        }
        if trimmed.hasPrefix("标签 ") {
            let kw = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedBrowserTabQuery(isPureTabMode: true, keyword: kw)
        }
        return ParsedBrowserTabQuery(isPureTabMode: false, keyword: trimmed)
    }

    nonisolated static func rankBrowserTabs(
        tabs: [BrowserTabEntry],
        query: String,
        limit: Int
    ) -> [(tab: BrowserTabEntry, score: Double)] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let ordered = tabs.prefix(limit).enumerated().map { idx, tab in
                (tab: tab, score: Double(max(1, 500 - idx)))
            }
            return ordered
        }

        let lower = trimmed.lowercased()
        var scored: [(tab: BrowserTabEntry, score: Double)] = []
        scored.reserveCapacity(tabs.count)

        for tab in tabs {
            let titleScore = FuzzyPinyinMatcher.matchScore(
                query: trimmed,
                against: [tab.searchFields?.title ?? SearchIndexEntry(text: tab.title)]
            )
            let domainScore = FuzzyPinyinMatcher.matchScore(
                query: trimmed,
                against: [tab.searchFields?.path ?? SearchIndexEntry(text: tab.cleanDomainAndPath)]
            )
            let browserScore = FuzzyPinyinMatcher.matchScore(
                query: trimmed,
                against: [tab.searchFields?.browser ?? SearchIndexEntry(text: tab.browser.displayName)]
            )

            var best = max(titleScore * 1.0, domainScore * 0.85, browserScore * 0.65)
            guard best > 0 else { continue }

            // 标题前缀 > 标题包含 > 域名/路径
            let lowerTitle = tab.title.lowercased()
            if lowerTitle.hasPrefix(lower) {
                best += 18
            } else if lowerTitle.contains(lower) {
                best += 8
            }

            // 当前已激活的前台标签页轻微降权，优先展示其他需要切换的标签页
            if tab.isActive && tab.isFrontmostBrowser {
                best = max(1, best - 12)
            }
            if tab.isFrontmostBrowser {
                best += 4
            }

            scored.append((tab: tab, score: best))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.tab.isFrontmostBrowser != rhs.tab.isFrontmostBrowser {
                return lhs.tab.isFrontmostBrowser
            }
            return lhs.tab.title.localizedCaseInsensitiveCompare(rhs.tab.title) == .orderedAscending
        }
        return Array(scored.prefix(limit))
    }

    func buildBrowserTabItems(
        snapshot: BrowserTabSnapshot,
        query: String,
        isPureTabMode: Bool,
        dismissPalette: @escaping @MainActor () -> Void,
        onCloseTab: ((BrowserTabEntry) -> Void)? = nil
    ) -> [CommandPaletteItem] {
        let limit = isPureTabMode ? 30 : 3
        let ranked = Self.rankBrowserTabs(tabs: snapshot.tabs, query: query, limit: limit)

        var items: [CommandPaletteItem] = ranked.enumerated().map { index, entry in
            let tab = entry.tab
            // 混合模式下缩放分值（最高约 92），确保精确匹配的应用（108..150）仍排在前面
            let finalScore = isPureTabMode ? (800.0 + entry.score) : min(92.0, entry.score * 0.68)
            let title = tab.title.isEmpty ? tab.cleanDomainAndPath : tab.title
            let subtitle = "\(tab.cleanDomainAndPath) · \(tab.browser.displayName) \(L10n.format("窗口 %@", String(tab.windowIndex)))"

            return CommandPaletteItem(
                id: "browserTab.\(tab.id)",
                kind: .browserTab,
                title: title,
                subtitle: subtitle,
                badge: tab.browser.displayName,
                icon: iconForBrowser(tab.browser),
                score: finalScore,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    Task.detached(priority: .userInitiated) {
                        await BrowserTabFetcher.shared.activateTab(tab)
                    }
                },
                sectionHeader: (!isPureTabMode && index == 0) ? L10n.tr("浏览器标签页") : nil,
                secondaryURL: URL(string: tab.url),
                onCopyAction: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tab.url, forType: .string)
                    dismissPalette()
                },
                onCloseAction: {
                    if let onCloseTab {
                        onCloseTab(tab)
                    } else {
                        Task.detached(priority: .userInitiated) {
                            _ = await BrowserTabFetcher.shared.closeTab(tab)
                        }
                    }
                },
                onArchiveAction: {
                    dismissPalette()
                    WebArchiveHUDController.shared.triggerArchive(explicitURL: tab.url, explicitTitle: tab.title)
                }
            )
        }

        if isPureTabMode, !snapshot.unauthorizedBrowsers.isEmpty {
            let names = snapshot.unauthorizedBrowsers.map(\.displayName).joined(separator: "、")
            items.append(CommandPaletteItem(
                id: "browserTab.authGuide",
                kind: .oneboardAction,
                title: L10n.format("授权 %@ 的自动化权限以检索其标签页", names),
                subtitle: L10n.tr("前往「系统设置 → 隐私与安全性 → 自动化」开启"),
                badge: L10n.tr("权限引导"),
                icon: .symbol(name: "lock.shield", colorHex: 0xF59E0B),
                score: 1,
                fileURL: nil,
                execute: {
                    dismissPalette()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
            ))
        }

        return items
    }

    private func iconForBrowser(_ browser: SupportedBrowser) -> CommandPaletteIcon {
        if let icon = appIndex.icon(forBundleID: browser.bundleIdentifier) {
            return .appIcon(icon)
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleIdentifier) {
            return .appIcon(appIndex.icon(for: appURL))
        }
        return .symbol(name: browser.symbolName, colorHex: browser.colorHex)
    }
}
