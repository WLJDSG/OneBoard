import Foundation

public enum LocalInferenceBackend: String, Codable, Sendable {
    case mlx
    case ollama

    public var displayName: String {
        switch self {
        case .mlx: return "MLX 原生"
        case .ollama: return "Ollama 引擎"
        }
    }
}

public struct LocalInferenceModelOption: Identifiable, Sendable, Equatable {
    public let id: String
    public let backend: LocalInferenceBackend
    public let displayName: String
    public let modelIdentifier: String
    public let repoID: String?
    public let estimatedSizeLabel: String
    public let summary: String
    public let minMemoryGB: Int
    public let recommendedMemoryRange: ClosedRange<Int>

    public var mlxDirectoryURL: URL {
        AppStoragePaths.localModelsDir.appendingPathComponent(modelIdentifier, isDirectory: true)
    }
}

public struct LocalEmbeddingModelOption: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let folderName: String
    public let repoID: String
    public let modelTag: String
    public let embeddingDim: Int
    public let estimatedSizeLabel: String
    public let summary: String

    public var directoryURL: URL {
        AppStoragePaths.localModelsDir.appendingPathComponent(folderName, isDirectory: true)
    }

    static public let selectedDefaultsKey = "localModels.selectedEmbeddingModelID"

    static public let catalog: [LocalEmbeddingModelOption] = [
        LocalEmbeddingModelOption(
            id: "bge-small-zh-v1.5",
            displayName: "bge-small-zh-v1.5",
            folderName: "bge-small-zh-v1.5",
            repoID: "BAAI/bge-small-zh-v1.5",
            modelTag: "bge-small-zh-v1.5-f16",
            embeddingDim: 512,
            estimatedSizeLabel: "约 96 MB",
            summary: "轻量中英双语语义检索（默认推荐）"
        ),
        LocalEmbeddingModelOption(
            id: "bge-base-zh-v1.5",
            displayName: "bge-base-zh-v1.5",
            folderName: "bge-base-zh-v1.5",
            repoID: "BAAI/bge-base-zh-v1.5",
            modelTag: "bge-base-zh-v1.5-f16",
            embeddingDim: 768,
            estimatedSizeLabel: "约 400 MB",
            summary: "中文高精度语义检索，16GB+ 内存推荐"
        ),
        LocalEmbeddingModelOption(
            id: "bge-small-en-v1.5",
            displayName: "bge-small-en-v1.5",
            folderName: "bge-small-en-v1.5",
            repoID: "BAAI/bge-small-en-v1.5",
            modelTag: "bge-small-en-v1.5-f16",
            embeddingDim: 384,
            estimatedSizeLabel: "约 130 MB",
            summary: "英文技术文档与代码检索优先"
        ),
    ]

    nonisolated static public var current: LocalEmbeddingModelOption {
        let saved = UserDefaults.standard.string(forKey: selectedDefaultsKey) ?? "bge-small-zh-v1.5"
        return catalog.first { $0.id == saved } ?? catalog[0]
    }
}

public struct LocalRerankerModelOption: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let folderName: String
    public let repoID: String
    public let requiredFiles: [String]
    public let estimatedSizeLabel: String
    public let summary: String

    public var directoryURL: URL {
        AppStoragePaths.localModelsDir.appendingPathComponent(folderName, isDirectory: true)
    }

    static public let selectedDefaultsKey = "localModels.selectedRerankerModelID"

    static public let catalog: [LocalRerankerModelOption] = [
        LocalRerankerModelOption(
            id: "bge-reranker-base",
            displayName: "bge-reranker-base",
            folderName: "bge-reranker-base",
            repoID: "BAAI/bge-reranker-base",
            requiredFiles: ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors"],
            estimatedSizeLabel: "约 1.1 GB",
            summary: "中英双语 Cross-Encoder 精排，未安装时自动回退推理模型精排"
        ),
    ]

    nonisolated static public var current: LocalRerankerModelOption {
        let saved = UserDefaults.standard.string(forKey: selectedDefaultsKey) ?? "bge-reranker-base"
        return catalog.first { $0.id == saved } ?? catalog[0]
    }
}

