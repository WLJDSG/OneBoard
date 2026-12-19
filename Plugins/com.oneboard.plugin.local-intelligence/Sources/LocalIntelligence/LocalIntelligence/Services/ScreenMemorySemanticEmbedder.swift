import Foundation
import MLX

/// 屏幕时光机本地语义嵌入服务：bge-small-zh-v1.5（MLX，fp16，约 50MB 常驻）。
/// 模型文件按需下载（huggingface.co，失败回退 hf-mirror.com 镜像），首次安装约 96MB；
/// 加载懒触发，空闲 30 秒自动卸载释放内存。所有文本仅在本地推理，不出机器。
public actor ScreenMemorySemanticEmbedder {

    public nonisolated static let shared = ScreenMemorySemanticEmbedder()

    /// 向量表 modelTag：换模型时旧向量不清库，按 tag 区分。
    public nonisolated static var modelTag: String { LocalEmbeddingModelOption.current.modelTag }
    public nonisolated static var embeddingDim: Int { LocalEmbeddingModelOption.current.embeddingDim }

    private enum LoadState {
        case idle
        case ready(ScreenMemoryBERTEncoder, ScreenMemoryWordPieceTokenizer)
    }

    private var state: LoadState = .idle
    private var lastUse = ContinuousClock.now
    private var uninstallTask: Task<Void, Never>?
    /// 本会话内下载尝试过失败就不再反复拉，避免每次查询都撞网络。
    private var downloadFailedThisSession = false
    private var downloadInFlight = false

    /// 统一存放在 ~/Library/Application Support/OneBoard/Models/<folderName>（独立于 .app 包，重装自动复用）。
    public nonisolated static var modelDirectoryURL: URL {
        LocalEmbeddingModelOption.current.directoryURL
    }

    public func reloadForActiveModelChange() {
        downloadFailedThisSession = false
        unload()
    }

    /// 冷态不调用 MLX，避免仅因后台清理就初始化 Metal。
    public func unload() {
        guard case .ready = state else { return }
        state = .idle
        uninstallTask?.cancel()
        uninstallTask = nil
        Memory.clearCache()
    }

    private nonisolated static var legacyModelDirectoryURL: URL {
        AppStoragePaths.screenMemoryFramesDir
            .appendingPathComponent("model", isDirectory: true)
            .appendingPathComponent("bge-small-zh-v1.5", isDirectory: true)
    }

    private nonisolated static var modelDirectory: URL {
        migrateLegacyModelIfNeeded()
        return modelDirectoryURL
    }

    /// 将早期放在 ScreenMemory/model/bge-small-zh-v1.5 的模型无损迁移到 Models/ 目录，避免重复下载。
    public nonisolated static func migrateLegacyModelIfNeeded() {
        let fm = FileManager.default
        let target = modelDirectoryURL
        let legacy = legacyModelDirectoryURL
        guard !hasValidFiles(in: target), hasValidFiles(in: legacy) else { return }
        try? fm.createDirectory(at: AppStoragePaths.localModelsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if fm.fileExists(atPath: target.path) {
            try? fm.removeItem(at: target)
        }
        try? fm.moveItem(at: legacy, to: target)
        let legacyParent = legacy.deletingLastPathComponent()
        if let remaining = try? fm.contentsOfDirectory(atPath: legacyParent.path), remaining.isEmpty {
            try? fm.removeItem(at: legacyParent)
        }
    }

    private nonisolated static func hasValidFiles(in dir: URL) -> Bool {
        let fm = FileManager.default
        let required = ["model.safetensors", "vocab.txt", "config.json"]
        for name in required {
            let url = dir.appendingPathComponent(name)
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber,
                  size.int64Value > 0 else {
                return false
            }
        }
        return true
    }

    public nonisolated static var isModelPresent: Bool {
        if hasValidFiles(in: modelDirectoryURL) { return true }
        migrateLegacyModelIfNeeded()
        return hasValidFiles(in: modelDirectoryURL)
    }

    /// 模型是否已就绪（文件在本地）。UI/调度器用它决定走不走模型通道。
    public nonisolated var isAvailable: Bool {
        Self.isModelPresent
    }

    // MARK: - 对外接口

    /// 查询单句嵌入。模型未安装返回 nil（调用方回退 hash bucket），不触发下载。
    public func embed(_ text: String) async -> [Float]? {
        guard ensureLoaded() else { return nil }
        guard case .ready(let model, let tokenizer) = state else { return nil }
        defer { finishInference() }
        let input = tokenizer.encode(text)
        return runInference(model: model, input: input)
    }

    /// 检索查询专用的嵌入编码：对中文 BGE 模型自动拼接官方检索指令前缀，提升短问句对长段落的区分度。
    public func embedQuery(_ text: String) async -> [Float]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let current = LocalEmbeddingModelOption.current
        let queryText: String
        if current.id.contains("bge") && current.id.contains("zh") {
            let instruction = "为这个句子生成表示以用于检索相关文章："
            queryText = trimmed.hasPrefix(instruction) ? trimmed : (instruction + trimmed)
        } else {
            queryText = trimmed
        }
        return await embed(queryText)
    }

    /// 批量嵌入（写入路径与空闲回填用）。低电量模式跳过——OCR 队列同样策略。
    /// 短句每批最多 8 条，长句还按补齐后的注意力矩阵大小分批。
    public func embedBatch(_ texts: [String]) async -> [[Float]?] {
        guard !texts.isEmpty else { return [] }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return texts.map { _ in nil } }
        guard ensureLoaded() else { return texts.map { _ in nil } }
        guard case .ready(let model, let tokenizer) = state else { return texts.map { _ in nil } }
        defer { finishInference() }

        var results = [[Float]?](repeating: nil, count: texts.count)
        let indexed = texts.enumerated().map { ($0.offset, tokenizer.encode($0.element)) }
            .sorted { $0.1.tokenIDs.count < $1.1.tokenIDs.count }
        let attentionBudget = 2 * 512 * 512
        let dimension = Self.embeddingDim
        var offset = 0
        while offset < indexed.count {
            var end = offset + 1
            while end < min(offset + 8, indexed.count) {
                let length = indexed[end].1.tokenIDs.count
                guard (end - offset + 1) * length * length <= attentionBudget else { break }
                end += 1
            }
            let slice = indexed[offset..<end]
            let maxLen = indexed[end - 1].1.tokenIDs.count
            var ids: [[Int32]] = []
            var masks: [[Int32]] = []
            ids.reserveCapacity(slice.count)
            masks.reserveCapacity(slice.count)
            for (_, encoded) in slice {
                let padCount = maxLen - encoded.tokenIDs.count
                if padCount > 0 {
                    ids.append(encoded.tokenIDs + [Int32](repeating: 0, count: padCount))
                    masks.append(encoded.attentionMask + [Int32](repeating: 0, count: padCount))
                } else {
                    ids.append(encoded.tokenIDs)
                    masks.append(encoded.attentionMask)
                }
            }
            // 一次读回整批，避免逐行切片各自提交计算并等待 GPU。
            let vectors = model.encode(tokenIDs: MLXArray(ids), attentionMask: MLXArray(masks))
                .asType(.float32).asArray(Float.self)
            guard vectors.count == slice.count * dimension else { return results }
            for (row, entry) in slice.enumerated() {
                let start = row * dimension
                results[entry.0] = Array(vectors[start..<(start + dimension)])
            }
            offset = end
        }
        return results
    }

    /// 确保模型文件已下载（缺失则拉取）。供空闲调度器与深搜入口调用；
    /// 查询路径不调用它，避免用户输入被网络下载卡住。
    public func ensureModelInstalled() async -> Bool {
        if Self.isModelPresent { return true }
        guard !downloadFailedThisSession, !downloadInFlight else {
            return Self.isModelPresent
        }
        downloadInFlight = true
        defer { downloadInFlight = false }
        do {
            try await Self.downloadModelFiles()
            downloadFailedThisSession = false
            AppLogger.shared.info("[ScreenMemory] 语义模型下载完成（约 96MB），空闲回填将逐步生效")
            return true
        } catch {
            downloadFailedThisSession = true
            AppLogger.shared.debug("[ScreenMemory] 语义模型下载失败，本会话内不再重试: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - 内部实现

    private func ensureLoaded() -> Bool {
        guard Self.isModelPresent else { return false }
        if case .ready = state { return true }
        let dir = Self.modelDirectoryURL
        guard let configuration = ScreenMemoryBERTEncoder.Configuration.fromJSON(
            at: dir.appendingPathComponent("config.json")
        ) else {
            AppLogger.shared.debug("[ScreenMemory] 语义模型 config.json 解析失败")
            return false
        }
        do {
            Memory.cacheLimit = 64 * 1024 * 1024
            defer { Memory.clearCache() }
            var arrays = try MLX.loadArrays(url: dir.appendingPathComponent("model.safetensors"))
            let model = ScreenMemoryBERTEncoder(configuration: configuration)
            try model.loadWeights(consuming: &arrays)
            guard let tokenizer = ScreenMemoryWordPieceTokenizer(modelDirectory: dir) else {
                AppLogger.shared.debug("[ScreenMemory] 语义模型 vocab.txt 加载失败")
                return false
            }
            state = .ready(model, tokenizer)
            AppLogger.shared.info("[ScreenMemory] 本地语义嵌入已就绪（bge-small-zh-v1.5，fp16）")
            return true
        } catch {
            AppLogger.shared.debug("[ScreenMemory] 语义模型加载失败: \(error.localizedDescription)")
            return false
        }
    }

    private func runInference(model: ScreenMemoryBERTEncoder, input: ScreenMemoryWordPieceTokenizer.EncodedInput) -> [Float]? {
        let tokens = MLXArray([input.tokenIDs])
        let mask = MLXArray([input.attentionMask])
        let vector = model.encode(tokenIDs: tokens, attentionMask: mask)
        let floats = vector.asType(.float32).asArray(Float.self)
        return floats.count == Self.embeddingDim ? floats : nil
    }

    /// 返回 Swift 向量后，长文本产生的工作区已可归还。热查询只复用小块和模型权重。
    private func finishInference() {
        // asArray 等到结果可读时，Metal 仍可能在回收最后一批临时张量。
        // 大工作区等当前流完成再清理，短查询保留小缓存，避免每次搜索都同步。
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
        AppLogger.shared.debug("[ScreenMemory] 语义嵌入空闲释放模型权重")
        return nil
    }

    // MARK: - 模型下载

    private nonisolated static func downloadModelFiles() async throws {
        let dir = modelDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let endpoints = ["https://huggingface.co", "https://hf-mirror.com"]
        let files = ["config.json", "vocab.txt", "model.safetensors"]
        let fm = FileManager.default
        for file in files {
            let destination = dir.appendingPathComponent(file)
            if fm.fileExists(atPath: destination.path) { continue }
            var lastError: Error?
            var success = false
            for base in endpoints {
                let repoID = LocalEmbeddingModelOption.current.repoID
                let url = URL(string: "\(base)/\(repoID)/resolve/main/\(file)")!
                do {
                    let (tempURL, response) = try await URLSession.shared.download(from: url)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw NSError(domain: "ScreenMemorySemanticEmbedder", code: -2,
                                      userInfo: [NSLocalizedDescriptionKey: "下载 \(file) 返回非 200"])
                    }
                    if fm.fileExists(atPath: destination.path) { try? fm.removeItem(at: destination) }
                    try fm.moveItem(at: tempURL, to: destination)
                    success = true
                    break
                } catch {
                    lastError = error
                }
            }
            guard success else { throw lastError ?? NSError(domain: "ScreenMemorySemanticEmbedder", code: -1) }
        }
    }
}

/// [Float] 向量 <-> Data 的编解码（little-endian float32），供向量表存储。
public enum ScreenMemoryVectorCodec {
    public static func encode(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public static func decode(_ data: Data) -> [Float]? {
        guard data.count == (data.count / MemoryLayout<Float>.size) * MemoryLayout<Float>.size, !data.isEmpty else { return nil }
        return data.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Float.self))
        }
    }

    /// 余弦相似度；长度不一致或任一为零向量返回 0。
    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denominator = (normA * normB).squareRoot()
        return denominator > 0 ? dot / denominator : 0
    }
}
