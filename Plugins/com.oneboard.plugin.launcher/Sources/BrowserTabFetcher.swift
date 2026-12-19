import AppKit
import Foundation

/// 支持跨标签页搜索与切换的浏览器类型。
enum SupportedBrowser: String, CaseIterable, Sendable {
    case safari
    case chrome
    case edge
    case brave
    case vivaldi
    case arc

    var bundleIdentifier: String {
        switch self {
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .edge: return "com.microsoft.edgemac"
        case .brave: return "com.brave.browser"
        case .vivaldi: return "com.vivaldi.vivaldi"
        case .arc: return "company.thebrowser.Arc"
        }
    }

    var displayName: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Chrome"
        case .edge: return "Edge"
        case .brave: return "Brave"
        case .vivaldi: return "Vivaldi"
        case .arc: return "Arc"
        }
    }

    var symbolName: String {
        switch self {
        case .safari: return "safari.fill"
        case .chrome: return "globe"
        case .edge: return "network"
        case .brave: return "shield.fill"
        case .vivaldi: return "globe"
        case .arc: return "sparkle.magnifyingglass"
        }
    }

    var colorHex: UInt32 {
        switch self {
        case .safari: return 0x2563EB
        case .chrome: return 0xEA580C
        case .edge: return 0x0D9488
        case .brave: return 0xF97316
        case .vivaldi: return 0xDC2626
        case .arc: return 0x7C3AED
        }
    }

    var isChromiumFamily: Bool {
        switch self {
        case .chrome, .edge, .brave, .vivaldi: return true
        case .safari, .arc: return false
        }
    }
}

/// 单个浏览器标签页条目。
struct BrowserTabEntry: Identifiable, Equatable, Sendable {
    let id: String
    let browser: SupportedBrowser
    let windowID: String
    let windowIndex: Int
    let tabIndex: Int
    let tabID: String
    let title: String
    let url: String
    let isActive: Bool
    let isFrontmostBrowser: Bool

    // 在浏览器快照的后台解析阶段生成，随 4 秒快照替换。超出预算的标签仍按原规则搜索。
    struct SearchFields: Equatable, Sendable {
        let title: SearchIndexEntry
        let path: SearchIndexEntry
        let browser: SearchIndexEntry
    }
    var searchFields: SearchFields?

    /// 去除协议头与 `www.` 后的简洁域名与路径，用于展示与匹配。
    var cleanDomainAndPath: String {
        var cleaned = url.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] {
            if cleaned.lowercased().hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        if cleaned.lowercased().hasPrefix("www.") {
            cleaned = String(cleaned.dropFirst(4))
        }
        while cleaned.hasSuffix("/") && cleaned.count > 1 {
            cleaned.removeLast()
        }
        return cleaned
    }
}

/// 浏览器标签页快照（含缓存时间戳与未授权浏览器列表）。
struct BrowserTabSnapshot: Equatable, Sendable {
    let tabs: [BrowserTabEntry]
    let scannedBrowserCount: Int
    let unauthorizedBrowsers: [SupportedBrowser]
    let fetchedAt: Date

    static let empty = BrowserTabSnapshot(
        tabs: [],
        scannedBrowserCount: 0,
        unauthorizedBrowsers: [],
        fetchedAt: .distantPast
    )
}

/// 跨浏览器标签页并发采集、4s 短时缓存与精准切换服务。
/// 严格只查询运行中的浏览器，绝不冷启动未运行的浏览器。
final class BrowserTabFetcher: @unchecked Sendable {
    static let shared = BrowserTabFetcher()

    typealias ScriptRunner = @Sendable (_ language: String, _ script: String, _ timeout: TimeInterval) -> ProcessRunResult
    typealias RunningBundleIDsProvider = @Sendable () -> Set<String>
    typealias NowProvider = @Sendable () -> Date

    static let defaultCacheTTL: TimeInterval = 4.0

    private let cacheTTL: TimeInterval
    private let scriptRunner: ScriptRunner
    private let runningBundleIDsProvider: RunningBundleIDsProvider
    private let nowProvider: NowProvider
    private let lock = NSLock()
    private var snapshotCache: BrowserTabSnapshot = .empty

    init(
        cacheTTL: TimeInterval = BrowserTabFetcher.defaultCacheTTL,
        scriptRunner: @escaping ScriptRunner = { language, script, timeout in
            BrowserTabFetcher.defaultScriptRunner(language: language, script: script, timeout: timeout)
        },
        runningBundleIDsProvider: @escaping RunningBundleIDsProvider = {
            BrowserTabFetcher.defaultRunningBundleIDs()
        },
        nowProvider: @escaping NowProvider = { Date() }
    ) {
        self.cacheTTL = cacheTTL
        self.scriptRunner = scriptRunner
        self.runningBundleIDsProvider = runningBundleIDsProvider
        self.nowProvider = nowProvider
    }

