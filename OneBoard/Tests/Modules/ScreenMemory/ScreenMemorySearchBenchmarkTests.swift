import XCTest
import GRDB
@testable import OneBoardKit
@testable import OneBoardLocalIntelligence

/// 本地知识库检索与上下文多场景基准评测集：
/// 覆盖跨语言主体词专一性、长操作文档召回与源码噪音降权、科学常数防混淆及事实停用词过滤。
final class ScreenMemorySearchBenchmarkTests: XCTestCase {
    private var dbDir: URL!
    private var store: ScreenMemoryStore!

    override func setUpWithError() throws {
        dbDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("screen-memory-bench-\(UUID().uuidString)", isDirectory: true)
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

    private func fileFrame(
        id: String,
        title: String,
        path: String,
        text: String,
        hoursAgo: Double = 4
    ) -> ScreenMemoryFrameRecord {
        ScreenMemoryFrameRecord(
            id: id,
            capturedAt: Date().timeIntervalSince1970 - hoursAgo * 3600,
            sessionId: nil,
            appBundleID: "",
            appName: "文件",
            windowTitle: title,
            urlOrPath: path,
            imageRelPath: "",
            dominantColors: "",
            ocrText: text,
            ocrStatus: 1,
            embedding: nil,
            isEncrypted: 0,
            inputText: nil,
            captureIntent: 0,
            displayID: 0,
            sourceType: 1
        )
    }

    func testMultiScenarioRetrievalAndContextQualityBenchmark() throws {
        // 1. Java 数据类型 vs 大量 MySQL 数据类型干扰
        try store.saveFrame(fileFrame(
            id: "mysql-1",
            title: "day06-MySQL.pptx（片段 5/8）",
            path: "/Users/demo/notes/day06-MySQL.pptx",
            text: "MySQL 中的数据类型有很多，主要分为三类：数值类型（int）、字符串类型（varchar/char）、日期时间类型（datetime）。",
            hoursAgo: 1
        ))
        try store.saveFrame(fileFrame(
            id: "mysql-2",
            title: "数据库-MySQL-01.md（片段 12/16）",
            path: "/Users/demo/notes/数据库-MySQL-01.md",
            text: "MySQL 数据类型汇总：int, varchar, char, datetime, boolean。",
            hoursAgo: 1
        ))
        try store.saveFrame(fileFrame(
            id: "java-1",
            title: "Java基础语法笔记.md",
            path: "/Users/demo/notes/Java基础语法笔记.md",
            text: "Java 的 8 种基本类型包括 byte, short, int, long, float, double, char, boolean，以及引用类型。",
            hoursAgo: 24
        ))

        let javaHits = try store.search(query: "java 的数据类型有哪些", limit: 5)
        XCTAssertEqual(javaHits.first?.frame.id, "java-1")

        // 2. Wine 使用文档 vs 工程测试源码噪音
        try store.saveFrame(fileFrame(
            id: "test-wine-noise",
            title: "CommandPaletteScreenMemoryTests.swift",
            path: "/Users/demo/workspace/OneBoard/Tests/Modules/Launcher/CommandPaletteScreenMemoryTests.swift",
            text: "makeHit(id: \"file-1\", windowTitle: \"如何安装和使用 wine.txt\", snippet: \"wine 安装教程\")",
            hoursAgo: 0.2
        ))
        try store.saveFrame(fileFrame(
            id: "wine-doc-1",
            title: "如何安装和使用 wine.txt（片段 1/2）",
            path: "/Users/demo/资料/如何安装和使用 wine.txt",
            text: "1. 安装 Homebrew\n5. 安装 Wine：brew install --cask wine-stable\n7. 运行程序：wine ~/Downloads/app.exe\n8. 配置：winecfg",
            hoursAgo: 48
        ))

        let wineHits = try store.search(query: "wine 怎么使用", limit: 5)
        XCTAssertEqual(wineHits.first?.frame.id, "wine-doc-1")
        let wineContext = ScreenMemoryQAComposer.composeEvidenceContext(hits: wineHits, entities: [])
        XCTAssertTrue(wineContext.contains("winecfg"))

        // 3. 第一宇宙速度 vs README 与无关近期文件
        try store.saveFrame(fileFrame(
            id: "physics-1",
            title: "物理常数与航天笔记.md",
            path: "/Users/demo/docs/物理常数与航天笔记.md",
            text: "- 地球第一宇宙速度（环绕速度）：7.9 km/s（紧贴地球表面做圆周运动所需的最小速度）\n- 地球第二宇宙速度：11.2 km/s",
            hoursAgo: 20
        ))
        try store.saveFrame(fileFrame(
            id: "other-first",
            title: "合成第一集.py",
            path: "/Users/demo/scripts/合成第一集.py",
            text: "直接完成第一集合成输出",
            hoursAgo: 0.5
        ))

        let physicsHits = try store.search(query: "第一宇宙速度是多少", limit: 5)
        XCTAssertEqual(physicsHits.first?.frame.id, "physics-1")
        let physicsContext = ScreenMemoryQAComposer.composeEvidenceContext(hits: physicsHits, entities: [])
        XCTAssertTrue(physicsContext.contains("7.9 km/s"))
    }

    func testMixedLanguageHashMapRetrievalMMREchoAndCrossLanguageNotes() throws {
        let now = Date().timeIntervalSince1970
        // 1. 剪贴板问句自回声（不应霸榜第 1 且不应吞掉后续文档）
        try store.saveClipboardMemoryFrame(
            text: "hashmap的原理是什么",
            title: "hashmap的原理是什么",
            sourceAppBundleID: "com.apple.Safari",
            capturedAt: now - 10
        )
        // 2. 工程源码 + 日志噪音
        try store.saveFrame(fileFrame(
            id: "swift-noise",
            title: "ScreenMemoryQAComposer.swift",
            path: "/Users/demo/workspace/OneBoard/Modules/ScreenMemory/Services/ScreenMemoryQAComposer.swift",
            text: "// hashmap 原理检索\nseen.insert(val.lowercased())",
            hoursAgo: 0.1
        ))
        try store.saveFrame(fileFrame(
            id: "jvm-log-noise",
            title: "jvm.log",
            path: "/Users/demo/logs/jvm.log",
            text: "<dependency_failed ctxk='java/util/HashMap' witness='java/util/LinkedHashSet'/>",
            hoursAgo: 100
        ))
        // 3. 真正的 HashMap 原理笔记 + 纯中文哈希表笔记
        try store.saveFrame(fileFrame(
            id: "hashmap-note",
            title: "HashMap底层原理笔记.md",
            path: "/Users/demo/notes/HashMap底层原理笔记.md",
            text: "HashMap 的底层原理是数组+链表+红黑树（JDK 1.8），通过 hash(key) & (n - 1) 定位桶下标，链表长度>=8且数组>=64时树化。",
            hoursAgo: 500
        ))
        try store.saveFrame(fileFrame(
            id: "cn-hashtable-note",
            title: "自定义哈希表.txt",
            path: "/Users/demo/notes/自定义哈希表.txt",
            text: "自定义哈希表实现原理：底层用数组存储 LinkedList 链表，通过 id % 数组长度 计算槽位。",
            hoursAgo: 500
        ))

        let hits = try store.search(query: "hashmap的原理是什么", limit: 10)
        // 剪贴板同构问句被过滤
        XCTAssertFalse(hits.contains { $0.frame.sourceType == 2 && $0.frame.ocrText == "hashmap的原理是什么" })
        // HashMap 原理笔记稳居第一，压过 Swift 源码与 jvm.log
        XCTAssertEqual(hits.first?.frame.id, "hashmap-note")
        // 纯中文《自定义哈希表.txt》通过同义词保留，不被英文主体词硬杀
        XCTAssertTrue(hits.contains { $0.frame.id == "cn-hashtable-note" })
    }

    func testFullDBSemanticVectorRecallFindsOldDocumentBeyond300Frames() throws {
        // 构造一个极早期的笔记，并写入 512 维模型向量，验证全库向量召回能突破 300 帧限制
        let oldDoc = fileFrame(
            id: "old-semantic-doc",
            title: "分布式一致性札记.md",
            path: "/Users/demo/notes/分布式一致性札记.md",
            text: "Paxos 与 Raft 共识算法通过多数派投票保证状态机复制一致。",
            hoursAgo: 2000
        )
        try store.saveFrame(oldDoc)
        var vec = [Float](repeating: 0, count: ScreenMemorySemanticEmbedder.embeddingDim)
        vec[0] = 1.0
        try store.saveModelVector(frameID: "old-semantic-doc", vector: vec)

        // 插入 310 条更新的无向量画面帧把 oldDoc 挤出最新 300 帧
        let now = Date().timeIntervalSince1970
        for i in 0..<310 {
            try store.saveFrame(ScreenMemoryFrameRecord(
                id: "recent-\(i)", capturedAt: now - Double(i), sessionId: "s-\(i)",
                appBundleID: "com.apple.Safari", appName: "Safari", windowTitle: "空白页",
                urlOrPath: nil, imageRelPath: "\(i).heic", dominantColors: "",
                ocrText: "无关网页浏览记录 \(i)", ocrStatus: 1, embedding: nil,
                isEncrypted: 0, inputText: nil, captureIntent: 0, displayID: 0, sourceType: 0
            ))
        }

        let hits = try store.search(query: "共识算法", limit: 5, queryModelVector: vec)
        XCTAssertTrue(hits.contains { $0.frame.id == "old-semantic-doc" })
    }
}