/// 本地 MLX 模型标识：统一存放在 ~/Library/Application Support/OneBoard/Models（独立于 .app 包）。
public enum LocalMLXModelKind: String, CaseIterable, Identifiable, Sendable {
    case embedding
    case generation
    case reranker

    public var id: String { rawValue }
}

/// 单个本地模型的安装与下载状态。
public enum LocalMLXModelState: Equatable, Sendable {
    case notInstalled
    case downloading(progress: Double)
    case installed(bytes: Int64)
    case failed(String)

    public var isInstalled: Bool {
        if case .installed = self { return true }
        return false
    }

    public var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }
}

public struct LocalMLXModelDescriptor: Identifiable, Sendable {
    public let kind: LocalMLXModelKind
    public let id: String
    public let displayName: String
    public let folderName: String
    public let repoID: String
    public let requiredFiles: [String]
    public let estimatedSizeLabel: String
    public let purposeSummary: String

    public var directoryURL: URL {
        AppStoragePaths.localModelsDir.appendingPathComponent(folderName, isDirectory: true)
    }
}

/// 统一管理两个本地 MLX 模型（生成模型 + bge-small-zh-v1.5）的存放、重装自动校验复用与显式确认后台下载。
/// 原则：
/// 1. 模型文件统一存放于 `~/Library/Application Support/OneBoard/Models`，绝不打进 `.app` 包；
/// 2. 重装或覆盖安装后启动校验文件完整性并自动复用，不重复下载；
/// 3. 首次安装不静默下载；仅在用户确认体积与用途后才开始后台下载，未下载完成前自动降级为 FTS5 + 实体规则直答。
@MainActor
public final class LocalModelManager: ObservableObject {
    static public let shared = LocalModelManager()

    nonisolated static public let downloadPromptShownKey = "localModels.downloadPromptShown"

    @Published public private(set) var states: [LocalMLXModelKind: LocalMLXModelState] = [
        .embedding: .notInstalled,
        .generation: .notInstalled,
        .reranker: .notInstalled,
    ]
    @Published public private(set) var totalInstalledBytes: Int64 = 0
    @Published public private(set) var optionStates: [String: LocalMLXModelState] = [:]
    @Published public private(set) var embeddingOptionStates: [String: LocalMLXModelState] = [:]
    @Published public private(set) var rerankerOptionStates: [String: LocalMLXModelState] = [:]
    @Published public var selectedEmbeddingModelID: String = LocalEmbeddingModelOption.current.id {
        didSet {
            UserDefaults.standard.set(selectedEmbeddingModelID, forKey: LocalEmbeddingModelOption.selectedDefaultsKey)
            Task { await OneBoardModuleHooks.onSemanticEmbeddingModelChanged() }
        }
    }
    @Published public var selectedRerankerModelID: String = LocalRerankerModelOption.current.id {
        didSet {
            UserDefaults.standard.set(selectedRerankerModelID, forKey: LocalRerankerModelOption.selectedDefaultsKey)
            Task { await ScreenMemoryCrossEncoderReranker.shared.reloadForActiveModelChange() }
        }
    }