    func cachedSnapshot() -> BrowserTabSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshotCache
    }

    func removeTabFromCache(_ tab: BrowserTabEntry) {
        lock.lock()
        defer { lock.unlock() }
        let filtered = snapshotCache.tabs.filter { $0.id != tab.id }
        snapshotCache = BrowserTabSnapshot(
            tabs: filtered,
            scannedBrowserCount: snapshotCache.scannedBrowserCount,
            unauthorizedBrowsers: snapshotCache.unauthorizedBrowsers,
            fetchedAt: snapshotCache.fetchedAt
        )
    }

    func refreshIfStale(
        force: Bool = false,
        frontmostBundleID: String? = nil
    ) async -> BrowserTabSnapshot {
        let now = nowProvider()
        let current = cachedSnapshot()
        if !force, current.fetchedAt != .distantPast, now.timeIntervalSince(current.fetchedAt) < cacheTTL {
            return current
        }

        let runningIDs = runningBundleIDsProvider()
        let runningBrowsers = SupportedBrowser.allCases.filter { runningIDs.contains($0.bundleIdentifier) }
        guard !runningBrowsers.isEmpty else {
            let emptySnapshot = BrowserTabSnapshot(
                tabs: [],
                scannedBrowserCount: 0,
                unauthorizedBrowsers: [],
                fetchedAt: now
            )
            lock.withLock { snapshotCache = emptySnapshot }
            return emptySnapshot
        }

        let runner = scriptRunner
        var allTabs: [BrowserTabEntry] = []
        var unauthorized: [SupportedBrowser] = []

        await withTaskGroup(of: (SupportedBrowser, [BrowserTabEntry], Bool).self) { group in
            for browser in runningBrowsers {
                let isFrontmost = browser.bundleIdentifier == frontmostBundleID
                group.addTask {
                    let script = Self.fetchScript(for: browser)
                    let result = runner("JavaScript", script, 2.5)
                    if result.exitCode != 0 {
                        let isAuthDenied = Self.isAutomationDenied(stderr: result.stderrString)
                        if !isAuthDenied && !result.stderrString.isEmpty {
                            AppLogger.shared.warning("[BrowserTabFetcher] 抓取 \(browser.displayName, privacy: .public) 失败: \(result.stderrString, privacy: .public)")
                        }
                        return (browser, [], isAuthDenied)
                    }
                    let tabs = Self.parseTabLines(
                        result.stdoutString,
                        browser: browser,
                        isFrontmostBrowser: isFrontmost
                    )
                    return (browser, tabs, false)
                }
            }

            for await (browser, tabs, isAuthDenied) in group {
                if isAuthDenied {
                    unauthorized.append(browser)
                } else {
                    allTabs.append(contentsOf: tabs)
                }
            }
        }

        // 保持稳定排序：当前活跃浏览器优先，其次按枚举顺序与窗口/标签索引
        let browserOrder = Dictionary(uniqueKeysWithValues: SupportedBrowser.allCases.enumerated().map { ($1, $0) })
        allTabs.sort { lhs, rhs in
            if lhs.isFrontmostBrowser != rhs.isFrontmostBrowser {
                return lhs.isFrontmostBrowser
            }
            let lOrder = browserOrder[lhs.browser] ?? 99
            let rOrder = browserOrder[rhs.browser] ?? 99
            if lOrder != rOrder { return lOrder < rOrder }
            if lhs.windowIndex != rhs.windowIndex { return lhs.windowIndex < rhs.windowIndex }
            return lhs.tabIndex < rhs.tabIndex
        }

        let newSnapshot = BrowserTabSnapshot(
            tabs: allTabs,
            scannedBrowserCount: runningBrowsers.count,
            unauthorizedBrowsers: unauthorized.sorted { (browserOrder[$0] ?? 99) < (browserOrder[$1] ?? 99) },
            fetchedAt: nowProvider()
        )
        lock.withLock { snapshotCache = newSnapshot }
        return newSnapshot
    }

    /// 精准切换至目标浏览器窗口与标签页。
    func activateTab(_ tab: BrowserTabEntry) async {
        let script = Self.activateScript(for: tab)
        let runner = scriptRunner
        let result = await Task.detached(priority: .userInitiated) {
            runner("AppleScript", script, 2.5)
        }.value
        if result.exitCode != 0 {
            AppLogger.shared.warning("[BrowserTabFetcher] 切换标签页失败(\(tab.browser.displayName, privacy: .public)): \(result.stderrString, privacy: .public)")
        }
    }

    /// 关闭指定浏览器标签页。
    func closeTab(_ tab: BrowserTabEntry) async -> Bool {
        removeTabFromCache(tab)
        let script = Self.closeScript(for: tab)
        let runner = scriptRunner
        let result = await Task.detached(priority: .userInitiated) {
            runner("AppleScript", script, 2.5)
        }.value
        if result.exitCode != 0 {
            AppLogger.shared.warning("[BrowserTabFetcher] 关闭标签页失败(\(tab.browser.displayName, privacy: .public)): \(result.stderrString, privacy: .public)")
            return false
        }
        return true
    }

    // MARK: - 解析与脚本构造

    nonisolated static func parseTabLines(
        _ output: String,
        browser: SupportedBrowser,
        isFrontmostBrowser: Bool
    ) -> [BrowserTabEntry] {
        var entries: [BrowserTabEntry] = []
        let browserEntry = SearchIndexEntry(text: browser.displayName)
        var remainingIndexBytes = 64 * 1024
        let lines = output.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.components(separatedBy: "\t")
            guard fields.count >= 7 else { continue }

            let windowID = fields[0].trimmingCharacters(in: .whitespaces)
            let windowIndex = Int(fields[1].trimmingCharacters(in: .whitespaces)) ?? 1
            let tabIndex = Int(fields[2].trimmingCharacters(in: .whitespaces)) ?? 1
            let tabID = fields[3].trimmingCharacters(in: .whitespaces)
            let isActive = fields[4].trimmingCharacters(in: .whitespaces) == "1"
            let rawTitle = fields[5].trimmingCharacters(in: .whitespaces)
            let rawURL = fields[6...].joined(separator: "\t").trimmingCharacters(in: .whitespaces)

            guard !rawURL.isEmpty, rawURL != "about:blank" else { continue }
            let id = "\(browser.rawValue)|\(windowID)|\(tabID)|\(tabIndex)"
            let title = rawTitle.isEmpty ? rawURL : rawTitle
            var tab = BrowserTabEntry(
                id: id,
                browser: browser,
                windowID: windowID,
                windowIndex: windowIndex,
                tabIndex: tabIndex,
                tabID: tabID,
                title: title,
                url: rawURL,
                isActive: isActive,
                isFrontmostBrowser: isFrontmostBrowser
            )
            let bytes = title.utf8.count + rawURL.utf8.count
            if entries.count < 256, bytes <= remainingIndexBytes {
                tab.searchFields = BrowserTabEntry.SearchFields(
                    title: SearchIndexEntry(text: title),
                    path: SearchIndexEntry(text: tab.cleanDomainAndPath),
                    browser: browserEntry
                )
                remainingIndexBytes -= bytes
            }
            entries.append(tab)
        }
        return entries
    }

    nonisolated static func isAutomationDenied(stderr: String) -> Bool {
        let lower = stderr.lowercased()
        return lower.contains("-1743")
            || lower.contains("not authorized")
            || lower.contains("not permitted")
            || lower.contains("未经授权")
    }

    private nonisolated static func fetchScript(for browser: SupportedBrowser) -> String {
        let bundleID = escapeJSString(browser.bundleIdentifier)
        switch browser {
        case .safari:
            return """
            const app = Application("\(bundleID)");
            const clean = s => String(s || "").replace(/[\\t\\r\\n]+/g, " ");
            const out = [];
            const wins = app.windows();
            for (let wi = 0; wi < wins.length; wi++) {
              const w = wins[wi];
              let wid = "";
              try { wid = String(w.id()); } catch (_) { wid = String(wi + 1); }
              let activeIdx = -1;
              try { activeIdx = Number(w.currentTab().index()); } catch (_) {}
              let tabs = [];
              try { tabs = w.tabs(); } catch (_) { continue; }
              for (let ti = 0; ti < tabs.length; ti++) {
                const t = tabs[ti];
                let url = "";
                try { url = String(t.url() || ""); } catch (_) {}
                if (!url) continue;
                let title = "";
                try { title = String(t.name() || ""); } catch (_) {}
                let tIdx = ti + 1;
                try { tIdx = Number(t.index()); } catch (_) {}
                const active = (tIdx === activeIdx) ? "1" : "0";
                out.push([wid, wi + 1, tIdx, String(tIdx), active, clean(title), clean(url)].join("\\t"));
              }
            }
            out.join("\\n");
            """
        case .arc:
            return """
            const app = Application("\(bundleID)");
            const clean = s => String(s || "").replace(/[\\t\\r\\n]+/g, " ");
            const out = [];
            const wins = app.windows();
            for (let wi = 0; wi < wins.length; wi++) {
              const w = wins[wi];
              let wid = "";
              try { wid = String(w.id()); } catch (_) { wid = String(wi + 1); }
              let activeID = "";
              try { activeID = String(w.activeTab().id()); } catch (_) {}
              let tabs = [];
              try { tabs = w.tabs(); } catch (_) { continue; }
              for (let ti = 0; ti < tabs.length; ti++) {
                const t = tabs[ti];
                let url = "";
                try { url = String(t.url() || ""); } catch (_) {}
                if (!url) continue;
                let title = "";
                try { title = String(t.title() || ""); } catch (_) {}
                let tid = String(ti + 1);
                try { tid = String(t.id()); } catch (_) {}
                const active = (tid === activeID) ? "1" : "0";
                out.push([wid, wi + 1, ti + 1, tid, active, clean(title), clean(url)].join("\\t"));
              }
            }
            out.join("\\n");
            """
        case .chrome, .edge, .brave, .vivaldi:
            return """
            const app = Application("\(bundleID)");
            const clean = s => String(s || "").replace(/[\\t\\r\\n]+/g, " ");
            const out = [];
            const wins = app.windows();
            for (let wi = 0; wi < wins.length; wi++) {
              const w = wins[wi];
              let wid = "";
              try { wid = String(w.id()); } catch (_) { wid = String(wi + 1); }
              let activeIdx = -1;
              try { activeIdx = Number(w.activeTabIndex()); } catch (_) {}
              let tabs = [];
              try { tabs = w.tabs(); } catch (_) { continue; }
              for (let ti = 0; ti < tabs.length; ti++) {
                const t = tabs[ti];
                let url = "";
                try { url = String(t.url() || ""); } catch (_) {}
                if (!url) continue;
                let title = "";
                try { title = String(t.title() || ""); } catch (_) {}
                let tid = String(ti + 1);
                try { tid = String(t.id()); } catch (_) {}
                const active = ((ti + 1) === activeIdx) ? "1" : "0";
                out.push([wid, wi + 1, ti + 1, tid, active, clean(title), clean(url)].join("\\t"));
              }
            }
            out.join("\\n");
            """
        }
    }

    private nonisolated static func activateScript(for tab: BrowserTabEntry) -> String {
        let bundleID = escapeAppleScriptString(tab.browser.bundleIdentifier)
        let winRef = Int(tab.windowID) != nil ? "window id \(tab.windowID)" : "window \(tab.windowIndex)"
        switch tab.browser {
        case .safari:
            return """
            tell application id "\(bundleID)"
                try
                    set current tab of \(winRef) to tab \(tab.tabIndex) of \(winRef)
                    set index of \(winRef) to 1
                end try
                activate
            end tell
            """
        case .arc:
            let escapedID = escapeAppleScriptString(tab.tabID)
            let escapedURL = escapeAppleScriptString(tab.url)
            return """
            tell application id "\(bundleID)"
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            if (id of t as text) is "\(escapedID)" then
                                select t
                                set index of w to 1
                                activate
                                return
                            end if
                        end repeat
                    end try
                end repeat
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            if (URL of t as text) is "\(escapedURL)" then
                                select t
                                set index of w to 1
                                activate
                                return
                            end if
                        end repeat
                    end try
                end repeat
                activate
            end tell
            """
        case .chrome, .edge, .brave, .vivaldi:
            return """
            tell application id "\(bundleID)"
                try
                    set active tab index of \(winRef) to \(tab.tabIndex)
                    set index of \(winRef) to 1
                end try
                activate
            end tell
            """
        }
    }

    private nonisolated static func closeScript(for tab: BrowserTabEntry) -> String {
        let bundleID = escapeAppleScriptString(tab.browser.bundleIdentifier)
        let winRef = Int(tab.windowID) != nil ? "window id \(tab.windowID)" : "window \(tab.windowIndex)"
        switch tab.browser {
        case .safari, .chrome, .edge, .brave, .vivaldi:
            return """
            tell application id "\(bundleID)"
                try
                    close tab \(tab.tabIndex) of \(winRef)
                end try
            end tell
            """
        case .arc:
            let escapedID = escapeAppleScriptString(tab.tabID)
            let escapedURL = escapeAppleScriptString(tab.url)
            return """
            tell application id "\(bundleID)"
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            if (id of t as text) is "\(escapedID)" or (URL of t as text) is "\(escapedURL)" then
                                close t
                                return
                            end if
                        end repeat
                    end try
                end repeat
            end tell
            """
        }
    }

    private nonisolated static func escapeJSString(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private nonisolated static func escapeAppleScriptString(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private nonisolated static func defaultScriptRunner(
        language: String,
        script: String,
        timeout: TimeInterval
    ) -> ProcessRunResult {
        ProcessRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-l", language, "-e", script],
            timeout: timeout
        )
    }

    private nonisolated static func defaultRunningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
}
