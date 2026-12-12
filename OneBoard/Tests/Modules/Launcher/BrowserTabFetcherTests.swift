import XCTest
@testable import OneBoardCore
@testable import OneBoardKit

@MainActor
final class BrowserTabFetcherTests: XCTestCase {
    func testParseTabLinesParsesMultipleWindowsAndFiltersBlankTabs() {
        let output = """
        101\t1\t1\t1\t0\tSwift 6 Concurrency\thttps://www.swift.org/migration/
        101\t1\t2\t2\t1\tOneBoard Repo\thttps://github.com/WLJDSG/OneBoard
        102\t2\t1\t3\t0\tBlank\tabout:blank
        102\t2\t2\t4\t0\t\thttps://developer.apple.com/documentation/network
        """
        let tabs = BrowserTabFetcher.parseTabLines(
            output,
            browser: .safari,
            isFrontmostBrowser: true
        )

        XCTAssertEqual(tabs.count, 3)
        XCTAssertEqual(tabs[0].windowID, "101")
        XCTAssertEqual(tabs[0].title, "Swift 6 Concurrency")
        XCTAssertEqual(tabs[0].cleanDomainAndPath, "swift.org/migration")
        XCTAssertFalse(tabs[0].isActive)
        XCTAssertTrue(tabs[0].isFrontmostBrowser)

        XCTAssertEqual(tabs[1].tabIndex, 2)
        XCTAssertTrue(tabs[1].isActive)
        XCTAssertEqual(tabs[1].cleanDomainAndPath, "github.com/WLJDSG/OneBoard")

        // 空标题应回退为原始 URL
        XCTAssertEqual(tabs[2].title, "https://developer.apple.com/documentation/network")
    }

    func testParseBrowserTabQueryPrefixes() {
        XCTAssertEqual(
            CommandPaletteProviders.parseBrowserTabQuery("tab"),
            ParsedBrowserTabQuery(isPureTabMode: true, keyword: "")
        )
        XCTAssertEqual(
            CommandPaletteProviders.parseBrowserTabQuery("TAB  swift "),
            ParsedBrowserTabQuery(isPureTabMode: true, keyword: "swift")
        )
        XCTAssertEqual(
            CommandPaletteProviders.parseBrowserTabQuery("t github"),
            ParsedBrowserTabQuery(isPureTabMode: true, keyword: "github")
        )
        XCTAssertEqual(
            CommandPaletteProviders.parseBrowserTabQuery("标签 设置"),
            ParsedBrowserTabQuery(isPureTabMode: true, keyword: "设置")
        )
        // 单独的 "t" 不应进入纯标签页模式，保留给 Terminal 等应用搜索
        XCTAssertEqual(
            CommandPaletteProviders.parseBrowserTabQuery("t"),
            ParsedBrowserTabQuery(isPureTabMode: false, keyword: "t")
        )
        XCTAssertEqual(
            CommandPaletteProviders.parseBrowserTabQuery("swift"),
            ParsedBrowserTabQuery(isPureTabMode: false, keyword: "swift")
        )
    }

    func testRankBrowserTabsPrioritizesPrefixAndDemotesActiveFrontmostTab() {
        let activeTab = BrowserTabEntry(
            id: "safari|1|1|1",
            browser: .safari,
            windowID: "1",
            windowIndex: 1,
            tabIndex: 1,
            tabID: "1",
            title: "Swift Guide",
            url: "https://swift.org/guide",
            isActive: true,
            isFrontmostBrowser: true
        )
        let backgroundTab = BrowserTabEntry(
            id: "chrome|2|1|1",
            browser: .chrome,
            windowID: "2",
            windowIndex: 1,
            tabIndex: 1,
            tabID: "1",
            title: "Swift Concurrency Notes",
            url: "https://example.com/swift",
            isActive: false,
            isFrontmostBrowser: false
        )
        let domainOnlyTab = BrowserTabEntry(
            id: "arc|3|1|1",
            browser: .arc,
            windowID: "3",
            windowIndex: 1,
            tabIndex: 1,
            tabID: "1",
            title: "Migration Checklist",
            url: "https://swift.org/migration",
            isActive: false,
            isFrontmostBrowser: false
        )

        let ranked = CommandPaletteProviders.rankBrowserTabs(
            tabs: [domainOnlyTab, activeTab, backgroundTab],
            query: "swift",
            limit: 10
        )

        XCTAssertEqual(ranked.count, 3)
        // backgroundTab 与 activeTab 均命中标题前缀，但 activeTab 因正在前台激活被轻微降权
        XCTAssertEqual(ranked.first?.tab.id, backgroundTab.id)
        XCTAssertEqual(ranked.last?.tab.id, domainOnlyTab.id)
    }

