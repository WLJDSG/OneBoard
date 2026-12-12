import Foundation

/// bge-small-zh-v1.5 所用的 BERT 中文分词器（WordPiece），与 HuggingFace
/// `BertTokenizer(do_lower_case: true)` 行为对齐：清洗控制字符、小写化、
/// 去音调符号、CJK 字符两侧加空格、贪心最长匹配切子词。
/// vocab 从模型目录的 `vocab.txt` 读取，token id 以文件为准。
public struct ScreenMemoryWordPieceTokenizer: Sendable {

    public struct EncodedInput: Sendable {
        /// [CLS] + 子词 + [SEP]，已按 maxSequenceLength 截断。
        public let tokenIDs: [Int32]
        /// 与 tokenIDs 等长，真实 token 为 1。
        public let attentionMask: [Int32]
    }

    private let vocab: [String: Int32]
    private let clsID: Int32
    private let sepID: Int32
    private let unkID: Int32
    private let padID: Int32
    public let maxSequenceLength: Int

    private static let maxWordChars = 100

    /// CJK 统一表意文字及扩展区段，与 HF BasicTokenizer._is_chinese_char 一致。
    private static let cjkRanges: [(UInt32, UInt32)] = [
        (0x4E00, 0x9FFF), (0x3400, 0x4DBF), (0x20000, 0x2A6DF), (0x2A700, 0x2B73F),
        (0x2B740, 0x2B81F), (0x2B820, 0x2CEAF), (0xF900, 0xFAFF), (0x2F800, 0x2FA1F),
    ]

    public init?(modelDirectory: URL, maxSequenceLength: Int = 512) {
        let vocabURL = modelDirectory.appendingPathComponent("vocab.txt")
        guard let raw = try? String(contentsOf: vocabURL, encoding: .utf8) else { return nil }
        var table: [String: Int32] = [:]
        var index = 0
        for line in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let token = String(line)
            // vocab.txt 首个空行即 [PAD]（id 0），保留占位，不能跳过。
            if table[token] == nil { table[token] = Int32(index) }
            index += 1
        }
        guard let unk = table["[UNK]"], let cls = table["[CLS]"], let sep = table["[SEP]"] else { return nil }
        vocab = table
        unkID = unk
        clsID = cls
        sepID = sep
        padID = table["[PAD]"] ?? 0
        self.maxSequenceLength = maxSequenceLength
    }

    /// 编码单句：返回模型输入 token 序列与注意力掩码。
    public func encode(_ text: String) -> EncodedInput {
        let pieces = wordPieceTokens(for: text)
        let budget = maxSequenceLength - 2
        var ids: [Int32] = [clsID]
        for piece in pieces.prefix(budget) {
            ids.append(vocab[piece] ?? unkID)
        }
        ids.append(sepID)
        return EncodedInput(tokenIDs: ids, attentionMask: [Int32](repeating: 1, count: ids.count))
    }

    /// 批量编码并 pad 到同一长度，返回 [batch, seq]。
    public func encodeBatch(_ texts: [String]) -> (tokenIDs: [[Int32]], masks: [[Int32]]) {
        let encoded = texts.map { encode($0) }
        let maxLen = encoded.map(\.tokenIDs.count).max() ?? 2
        var ids: [[Int32]] = []
        var masks: [[Int32]] = []
        for item in encoded {
            let padCount = maxLen - item.tokenIDs.count
            ids.append(item.tokenIDs + [Int32](repeating: padID, count: padCount))
            masks.append(item.attentionMask + [Int32](repeating: 0, count: padCount))
        }
        return (ids, masks)
    }

    // MARK: - BasicTokenizer

    private func basicTokens(for text: String) -> [String] {
        var cleaned = ""
        for scalar in text.unicodeScalars {
            if isControl(scalar) { continue }
            let mapped: Unicode.Scalar = (scalar == "\u{00A0}") ? " " : scalar
            cleaned.unicodeScalars.append(mapped)
        }
        // 小写化 + NFD 分解去音调符号。
        let lowered = cleaned.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        // CJK 每字及标点符号两侧均加空格，与 HF BasicTokenizer 对齐，消除 (hashmap) / java/util/HashMap 子词错位。
        var spaced = ""
        spaced.reserveCapacity(lowered.count * 2)
        for scalar in lowered.unicodeScalars {
            if Self.isCJK(scalar.value) || Self.isPunctuation(scalar) {
                spaced.append(" ")
                spaced.unicodeScalars.append(scalar)
                spaced.append(" ")
            } else {
                spaced.unicodeScalars.append(scalar)
            }
        }
        return spaced.split { $0.isWhitespace }.map(String.init)
    }

    private func isControl(_ scalar: Unicode.Scalar) -> Bool {
        // \t \n \r 在 HF BasicTokenizer 中按空白处理，不当作控制字符丢弃。
        if scalar == "\t" || scalar == "\n" || scalar == "\r" { return false }
        return (scalar.value < 0x20) || (scalar.value >= 0x7F && scalar.value < 0xA0)
    }

    private static func isCJK(_ value: UInt32) -> Bool {
        cjkRanges.contains { value >= $0.0 && value <= $0.1 }
    }

    private static func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if (v >= 33 && v <= 47) || (v >= 58 && v <= 64) || (v >= 91 && v <= 96) || (v >= 123 && v <= 126) {
            return true
        }
        return CharacterSet.punctuationCharacters.contains(scalar)
    }

    // MARK: - WordPiece

    private func wordPieceTokens(for text: String) -> [String] {
        var output: [String] = []
        for word in basicTokens(for: text) {
            let chars = Array(word)
            guard chars.count <= Self.maxWordChars else {
                output.append("[UNK]")
                continue
            }
            var start = 0
            var pieces: [String] = []
            var failed = false
            while start < chars.count {
                var end = chars.count
                var match: String?
                while start < end {
                    var candidate = String(chars[start..<end])
                    if start > 0 { candidate = "##" + candidate }
                    if vocab[candidate] != nil {
                        match = candidate
                        break
                    }
                    end -= 1
                }
                guard let matched = match else {
                    failed = true
                    break
                }
                pieces.append(matched)
                start = end
            }
            if failed {
                output.append("[UNK]")
            } else {
                output.append(contentsOf: pieces)
            }
        }
        return output
    }
}
