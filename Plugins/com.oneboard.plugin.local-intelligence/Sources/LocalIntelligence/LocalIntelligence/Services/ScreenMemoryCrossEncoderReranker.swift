import Foundation
import MLX
import MLXNN
import Tokenizers

/// Cross-Encoder 序列分类模型（支持 `XLMRobertaForSequenceClassification` 与 `BertForSequenceClassification`）。
/// 权重直接从 HuggingFace 原始 `model.safetensors` 读取，加载后转 float16，仅推理。
public final class ScreenMemoryCrossEncoderModel: Module {

    let embeddings: ScreenMemoryBERTEncoder.BertEmbeddings
    let encoder: ScreenMemoryBERTEncoder.BertEncoderStack
    let classifier: ClassificationHead

    public let configuration: Configuration

    public struct Configuration: Sendable, Equatable {
        public let vocabSize: Int
        public let hiddenSize: Int
        public let numLayers: Int
        public let numHeads: Int
        public let intermediateSize: Int
        public let maxPositionEmbeddings: Int
        public let typeVocabSize: Int
        public let padTokenID: Int
        public let numLabels: Int
        public let modelType: String

        public var isRoberta: Bool {
            let lower = modelType.lowercased()
            return lower == "xlm-roberta" || lower == "roberta"
        }

        public static func fromJSON(at url: URL) -> Configuration? {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let vocabSize = json["vocab_size"] as? Int,
                  let hiddenSize = json["hidden_size"] as? Int,
                  let numLayers = json["num_hidden_layers"] as? Int,
                  let numHeads = json["num_attention_heads"] as? Int,
                  let intermediate = json["intermediate_size"] as? Int,
                  let maxPos = json["max_position_embeddings"] as? Int else {
                return nil
            }
            let modelType = (json["model_type"] as? String) ?? "xlm-roberta"
            let defaultTypeVocab = (modelType.lowercased().contains("roberta")) ? 1 : 2
            let defaultPadID = (modelType.lowercased().contains("roberta")) ? 1 : 0
            return Configuration(
                vocabSize: vocabSize,
                hiddenSize: hiddenSize,
                numLayers: numLayers,
                numHeads: numHeads,
                intermediateSize: intermediate,
                maxPositionEmbeddings: maxPos,
                typeVocabSize: (json["type_vocab_size"] as? Int) ?? defaultTypeVocab,
                padTokenID: (json["pad_token_id"] as? Int) ?? defaultPadID,
                numLabels: (json["num_labels"] as? Int) ?? 1,
                modelType: modelType
            )
        }
    }

    public init(configuration: Configuration) {
        self.configuration = configuration
        let encConfig = ScreenMemoryBERTEncoder.Configuration(
            vocabSize: configuration.vocabSize,
            hiddenSize: configuration.hiddenSize,
            numLayers: configuration.numLayers,
            numHeads: configuration.numHeads,
            intermediateSize: configuration.intermediateSize,
            maxPositionEmbeddings: configuration.maxPositionEmbeddings,
            typeVocabSize: configuration.typeVocabSize
        )
        embeddings = ScreenMemoryBERTEncoder.BertEmbeddings(configuration: encConfig)
        encoder = ScreenMemoryBERTEncoder.BertEncoderStack(configuration: encConfig)
        classifier = ClassificationHead(hiddenSize: configuration.hiddenSize, numLabels: configuration.numLabels)
        super.init()
    }

    /// HF 键名 → 模块树键名：
    /// - 跳过 `lm_head.`、`cls.`、`pooler.` 及 `embeddings.position_ids`；
    /// - 剥掉 `roberta.` 或 `bert.` 前缀；
    /// - `attention.self.` → `attention.self_attention.`；
    /// - `encoder.layer.` → `encoder.layers.`；
    /// - 保留 `classifier.dense.*` 与 `classifier.out_proj.*`。
    public nonisolated static func mappedKey(for rawKey: String) -> String? {
        if rawKey.hasPrefix("lm_head.")
            || rawKey.hasPrefix("cls.")
            || rawKey.hasPrefix("pooler.")
            || rawKey.hasPrefix("roberta.pooler.")
            || rawKey.hasPrefix("bert.pooler.") {
            return nil
        }
        var key = rawKey
        if key.hasPrefix("roberta.") {
            key = String(key.dropFirst("roberta.".count))
        } else if key.hasPrefix("bert.") {
            key = String(key.dropFirst("bert.".count))
        }
        if key == "embeddings.position_ids" {
            return nil
        }
        key = key.replacingOccurrences(of: "attention.self.", with: "attention.self_attention.")
        if let range = key.range(of: "encoder.layer.") {
            key = key.replacingCharacters(in: range, with: "encoder.layers.")
        }
        return key
    }

    /// 逐张量转 float16 并释放原始张量，避免 FP32 与 FP16 双份权重同时驻留。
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

