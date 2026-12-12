import XCTest
import GRDB
@testable import OneBoardKit
@testable import OneBoardLocalIntelligence

/// 问答级评测集（P0#3）+ 多源记忆（文件/剪贴板）与实体索引回归。
/// 覆盖四块：实体抽取与「和谁聊过天」意图命中、证据按会话分组、答案级校验断言、放宽重检索。
final class ScreenMemoryQAMultiSourceTests: XCTestCase {
    private var dbDir: URL!
    private var store: ScreenMemoryStore!

    override func setUpWithError() throws {
        dbDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("screen-memory-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: dbDir.appendingPathComponent("db.sqlite").path)
        try queue.write { db in
            try ScreenMemoryStore.migrate(db)
            try ScreenMemoryStore.migrateV17(db)
            try ScreenMemoryStore.migrateV18(db)
            try ScreenMemoryStore.migrateV19(db)
            try ScreenMemoryStore.migrateV20(db)
            try ScreenMemoryStore.migrateV21(db)
            try ScreenMemoryStore.migrateV22(db)
        }
        store = ScreenMemoryStore(dbProvider: { queue })
    }

    override func tearDownWithError() throws {
        store = nil
        if let dbDir { try? FileManager.default.removeItem(at: dbDir) }
        dbDir = nil
    }

    private func frame(
        id: String,
        hoursAgo: Double,
        appName: String,
        windowTitle: String,
        ocrText: String,
        urlOrPath: String? = nil,
        sourceType: Int = 0
    ) throws -> ScreenMemoryFrameRecord {
        let record = ScreenMemoryFrameRecord(
            id: id,
            capturedAt: Date().timeIntervalSince1970 - hoursAgo * 3600,
            sessionId: nil,
            appBundleID: "test.\(appName.lowercased())",
            appName: appName,
            windowTitle: windowTitle,
            urlOrPath: urlOrPath,
            imageRelPath: sourceType == 0 ? "\(id).heic" : "",
            dominantColors: "",
            ocrText: ocrText,
            ocrStatus: 1,
            embedding: LightweightTextEmbedder.embed("\(appName) \(windowTitle)\n\(ocrText)"),
            isEncrypted: 0,
            inputText: nil,
            captureIntent: 0,
            displayID: 0,
            sourceType: sourceType
        )
        try store.saveFrame(record)
        return record
    }

    // MARK: - 实体抽取（纯函数）

    func testEntityExtractionFromChatTitle() {
        let entities = ScreenMemoryEntityExtractor.extract(
            appName: "微信", windowTitle: "吴林鑫", urlOrPath: nil, appBundleID: "com.tencent.xinWeChat"
        )
        XCTAssertTrue(entities.contains { $0.type == .person && $0.value == "吴林鑫" })
    }

    func testEntityExtractionFromSeparatedTitle() {
        let entities = ScreenMemoryEntityExtractor.extract(
            appName: "Notes", windowTitle: "朋友 - 吴林鑫", urlOrPath: nil
        )
        XCTAssertTrue(entities.contains { $0.type == .person && $0.value == "吴林鑫" })
    }

    func testEntityExtractionFromFilePath() {
        let entities = ScreenMemoryEntityExtractor.extract(
            appName: "Finder", windowTitle: "文档",
            urlOrPath: "/Users/demo/Docs/季度预算.xlsx"
        )
        XCTAssertTrue(entities.contains { $0.type == .file && $0.value == "季度预算.xlsx" })
    }

    func testEntityExtractionFromURL() {
        let entities = ScreenMemoryEntityExtractor.extract(
            appName: "Safari", windowTitle: "首页", urlOrPath: "https://docs.qq.com/doc/abc"
        )
        XCTAssertTrue(entities.contains { $0.type == .url && $0.value == "docs.qq.com" })
    }

    func testEntityExtractionFromMailTitle() {
        let entities = ScreenMemoryEntityExtractor.extract(
            appName: "Notes", windowTitle: "wulinjun@example.com", urlOrPath: nil
        )
        XCTAssertTrue(entities.contains { $0.type == .person && $0.value.contains("wulinjun@example.com") })
    }

    func testGenericTitleYieldsNoEntity() {
        let entities = ScreenMemoryEntityExtractor.extract(
            appName: "Safari", windowTitle: "新标签页", urlOrPath: nil
        )
        XCTAssertTrue(entities.isEmpty)
    }

    // MARK: - 实体索引 +「和谁聊过天」意图命中

    func testWhoQuestionBoostsPersonFrame() throws {
        try frame(id: "chat-wu", hoursAgo: 1, appName: "WeChat", windowTitle: "吴林鑫",
                  ocrText: "聊了屏幕时光机的排期和演示时间")
        try frame(id: "noise", hoursAgo: 0.5, appName: "Finder", windowTitle: "下载", ocrText: "一堆安装包")

        // 实体表直查：「和谁聊过天」词面不含人名，靠最近联系人意图兜底。
        let match = try store.matchingEntityFrameIDs(query: "和谁聊过天")
        XCTAssertTrue(match.entities.contains { $0.type == .person && $0.value == "吴林鑫" })
        XCTAssertTrue(match.frameIDs.contains("chat-wu"))

        let top = try store.search(query: "和谁聊过天", limit: 3, boostFrameIDs: match.frameIDs).first
        XCTAssertEqual(top?.frame.id, "chat-wu")
        XCTAssertEqual(top?.matchReason, "实体命中")
    }

    func testEntityTokenMatchBoostsFrame() throws {
        try frame(id: "budget-frame", hoursAgo: 2, appName: "Finder", windowTitle: "文档",
                  ocrText: "2026 部门预算说明", urlOrPath: "/Users/demo/Docs/季度预算.xlsx")

        let match = try store.matchingEntityFrameIDs(query: "季度预算")
        XCTAssertTrue(match.entities.contains { $0.type == .file && $0.value == "季度预算.xlsx" })
        let hits = try store.search(query: "季度预算", limit: 3, boostFrameIDs: match.frameIDs)
        XCTAssertTrue(hits.contains { $0.frame.id == "budget-frame" })
    }

    // MARK: - 实体直答（「谁」类问题零模型确定性回答）

    func testDirectEntityQuestionDetection() {
        let person = [ScreenMemoryEntity(type: .person, value: "吴林鑫")]
        XCTAssertTrue(ScreenMemoryQAComposer.isDirectEntityQuestion("刚才和谁聊过天", entities: person))
        XCTAssertFalse(ScreenMemoryQAComposer.isDirectEntityQuestion("刚才聊了什么", entities: person))
        XCTAssertFalse(ScreenMemoryQAComposer.isDirectEntityQuestion(
            "刚才和谁聊过天",
            entities: [ScreenMemoryEntity(type: .file, value: "季度预算.xlsx")]
        ))
    }

    func testDirectEntityAnswerNamesPersonAppAndTime() {
        let frame = ScreenMemoryFrameRecord(
            id: "chat-wu", capturedAt: Date().timeIntervalSince1970, sessionId: "s1",
            appBundleID: "com.tencent.xinWeChat", appName: "微信", windowTitle: "朋友 - 吴林鑫", urlOrPath: nil,
            imageRelPath: "", dominantColors: "", ocrText: "聊了回想方案", ocrStatus: 1,
            embedding: nil, isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 0
        )
        let chatHit = ScreenMemorySearchHit(
            frame: frame, sessionSummary: nil, expandedTags: nil,
            score: 3, matchReason: "实体命中", matchedSnippet: nil, matchSource: nil, groupedCount: 0
        )
        let answer = ScreenMemoryQAComposer.directEntityAnswer(
            question: "刚才和谁聊过天",
            entities: [ScreenMemoryEntity(type: .person, value: "吴林鑫")],
            hits: [chatHit]
        )
        XCTAssertNotNil(answer)
        let validation = ScreenMemoryQAComposer.validateAnswer(answer ?? "")
        // 结论必须是完整一句话且包含人名，绝不能退化成只有来源行。
        XCTAssertFalse(validation.onlySources)
        XCTAssertTrue(validation.conclusion.contains("吴林鑫"))
        XCTAssertTrue(validation.conclusion.contains("微信"))
        XCTAssertTrue((answer ?? "").contains("来源："))
    }

    func testDirectEntityAnswerNilWithoutHits() {
        XCTAssertNil(ScreenMemoryQAComposer.directEntityAnswer(
            question: "刚才和谁聊过天",
            entities: [ScreenMemoryEntity(type: .person, value: "吴林鑫")],
            hits: []
        ))
    }

    // MARK: - 证据分组（P0#2）

    private func hit(id: String, sessionId: String?, score: Double, summary: String?) -> ScreenMemorySearchHit {
        let frame = ScreenMemoryFrameRecord(
            id: id, capturedAt: Date().timeIntervalSince1970, sessionId: sessionId,
            appBundleID: "", appName: "App", windowTitle: "标题 \(id)", urlOrPath: nil,
            imageRelPath: "", dominantColors: "", ocrText: "正文 \(id)", ocrStatus: 1,
            embedding: nil, isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 0
        )
        return ScreenMemorySearchHit(
            frame: frame, sessionSummary: summary, expandedTags: nil,
            score: score, matchReason: "文字命中", matchedSnippet: nil, matchSource: nil, groupedCount: 0
        )
    }

    func testEvidenceGroupingCollapsesSameSession() {
        let hits = [
            hit(id: "a1", sessionId: "s1", score: 3, summary: "讨论屏幕时光机排期"),
            hit(id: "a2", sessionId: "s1", score: 2, summary: "讨论屏幕时光机排期"),
            hit(id: "a3", sessionId: "s1", score: 1, summary: "讨论屏幕时光机排期"),
            hit(id: "b1", sessionId: "s2", score: 1.5, summary: "看季度预算表"),
        ]
        let groups = ScreenMemoryQAComposer.groupBySession(hits)
        XCTAssertEqual(groups.count, 2)
        // 每组保留得分最高的代表帧。
        XCTAssertEqual(groups[0].representative.frame.id, "a1")
        XCTAssertEqual(groups[0].frameCount, 3)
        XCTAssertEqual(groups[1].representative.frame.id, "b1")
    }

    func testEvidenceContextContainsSummaryAndEntities() {
        let hits = [hit(id: "a1", sessionId: "s1", score: 3, summary: "讨论屏幕时光机排期")]
        let entities = [ScreenMemoryEntity(type: .person, value: "吴林鑫")]
        let context = ScreenMemoryQAComposer.composeEvidenceContext(hits: hits, entities: entities)
        XCTAssertTrue(context.contains("会话摘要：讨论屏幕时光机排期"))
        XCTAssertTrue(context.contains("联系人 吴林鑫"))
        // 同组折叠提示
        let multi = ScreenMemoryQAComposer.composeEvidenceContext(
            hits: [hit(id: "a1", sessionId: "s1", score: 3, summary: nil),
                   hit(id: "a2", sessionId: "s1", score: 2, summary: nil)],
            entities: []
        )
        XCTAssertTrue(multi.contains("同场景还有 1 张相近画面"))
    }

    // MARK: - 答案级校验（P0#3 答案断言）

    func testAnswerValidationNormalAnswer() {
        let raw = "你和吴林鑫聊过屏幕时光机的排期。\n来源：12月5日 微信"
        let validation = ScreenMemoryQAComposer.validateAnswer(raw)
        XCTAssertFalse(validation.notFound)
        XCTAssertFalse(validation.onlySources)
        XCTAssertFalse(validation.templateLeak)
        XCTAssertTrue(validation.conclusion.contains("吴林鑫"))
        XCTAssertEqual(validation.sources, ["12月5日 微信"])
    }

    func testAnswerValidationNotFound() {
        let validation = ScreenMemoryQAComposer.validateAnswer("未在记忆中找到")
        XCTAssertTrue(validation.notFound)
    }

    func testAnswerValidationOnlySources() {
        let validation = ScreenMemoryQAComposer.validateAnswer("来源：12月5日 微信，12月4日 Safari")
        XCTAssertTrue(validation.onlySources)
        XCTAssertEqual(validation.sources.count, 2)
    }

    func testAnswerValidationTemplateLeak() {
        XCTAssertTrue(ScreenMemoryQAComposer.looksLikeTemplateLeak("示例：你和 A 聊过屏幕时光机"))
        XCTAssertTrue(ScreenMemoryQAComposer.looksLikeTemplateLeak("不要输出解释"))
        XCTAssertFalse(ScreenMemoryQAComposer.looksLikeTemplateLeak("你和吴林鑫聊过排期。"))
    }

    func testFinalizeAnswerPatchesOnlySources() {
        let patched = ScreenMemoryQAComposer.finalizeAnswer("来源：12月5日 微信")
        XCTAssertNotNil(patched)
        XCTAssertTrue(patched?.contains("来源：") ?? false)
        XCTAssertFalse(ScreenMemoryQAComposer.validateAnswer(patched ?? "").onlySources)
        // 模型正常答案原样通过
        let normal = ScreenMemoryQAComposer.finalizeAnswer("你和吴林鑫聊过排期。\n来源：12月5日 微信")
        XCTAssertEqual(normal, "你和吴林鑫聊过排期。\n来源：12月5日 微信")
    }

    func testQAPromptCarriesFollowUpContext() {
        let prompt = ScreenMemoryQAComposer.qaPrompt(
            question: "那次还聊了什么",
            context: "[1] 记录",
            followUp: (question: "和谁聊过天", answer: "和吴林鑫聊了排期。")
        )
        XCTAssertTrue(prompt.contains("上一轮问题：和谁聊过天"))
        XCTAssertTrue(prompt.contains("上一轮答案：和吴林鑫聊了排期"))
        XCTAssertTrue(prompt.contains("问题：那次还聊了什么"))
    }

    // MARK: - 放宽重检索（P1#4）

    func testRelaxedRetryFindsFrameOutsideTimeFilter() async throws {
        // 记录是「今天」的，但查询带「昨天」时间词——严格检索时间窗内无候选。
        try frame(id: "quote-today", hoursAgo: 2, appName: "Preview", windowTitle: "季度报价单.pdf",
                  ocrText: "季度报价单 总计 88,000 元")

        let strict = try store.search(query: "昨天 报价单", limit: 5)
        XCTAssertTrue(strict.allSatisfy { $0.matchReason == "暂无直接命中" } || strict.isEmpty)

        let relaxed = try await store.searchRelaxedAsync(query: "昨天 报价单", limit: 5)
        XCTAssertTrue(relaxed.usedRelaxed)
        XCTAssertTrue(relaxed.hits.contains { $0.frame.id == "quote-today" && $0.matchReason != "暂无直接命中" })
    }

    func testRelaxedRetrySkippedWhenStrictFound() async throws {
        try frame(id: "quote-2", hoursAgo: 2, appName: "Preview", windowTitle: "季度报价单.pdf",
                  ocrText: "季度报价单 总计 88,000 元")
        let result = try await store.searchRelaxedAsync(query: "报价单", limit: 5)
        XCTAssertFalse(result.usedRelaxed)
        XCTAssertEqual(result.hits.first?.frame.id, "quote-2")
    }

    // MARK: - 文件索引（P1#5）

    func testFileIndexerIndexesTextFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-index-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("会议纪要.md")
        try "关于屏幕时光机项目的会议纪要\n决议：下周发布问答功能".write(to: fileURL, atomically: true, encoding: .utf8)

        let indexer = ScreenMemoryFileIndexer(storeProvider: { self.store })
        let count = try indexer.scanIncremental(dirs: [dir], limit: 10)
        XCTAssertEqual(count, 1)

        let hits = try store.search(query: "会议纪要", limit: 5)
        XCTAssertTrue(hits.contains { $0.frame.sourceType == 1 && $0.frame.windowTitle == "会议纪要.md" })

        // mtime 未变：再扫一轮不再入库。
        let again = try indexer.scanIncremental(dirs: [dir], limit: 10)
        XCTAssertEqual(again, 0)
    }

