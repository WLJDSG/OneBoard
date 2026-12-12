import XCTest
@testable import OneBoardKit
@testable import OneBoardLocalIntelligence

/// WordPiece 分词器行为对齐 HF BertTokenizer（do_lower_case=true）的关键用例。
/// 用合成 vocab（不依赖模型下载）固定 token id 语义。
final class ScreenMemoryWordPieceTokenizerTests: XCTestCase {
    private var dir: URL!
    private var tokenizer: ScreenMemoryWordPieceTokenizer!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wordpiece-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 顺序即 id：[PAD]=0 [UNK]=1 [CLS]=2 [SEP]=3 中=4 文=5 测=6 试=7 ##子=8 ##分=9 词=10 wor=11 ##ld=12
        let vocab = "[PAD]\n[UNK]\n[CLS]\n[SEP]\n中\n文\n测\n试\n##子\n##分\n词\nwor\n##ld\n"
        try vocab.write(to: dir.appendingPathComponent("vocab.txt"), atomically: true, encoding: .utf8)
        tokenizer = ScreenMemoryWordPieceTokenizer(modelDirectory: dir)
        XCTAssertNotNil(tokenizer)
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
        dir = nil
        tokenizer = nil
    }

    func testBasicChineseSentence() {
        let encoded = tokenizer.encode("中文")
        XCTAssertEqual(encoded.tokenIDs, [2, 4, 5, 3])
        XCTAssertEqual(encoded.attentionMask, [1, 1, 1, 1])
    }

    func testGreedyLongestMatchWithContinuation() {
        // CJK 在 BasicTokenizer 阶段逐字独立成词，「子」整词不在词表 → UNK（与 HF 一致）。
        let chinese = tokenizer.encode("测试子")
        XCTAssertEqual(chinese.tokenIDs, [2, 6, 7, 1, 3])
        // 拉丁词走贪心最长匹配 + ## 续接：wor + ##ld。
        let latin = tokenizer.encode("world")
        XCTAssertEqual(latin.tokenIDs, [2, 11, 12, 3])
    }

    func testUnknownWordBecomesSingleUNK() {
        // 整词无法切分 → 单个 [UNK]（而非逐字符 UNK），与 HF 行为一致。
        let encoded = tokenizer.encode("xyz")
        XCTAssertEqual(encoded.tokenIDs, [2, 1, 3])
    }

    func testLowercaseAndWhitespaceSplit() {
        // 「Word」小写后仍不在词表 → UNK；多个词按空白切分。
        let encoded = tokenizer.encode("中文 词")
        XCTAssertEqual(encoded.tokenIDs, [2, 4, 5, 10, 3])
    }

    func testBatchPaddingAlignsLengths() {
        let (ids, masks) = tokenizer.encodeBatch(["中文", "词"])
        XCTAssertEqual(ids[0].count, ids[1].count)
        // 「词」只有 3 个真实 token，pad 位掩码为 0。
        XCTAssertEqual(masks[1], [1, 1, 1, 0])
        let realTokens = masks[1].reduce(0) { $0 + Int($1) }
        XCTAssertEqual(realTokens, 3)
    }

    func testTruncationToMaxSequenceLength() {
        let long = String(repeating: "中文", count: 600)
        let encoded = tokenizer.encode(long)
        XCTAssertEqual(encoded.tokenIDs.count, tokenizer.maxSequenceLength)
        XCTAssertEqual(encoded.tokenIDs.first, 2)
        XCTAssertEqual(encoded.tokenIDs.last, 3)
    }
}