    public let descriptors: [LocalMLXModelDescriptor]
    public let embeddingCatalog: [LocalEmbeddingModelOption] = LocalEmbeddingModelOption.catalog
    public let rerankerCatalog: [LocalRerankerModelOption] = LocalRerankerModelOption.catalog
    public let inferenceCatalog: [LocalInferenceModelOption] = [
        LocalInferenceModelOption(
            id: "mlx:qwen2.5-0.5b-4bit",
            backend: .mlx,
            displayName: "Qwen2.5-0.5B-4bit",
            modelIdentifier: "qwen2.5-0.5b-4bit",
            repoID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            estimatedSizeLabel: "约 320 MB",
            summary: "8GB 内存首选，超轻量级进程内直跑，响应极快",
            minMemoryGB: 8,
            recommendedMemoryRange: 1...8
        ),
        LocalInferenceModelOption(
            id: "mlx:qwen2.5-1.5b-4bit",
            backend: .mlx,
            displayName: "Qwen2.5-1.5B-4bit",
            modelIdentifier: "qwen2.5-1.5b-4bit",
            repoID: "mlx-community/Qwen2.5-1.5B-Instruct-4bit",
            estimatedSizeLabel: "约 876 MB",
            summary: "9–15GB 内存推荐，中文问答与知识提炼均衡之选",
            minMemoryGB: 9,
            recommendedMemoryRange: 9...15
        ),
        LocalInferenceModelOption(
            id: "mlx:qwen2.5-3b-4bit",
            backend: .mlx,
            displayName: "Qwen2.5-3B-4bit",
            modelIdentifier: "qwen2.5-3b-4bit",
            repoID: "mlx-community/Qwen2.5-3B-Instruct-4bit",
            estimatedSizeLabel: "约 1.8 GB",
            summary: "16GB+ 内存推荐，文档理解与细节辨析准确率更高",
            minMemoryGB: 16,
            recommendedMemoryRange: 16...512
        ),
        LocalInferenceModelOption(
            id: "mlx:qwen2.5-7b-4bit",
            backend: .mlx,
            displayName: "Qwen2.5-7B-4bit",
            modelIdentifier: "qwen2.5-7b-4bit",
            repoID: "mlx-community/Qwen2.5-7B-Instruct-4bit",
            estimatedSizeLabel: "约 4.3 GB",
            summary: "24GB+ 内存推荐，复杂追问与长文档综合理解更强",
            minMemoryGB: 24,
            recommendedMemoryRange: 24...512
        ),
        LocalInferenceModelOption(
            id: "mlx:deepseek-r1-1.5b-4bit",
            backend: .mlx,
            displayName: "DeepSeek-R1-Qwen-1.5B-4bit",
            modelIdentifier: "deepseek-r1-1.5b-4bit",
            repoID: "mlx-community/DeepSeek-R1-Distill-Qwen-1.5B-4bit",
            estimatedSizeLabel: "约 950 MB",
            summary: "擅长多步推理与逻辑分析，M 芯片进程内直跑",
            minMemoryGB: 12,
            recommendedMemoryRange: 16...512
        ),
        LocalInferenceModelOption(
            id: "ollama:qwen2.5:1.5b",
            backend: .ollama,
            displayName: "qwen2.5:1.5b",
            modelIdentifier: "qwen2.5:1.5b",
            repoID: nil,
            estimatedSizeLabel: "约 1.0 GB",
            summary: "Ollama 标准 1.5B 模型，兼顾 Intel 与 Apple Silicon",
            minMemoryGB: 8,
            recommendedMemoryRange: 8...16
        ),
        LocalInferenceModelOption(
            id: "ollama:qwen2.5:3b",
            backend: .ollama,
            displayName: "qwen2.5:3b",
            modelIdentifier: "qwen2.5:3b",
            repoID: nil,
            estimatedSizeLabel: "约 1.9 GB",
            summary: "Ollama 3B 进阶模型，24GB+ 内存推荐，总结质量更高",
            minMemoryGB: 16,
            recommendedMemoryRange: 25...512
        ),
        LocalInferenceModelOption(
            id: "ollama:gemma3:4b",
            backend: .ollama,
            displayName: "gemma3:4b",
            modelIdentifier: "gemma3:4b",
            repoID: nil,
            estimatedSizeLabel: "约 3.3 GB",
            summary: "Google Gemma 3 4B 开源模型，需 24GB 以上内存",
            minMemoryGB: 24,
            recommendedMemoryRange: 25...512
        ),
    ]
    private var downloadTask: Task<Void, Never>?
    private var optionDownloadTasks: [String: Task<Void, Never>] = [:]

