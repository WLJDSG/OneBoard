import XCTest
import GRDB
@testable import OneBoardKit
@testable import OneBoardLocalIntelligence

/// 语义向量（Tier 1）检索接入的回归测试：不依赖真实模型文件，
/// 用合成向量直接写入向量表，验证「语义命中 / 语义相近 / modelTag 隔离」三级行为。
final class ScreenMemorySemanticSearchTests: XCTestCase {
    private var dbDir: URL!
    private var store: ScreenMemoryStore!

    override func setUpWithError() throws {
        dbDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("screen-memory-semantic-\(UUID().uuidString)", isDirectory: true)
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
    }

    override func tearDownWithError() throws {
        store = nil
        if let dbDir { try? FileManager.default.removeItem(at: dbDir) }
        dbDir = nil
    }

    // 合成帧：文本之间零词面重叠，检索只能靠向量通道命中。
    private func seedFrame(id: String, ocrText: String) throws {
        let record = ScreenMemoryFrameRecord(
            id: id,
            capturedAt: Date().timeIntervalSince1970 - 3600,
            sessionId: nil,
            appBundleID: "test.\(id)",
            appName: "Didi",
            windowTitle: id,
            urlOrPath: nil,
            imageRelPath: "\(id).heic",
            dominantColors: "",
            ocrText: ocrText,
            ocrStatus: 1,
            embedding: nil,
            isEncrypted: 0,
            inputText: nil,
            captureIntent: 0,
            displayID: 0
        )
        try store.saveFrame(record)
    }

    /// 512 维单位向量，与查询向量 [1,0,...] 的夹角为 angle（余弦 = cos(angle)）。
    private func vector(atAngle angle: Double) -> [Float] {
        var v = [Float](repeating: 0, count: ScreenMemorySemanticEmbedder.embeddingDim)
        v[0] = Float(cos(angle))
        v[1] = Float(sin(angle))
        return v
    }

    private func queryVector() -> [Float] {
        var v = [Float](repeating: 0, count: ScreenMemorySemanticEmbedder.embeddingDim)
        v[0] = 1
        return v
    }

    func testModelVectorDrivesSemanticHit() throws {
        // 「打车软件」查不到任何含「滴滴」字样的帧——hash bucket 无能为力，模型向量必须补上。
        try seedFrame(id: "didi-frame", ocrText: "滴滴出行\n快车订单 23.5 元")
        try store.saveModelVector(frameID: "didi-frame", vector: vector(atAngle: 0.3))

        let hits = try store.search(query: "打车软件", limit: 5, queryModelVector: queryVector())
        XCTAssertEqual(hits.first?.frame.id, "didi-frame")
        XCTAssertEqual(hits.first?.matchReason, "语义命中")
    }

    func testModelVectorRelaxedFallback() throws {
        // 向量相似度 0.37：低于主门槛 0.42、高于放宽门槛 0.35 → 走「语义相近」兜底而非空白。
        try seedFrame(id: "weak-frame", ocrText: "会议白板照片")
        try store.saveModelVector(frameID: "weak-frame", vector: vector(atAngle: 1.19))

        let hits = try store.search(query: "涂鸦笔记", limit: 5, queryModelVector: queryVector())
        XCTAssertFalse(hits.isEmpty)
        XCTAssertEqual(hits.first?.matchReason, "语义相近")
    }

    func testForeignModelTagIsIgnored() throws {
        // 其他模型的向量（modelTag 不符）不得参与评分，行为等同无向量。
        try seedFrame(id: "stale-frame", ocrText: "旧模型向量帧")
        let writer = try DatabaseQueue(path: dbDir.appendingPathComponent("db.sqlite").path)
        try writer.write { db in
            try db.execute(
                sql: "INSERT INTO screen_memory_vectors(frameId, modelTag, vector, createdAt) VALUES (?, ?, ?, ?)",
                arguments: ["stale-frame", "some-other-model", ScreenMemoryVectorCodec.encode(queryVector()), Date().timeIntervalSince1970]
            )
        }

        let hits = try store.search(query: "旧模型向量帧", limit: 5, queryModelVector: queryVector())
        // 文本直击仍命中，但匹配原因不应是语义通道。
        XCTAssertEqual(hits.first?.frame.id, "stale-frame")
        XCTAssertNotEqual(hits.first?.matchReason, "语义命中")
    }

