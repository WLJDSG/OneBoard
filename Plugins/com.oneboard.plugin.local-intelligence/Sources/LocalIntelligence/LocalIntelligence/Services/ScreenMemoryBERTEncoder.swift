import Foundation
import MLX
import MLXNN

/// BERT encoder（bge-small-zh-v1.5 架构）：embedding + 4 层 transformer + CLS 池化 + L2 归一化。
/// 权重直接从 HuggingFace 原始 `model.safetensors` 读取（键名映射后注入模块树），
/// 加载后转 float16，常驻内存约 50MB。仅推理，无训练路径。
public final class ScreenMemoryBERTEncoder: Module {

    // 属性名刻意与 HF 权重键分段保持一致（word_embeddings / LayerNorm 等），
    // 这样 ModuleParameters.unflattened 可以直接按路径注入。
    let embeddings: BertEmbeddings
    let encoder: BertEncoderStack
    let pooler: BertPooler

    private let numHeads: Int
    private let headDim: Int

    public struct Configuration {
        let vocabSize: Int
        let hiddenSize: Int
        let numLayers: Int
        let numHeads: Int
        let intermediateSize: Int
        let maxPositionEmbeddings: Int
        let typeVocabSize: Int

        public static func fromJSON(at url: URL) -> Configuration? {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let vocabSize = json["vocab_size"] as? Int,
                  let hiddenSize = json["hidden_size"] as? Int,
                  let numLayers = json["num_hidden_layers"] as? Int,
                  let numHeads = json["num_attention_heads"] as? Int,
                  let intermediate = json["intermediate_size"] as? Int,
                  let maxPos = json["max_position_embeddings"] as? Int else { return nil }
            return Configuration(
                vocabSize: vocabSize, hiddenSize: hiddenSize, numLayers: numLayers,
                numHeads: numHeads, intermediateSize: intermediate, maxPositionEmbeddings: maxPos,
                typeVocabSize: (json["type_vocab_size"] as? Int) ?? 2
            )
        }

        /// bge-small-zh-v1.5 的官方参数，config.json 缺失时的兜底。
        static let bgeSmallZH = Configuration(
            vocabSize: 21128, hiddenSize: 512, numLayers: 4, numHeads: 8,
            intermediateSize: 2048, maxPositionEmbeddings: 512, typeVocabSize: 2
        )
    }

    public init(configuration: Configuration) {
        numHeads = configuration.numHeads
        headDim = configuration.hiddenSize / configuration.numHeads
        embeddings = BertEmbeddings(configuration: configuration)
        encoder = BertEncoderStack(configuration: configuration)
        pooler = BertPooler(hiddenSize: configuration.hiddenSize)
        super.init()
    }

    /// 从 safetensors 数组字典注入权重；多余键（MLM head 等）忽略，缺关键键则报错。
    public func loadWeights(_ arrays: [String: MLXArray]) throws {
        var remaining = arrays
        try loadWeights(consuming: &remaining)
    }

    /// safetensors 返回惰性数组。先处理最大的词表，逐张量完成转换并释放原始 FP32，
    /// 避免整个模型的源数据、FP16 权重和第一次前向的临时矩阵同时驻留。
    func loadWeights(consuming arrays: inout [String: MLXArray]) throws {
        var mapped: [String: MLXArray] = [:]
        let keys = arrays.keys.sorted { (arrays[$0]?.nbytes ?? 0) > (arrays[$1]?.nbytes ?? 0) }
        for rawKey in keys {
            guard let value = arrays.removeValue(forKey: rawKey),
                  let key = Self.mappedKey(for: rawKey) else { continue }
            let weight = value.asType(.float16, stream: .cpu)
            weight.eval()
            mapped[key] = weight
        }
        let params = ModuleParameters.unflattened(mapped)
        try update(parameters: params, verify: [.all])
    }