    private init() {
        let profile = AppleSiliconHardwareProfile.current()
        let genOptionID: String
        if profile.physicalMemoryGB <= 8 {
            genOptionID = "mlx:qwen2.5-0.5b-4bit"
        } else if profile.physicalMemoryGB < 16 {
            genOptionID = "mlx:qwen2.5-1.5b-4bit"
        } else {
            genOptionID = "mlx:qwen2.5-3b-4bit"
        }
        let defaultOption = inferenceCatalog.first { $0.id == genOptionID } ?? inferenceCatalog[0]
        let genDescriptor = LocalMLXModelDescriptor(
            kind: .generation,
            id: defaultOption.modelIdentifier,
            displayName: defaultOption.displayName,
            folderName: defaultOption.modelIdentifier,
            repoID: defaultOption.repoID ?? "mlx-community/Qwen2.5-1.5B-Instruct-4bit",
            requiredFiles: ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors"],
            estimatedSizeLabel: defaultOption.estimatedSizeLabel,
            purposeSummary: "离线总结工作会话、提炼个人知识库与本地问答"
        )
        let embedDescriptor = LocalMLXModelDescriptor(
            kind: .embedding,
            id: "bge-small-zh-v1.5",
            displayName: "bge-small-zh-v1.5",
            folderName: "bge-small-zh-v1.5",
            repoID: "BAAI/bge-small-zh-v1.5",
            requiredFiles: ["config.json", "vocab.txt", "model.safetensors"],
            estimatedSizeLabel: "约 96 MB",
            purposeSummary: "本地语义向量检索，支持跨同义词召回画面与文件"
        )
        self.descriptors = [embedDescriptor, genDescriptor]
        refreshStatus()
    }

    public var allModelsInstalled: Bool {
        let activeEmbedInstalled = embeddingOptionStates[activeEmbeddingOption.id]?.isInstalled
            ?? (states[.embedding]?.isInstalled == true)
        let selectedInfID = UserDefaults.standard.string(forKey: "intelligence.selectedInferenceModelID")
            ?? recommendedInferenceModel().id
        let activeGenInstalled: Bool
        if let opt = inferenceOption(for: selectedInfID), opt.backend == .mlx {
            activeGenInstalled = optionStates[opt.id]?.isInstalled == true
        } else {
            activeGenInstalled = states[.generation]?.isInstalled == true
        }
        return activeEmbedInstalled && activeGenInstalled
    }

    public var isDownloadingAny: Bool {
        states.values.contains { $0.isDownloading }
            || embeddingOptionStates.values.contains { $0.isDownloading }
            || rerankerOptionStates.values.contains { $0.isDownloading }
            || optionStates.values.contains { $0.isDownloading }
    }

    public var shouldPromptDownloadOnEnable: Bool {
        !allModelsInstalled && !isDownloadingAny && !UserDefaults.standard.bool(forKey: Self.downloadPromptShownKey)
    }

    public func markDownloadPromptHandled() {
        UserDefaults.standard.set(true, forKey: Self.downloadPromptShownKey)
    }

    /// 校验 ~/Library/Application Support/OneBoard/Models 下的模型完整性，重装或覆盖安装后自动复用。
    public func refreshStatus() {
        OneBoardModuleHooks.migrateLegacySemanticEmbeddingModel()
        var total: Int64 = 0
        for desc in descriptors {
            if states[desc.kind]?.isDownloading == true { continue }
            if Self.verifyInstalled(descriptor: desc) {
                let bytes = Self.directorySize(at: desc.directoryURL)
                states[desc.kind] = .installed(bytes: bytes)
                total += bytes
            } else {
                states[desc.kind] = .notInstalled
            }
        }
        totalInstalledBytes = total
        refreshInferenceOptionStates()
        refreshEmbeddingOptionStates()
        refreshRerankerOptionStates()
        for state in rerankerOptionStates.values {
            if case .installed(let bytes) = state {
                totalInstalledBytes += bytes
            }
        }
    }

    public var activeRerankerOption: LocalRerankerModelOption {
        rerankerCatalog.first { $0.id == selectedRerankerModelID } ?? rerankerCatalog[0]
    }

    public func refreshRerankerOptionStates() {
        for option in rerankerCatalog {
            if case .downloading = rerankerOptionStates[option.id] { continue }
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
            if Self.verifyInstalled(descriptor: desc) {
                let bytes = Self.directorySize(at: desc.directoryURL)
                rerankerOptionStates[option.id] = .installed(bytes: bytes)
                if option.id == activeRerankerOption.id {
                    states[.reranker] = .installed(bytes: bytes)
                }
            } else {
                rerankerOptionStates[option.id] = .notInstalled
                if option.id == activeRerankerOption.id && states[.reranker]?.isDownloading != true {
                    states[.reranker] = .notInstalled
                }
            }
        }
    }