    func testFetcherCachesSnapshotForTTLAndRecordsUnauthorizedBrowsers() async {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_000)
        }
        final class Counter: @unchecked Sendable {
            var invocations = 0
        }

        let clock = Clock()
        let counter = Counter()

        let fetcher = BrowserTabFetcher(
            cacheTTL: 4.0,
            scriptRunner: { _, script, _ in
                counter.invocations += 1
                if script.contains("com.apple.Safari") {
                    return ProcessRunResult(
                        exitCode: 0,
                        stdoutData: Data("10\t1\t1\t1\t1\tApple\thttps://apple.com\n".utf8),
                        stderrData: Data(),
                        timedOut: false
                    )
                }
                return ProcessRunResult(
                    exitCode: 1,
                    stdoutData: Data(),
                    stderrData: Data("execution error: Not authorized to send Apple events to Google Chrome. (-1743)".utf8),
                    timedOut: false
                )
            },
            runningBundleIDsProvider: {
                // 仅返回 Safari 与 Chrome；未运行的 Arc/Edge 等绝不会被调用
                [SupportedBrowser.safari.bundleIdentifier, SupportedBrowser.chrome.bundleIdentifier]
            },
            nowProvider: { clock.now }
        )

        let first = await fetcher.refreshIfStale(force: false, frontmostBundleID: SupportedBrowser.safari.bundleIdentifier)
        XCTAssertEqual(first.scannedBrowserCount, 2)
        XCTAssertEqual(first.tabs.count, 1)
        XCTAssertEqual(first.unauthorizedBrowsers, [.chrome])
        XCTAssertEqual(counter.invocations, 2)

        // 2 秒内命中缓存，不重复执行脚本
        clock.now = clock.now.addingTimeInterval(2.0)
        _ = await fetcher.refreshIfStale(force: false, frontmostBundleID: SupportedBrowser.safari.bundleIdentifier)
        XCTAssertEqual(counter.invocations, 2)

        // 超过 4 秒 TTL 后重新抓取
        clock.now = clock.now.addingTimeInterval(3.0)
        _ = await fetcher.refreshIfStale(force: false, frontmostBundleID: SupportedBrowser.safari.bundleIdentifier)
        XCTAssertEqual(counter.invocations, 4)

        // 移除缓存中的标签页
        if let tab = first.tabs.first {
            fetcher.removeTabFromCache(tab)
            XCTAssertTrue(fetcher.cachedSnapshot().tabs.isEmpty)
        }
    }

    func testCommandPaletteProvidersPureAndMixedBrowserTabSearch() {
        let tabs = (1...5).map { idx in
            BrowserTabEntry(
                id: "chrome|1|\(idx)|\(idx)",
                browser: .chrome,
                windowID: "1",
                windowIndex: 1,
                tabIndex: idx,
                tabID: "\(idx)",
                title: "OneBoard Design \(idx)",
                url: "https://oneboard.dev/doc/\(idx)",
                isActive: idx == 1,
                isFrontmostBrowser: false
            )
        }
        let snapshot = BrowserTabSnapshot(
            tabs: tabs,
            scannedBrowserCount: 1,
            unauthorizedBrowsers: [],
            fetchedAt: Date()
        )
        let providers = CommandPaletteProviders()

        let pureResults = providers.search(
            query: "tab oneboard",
            previousFrontmostApp: nil,
            browserTabSnapshot: snapshot,
            isPureTabMode: true,
            browserTabSearchEnabled: true,
            dismissPalette: {},
            openLaunchpad: {}
        )
        XCTAssertEqual(pureResults.count, 5)
        XCTAssertTrue(pureResults.allSatisfy { $0.kind == .browserTab })

        let mixedResults = providers.search(
            query: "oneboard",
            previousFrontmostApp: nil,
            browserTabSnapshot: snapshot,
            isPureTabMode: false,
            browserTabSearchEnabled: true,
            dismissPalette: {},
            openLaunchpad: {}
        )
        let mixedTabCount = mixedResults.filter { $0.kind == .browserTab }.count
        XCTAssertEqual(mixedTabCount, 3)

        let disabledResults = providers.search(
            query: "oneboard",
            previousFrontmostApp: nil,
            browserTabSnapshot: snapshot,
            isPureTabMode: false,
            browserTabSearchEnabled: false,
            dismissPalette: {},
            openLaunchpad: {}
        )
        XCTAssertEqual(disabledResults.filter { $0.kind == .browserTab }.count, 0)
    }
}
