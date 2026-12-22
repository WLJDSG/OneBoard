import XCTest
@testable import LocalIntelligence

final class RAGQualityUpgradeTests: XCTestCase {

    // MARK: - Cross-Encoder 权重映射与归一化

    func testCrossEncoderMappedKeysAndSigmoid() {
        XCTAssertEqual(
            ScreenMemoryCrossEncoderModel.mappedKey(for: "roberta.embeddings.word_embeddings.weight"),
            "embeddings.word_embeddings.weight"
        )
        XCTAssertEqual(
            ScreenMemoryCrossEncoderModel.mappedKey(for: "roberta.encoder.layer.3.attention.self.query.weight"),
            "encoder.layers.3.attention.self_attention.query.weight"
        )
        XCTAssertEqual(
            ScreenMemoryCrossEncoderModel.mappedKey(for: "bert.encoder.layer.0.intermediate.dense.bias"),
            "encoder.layers.0.intermediate.dense.bias"
        )
        XCTAssertEqual(
            ScreenMemoryCrossEncoderModel.mappedKey(for: "classifier.dense.weight"),
            "classifier.dense.weight"
        )
        XCTAssertEqual(
            ScreenMemoryCrossEncoderModel.mappedKey(for: "classifier.out_proj.bias"),
            "classifier.out_proj.bias"
        )
        XCTAssertNil(ScreenMemoryCrossEncoderModel.mappedKey(for: "roberta.embeddings.position_ids"))
        XCTAssertNil(ScreenMemoryCrossEncoderModel.mappedKey(for: "lm_head.dense.weight"))
        XCTAssertNil(ScreenMemoryCrossEncoderModel.mappedKey(for: "roberta.pooler.dense.weight"))

        XCTAssertEqual(ScreenMemoryCrossEncoderReranker.sigmoid(0.0), 0.5, accuracy: 1e-6)
        XCTAssertGreaterThan(ScreenMemoryCrossEncoderReranker.sigmoid(6.0), 0.99)
        XCTAssertLessThan(ScreenMemoryCrossEncoderReranker.sigmoid(-6.0), 0.01)
    }

    // MARK: - MMR 去冗余

    func testMMRPromotesDiverseCandidateOverNearDuplicate() {
        let hit1 = makeHit(
            id: "s1",
            sourceType: 0,
            sessionId: "sess-a",
            title: "Chrome - Swift 并发教程",
            snippet: "Swift async await Task actor 结构化并发详解",
            score: 10.0
        )
        let hit2Duplicate = makeHit(
            id: "s2",
            sourceType: 0,
            sessionId: "sess-a",
            title: "Chrome - Swift 并发教程",
            snippet: "Swift async await Task actor 结构化并发详解 示例",
            score: 9.8
        )
        let hit3Diverse = makeHit(
            id: "s3",
            sourceType: 1,
            sessionId: nil,
            title: "数据库索引笔记.md",
            snippet: "SQLite FTS5 BM25 倒排索引与 RRF 融合策略",
            score: 9.2
        )
        let hit4Tail = makeHit(
            id: "s4",
            sourceType: 1,
            sessionId: nil,
            title: "无关笔记.md",
            snippet: "周末购物清单与咖啡豆记录",
            score: 3.0
        )

        let diversified = ScreenMemoryReranker.applyMMR(
            candidates: [hit1, hit2Duplicate, hit3Diverse, hit4Tail],
            lambda: 0.72,
            maxDiversified: 4
        )
        XCTAssertEqual(diversified.count, 4)
        XCTAssertEqual(diversified[0].id, "s1")
        XCTAssertEqual(diversified[1].id, "s3", "多样性更高的文档应优先于同会话重复截图")
        XCTAssertEqual(diversified[2].id, "s2")
        XCTAssertEqual(diversified[3].id, "s4")
    }

    func testMMRHandlesEmptyAndSingleCandidate() {
        XCTAssertTrue(ScreenMemoryReranker.applyMMR(candidates: []).isEmpty)
        let single = makeHit(id: "only", sourceType: 1, sessionId: nil, title: "a.md", snippet: "hello", score: 5.0)
        XCTAssertEqual(ScreenMemoryReranker.applyMMR(candidates: [single]).map(\.id), ["only"])
    }

    // MARK: - 结构化文档解析与标题感知切片

    func testExtractMarkdownPreservesHeadingHierarchy() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mdURL = tempDir.appendingPathComponent("arch.md")
        let content = """
        # 系统架构
        ## 检索链路
        使用 **FTS5** 和 `bge-small-zh-v1.5` 混合检索。
        """
        try content.write(to: mdURL, atomically: true, encoding: .utf8)