    public func downloadRerankerOption(_ option: LocalRerankerModelOption) {
        if case .downloading = rerankerOptionStates[option.id] { return }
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
        if Self.verifyInstalled(descriptor: desc) {
            let bytes = Self.directorySize(at: desc.directoryURL)
            rerankerOptionStates[option.id] = .installed(bytes: bytes)
            states[.reranker] = .installed(bytes: bytes)
            return
        }
        rerankerOptionStates[option.id] = .downloading(progress: 0.02)
        states[.reranker] = .downloading(progress: 0.02)
        optionDownloadTasks["rerank:\(option.id)"] = Task { [weak self] in
            guard let self else { return }
            do {
                try await Self.download(descriptor: desc) { fraction in
                    Task { @MainActor in
                        self.rerankerOptionStates[option.id] = .downloading(progress: fraction)
                        self.states[.reranker] = .downloading(progress: fraction)
                    }
                }
                let bytes = Self.directorySize(at: desc.directoryURL)
                self.rerankerOptionStates[option.id] = .installed(bytes: bytes)
                self.states[.reranker] = .installed(bytes: bytes)
                self.refreshStatus()
            } catch is CancellationError {
                self.rerankerOptionStates[option.id] = .notInstalled
                self.states[.reranker] = .notInstalled
            } catch {
                self.rerankerOptionStates[option.id] = .failed(error.localizedDescription)
                self.states[.reranker] = .failed(error.localizedDescription)
            }
            self.optionDownloadTasks["rerank:\(option.id)"] = nil
        }
    }

    public func cancelRerankerDownload(_ optionID: String) {
        optionDownloadTasks["rerank:\(optionID)"]?.cancel()
        optionDownloadTasks["rerank:\(optionID)"] = nil
        if states[.reranker]?.isDownloading == true {
            states[.reranker] = .notInstalled
        }
        refreshRerankerOptionStates()
    }

    public var activeEmbeddingOption: LocalEmbeddingModelOption {
        embeddingCatalog.first { $0.id == selectedEmbeddingModelID } ?? embeddingCatalog[0]
    }

    public func refreshEmbeddingOptionStates() {
        for option in embeddingCatalog {
            if case .downloading = embeddingOptionStates[option.id] { continue }
            let desc = LocalMLXModelDescriptor(
                kind: .embedding,
                id: option.id,
                displayName: option.displayName,
                folderName: option.folderName,
                repoID: option.repoID,
                requiredFiles: ["config.json", "vocab.txt", "model.safetensors"],
                estimatedSizeLabel: option.estimatedSizeLabel,
                purposeSummary: option.summary
            )
            if Self.verifyInstalled(descriptor: desc) {
                embeddingOptionStates[option.id] = .installed(bytes: Self.directorySize(at: desc.directoryURL))
            } else {
                embeddingOptionStates[option.id] = .notInstalled
            }
        }
    }

    public func downloadEmbeddingOption(_ option: LocalEmbeddingModelOption) {
        if case .downloading = embeddingOptionStates[option.id] { return }
        let desc = LocalMLXModelDescriptor(
            kind: .embedding,
            id: option.id,
            displayName: option.displayName,
            folderName: option.folderName,
            repoID: option.repoID,
            requiredFiles: ["config.json", "vocab.txt", "model.safetensors"],
            estimatedSizeLabel: option.estimatedSizeLabel,
            purposeSummary: option.summary
        )
        if Self.verifyInstalled(descriptor: desc) {
            embeddingOptionStates[option.id] = .installed(bytes: Self.directorySize(at: desc.directoryURL))
            return
        }
        embeddingOptionStates[option.id] = .downloading(progress: 0.02)
        optionDownloadTasks["embed:\(option.id)"] = Task { [weak self] in
            guard let self else { return }
            do {
                try await Self.download(descriptor: desc) { fraction in
                    Task { @MainActor in
                        self.embeddingOptionStates[option.id] = .downloading(progress: fraction)
                    }
                }
                let bytes = Self.directorySize(at: desc.directoryURL)
                self.embeddingOptionStates[option.id] = .installed(bytes: bytes)
                self.refreshStatus()
            } catch is CancellationError {
                self.embeddingOptionStates[option.id] = .notInstalled
            } catch {
                self.embeddingOptionStates[option.id] = .failed(error.localizedDescription)
            }
            self.optionDownloadTasks["embed:\(option.id)"] = nil
        }
    }