    func testFileIndexerExtractsMarkdown() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-index-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("a.md")
        try "# 标题\n正文第一段\n\n正文第二段".write(to: fileURL, atomically: true, encoding: .utf8)
        let text = ScreenMemoryFileIndexer.extractText(from: fileURL)
        XCTAssertEqual(text, "标题\n正文第一段\n正文第二段")
    }

    func testFileIndexerSkipsExcludedPaths() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-index-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // node_modules 与 keychains 目录里的文档不索引。
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        try "should be ignored".write(to: dir.appendingPathComponent("node_modules/x.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("keychains"), withIntermediateDirectories: true)
        try "should be ignored too".write(to: dir.appendingPathComponent("keychains/secret.md"), atomically: true, encoding: .utf8)
        try "应该被索引的文档".write(to: dir.appendingPathComponent("正常文档.txt"), atomically: true, encoding: .utf8)

        let candidates = ScreenMemoryFileIndexer.collectCandidates(in: [dir])
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.lastPathComponent, "正常文档.txt")
    }

    func testFileFrameRemovedWhenFileDeleted() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-index-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("待删除.md")
        try "内容".write(to: fileURL, atomically: true, encoding: .utf8)
        let indexer = ScreenMemoryFileIndexer(storeProvider: { self.store })
        _ = try indexer.scanIncremental(dirs: [dir], limit: 10)

        try FileManager.default.removeItem(at: fileURL)
        // 全量清单轮：文件已不在候选清单里，索引同步清理。
        _ = try indexer.scanIncremental(dirs: [dir], limit: 10, fullList: true)
        let remains = try store.search(query: "待删除", limit: 5)
        XCTAssertFalse(remains.contains { $0.frame.sourceType == 1 })
    }

    // MARK: - 剪贴板记忆（P1#6）

    func testClipboardMemorySearchableAndDeduped() async throws {
        let text = "服务器 ssh root@10.0.0.8 密码见文档"
        try store.saveClipboardMemoryFrame(text: text, title: "服务器 ssh", sourceAppBundleID: nil, capturedAt: Date().timeIntervalSince1970)

        let hits = try store.search(query: "服务器 ssh", limit: 5)
        XCTAssertTrue(hits.contains { $0.frame.sourceType == 2 && $0.frame.appName == "剪贴板" })

        // 去重：最近 3 条相同内容不再入库。
        let recent = try store.recentClipboardMemoryTexts(limit: 3)
        XCTAssertTrue(recent.contains { $0 == text })
    }

    func testClipboardBridgeSanitizesSensitiveContent() {
        // 脱敏链路：桥接入库内容里的手机号/邮箱已被打码（ScreenMemoryInputSanitizer 既有断言）。
        let sanitized = ScreenMemoryInputSanitizer.sanitize("联系我 13812345678")
        XCTAssertFalse(sanitized.contains("13812345678"))
    }

    // MARK: - v3 长期个人知识库、分层清理、长历史检索与追问指代消解

    func testKnowledgeFactsUpsertMergeAndSearch() throws {
        let first = try store.upsertFact(
            category: .project,
            subject: "OneBoard",
            fact: "正在开发 macOS 效率工具 OneBoard",
            sourceType: "session",
            sourceRefs: ["s1"]
        )
        XCTAssertEqual(first.evidenceCount, 1)

        let merged = try store.upsertFact(
            category: .project,
            subject: "OneBoard",
            fact: "正在开发 macOS 效率工具 OneBoard（SwiftUI）",
            sourceType: "session",
            sourceRefs: ["s2"]
        )
        XCTAssertEqual(merged.id, first.id)
        XCTAssertEqual(merged.evidenceCount, 2)

        let hits = try store.searchRelevantFacts(query: "OneBoard", limit: 5)
        XCTAssertEqual(hits.first?.id, first.id)

        let selfHits = try store.searchRelevantFacts(query: "关于我最近在忙什么", limit: 5)
        XCTAssertTrue(selfHits.contains { $0.id == first.id })
    }

    func testTieredPrunePreservesFilesSessionsAndFacts() throws {
        let oldTimestamp = Date().timeIntervalSince1970 - 15 * 86_400
        let visual = ScreenMemoryFrameRecord(
            id: "old-visual", capturedAt: oldTimestamp, sessionId: nil,
            appBundleID: "com.apple.Safari", appName: "Safari", windowTitle: "新闻", urlOrPath: nil,
            imageRelPath: "", dominantColors: "", ocrText: "普通浏览内容", ocrStatus: 1,
            embedding: nil, isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 0
        )
        try store.saveFrame(visual)
        try store.saveFileFrame(path: "/Users/demo/notes.md", fileName: "notes.md", modifiedAt: oldTimestamp, text: "长期架构笔记内容")
        let fact = try store.upsertFact(category: .skillTool, subject: "Swift", fact: "主力语言是 Swift")

        try store.pruneExpired(retentionDays: 7, sessionRetentionDays: 180)

        let visualHits = try store.search(query: "普通浏览内容", limit: 5)
        XCTAssertFalse(visualHits.contains { $0.frame.id == "old-visual" })

        let fileHits = try store.search(query: "长期架构笔记", limit: 5)
        XCTAssertTrue(fileHits.contains { $0.frame.sourceType == 1 && $0.frame.windowTitle == "notes.md" })

        let facts = try store.fetchFacts()
        XCTAssertTrue(facts.contains { $0.id == fact.id })
    }

    func testFollowUpCoreferenceQueryRewriteAndDirectClipboard() {
        let rewritten = ScreenMemoryQAComposer.rewriteFollowUpQuery(
            followUp: "他发了什么链接？",
            previousQuestion: "刚才和谁聊过天",
            previousAnswer: "你在微信里和吴林鑫聊过天。\n来源：微信",
            previousEntities: [ScreenMemoryEntity(type: .person, value: "吴林鑫")]
        )
        XCTAssertTrue(rewritten.contains("吴林鑫"))
        XCTAssertTrue(rewritten.contains("链接"))

        let clipFrame = ScreenMemoryFrameRecord(
            id: "clip-1", capturedAt: Date().timeIntervalSince1970, sessionId: nil,
            appBundleID: "", appName: "剪贴板", windowTitle: "https://example.com", urlOrPath: nil,
            imageRelPath: "", dominantColors: "", ocrText: "https://example.com/report", ocrStatus: 1,
            embedding: nil, isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 2
        )
        let clipHit = ScreenMemorySearchHit(
            frame: clipFrame, sessionSummary: nil, expandedTags: nil,
            score: 2, matchReason: "时间轴", matchedSnippet: nil, matchSource: nil, groupedCount: 0
        )
        let clipAnswer = ScreenMemoryQAComposer.directClipboardAnswer(question: "我刚才复制了什么", hits: [clipHit])
        XCTAssertNotNil(clipAnswer)
        XCTAssertTrue(clipAnswer?.contains("https://example.com/report") ?? false)
    }

    func testFileIndexerChunkingAndSensitiveExclusions() {
        let longText = (1...60).map { "第 \($0) 段：这是用于测试长文档分块切分的段落内容，确保后半段同样能进入全文检索。" }.joined(separator: "\n")
        let chunks = ScreenMemoryFileIndexer.chunkText(longText, maxChunkChars: 400, overlapChars: 40)
        XCTAssertGreaterThan(chunks.count, 3)
        XCTAssertTrue(chunks.last?.contains("第 60 段") ?? false)

        XCTAssertTrue(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/.ssh/id_rsa"))
        XCTAssertTrue(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/project/.env"))
        XCTAssertTrue(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/certs/server.pem"))
        XCTAssertFalse(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/Documents/方案.md"))
    }

    func testSupersedeFactCrossSourceDedupAndEraseByApp() throws {
        // 1. 冲突覆写：supersedeFact 标记旧事实过时并移出检索
        let oldFact = try store.upsertFact(category: .project, subject: "方案", fact: "正在推进旧版方案 A")
        try store.supersedeFact(id: oldFact.id)
        let activeFacts = try store.fetchFacts()
        XCTAssertFalse(activeFacts.contains { $0.id == oldFact.id })

        // 2. 跨源去重：同路径的画面帧与文件分块应合并为同一证据组
        let screenFrame = ScreenMemoryFrameRecord(
            id: "scr-1", capturedAt: Date().timeIntervalSince1970, sessionId: "s-preview",
            appBundleID: "com.apple.Preview", appName: "Preview", windowTitle: "预算.pdf",
            urlOrPath: "/Users/demo/预算.pdf", imageRelPath: "a.heic", dominantColors: "",
            ocrText: "预算总计 10 万", ocrStatus: 1, embedding: nil, isEncrypted: 0,
            inputText: nil, captureIntent: 0, displayID: 0, sourceType: 0
        )
        let fileFrame = ScreenMemoryFrameRecord(
            id: "file-1", capturedAt: Date().timeIntervalSince1970, sessionId: nil,
            appBundleID: "", appName: "文件", windowTitle: "预算.pdf",
            urlOrPath: "/Users/demo/预算.pdf", imageRelPath: "", dominantColors: "",
            ocrText: "预算总计 10 万（原文）", ocrStatus: 1, embedding: nil, isEncrypted: 0,
            inputText: nil, captureIntent: 0, displayID: 0, sourceType: 1
        )
        let groups = ScreenMemoryQAComposer.groupBySession([
            ScreenMemorySearchHit(frame: screenFrame, sessionSummary: nil, expandedTags: nil, score: 4, matchReason: "文字命中", matchedSnippet: nil, matchSource: nil, groupedCount: 0),
            ScreenMemorySearchHit(frame: fileFrame, sessionSummary: nil, expandedTags: nil, score: 3, matchReason: "文字命中", matchedSnippet: nil, matchSource: nil, groupedCount: 0),
        ])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.frameCount, 2)

        // 3. 按应用批量遗忘
        try store.saveFrame(screenFrame)
        let removed = try store.eraseByApp(bundleID: "com.apple.Preview")
        XCTAssertEqual(removed, 1)
        let remaining = try store.search(query: "预算总计", limit: 5)
        XCTAssertFalse(remaining.contains { $0.frame.id == "scr-1" })
    }

    func testRepetitionLoopDetectionAndSanitization() {
        let looped = "OneBoard 的功能包括预览、智能分析、切换深色、文件索引、切换深色、文件索引、切换深色、文件索引、切换深色、"
        XCTAssertTrue(ScreenMemoryQAComposer.looksLikeRepetitionLoop(looped))

        let cleaned = ScreenMemoryQAComposer.finalizeAnswer(looped)
        XCTAssertEqual(cleaned, "OneBoard 的功能包括预览、智能分析、切换深色、文件索引。")
        XCTAssertFalse(ScreenMemoryQAComposer.looksLikeRepetitionLoop(cleaned ?? ""))

        let normal = "OneBoard 支持剪贴板历史、截图录屏、快捷搜索与本地知识库。\n来源：个人知识库"
        XCTAssertFalse(ScreenMemoryQAComposer.looksLikeRepetitionLoop(normal))
        XCTAssertEqual(ScreenMemoryQAComposer.finalizeAnswer(normal), normal)
    }

    func testSensitiveRecoveryFilesAreExcludedFromFileIndex() {
        XCTAssertTrue(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/Downloads/github-recovery-codes.txt"))
        XCTAssertTrue(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/Documents/hexhub-recovery-key-2026.txt"))
        XCTAssertTrue(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/Documents/wallet-mnemonic.md"))
        XCTAssertFalse(ScreenMemoryFileIndexer.isExcludedPath("/Users/demo/Documents/api-security-guide.md"))
    }

    func testFileEvidenceFullChunkAndBareTitleDetection() {
        let longBody = String(repeating: "前置说明内容。", count: 100) + "\n5.安装 Wine：brew install --cask wine-stable\n7.运行程序：wine app.exe"
        let fileFrame = ScreenMemoryFrameRecord(
            id: "file-wine-1", capturedAt: Date().timeIntervalSince1970, sessionId: nil,
            appBundleID: "", appName: "文件", windowTitle: "如何安装和使用 wine.txt（片段 1/2）",
            urlOrPath: "/Users/demo/如何安装和使用 wine.txt", imageRelPath: "", dominantColors: "",
            ocrText: longBody, ocrStatus: 1, embedding: nil, isEncrypted: 0,
            inputText: nil, captureIntent: 0, displayID: 0, sourceType: 1
        )
        let hit = ScreenMemorySearchHit(
            frame: fileFrame, sessionSummary: nil, expandedTags: nil,
            score: 4.5, matchReason: "文字命中", matchedSnippet: nil, matchSource: nil, groupedCount: 0
        )

        let context = ScreenMemoryQAComposer.composeEvidenceContext(hits: [hit], entities: [])
        XCTAssertTrue(context.contains("brew install --cask wine-stable"))
        XCTAssertTrue(context.contains("wine app.exe"))

        XCTAssertTrue(ScreenMemoryQAComposer.looksLikeBareTitleOnly("如何安装和使用 wine.txt\n来源：2025年2月9日 文件 - 如何安装和使用 wine.txt", hits: [hit]))
        XCTAssertTrue(ScreenMemoryQAComposer.looksLikeBareTitleOnly("如何安装和使用 wine", hits: [hit]))
        XCTAssertFalse(ScreenMemoryQAComposer.looksLikeBareTitleOnly("使用 brew install --cask wine-stable 安装后，通过 wine app.exe 运行程序。\n来源：如何安装和使用 wine.txt", hits: [hit]))

        // 兜底摘要应优先本地文件并剔除同查询画面噪音，且跳过续接分块首行残片
        let screenNoise = ScreenMemoryFrameRecord(
            id: "scr-noise", capturedAt: Date().timeIntervalSince1970, sessionId: "s-1",
            appBundleID: "com.antigravity", appName: "Antigravity", windowTitle: "对话",
            urlOrPath: nil, imageRelPath: "a.heic", dominantColors: "",
            ocrText: "回想窗口搜索 wine 怎么使用", ocrStatus: 1, embedding: nil, isEncrypted: 0,
            inputText: nil, captureIntent: 0, displayID: 0, sourceType: 0
        )
        let chunk2 = ScreenMemoryFrameRecord(
            id: "file-wine-1#1", capturedAt: Date().timeIntervalSince1970, sessionId: nil,
            appBundleID: "", appName: "文件", windowTitle: "如何安装和使用 wine.txt（片段 2/2）",
            urlOrPath: "/Users/demo/如何安装和使用 wine.txt", imageRelPath: "", dominantColors: "",
            ocrText: "ork 4.8\n11.wine安装的软件在哪里：~/.wine/drive_c/", ocrStatus: 1, embedding: nil, isEncrypted: 0,
            inputText: nil, captureIntent: 0, displayID: 0, sourceType: 1
        )
        let fallback = ScreenMemoryQAComposer.deterministicEvidenceFallbackAnswer(
            question: "wine怎么使用",
            hits: [
                ScreenMemorySearchHit(frame: screenNoise, sessionSummary: nil, expandedTags: nil, score: 5.0, matchReason: "文字命中", matchedSnippet: nil, matchSource: nil, groupedCount: 0),
                hit,
                ScreenMemorySearchHit(frame: chunk2, sessionSummary: nil, expandedTags: nil, score: 3.5, matchReason: "文字命中", matchedSnippet: nil, matchSource: nil, groupedCount: 0),
            ],
            facts: [],
            unavailableReason: nil
        )
        XCTAssertFalse(fallback.contains("Antigravity"))
        XCTAssertFalse(fallback.contains("ork 4.8"))
        XCTAssertTrue(fallback.contains("11.wine安装的软件在哪里"))
    }

    func testSearchRelevantFactsIgnoresGenericQuestionStopwords() throws {
        _ = try store.upsertFact(category: .project, subject: "api-security-guide.md（片段 1/16）", fact: "API 传输安全模块使用指南")
        _ = try store.upsertFact(category: .project, subject: "wine-notes.txt", fact: "使用 winecfg 配置 Windows 版本")

        let matched = try store.searchRelevantFacts(query: "wine怎么使用", limit: 6)
        XCTAssertTrue(matched.contains { $0.subject.contains("wine-notes") })
        XCTAssertFalse(matched.contains { $0.subject.contains("api-security-guide") })
    }

    func testExactCorePhraseBeatsPartialMatchAndRecency() throws {
        let now = Date().timeIntervalSince1970
        let physics = ScreenMemoryFrameRecord(
            id: "file-physics", capturedAt: now - 36_000, sessionId: nil,
            appBundleID: "", appName: "文件", windowTitle: "物理常数与航天笔记.md",
            urlOrPath: "/Users/demo/物理常数与航天笔记.md", imageRelPath: "", dominantColors: "",
            ocrText: "- 地球第一宇宙速度（环绕速度）：7.9 km/s（物体紧贴地球表面做圆周运动所需的最小速度）",
            ocrStatus: 1, embedding: nil, isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 1
        )
        let readme = ScreenMemoryFrameRecord(
            id: "file-readme", capturedAt: now - 36_000, sessionId: nil,
            appBundleID: "", appName: "文件", windowTitle: "README.md",
            urlOrPath: "/Users/demo/README.md", imageRelPath: "", dominantColors: "",
            ocrText: "- 物理常数与航天笔记.md — 地球第一/二/三宇宙速度（7.9 / 11.2 / 16.7 km/s）",
            ocrStatus: 1, embedding: nil, isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 1
        )
        let partialRecent = ScreenMemoryFrameRecord(
            id: "file-partial-recent", capturedAt: now - 60, sessionId: nil,
            appBundleID: "", appName: "文件", windowTitle: "合成第一集.py",
            urlOrPath: "/Users/demo/合成第一集.py", imageRelPath: "", dominantColors: "",
            ocrText: "直接完成第一集合成输出",
            ocrStatus: 1, embedding: nil, isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 1
        )
        try store.saveFrame(physics)
        try store.saveFrame(readme)
        try store.saveFrame(partialRecent)

        let hits = try store.search(query: "第一宇宙速度是多少", limit: 5)
        XCTAssertEqual(hits.first?.frame.id, "file-physics")
    }

    func testFollowUpRewritePreservesSubjectTokenAndFiltersUnrelatedNoise() throws {
        let rewritten = ScreenMemoryQAComposer.rewriteFollowUpQuery(
            followUp: "那他是怎么通过哈希索引到数据的呢？相同的元素会变成一个列表，那是不是变成列表要从头到尾扫描了？",
            previousQuestion: "hashmap的原理是什么",
            previousAnswer: "HashMap 通过哈希函数映射到数组位置。\n来源：Java集合笔记.md"
        )
        XCTAssertTrue(rewritten.lowercased().contains("hashmap"))

        try frame(
            id: "doc-hashmap",
            hoursAgo: 10,
            appName: "文件",
            windowTitle: "Java集合笔记.md",
            ocrText: "HashMap 通过 hash(key) & (n - 1) 定位数组桶，冲突元素组成链表，长度>=8转红黑树。",
            urlOrPath: "/Users/demo/Java集合笔记.md",
            sourceType: 1
        )
        try frame(
            id: "doc-vue-noise",
            hoursAgo: 1,
            appName: "文件",
            windowTitle: "day02-JavaScript-Vue.md",
            ocrText: "var 变量名 = new Array(元素列表);",
            urlOrPath: "/Users/demo/day02-JavaScript-Vue.md",
            sourceType: 1
        )
        let hits = try store.search(query: rewritten, limit: 5)
        XCTAssertEqual(hits.first?.frame.id, "doc-hashmap")
        XCTAssertFalse(hits.contains { $0.frame.id == "doc-vue-noise" })
    }

    func testValidateAnswerSupportsMultiLineMarkdownAndLastSourceLine() {
        let multiLine = """
        HashMap 先计算哈希定位数组桶，冲突后链表会顺序扫描，超长转红黑树：
        - **桶定位**：`hash(key) & (n - 1)` 直接映射到数组下标。
        - **链表扫描**：同桶元素顺序比对（`O(n)`），长度 >= 8 转红黑树（`O(log n)`）。
        来源：Java集合笔记.md，面试高频基础整理.md
        """
        let validation = ScreenMemoryQAComposer.validateAnswer(multiLine)
        XCTAssertFalse(validation.notFound)
        XCTAssertFalse(validation.onlySources)
        XCTAssertTrue(validation.conclusion.contains("桶定位"))
        XCTAssertEqual(validation.sources, ["Java集合笔记.md", "面试高频基础整理.md"])
    }

    func testValidateAnswerExtractsOnlySourceLineWhenGeneralKnowledgeFollows() {
        let raw = """
        - **重点**：数值类型、字符串类型和日期时间类型。
        来源：数据库-MySQL-01.md (片段 12/16)

        **通用知识参考（非本机记录）**
        MySQL 中的数据类型主要分为三类：数值类型、字符串类型和日期时间类型。数值类型包括整数（如 int）和浮点数（如 float、double）。
        """
        let validation = ScreenMemoryQAComposer.validateAnswer(raw)
        XCTAssertFalse(validation.notFound)
        XCTAssertFalse(validation.onlySources)
        XCTAssertEqual(validation.sources, ["数据库-MySQL-01.md (片段 12/16)"])
        XCTAssertTrue(validation.conclusion.contains("数值类型、字符串类型和日期时间类型"))
        XCTAssertTrue(validation.conclusion.contains("通用知识参考（非本机记录）"))
        XCTAssertTrue(validation.conclusion.contains("float、double"))
    }

    func testListIndexedFilesReturnsCountAndFirstChunkSnippetWithV22Index() throws {
        try frame(
            id: "file-a#0",
            hoursAgo: 2,
            appName: "文件",
            windowTitle: "notes.md（片段 1/2）",
            ocrText: "第一段核心内容：HashMap 源码解析",
            urlOrPath: "/Users/demo/notes.md",
            sourceType: 1
        )
        try frame(
            id: "file-a#1",
            hoursAgo: 2,
            appName: "文件",
            windowTitle: "notes.md（片段 2/2）",
            ocrText: "第二段续接内容",
            urlOrPath: "/Users/demo/notes.md",
            sourceType: 1
        )
        let summary = try store.indexedFilesSummary()
        XCTAssertEqual(summary.totalFiles, 1)
        XCTAssertEqual(summary.totalChunks, 2)

        let items = try store.listIndexedFiles(limit: 20)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.chunkCount, 2)
        XCTAssertTrue(items.first?.snippet.contains("HashMap") ?? false)
    }

    func testClipboardSelfEchoAndUIOCRFiltering() {
        XCTAssertTrue(ScreenMemoryClipboardBridge.isOwnScreenMemoryUIOCR("回想 隐私清理 问一句 已直接为你提取最相关的本地文档"))
        XCTAssertFalse(ScreenMemoryClipboardBridge.isOwnScreenMemoryUIOCR("HashMap 底层通过数组和链表实现哈希冲突处理"))
    }

    func testFileIndexerNoiseExclusionAndPDFTOCLeaderCleaning() {
        XCTAssertTrue(ScreenMemoryFileIndexer.shouldExcludeFile(url: URL(fileURLWithPath: "/Users/demo/project/echarts.min.js")))
        XCTAssertTrue(ScreenMemoryFileIndexer.shouldExcludeFile(url: URL(fileURLWithPath: "/Users/demo/logs/jvm.log")))
        XCTAssertTrue(ScreenMemoryFileIndexer.isLikelyMinifiedContent(String(repeating: "var a=1;", count: 100), ext: "js"))
        XCTAssertFalse(ScreenMemoryFileIndexer.isLikelyMinifiedContent("func hello() {\n  print(1)\n}", ext: "swift"))

        let tocWithDots = "56、HashMap 和 Hashtable 的区别" + String(repeating: ".", count: 80) + " 68\n正文：HashMap 允许 null 键。"
        let cleaned = ScreenMemoryFileIndexer.normalizeExtractedText(tocWithDots, limit: 160_000)
        XCTAssertFalse(cleaned.contains("........"))
        XCTAssertTrue(cleaned.contains("正文：HashMap 允许 null 键。"))
    }

    func testPruneNonPersonContactsAndPollutedFactsWithoutEntityIDColumn() throws {
        try frame(id: "f-person", hoursAgo: 1, appName: "微信", windowTitle: "微信", ocrText: "聊天记录")
        _ = try store.upsertFact(category: .person, subject: "微信", fact: "近期经常联系或沟通的对象")
        _ = try store.upsertFact(category: .docKnowledge, subject: "github-recovery-codes.txt", fact: "a2f89-e3f84")
        _ = try store.upsertFact(category: .docKnowledge, subject: "ScreenMemoryWindow.swift（片段 1/16）", fact: "import AppKit")
        _ = try store.upsertFact(category: .docKnowledge, subject: "Java集合笔记.md", fact: "HashMap 扩容阈值为负载因子 0.75", pinned: true)

        XCTAssertNoThrow(try store.pruneNonPersonContacts())
        let removed = try store.prunePollutedFacts()
        XCTAssertGreaterThanOrEqual(removed, 2)

        let remaining = try store.fetchFacts(limit: 20)
        XCTAssertFalse(remaining.contains { $0.subject == "微信" })
        XCTAssertFalse(remaining.contains { $0.subject.contains("recovery-codes") })
        XCTAssertFalse(remaining.contains { $0.fact == "import AppKit" })
        XCTAssertTrue(remaining.contains { $0.subject == "Java集合笔记.md" })
    }

    func testWordPiecePunctuationSplitAndBERTEncoderPositionIDs() throws {
        XCTAssertNil(ScreenMemoryBERTEncoder.mappedKey(for: "bert.embeddings.position_ids"))
        XCTAssertNil(ScreenMemoryBERTEncoder.mappedKey(for: "embeddings.position_ids"))
        XCTAssertEqual(ScreenMemoryBERTEncoder.mappedKey(for: "bert.encoder.layer.0.attention.self.query.weight"), "encoder.layers.0.attention.self_attention.query.weight")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wp-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let vocabLines = ["[PAD]", "[UNK]", "[CLS]", "[SEP]", "(", ")", "has", "##hm", "##ap"]
        try vocabLines.joined(separator: "\n").write(to: dir.appendingPathComponent("vocab.txt"), atomically: true, encoding: .utf8)
        let tokenizer = try XCTUnwrap(ScreenMemoryWordPieceTokenizer(modelDirectory: dir))
        let plain = tokenizer.encode("hashmap").tokenIDs
        let wrapped = tokenizer.encode("(hashmap)").tokenIDs
        // (hashmap) 切出 ( 与 ) 后，中间词干 token ID 与 hashmap 完全一致
        XCTAssertEqual(Array(plain[1..<(plain.count - 1)]), Array(wrapped[2..<(wrapped.count - 2)]))
    }

    func testTemplateLeakDoesNotFalsePositiveAndDecision1AGeneralFallbackPreserved() {
        XCTAssertFalse(ScreenMemoryQAComposer.looksLikeTemplateLeak("例如：HashMap 通过数组加链表存储元素，禁止空指针异常。"))
        let answer1A = """
        本机仅记录了 HashMap 的基础创建用法，未直接说明底层原理。
        **通用知识参考（非本机记录）**
        - **数组+链表+红黑树**：JDK 1.8 通过哈希值定位桶下标。
        来源：哈希表的用法.txt
        """
        let validation = ScreenMemoryQAComposer.validateAnswer(answer1A)
        XCTAssertFalse(validation.notFound)
        XCTAssertFalse(validation.templateLeak)
    }
}