    /// 前向计算相关性 logit：输入 [batch, seq] → 返回 [batch]（float32）。
    public func score(tokenIDs: MLXArray, attentionMask: MLXArray) -> MLXArray {
        let batch = tokenIDs.dim(0)
        let seqLen = tokenIDs.dim(1)
        let positionIds: MLXArray
        if configuration.isRoberta {
            // RoBERTa position_ids：非 pad 位置为 pad_token_id + cumsum(attentionMask)（2, 3, ...），pad 位置为 pad_token_id。
            let maskInt = attentionMask.asType(.int32)
            positionIds = MLX.cumsum(maskInt, axis: -1) * maskInt + Int32(configuration.padTokenID)
        } else {
            positionIds = broadcast(MLXArray(Int32(0)..<Int32(seqLen)), to: [batch, seqLen])
        }
        let tokenTypeIds = MLXArray.zeros(like: tokenIDs)

        var hidden = embeddings(inputIds: tokenIDs, positionIds: positionIds, tokenTypeIds: tokenTypeIds)
        let mask = (1 - attentionMask.asType(.float16)) * -30000
        let additiveMask = mask.reshaped(batch, 1, 1, seqLen)
        let evaluateByLayer = batch * seqLen * seqLen >= 256 * 256
        for layer in encoder.layers {
            hidden = layer(hidden, attentionMask: additiveMask)
            if evaluateByLayer { hidden.eval() }
        }
        let cls = hidden[0..., 0, 0...]
        let logits = classifier(cls)
        if logits.dim(-1) == 1 {
            return logits.squeezed(axis: -1).asType(.float32)
        }
        return logits[0..., 0].asType(.float32)
    }

    final class ClassificationHead: Module {
        let dense: Linear
        let out_proj: Linear

        init(hiddenSize: Int, numLabels: Int) {
            dense = Linear(hiddenSize, hiddenSize)
            out_proj = Linear(hiddenSize, max(1, numLabels))
            super.init()
        }

        func callAsFunction(_ cls: MLXArray) -> MLXArray {
            let projected = MLX.tanh(dense(cls))
            return out_proj(projected)
        }
    }
}