    public func cancelEmbeddingDownload(_ optionID: String) {
        optionDownloadTasks["embed:\(optionID)"]?.cancel()
        optionDownloadTasks["embed:\(optionID)"] = nil
        refreshEmbeddingOptionStates()
    }

    public func recommendedInferenceModel(for profile: AppleSiliconHardwareProfile = .current()) -> LocalInferenceModelOption {
        if !profile.isAppleSilicon {
            return inferenceCatalog.first { $0.id == "ollama:qwen2.5:1.5b" } ?? inferenceCatalog[0]
        }
        if profile.physicalMemoryGB <= 8 {
            return inferenceCatalog.first { $0.id == "mlx:qwen2.5-0.5b-4bit" } ?? inferenceCatalog[0]
        }
        if profile.physicalMemoryGB < 16 {
            return inferenceCatalog.first { $0.id == "mlx:qwen2.5-1.5b-4bit" } ?? inferenceCatalog[0]
        }
        return inferenceCatalog.first { $0.id == "mlx:qwen2.5-3b-4bit" } ?? inferenceCatalog[0]
    }

    public func inferenceOption(for id: String) -> LocalInferenceModelOption? {
        inferenceCatalog.first { $0.id == id }
    }

    public func refreshInferenceOptionStates() {
        for option in inferenceCatalog where option.backend == .mlx {
            if case .downloading = optionStates[option.id] { continue }
            let desc = LocalMLXModelDescriptor(
                kind: .generation,
                id: option.modelIdentifier,
                displayName: option.displayName,
                folderName: option.modelIdentifier,
                repoID: option.repoID ?? "",
                requiredFiles: ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors"],
                estimatedSizeLabel: option.estimatedSizeLabel,
                purposeSummary: option.summary
            )
            if Self.verifyInstalled(descriptor: desc) {
                optionStates[option.id] = .installed(bytes: Self.directorySize(at: desc.directoryURL))
            } else {
                optionStates[option.id] = .notInstalled
            }
        }
    }

    public func downloadAndActivateMLXOption(_ option: LocalInferenceModelOption) {
        guard option.backend == .mlx, let repoID = option.repoID else { return }
        if case .downloading = optionStates[option.id] { return }
        let desc = LocalMLXModelDescriptor(
            kind: .generation,
            id: option.modelIdentifier,
            displayName: option.displayName,
            folderName: option.modelIdentifier,
            repoID: repoID,
            requiredFiles: ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors"],
            estimatedSizeLabel: option.estimatedSizeLabel,
            purposeSummary: option.summary
        )
        if Self.verifyInstalled(descriptor: desc) {
            optionStates[option.id] = .installed(bytes: Self.directorySize(at: desc.directoryURL))
            IntelligenceBackendRouter.shared.selectInferenceModel(option)
            return
        }
        optionStates[option.id] = .downloading(progress: 0.02)
        optionDownloadTasks[option.id] = Task { [weak self] in
            guard let self else { return }
            do {
                try await Self.download(descriptor: desc) { fraction in
                    Task { @MainActor in
                        self.optionStates[option.id] = .downloading(progress: fraction)
                    }
                }
                let bytes = Self.directorySize(at: desc.directoryURL)
                self.optionStates[option.id] = .installed(bytes: bytes)
                IntelligenceBackendRouter.shared.selectInferenceModel(option)
                self.refreshStatus()
            } catch is CancellationError {
                self.optionStates[option.id] = .notInstalled
            } catch {
                self.optionStates[option.id] = .failed(error.localizedDescription)
            }
            self.optionDownloadTasks[option.id] = nil
        }
    }

    public func cancelOptionDownload(_ optionID: String) {
        optionDownloadTasks[optionID]?.cancel()
        optionDownloadTasks[optionID] = nil
        refreshInferenceOptionStates()
    }

