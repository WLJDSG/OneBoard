import Foundation
import OneBoardCore
import MLX

/// 屏幕时光机本地语义嵌入服务：bge-small-zh-v1.5（MLX，fp16，约 50MB 常驻）。
/// 模型文件按需下载（huggingface.co，失败回退 hf-mirror.com 镜像），首次安装约 96MB；
/// 加载懒触发，空闲 5 分钟自动卸载释放内存。所有文本仅在本地推理，不出机器。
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
    private var lastUse: Date = .distantPast
    private var uninstallTask: Task<Void, Never>?
    /// 本会话内下载尝试过失败就不再反复拉，避免每次查询都撞网络。
    private var downloadFailedThisSession = false
    private var downloadInFlight = false

    /// 统一存放在 ~/Library/Application Support/OneBoard/Models/<folderName>（独立于 .app 包，重装自动复用）。
    public nonisolated static var modelDirectoryURL: URL {
        LocalEmbeddingModelOption.current.directoryURL
    }

    public func reloadForActiveModelChange() {
        state = .idle
        downloadFailedThisSession = false
        uninstallTask?.cancel()
        uninstallTask = nil
        Memory.clearCache()
    }

    /// 主动卸载嵌入模型并回收 MLX Metal 缓存池（后台批次结束或系统内存吃紧时调用）。
    public func unload() {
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
            guard fm.fileExists(atPath: url.path),
                  let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber,
                  size.int64Value > 0 else {
                return false
            }
        }
        return true
    }

    public nonisolated static var isModelPresent: Bool {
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
        guard await ensureLoaded() else { return nil }
        guard case .ready(let model, let tokenizer) = state else { return nil }
        touch()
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
    /// 按文本长度分桶并按微批次（8 条/片）推理，避免单次大矩阵 padding 引起数百 MB~GB 峰值。
    public func embedBatch(_ texts: [String]) async -> [[Float]?] {
        guard !texts.isEmpty else { return [] }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return texts.map { _ in nil } }
        guard await ensureLoaded() else { return texts.map { _ in nil } }
        guard case .ready(let model, let tokenizer) = state else { return texts.map { _ in nil } }
        touch()

        var results = [[Float]?](repeating: nil, count: texts.count)
        let indexed = texts.enumerated().map { ($0.offset, tokenizer.encode($0.element)) }
            .sorted { $0.1.tokenIDs.count < $1.1.tokenIDs.count }
        let microBatchSize = 8
        var offset = 0
        while offset < indexed.count {
            let end = min(offset + microBatchSize, indexed.count)
            let slice = indexed[offset..<end]
            let maxLen = slice.map { $0.1.tokenIDs.count }.max() ?? 2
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
            let vectors = model.encode(tokenIDs: MLXArray(ids), attentionMask: MLXArray(masks))
            for (row, entry) in slice.enumerated() {
                results[entry.0] = Array(vectors[row].asType(.float32).asArray(Float.self))
            }
            offset = end
        }
        Memory.clearCache()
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

    private func ensureLoaded() async -> Bool {
        guard Self.isModelPresent else { return false }
        if case .ready = state {
            touch()
            return true
        }
        let dir = Self.modelDirectory
        guard let configuration = ScreenMemoryBERTEncoder.Configuration.fromJSON(
            at: dir.appendingPathComponent("config.json")
        ) else {
            AppLogger.shared.debug("[ScreenMemory] 语义模型 config.json 解析失败")
            return false
        }
        do {
            Memory.cacheLimit = 64 * 1024 * 1024
            let arrays = try MLX.loadArrays(url: dir.appendingPathComponent("model.safetensors"))
            let model = ScreenMemoryBERTEncoder(configuration: configuration)
            try model.loadWeights(arrays)
            guard let tokenizer = ScreenMemoryWordPieceTokenizer(modelDirectory: dir) else {
                AppLogger.shared.debug("[ScreenMemory] 语义模型 vocab.txt 加载失败")
                return false
            }
            state = .ready(model, tokenizer)
            scheduleUninstallIfIdle()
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

    private func touch() {
        lastUse = Date()
        scheduleUninstallIfIdle()
    }

    /// 空闲 3 分钟后卸载模型并清理 MLX Metal 缓存池。新的 embed 调用会重新加载（亚秒级）。
    private func scheduleUninstallIfIdle() {
        uninstallTask?.cancel()
        uninstallTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180 * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        guard Date().timeIntervalSince(lastUse) >= 175 else { return }
        if case .ready = state {
            state = .idle
            uninstallTask = nil
            Memory.clearCache()
            AppLogger.shared.debug("[ScreenMemory] 语义模型空闲卸载并回收 MLX 缓冲池")
        }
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