    /// HF 键名 → 模块树键名。规则：
    /// - 剥掉 `bert.` 前缀；丢弃 `cls.`（MLM head）等推理不需要的键；
    /// - `encoder.layer.N` → `encoder.layers.N`（Swift 属性数组名）；
    /// - `attention.self` → `attention.self_attention`（`self` 不是合法属性名）。
    nonisolated static func mappedKey(for rawKey: String) -> String? {
        if rawKey.hasPrefix("cls.") { return nil }
        var key = rawKey
        if key.hasPrefix("bert.") { key = String(key.dropFirst("bert.".count)) }
        // position_ids 是 HF 的注册 buffer，前向时自行生成，模块树无对应参数；
        // 若不丢弃，update(verify: .all) 会因未知键抛错导致整包权重加载失败。
        if key == "embeddings.position_ids" { return nil }
        key = key.replacingOccurrences(of: "attention.self.", with: "attention.self_attention.")
        if let range = key.range(of: "encoder.layer.") {
            key = key.replacingCharacters(in: range, with: "encoder.layers.")
        }
        return key
    }

    /// 前向：输入 [batch, seq] token 与掩码 → 返回每句 CLS 向量（[batch, hidden]，已 L2 归一化）。
    public func encode(tokenIDs: MLXArray, attentionMask: MLXArray) -> MLXArray {
        let seqLen = tokenIDs.dim(1)
        let batch = tokenIDs.dim(0)
        let positionIds = broadcast(MLXArray(Int32(0)..<Int32(seqLen)), to: [batch, seqLen])
        let tokenTypeIds = MLXArray.zeros(like: tokenIDs)

        var hidden = embeddings(inputIds: tokenIDs, positionIds: positionIds, tokenTypeIds: tokenTypeIds)
        // 加性掩码广播到 [batch, 1, 1, seq]：pad 位置给 -30000（float16 安全上限内），
        // 真实位置给 0。不能直接加 0/1 掩码——那只会让 pad 比真实 token 低 1 分，
        // softmax 后 pad 仍会分走注意力，批量嵌入时短句的 CLS 向量会被 pad 污染。
        let mask = (1 - attentionMask.asType(.float16)) * -30000
        let additiveMask = mask.reshaped(tokenIDs.dim(0), 1, 1, seqLen)
        // 长序列逐层求值，让前一层的注意力矩阵在下一层分配前可复用。短查询保留整图提交。
        let evaluateByLayer = batch * seqLen * seqLen >= 256 * 256
        for layer in encoder.layers {
            hidden = layer(hidden, attentionMask: additiveMask)
            if evaluateByLayer { hidden.eval() }
        }
        // bge 池化：取 [CLS]（第 0 位）隐状态，L2 归一化。
        let cls = hidden[0..., 0, 0...]
        let norm = MLX.sqrt((cls * cls).sum(axis: -1) + 1e-12)
        return cls / norm[0..., .newAxis]
    }

    // MARK: - 子模块

    final class BertEmbeddings: Module {
        let word_embeddings: Embedding
        let position_embeddings: Embedding
        let token_type_embeddings: Embedding
        let LayerNorm: MLXNN.LayerNorm

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            word_embeddings = Embedding(embeddingCount: configuration.vocabSize, dimensions: configuration.hiddenSize)
            position_embeddings = Embedding(embeddingCount: configuration.maxPositionEmbeddings, dimensions: configuration.hiddenSize)
            token_type_embeddings = Embedding(embeddingCount: configuration.typeVocabSize, dimensions: configuration.hiddenSize)
            LayerNorm = MLXNN.LayerNorm(dimensions: configuration.hiddenSize, eps: 1e-12)
            super.init()
        }