    func testPendingEmbeddingQueryExcludesVectorizedFrames() throws {
        try seedFrame(id: "with-vector", ocrText: "已有向量的帧")
        try seedFrame(id: "no-vector", ocrText: "待回填的帧")
        try seedFrame(id: "failed-ocr", ocrText: "")
        // failed-ocr 的 ocrStatus=2，不应出现在回填队列。
        let writer = try DatabaseQueue(path: dbDir.appendingPathComponent("db.sqlite").path)
        try writer.write { db in
            try db.execute(sql: "UPDATE screen_memory_frames SET ocrStatus = 2 WHERE id = 'failed-ocr'")
        }
        try store.saveModelVector(frameID: "with-vector", vector: queryVector())

        let pending = try store.framesPendingEmbedding(limit: 10)
        XCTAssertEqual(pending.map(\.frameID), ["no-vector"])
        XCTAssertTrue(pending.first?.text.contains("待回填的帧") ?? false)
    }

    func testVectorCodecRoundtripAndCosine() {
        let original: [Float] = [0.25, -1.5, 3.25, 0, 7]
        let decoded = ScreenMemoryVectorCodec.decode(ScreenMemoryVectorCodec.encode(original))
        XCTAssertEqual(decoded, original)

        let a: [Float] = [1, 0, 0]
        let b: [Float] = [0, 1, 0]
        let c: [Float] = [2, 0, 0]
        XCTAssertEqual(ScreenMemoryVectorCodec.cosine(a, c), 1.0, accuracy: 1e-6)
        XCTAssertEqual(ScreenMemoryVectorCodec.cosine(a, b), 0.0, accuracy: 1e-6)
        XCTAssertEqual(ScreenMemoryVectorCodec.cosine(a, []), 0.0)
    }

    func testWeightKeyMapping() {
        XCTAssertEqual(
            ScreenMemoryBERTEncoder.mappedKey(for: "encoder.layer.0.attention.self.query.weight"),
            "encoder.layers.0.attention.self_attention.query.weight"
        )
        XCTAssertEqual(
            ScreenMemoryBERTEncoder.mappedKey(for: "bert.embeddings.word_embeddings.weight"),
            "embeddings.word_embeddings.weight"
        )
        XCTAssertNil(ScreenMemoryBERTEncoder.mappedKey(for: "cls.predictions.transform.dense.bias"))
        XCTAssertNil(ScreenMemoryBERTEncoder.mappedKey(for: "cls.seq_relationship.output.bias"))
    }

    /// 真实模型端到端评测：模型已下载时才运行（评测集不再自动下载 96MB），
    /// 验证「打车软件→滴滴帧」这类零词面重叠查询确实被语义通道召回。
    func testSemanticRecallWithRealModel() async throws {
        guard ScreenMemorySemanticEmbedder.shared.isAvailable else {
            throw XCTSkip("语义模型未安装，跳过真实模型评测（空闲期自动下载后生效）")
        }
        try seedFrame(id: "didi-real", ocrText: "滴滴出行\n快车订单 23.5 元\n支付方式 微信")
        try seedFrame(id: "zoom-real", ocrText: "Zoom 视频会议\n参会 12 人")

        let pending = try store.framesPendingEmbedding(limit: 10)
        let vectors = await ScreenMemorySemanticEmbedder.shared.embedBatch(pending.map(\.text))
        for (item, vector) in zip(pending, vectors) {
            guard let vector else { continue }
            try store.saveModelVector(frameID: item.frameID, vector: vector)
        }

        let hits = try await store.searchAsync(query: "打车软件")
        XCTAssertEqual(hits.first?.frame.id, "didi-real")
    }
}