/// 本地 MLX Cross-Encoder 精排服务（默认推荐 `bge-reranker-base`）：
/// - 懒加载，空闲 30 秒自动卸载释放统一内存；
/// - 低电量模式或模型未安装时返回 nil，调用方自动回退至现有 LLM Prompt 精排或 RRF 排序。
public actor ScreenMemoryCrossEncoderReranker {
    public nonisolated static let shared = ScreenMemoryCrossEncoderReranker()

    private enum LoadState {
        case idle
        case ready(ScreenMemoryCrossEncoderModel, any Tokenizer)
    }

    private var state: LoadState = .idle
    private var lastUse = ContinuousClock.now
    private var uninstallTask: Task<Void, Never>?

    public nonisolated static var modelDirectoryURL: URL {
        LocalRerankerModelOption.current.directoryURL
    }

    public nonisolated static var isModelPresent: Bool {
        let option = LocalRerankerModelOption.current
        let desc = LocalMLXModelDescriptor(
            kind: .reranker,
            id: option.id,
            displayName: option.displayName,
            folderName: option.folderName,
            repoID: option.repoID,
            requiredFiles: option.requiredFiles,
            estimatedSizeLabel: option.estimatedSizeLabel,
            purposeSummary: option.summary
        )
        return LocalModelManager.verifyInstalled(descriptor: desc)
    }

    public nonisolated var isAvailable: Bool {
        Self.isModelPresent && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    public func reloadForActiveModelChange() {
        unload()
    }

    public func unload() {
        guard case .ready = state else { return }
        state = .idle
        uninstallTask?.cancel()
        uninstallTask = nil
        Memory.clearCache()
    }

    /// 数值稳定的 sigmoid，将 Cross-Encoder 原始 logit 映射到 [0, 1]。
    public nonisolated static func sigmoid(_ logit: Double) -> Double {
        if logit >= 0 {
            let z = exp(-logit)
            return 1.0 / (1.0 + z)
        } else {
            let z = exp(logit)
            return z / (1.0 + z)
        }
    }

    /// 对 `(query, documents)` 计算归一化相关性得分（[0, 1]）。
    public func score(query: String, documents: [String]) async -> [Double]? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, !documents.isEmpty else { return nil }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return nil }
        guard await ensureLoaded() else { return nil }
        guard case .ready(let model, let tokenizer) = state else { return nil }
        defer { finishInference() }

        let config = model.configuration
        let maxLen = min(512, config.maxPositionEmbeddings)
        let padID = Int32(config.padTokenID)

        let indexed = documents.enumerated().map { offset, doc -> (offset: Int, ids: [Int32]) in
            let ids = Self.encodePair(
                query: trimmedQuery,
                document: doc,
                tokenizer: tokenizer,
                maxLength: maxLen,
                isRoberta: config.isRoberta
            )
            return (offset, ids)
        }.sorted { $0.ids.count < $1.ids.count }

        let attentionBudget = 2 * 512 * 512
        var scores = [Double](repeating: 0.0, count: documents.count)
        var offset = 0
        while offset < indexed.count {
            var end = offset + 1
            while end < min(offset + 4, indexed.count) {
                let len = indexed[end].ids.count
                guard (end - offset + 1) * len * len <= attentionBudget else { break }
                end += 1
            }
            let slice = indexed[offset..<end]
            let batchMaxLen = indexed[end - 1].ids.count
            var batchIDs: [[Int32]] = []
            var batchMasks: [[Int32]] = []
            batchIDs.reserveCapacity(slice.count)
            batchMasks.reserveCapacity(slice.count)
            for item in slice {
                let padCount = batchMaxLen - item.ids.count
                if padCount > 0 {
                    batchIDs.append(item.ids + [Int32](repeating: padID, count: padCount))
                    batchMasks.append([Int32](repeating: 1, count: item.ids.count) + [Int32](repeating: 0, count: padCount))
                } else {
                    batchIDs.append(item.ids)
                    batchMasks.append([Int32](repeating: 1, count: item.ids.count))
                }
            }
            let logits = model.score(tokenIDs: MLXArray(batchIDs), attentionMask: MLXArray(batchMasks))
                .asArray(Float.self)
            guard logits.count == slice.count else {
                AppLogger.shared.debug("[CrossEncoderReranker] 输出维度不匹配：expected=\(slice.count) got=\(logits.count)")
                return nil
            }
            for (row, item) in slice.enumerated() {
                scores[item.offset] = Self.sigmoid(Double(logits[row]))
            }
            offset = end
        }
        return scores
    }

    /// 构造 `[query, document]` 句对 token 序列。
    nonisolated static func encodePair(
        query: String,
        document: String,
        tokenizer: any Tokenizer,
        maxLength: Int = 512,
        isRoberta: Bool
    ) -> [Int32] {
        let specialCount = isRoberta ? 4 : 3
        let queryRaw = tokenizer.encode(text: query, addSpecialTokens: false)
        let queryIDs = queryRaw.prefix(128).map(Int32.init)
        let maxDocTokens = max(16, maxLength - specialCount - queryIDs.count)
        let docRaw = tokenizer.encode(text: document, addSpecialTokens: false)
        let docIDs = docRaw.prefix(maxDocTokens).map(Int32.init)

        if isRoberta {
            let bosID = Int32(tokenizer.bosTokenId ?? tokenizer.convertTokenToId("<s>") ?? 0)
            let eosID = Int32(tokenizer.eosTokenId ?? tokenizer.convertTokenToId("</s>") ?? 2)
            return [bosID] + queryIDs + [eosID, eosID] + docIDs + [eosID]
        } else {
            let clsID = Int32(tokenizer.convertTokenToId("[CLS]") ?? tokenizer.bosTokenId ?? 101)
            let sepID = Int32(tokenizer.convertTokenToId("[SEP]") ?? tokenizer.eosTokenId ?? 102)
            return [clsID] + queryIDs + [sepID] + docIDs + [sepID]
        }
    }

    private func ensureLoaded() async -> Bool {
        guard Self.isModelPresent else { return false }
        if case .ready = state { return true }
        let dir = Self.modelDirectoryURL
        guard let configuration = ScreenMemoryCrossEncoderModel.Configuration.fromJSON(
            at: dir.appendingPathComponent("config.json")
        ) else {
            AppLogger.shared.debug("[CrossEncoderReranker] config.json 解析失败")
            return false
        }
        do {
            Memory.cacheLimit = 64 * 1024 * 1024
            defer { Memory.clearCache() }
            let tokenizer = try await AutoTokenizer.from(modelFolder: dir, strict: false)
            var arrays = try MLX.loadArrays(url: dir.appendingPathComponent("model.safetensors"))
            let model = ScreenMemoryCrossEncoderModel(configuration: configuration)
            try model.loadWeights(consuming: &arrays)
            state = .ready(model, tokenizer)
            AppLogger.shared.info("[CrossEncoderReranker] 精排模型已就绪（\(LocalRerankerModelOption.current.displayName)，fp16）")
            return true
        } catch {
            AppLogger.shared.debug("[CrossEncoderReranker] 精排模型加载失败: \(error.localizedDescription)")
            return false
        }
    }

    private func finishInference() {
        if Memory.cacheMemory > 1024 * 1024 {
            Stream.gpu.synchronize()
            if Memory.cacheMemory > 4 * 1024 * 1024 { Memory.clearCache() }
        }
        lastUse = .now
        guard uninstallTask == nil else { return }
        uninstallTask = Task { [weak self] in
            while let deadline = await self?.nextIdleDeadline() {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
            }
        }
    }

    private func nextIdleDeadline() -> ContinuousClock.Instant? {
        guard !Task.isCancelled, case .ready = state else { return nil }
        let deadline = lastUse.advanced(by: .seconds(30))
        guard deadline <= .now else { return deadline }
        unload()
        AppLogger.shared.debug("[CrossEncoderReranker] 精排模型空闲释放权重")
        return nil
    }
}
