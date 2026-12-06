import XCTest
@testable import OneBoardKit

/// 命令面板内联屏幕记忆的触发门禁：自然语言召回，显式前缀命令不参与。
@MainActor
final class CommandPaletteScreenMemoryTests: XCTestCase {
    func testInlineRecallAcceptsNaturalLanguageQueries() {
        XCTAssertTrue(CommandPaletteProviders.shouldSearchScreenMemoryInline("昨天下午红色的报价单"))
        XCTAssertTrue(CommandPaletteProviders.shouldSearchScreenMemoryInline("报价单 2026-Q4"))
        XCTAssertTrue(CommandPaletteProviders.shouldSearchScreenMemoryInline("访达"))
    }

    func testInlineRecallSkipsPrefixesAndShortQueries() {
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("报"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("mem 昨天"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("回忆 报价单"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("port 3000"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("8080"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("todo 买菜"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("tr hello"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("step"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("ai"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("? 报价单"))
    }

    func testScreenMemoryPrefixParsing() {
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("mem"), "")
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("回忆"), "")
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("mem 昨天"), "昨天")
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("回忆 报价单"), "报价单")
        XCTAssertNil(CommandPaletteProviders.extractScreenMemoryPrefix("昨天 报价单"))
    }

    func testQuestionQueryDetection() {
        XCTAssertTrue(CommandPaletteProviders.isQuestionQuery("wine怎么用"))
        XCTAssertTrue(CommandPaletteProviders.isQuestionQuery("刚才和谁聊过天"))
        XCTAssertTrue(CommandPaletteProviders.isQuestionQuery("how to install wine"))
        XCTAssertTrue(CommandPaletteProviders.isQuestionQuery("报价单在哪？"))
        XCTAssertFalse(CommandPaletteProviders.isQuestionQuery("wine"))
        XCTAssertFalse(CommandPaletteProviders.isQuestionQuery("Safari"))
        XCTAssertFalse(CommandPaletteProviders.isQuestionQuery("报价单"))
    }

    func testQuestionQueryPlacesDirectAskFirstAndFiltersNoisyScreenFrames() {
        let providers = CommandPaletteProviders()
        let now = Date().timeIntervalSince1970
        let hits: [ScreenMemorySearchHit] = [
            makeHit(id: "clip-1", sourceType: 2, appName: "剪贴板", windowTitle: "截图文字 · 回想", snippet: "wine怎么安装", score: 5.0, capturedAt: now - 60),
            makeHit(id: "screen-noise", sourceType: 0, appName: "WorkBuddy", windowTitle: "WorkBuddy", snippet: "也不知道怎么用", score: 4.8, capturedAt: now - 120),
            makeHit(id: "file-1", sourceType: 1, appName: "文件", windowTitle: "如何安装和使用 wine.txt", urlOrPath: "/Users/test/如何安装和使用 wine.txt", snippet: "brew install --cask wine", score: 4.5, capturedAt: now - 180),
            makeHit(id: "screen-wine", sourceType: 0, appName: "Safari", windowTitle: "WineHQ", snippet: "wine 运行命令", score: 4.2, capturedAt: now - 240),
        ]

        let results = providers.search(
            query: "wine怎么用",
            previousFrontmostApp: nil,
            screenMemoryHits: hits,
            dismissPalette: {},
            openLaunchpad: {}
        )

        XCTAssertEqual(results.first?.id, "screenMemory.askInline")
        XCTAssertTrue(results.first?.title.contains("wine怎么用") == true)

        let memoryFrames = results.filter { $0.id.hasPrefix("screenMemory.frame.") }
        // Command+Space 搜索屏蔽画面记忆与剪贴板，仅保留高直达价值的文件记忆
        XCTAssertEqual(memoryFrames.map(\.id), ["screenMemory.frame.file-1"])
        XCTAssertEqual(memoryFrames[0].title, "如何安装和使用 wine.txt")
        // 顶部已有直接提问入口，不再在底部重复追加 showAll
        XCTAssertFalse(results.contains { $0.id == "screenMemory.showAll" })
    }

    func testKeywordQueryCapsMemoriesAndKeepsAskRowVisible() {
        let providers = CommandPaletteProviders()
        let now = Date().timeIntervalSince1970
        let hits: [ScreenMemorySearchHit] = [
            makeHit(id: "screen-1", sourceType: 0, appName: "Safari", windowTitle: "WineHQ", snippet: "wine 官网文档", score: 5.0, capturedAt: now - 10),
            makeHit(id: "screen-2", sourceType: 0, appName: "WorkBuddy", windowTitle: "WorkBuddy", snippet: "wine 配置说明", score: 4.9, capturedAt: now - 20),
            makeHit(id: "clip-1", sourceType: 2, appName: "剪贴板", windowTitle: "剪贴板", snippet: "wine --version", score: 4.5, capturedAt: now - 30),
            makeHit(id: "file-1", sourceType: 1, appName: "文件", windowTitle: "如何安装和使用 wine.txt", urlOrPath: "/Users/test/如何安装和使用 wine.txt", snippet: "wine 安装教程", score: 4.0, capturedAt: now - 40),
            makeHit(id: "noise-1", sourceType: 0, appName: "WorkBuddy", windowTitle: "聊天", snippet: "完全无关的内容", score: 3.0, capturedAt: now - 50),
        ]

        let results = providers.search(
            query: "wine",
            previousFrontmostApp: nil,
            screenMemoryHits: hits,
            dismissPalette: {},
            openLaunchpad: {}
        )

        let memoryFrames = results.filter { $0.id.hasPrefix("screenMemory.frame.") }
        // Command+Space 搜索屏蔽画面与剪贴板记忆，仅保留命中的文件记忆
        XCTAssertEqual(memoryFrames.map(\.id), [
            "screenMemory.frame.file-1",
        ])
        XCTAssertTrue(results.contains { $0.id == "screenMemory.showAll" })
        XCTAssertFalse(results.contains { $0.id == "screenMemory.askInline" })
    }

    func testContiguousPhraseFiltersSingleBigramPartialNoise() {
        let providers = CommandPaletteProviders()
        let now = Date().timeIntervalSince1970
        let hits: [ScreenMemorySearchHit] = [
            makeHit(id: "file-exact", sourceType: 1, appName: "文件", windowTitle: "物理常数笔记.md", urlOrPath: "/Users/test/物理常数笔记.md", snippet: "物理常数与航天笔记", score: 5.0, capturedAt: now - 10),
            makeHit(id: "clip-exact", sourceType: 2, appName: "剪贴板", windowTitle: "剪贴板", snippet: "物理常数", score: 4.95, capturedAt: now - 15),
            makeHit(id: "screen-partial", sourceType: 0, appName: "Antigravity", windowTitle: "Chat", snippet: "数学物理的知识", score: 4.9, capturedAt: now - 20),
            makeHit(id: "file-partial", sourceType: 1, appName: "文件", windowTitle: "README.md", urlOrPath: "/Users/test/README.md", snippet: "允许贴到物理屏幕顶边", score: 4.8, capturedAt: now - 30),
        ]

        let results = providers.search(
            query: "物理常数",
            previousFrontmostApp: nil,
            screenMemoryHits: hits,
            dismissPalette: {},
            openLaunchpad: {}
        )

        let memoryFrames = results.filter { $0.id.hasPrefix("screenMemory.frame.") }
        XCTAssertEqual(memoryFrames.map(\.id), ["screenMemory.frame.file-exact"])
    }

    private func makeHit(
        id: String,
        sourceType: Int,
        appName: String,
        windowTitle: String,
        urlOrPath: String? = nil,
        snippet: String,
        score: Double,
        capturedAt: TimeInterval
    ) -> ScreenMemorySearchHit {
        let frame = ScreenMemoryFrameRecord(
            id: id,
            capturedAt: capturedAt,
            sessionId: nil,
            appBundleID: "com.example.app",
            appName: appName,
            windowTitle: windowTitle,
            urlOrPath: urlOrPath,
            imageRelPath: "",
            dominantColors: "",
            ocrText: snippet,
            ocrStatus: 1,
            embedding: nil,
            isEncrypted: 0,
            inputText: nil,
            captureIntent: 0,
            displayID: 0,
            sourceType: sourceType
        )
        return ScreenMemorySearchHit(
            frame: frame,
            sessionSummary: nil,
            expandedTags: nil,
            score: score,
            matchReason: "关键词命中",
            matchedSnippet: snippet,
            matchSource: nil,
            groupedCount: 1
        )
    }
}
