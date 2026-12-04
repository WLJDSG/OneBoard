import XCTest
import GRDB
@testable import OneBoardKit

/// 屏幕时光机检索评测集：临时库 + 合成帧回归基线。
/// 以后调权重/改排序逻辑，先跑这一组——20 个典型查询场景的 top 命中不能倒退。
final class ScreenMemorySearchEvalTests: XCTestCase {
    private var dbDir: URL!
    private var store: ScreenMemoryStore!

    override func setUpWithError() throws {
        dbDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("screen-memory-eval-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: dbDir.appendingPathComponent("db.sqlite").path)
        try queue.write { db in
            try ScreenMemoryStore.migrate(db)
            try ScreenMemoryStore.migrateV17(db)
            try ScreenMemoryStore.migrateV18(db)
            try ScreenMemoryStore.migrateV19(db)
            try ScreenMemoryStore.migrateV20(db)
        }
        store = ScreenMemoryStore(dbProvider: { queue })
        try seedFrames()
    }

    override func tearDownWithError() throws {
        store = nil
        if let dbDir { try? FileManager.default.removeItem(at: dbDir) }
        dbDir = nil
    }

    // MARK: - 合成数据

    private func frame(
        id: String,
        hoursAgo: Double,
        appName: String,
        windowTitle: String,
        ocrText: String,
        colors: String = "",
        urlOrPath: String? = nil,
        inputText: String? = nil
    ) throws -> ScreenMemoryFrameRecord {
        let record = ScreenMemoryFrameRecord(
            id: id,
            capturedAt: Date().timeIntervalSince1970 - hoursAgo * 3600,
            sessionId: nil,
            appBundleID: "test.\(appName.lowercased())",
            appName: appName,
            windowTitle: windowTitle,
            urlOrPath: urlOrPath,
            imageRelPath: "\(id).heic",
            dominantColors: colors,
            ocrText: ocrText,
            ocrStatus: 1,
            embedding: LightweightTextEmbedder.embed("\(appName) \(windowTitle)\n\(ocrText)"),
            isEncrypted: 0,
            inputText: inputText,
            captureIntent: 0,
            displayID: 0
        )
        try store.saveFrame(record)
        return record
    }

    private func seedFrames() throws {
        try frame(id: "quote", hoursAgo: 2, appName: "Preview", windowTitle: "季度报价单.pdf",
                  ocrText: "季度报价单\n总计 88,000 元\n报价有效期 30 天", colors: "light")
        try frame(id: "gemini", hoursAgo: 3, appName: "Chrome", windowTitle: "Gemini 官网",
                  ocrText: "gemini 2.0 正式发布\n支持多模态推理")
        try frame(id: "redchart", hoursAgo: 4, appName: "Numbers", windowTitle: "月度经营分析",
                  ocrText: "月度图表\n销售额环比下降 12%", colors: "red,dark")
        try frame(id: "budget-file", hoursAgo: 1, appName: "Finder", windowTitle: "文档",
                  ocrText: "2026 部门预算说明",
                  urlOrPath: "file:///Users/demo/Docs/%E5%AD%A3%E5%BA%A6%E9%A2%84%E7%AE%97.xlsx")
        try frame(id: "safari-boarding", hoursAgo: 5, appName: "Safari", windowTitle: "航班值机",
                  ocrText: "登机牌 CA1234\n座位 32F")
        try frame(id: "chrome-boarding", hoursAgo: 6, appName: "Chrome", windowTitle: "航旅纵横",
                  ocrText: "登机牌 MU5678\n座位 15A")
        try frame(id: "meeting-input", hoursAgo: 0.5, appName: "WeChat", windowTitle: "工作群",
                  ocrText: "群聊消息若干", inputText: "把会议纪要发群里了")
        try frame(id: "terminal", hoursAgo: 8, appName: "Terminal", windowTitle: "zsh",
                  ocrText: "git push origin main\n103 files changed")
    }

    private func topHitID(_ query: String, extraTerms: [String] = []) throws -> String? {
        try store.search(query: query, extraExpandedTerms: extraTerms, limit: 5).first?.frame.id
    }

    // MARK: - 评测断言

    func testDirectKeywordFindsQuote() throws {
        XCTAssertEqual(try topHitID("报价单"), "quote")
    }

    func testTypoQueryStillFindsGemini() throws {
        // 打错字（gemni → gemini）：容错召回不能丢。
        XCTAssertEqual(try topHitID("gemni"), "gemini")
    }

    func testColorFilterFindsRedChart() throws {
        XCTAssertEqual(try topHitID("红色的图表"), "redchart")
    }

    func testFileNameViaURLPath() throws {
        // urlOrPath 进索引后，按文件名搜应直接命中对应帧。
        XCTAssertEqual(try topHitID("季度预算.xlsx"), "budget-file")
        XCTAssertEqual(try topHitID("预算.xlsx"), "budget-file")
    }

    func testAppFilterRestrictsToNamedApp() throws {
        // 「在 Safari 里」硬过滤：登机牌同时存在于 Safari 与 Chrome，只应命中 Safari。
        XCTAssertEqual(try topHitID("在 Safari 里找 登机牌"), "safari-boarding")
        XCTAssertEqual(try topHitID("在 Chrome 里 登机牌"), "chrome-boarding")
    }

    func testUserTypedTextRanksFirst() throws {
        // 「你输入过」信号：用户亲手输入的词应压过同词 OCR 命中。
        XCTAssertEqual(try topHitID("会议纪要"), "meeting-input")
    }

    func testEmptyQueryShowsTimelineNewestFirst() throws {
        let hits = try store.search(query: " ", limit: 10)
        guard hits.count >= 2 else { return XCTFail("时间轴至少应返回 2 帧") }
        XCTAssertGreaterThanOrEqual(hits[0].frame.capturedAt, hits[1].frame.capturedAt)
    }

    func testZeroResultQueryFallsBackToSemantic() throws {
        // 无任何字面命中时必须兜底，不能返回空。
        let hits = try store.search(query: "深海潜水课程", limit: 5)
        XCTAssertFalse(hits.isEmpty)
    }

    func testExtractAppFilterPatterns() {
        XCTAssertEqual(ScreenMemoryStore.extractAppFilter(from: "在 Safari 里找 登机牌"), "Safari")
        XCTAssertEqual(ScreenMemoryStore.extractAppFilter(from: "在微信中的报价"), "微信")
        XCTAssertEqual(ScreenMemoryStore.extractAppFilter(from: "用 Chrome 搜索 gemini"), "Chrome")
        XCTAssertNil(ScreenMemoryStore.extractAppFilter(from: "报价单"))
        // 匹配不到任何 App 名时会退回关键词检索，这里只验证解析本身不误报时间词。
        XCTAssertNil(ScreenMemoryStore.extractAppFilter(from: "昨天 报价单"))
    }
}