    /// 用户明确确认体积与用途后，后台下载缺失的本地 MLX 模型（已完整存在的模型自动复用跳过）。
    public func startBackgroundDownloadMissingModels() {
        markDownloadPromptHandled()
        guard downloadTask == nil else { return }
        refreshStatus()

        let embedOption = activeEmbeddingOption
        let embedDesc = LocalMLXModelDescriptor(
            kind: .embedding,
            id: embedOption.id,
            displayName: embedOption.displayName,
            folderName: embedOption.folderName,
            repoID: embedOption.repoID,
            requiredFiles: ["config.json", "vocab.txt", "model.safetensors"],
            estimatedSizeLabel: embedOption.estimatedSizeLabel,
            purposeSummary: embedOption.summary
        )

        let selectedInfID = UserDefaults.standard.string(forKey: "intelligence.selectedInferenceModelID")
            ?? recommendedInferenceModel().id
        let selectedInfOption = inferenceOption(for: selectedInfID)
        let genOptionID: String? = (selectedInfOption?.backend == .mlx) ? selectedInfOption?.id : nil
        let genDesc: LocalMLXModelDescriptor? = {
            if let opt = selectedInfOption, opt.backend == .mlx {
                return LocalMLXModelDescriptor(
                    kind: .generation,
                    id: opt.modelIdentifier,
                    displayName: opt.displayName,
                    folderName: opt.modelIdentifier,
                    repoID: opt.repoID ?? "",
                    requiredFiles: ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors"],
                    estimatedSizeLabel: opt.estimatedSizeLabel,
                    purposeSummary: opt.summary
                )
            }
            return descriptors.first { $0.kind == .generation }
        }()

        var missing: [(descriptor: LocalMLXModelDescriptor, optionID: String?)] = []
        if embeddingOptionStates[embedOption.id]?.isInstalled != true {
            missing.append((embedDesc, embedOption.id))
        }
        if let genDesc {
            let alreadyInstalled = genOptionID.flatMap { optionStates[$0]?.isInstalled } ?? (states[.generation]?.isInstalled == true)
            if !alreadyInstalled {
                missing.append((genDesc, genOptionID))
            }
        }
        guard !missing.isEmpty else { return }

        for item in missing {
            states[item.descriptor.kind] = .downloading(progress: 0.02)
            if item.descriptor.kind == .embedding, let optionID = item.optionID {
                embeddingOptionStates[optionID] = .downloading(progress: 0.02)
            } else if item.descriptor.kind == .generation, let optionID = item.optionID {
                optionStates[optionID] = .downloading(progress: 0.02)
            }
        }

        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor in
                    self.downloadTask = nil
                    self.refreshStatus()
                }
            }
            for item in missing {
                let desc = item.descriptor
                let optionID = item.optionID
                if Task.isCancelled { break }
                do {
                    try await Self.download(descriptor: desc) { fraction in
                        Task { @MainActor in
                            self.states[desc.kind] = .downloading(progress: fraction)
                            if desc.kind == .embedding, let optionID {
                                self.embeddingOptionStates[optionID] = .downloading(progress: fraction)
                            } else if desc.kind == .generation, let optionID {
                                self.optionStates[optionID] = .downloading(progress: fraction)
                            }
                        }
                    }
                    let bytes = Self.directorySize(at: desc.directoryURL)
                    await MainActor.run {
                        self.states[desc.kind] = .installed(bytes: bytes)
                        if desc.kind == .embedding, let optionID {
                            self.embeddingOptionStates[optionID] = .installed(bytes: bytes)
                        } else if desc.kind == .generation, let optionID {
                            self.optionStates[optionID] = .installed(bytes: bytes)
                        }
                    }
                    AppLogger.shared.info("[LocalModelManager] 模型 \(desc.displayName) 下载并校验完成，已存至 Models 目录")
                } catch is CancellationError {
                    await MainActor.run {
                        self.states[desc.kind] = .notInstalled
                        if desc.kind == .embedding, let optionID {
                            self.embeddingOptionStates[optionID] = .notInstalled
                        } else if desc.kind == .generation, let optionID {
                            self.optionStates[optionID] = .notInstalled
                        }
                    }
                } catch {
                    await MainActor.run {
                        self.states[desc.kind] = .failed(error.localizedDescription)
                        if desc.kind == .embedding, let optionID {
                            self.embeddingOptionStates[optionID] = .failed(error.localizedDescription)
                        } else if desc.kind == .generation, let optionID {
                            self.optionStates[optionID] = .failed(error.localizedDescription)
                        }
                    }
                    AppLogger.shared.warning("[LocalModelManager] 模型 \(desc.displayName) 下载失败: \(error.localizedDescription)")
                }
            }
        }
    }

    public func cancelDownloads() {
        downloadTask?.cancel()
        downloadTask = nil
        for (_, task) in optionDownloadTasks {
            task.cancel()
        }
        optionDownloadTasks.removeAll()
        for kind in states.keys where states[kind]?.isDownloading == true {
            states[kind] = .notInstalled
        }
        for key in embeddingOptionStates.keys where embeddingOptionStates[key]?.isDownloading == true {
            embeddingOptionStates[key] = .notInstalled
        }
        for key in rerankerOptionStates.keys where rerankerOptionStates[key]?.isDownloading == true {
            rerankerOptionStates[key] = .notInstalled
        }
        for key in optionStates.keys where optionStates[key]?.isDownloading == true {
            optionStates[key] = .notInstalled
        }
        refreshStatus()
    }

    nonisolated static public func verifyInstalled(descriptor: LocalMLXModelDescriptor) -> Bool {
        let fm = FileManager.default
        let dir = descriptor.directoryURL
        func nonEmpty(_ file: String) -> Bool {
            let url = dir.appendingPathComponent(file)
            guard fm.fileExists(atPath: url.path),
                  let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber,
                  size.int64Value > 0 else { return false }
            return true
        }

        for file in descriptor.requiredFiles {
            if file == "model.safetensors" {
                if nonEmpty("model.safetensors") { continue }
                let indexURL = dir.appendingPathComponent("model.safetensors.index.json")
                guard nonEmpty("model.safetensors.index.json"),
                      let data = try? Data(contentsOf: indexURL),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let weightMap = json["weight_map"] as? [String: String] else {
                    return false
                }
                let shards = Set(weightMap.values)
                guard !shards.isEmpty, shards.allSatisfy(nonEmpty) else { return false }
            } else if !nonEmpty(file) {
                return false
            }
        }
        return true
    }

    nonisolated private static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let enumerator = fm.enumerator(
                  at: url,
                  includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }

    nonisolated private static func download(
        descriptor: LocalMLXModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let fm = FileManager.default
        let dir = descriptor.directoryURL
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let endpoints = ["https://huggingface.co", "https://hf-mirror.com"]

        func downloadSingleFile(_ file: String) async throws {
            let destination = dir.appendingPathComponent(file)
            if fm.fileExists(atPath: destination.path),
               let attrs = try? fm.attributesOfItem(atPath: destination.path),
               let size = attrs[.size] as? NSNumber,
               size.int64Value > 0 {
                return
            }
            var lastError: Error?
            for base in endpoints {
                guard let url = URL(string: "\(base)/\(descriptor.repoID)/resolve/main/\(file)") else { continue }
                do {
                    let (tempURL, response) = try await URLSession.shared.download(from: url)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw NSError(
                            domain: "LocalModelManager",
                            code: -2,
                            userInfo: [NSLocalizedDescriptionKey: "下载 \(file) 失败"]
                        )
                    }
                    if fm.fileExists(atPath: destination.path) {
                        try? fm.removeItem(at: destination)
                    }
                    try fm.moveItem(at: tempURL, to: destination)
                    return
                } catch {
                    lastError = error
                }
            }
            throw lastError ?? NSError(domain: "LocalModelManager", code: -1)
        }

        var filesToFetch: [String] = []
        for file in descriptor.requiredFiles {
            if file == "model.safetensors" {
                do {
                    try await downloadSingleFile("model.safetensors")
                } catch {
                    try await downloadSingleFile("model.safetensors.index.json")
                    let indexData = try Data(contentsOf: dir.appendingPathComponent("model.safetensors.index.json"))
                    if let json = try JSONSerialization.jsonObject(with: indexData) as? [String: Any],
                       let weightMap = json["weight_map"] as? [String: String] {
                        filesToFetch.append(contentsOf: Set(weightMap.values).sorted())
                    } else {
                        throw error
                    }
                }
            } else {
                filesToFetch.append(file)
            }
        }

        let totalCount = Double(max(1, filesToFetch.count))
        for (index, file) in filesToFetch.enumerated() {
            try Task.checkCancellation()
            try await downloadSingleFile(file)
            onProgress(Double(index + 1) / totalCount)
        }
    }
}