        func callAsFunction(inputIds: MLXArray, positionIds: MLXArray, tokenTypeIds: MLXArray) -> MLXArray {
            let merged = word_embeddings(inputIds)
                + position_embeddings(positionIds)
                + token_type_embeddings(tokenTypeIds)
            return LayerNorm(merged)
        }
    }

    final class BertEncoderStack: Module {
        let layers: [BertLayer]

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            layers = (0..<configuration.numLayers).map { _ in BertLayer(configuration: configuration) }
            super.init()
        }
    }

    final class BertLayer: Module {
        let attention: BertAttention
        let intermediate: BertIntermediate
        let output: BertOutput

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            attention = BertAttention(configuration: configuration)
            intermediate = BertIntermediate(configuration: configuration)
            output = BertOutput(configuration: configuration)
            super.init()
        }

        func callAsFunction(_ hidden: MLXArray, attentionMask: MLXArray) -> MLXArray {
            let attended = attention(hidden, attentionMask: attentionMask)
            let fed = output(intermediate(attended), residual: attended)
            return fed
        }
    }

    final class BertAttention: Module {
        let self_attention: BertSelfAttention
        let output: BertAttentionOutput

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            self_attention = BertSelfAttention(configuration: configuration)
            output = BertAttentionOutput(configuration: configuration)
            super.init()
        }

        func callAsFunction(_ hidden: MLXArray, attentionMask: MLXArray) -> MLXArray {
            output(self_attention(hidden, attentionMask: attentionMask), residual: hidden)
        }
    }

    final class BertSelfAttention: Module {
        let query: Linear
        let key: Linear
        let value: Linear
        private let numHeads: Int
        private let headDim: Int

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            numHeads = configuration.numHeads
            headDim = configuration.hiddenSize / configuration.numHeads
            query = Linear(configuration.hiddenSize, configuration.hiddenSize)
            key = Linear(configuration.hiddenSize, configuration.hiddenSize)
            value = Linear(configuration.hiddenSize, configuration.hiddenSize)
            super.init()
        }

        func callAsFunction(_ hidden: MLXArray, attentionMask: MLXArray) -> MLXArray {
            let batch = hidden.dim(0), seqLen = hidden.dim(1)

            func splitHeads(_ t: MLXArray) -> MLXArray {
                t.reshaped(batch, seqLen, numHeads, headDim).transposed(0, 2, 1, 3)
            }
            let q = splitHeads(query(hidden))
            let k = splitHeads(key(hidden))
            let v = splitHeads(value(hidden))

            // 缩放系数保持 float16，避免将 [batch, heads, seq, seq] 注意力矩阵隐式提升为 float32 导致显存翻倍。
            let invScale = MLXArray(Float16(1.0 / sqrt(Double(headDim))))
            var scores = MLX.matmul(q, k.transposed(0, 1, 3, 2)) * invScale
            scores = scores + attentionMask
            let probs = softmax(scores, axis: -1)
            let context = MLX.matmul(probs, v) // [batch, heads, seq, headDim]
            return context.transposed(0, 2, 1, 3).reshaped(batch, seqLen, numHeads * headDim)
        }
    }

    final class BertAttentionOutput: Module {
        let dense: Linear
        let LayerNorm: MLXNN.LayerNorm

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            dense = Linear(configuration.hiddenSize, configuration.hiddenSize)
            LayerNorm = MLXNN.LayerNorm(dimensions: configuration.hiddenSize, eps: 1e-12)
            super.init()
        }

        func callAsFunction(_ hidden: MLXArray, residual: MLXArray) -> MLXArray {
            LayerNorm(dense(hidden) + residual)
        }
    }

    final class BertIntermediate: Module {
        let dense: Linear

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            dense = Linear(configuration.hiddenSize, configuration.intermediateSize)
            super.init()
        }

        func callAsFunction(_ hidden: MLXArray) -> MLXArray {
            // 先过 Linear 投影到 intermediateSize，再精确 GELU（erf 版，与 HF 一致）。
            let projected = dense(hidden)
            let half = projected * MLXArray(Float16(0.5))
            let invSqrt2 = MLXArray(Float16(1.0 / sqrt(2.0)))
            return half * (MLXArray(Float16(1.0)) + MLX.erf(projected * invSqrt2))
        }
    }

    final class BertOutput: Module {
        let dense: Linear
        let LayerNorm: MLXNN.LayerNorm

        init(configuration: ScreenMemoryBERTEncoder.Configuration) {
            dense = Linear(configuration.intermediateSize, configuration.hiddenSize)
            LayerNorm = MLXNN.LayerNorm(dimensions: configuration.hiddenSize, eps: 1e-12)
            super.init()
        }

        func callAsFunction(_ hidden: MLXArray, residual: MLXArray) -> MLXArray {
            LayerNorm(dense(hidden) + residual)
        }
    }

    final class BertPooler: Module {
        let dense: Linear

        init(hiddenSize: Int) {
            dense = Linear(hiddenSize, hiddenSize)
            super.init()
        }
    }
}