        let extracted = ScreenMemoryFileIndexer.extractMarkdown(mdURL)
        XCTAssertNotNil(extracted)
        XCTAssertTrue(extracted?.contains("# 系统架构") == true)
        XCTAssertTrue(extracted?.contains("## 检索链路") == true)
        XCTAssertTrue(extracted?.contains("FTS5") == true)
        XCTAssertFalse(extracted?.contains("**") == true)
    }

    func testParseDocxXMLPreservesHeadingsAndTableSeparators() {
        let xml = """
        <w:document><w:body>
          <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>第一章 总览</w:t></w:r></w:p>
          <w:p><w:r><w:t>这是正文内容。</w:t></w:r></w:p>
          <w:tbl><w:tr>
            <w:tc><w:p><w:r><w:t>模块</w:t></w:r></w:p></w:tc>
            <w:tc><w:p><w:r><w:t>负责内容</w:t></w:r></w:p></w:tc>
          </w:tr></w:tbl>
        </w:body></w:document>
        """
        let parsed = ScreenMemoryFileIndexer.parseDocxXML(xml)
        XCTAssertTrue(parsed.contains("# 第一章 总览"))
        XCTAssertTrue(parsed.contains("这是正文内容。"))
        XCTAssertTrue(parsed.contains("模块 | 负责内容"))
    }

    func testParseXlsxSharedStringsAndSheetXMLFormatsRowsWithHeaders() {
        let ssXML = """
        <sst>
          <si><t>项目</t></si>
          <si><t>负责人</t></si>
          <si><t>状态</t></si>
          <si><t>OneBoard</t></si>
          <si><t>张三</t></si>
        </sst>
        """
        let shared = ScreenMemoryFileIndexer.parseXlsxSharedStrings(ssXML)
        XCTAssertEqual(shared, ["项目", "负责人", "状态", "OneBoard", "张三"])

        let sheetXML = """
        <worksheet><sheetData>
          <row r="1">
            <c r="A1" t="s"><v>0</v></c>
            <c r="B1" t="s"><v>1</v></c>
            <c r="C1" t="s"><v>2</v></c>
          </row>
          <row r="2">
            <c r="A2" t="s"><v>3</v></c>
            <c r="B2" t="s"><v>4</v></c>
            <c r="C2"><v>95</v></c>
          </row>
        </sheetData></worksheet>
        """
        let formatted = ScreenMemoryFileIndexer.parseXlsxSheetXML(sheetXML, sharedStrings: shared, sheetTitle: "工作表 1")
        XCTAssertTrue(formatted.contains("## 工作表 1"))
        XCTAssertTrue(formatted.contains("项目: OneBoard | 负责人: 张三 | 状态: 95"))
    }

    func testChunkTextInjectsHeadingBreadcrumbs() {
        let fillerA = String(repeating: "这里是检索链路的基础说明。", count: 25)
        let fillerB = String(repeating: "这里是重排模型的参数与回退策略。", count: 25)
        let doc = """
        # 知识库设计
        ## 1. 检索链路
        \(fillerA)
        \(fillerA)
        ## 2. 精排策略
        \(fillerB)
        """
        let chunks = ScreenMemoryFileIndexer.chunkText(doc, maxChunkChars: 420, overlapChars: 40, maxChunks: 20)
        XCTAssertGreaterThanOrEqual(chunks.count, 3)
        XCTAssertTrue(chunks.contains { $0.contains("[章节：知识库设计 > 1. 检索链路]") })
    }

    // MARK: - 相邻分块上下文扩展

    func testComposeEvidenceContextIncludesNeighborSnippetsWithinBudget() {
        let hit = makeHit(
            id: "file-abc#1",
            sourceType: 1,
            sessionId: nil,
            title: "架构设计.md（片段 2/4）",
            snippet: "核心精排使用 Cross-Encoder 对候选重新打分。",
            score: 8.5,
            urlOrPath: "/tmp/arch.md"
        )
        let neighbors: [String: (prev: String?, next: String?)] = [
            "file-abc#1": (
                prev: "上一段介绍了 FTS5 与向量混合召回。",
                next: "下一段说明 MMR 去冗余与空闲卸载。"
            )
        ]
        let context = ScreenMemoryQAComposer.composeEvidenceContext(
            hits: [hit],
            entities: [],
            facts: [],
            queryTerms: ["Cross-Encoder"],
            neighborContextByFrameID: neighbors,
            maxTotalChars: 2000
        )
        XCTAssertTrue(context.contains("[上文衔接] 上一段介绍了 FTS5 与向量混合召回。"))
        XCTAssertTrue(context.contains("[下文衔接] 下一段说明 MMR 去冗余与空闲卸载。"))
        XCTAssertLessThanOrEqual(context.count, 2000)
    }

    // MARK: - Helpers

    private func makeHit(
        id: String,
        sourceType: Int,
        sessionId: String?,
        title: String,
        snippet: String,
        score: Double,
        urlOrPath: String? = nil
    ) -> ScreenMemorySearchHit {
        let frame = ScreenMemoryFrameRecord(
            id: id,
            capturedAt: 1_700_000_000,
            sessionId: sessionId,
            appBundleID: sourceType == 1 ? "" : "com.google.Chrome",
            appName: sourceType == 1 ? "文件" : "Chrome",
            windowTitle: title,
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
            matchReason: "文字命中",
            matchedSnippet: snippet,
            matchSource: "画面识别",
            groupedCount: 1
        )
    }
}
