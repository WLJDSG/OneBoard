import Foundation

/// 本地 MLX 模型标识：统一存放在 ~/Library/Application Support/OneBoard/Models（独立于 .app 包）。
enum LocalMLXModelKind: String, CaseIterable, Identifiable, Sendable {
    case embedding
    case generation

    var id: String { rawValue }
}

/// 单个本地模型的安装与下载状态。
enum LocalMLXModelState: Equatable, Sendable {
    case notInstalled
    case downloading(progress: Double)
    case installed(bytes: Int64)
    case failed(String)

    var isInstalled: Bool {
        if case .installed = self { return true }
        return false
    }

    var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }
}

struct LocalMLXModelDescriptor: Identifiable, Sendable {
    let kind: LocalMLXModelKind
    let id: String
    let displayName: String
    let folderName: String
    let repoID: String
    let requiredFiles: [String]
    let estimatedSizeLabel: String
    let purposeSummary: String

    var directoryURL: URL {
        AppStoragePaths.localModelsDir.appendingPathComponent(folderName, isDirectory: true)
    }
}

/// 统一管理两个本地 MLX 模型（生成模型 + bge-small-zh-v1.5）的存放、重装自动校验复用与显式确认后台下载。
/// 原则：
/// 1. 模型文件统一存放于 `~/Library/Application Support/OneBoard/Models`，绝不打进 `.app` 包；
/// 2. 重装或覆盖安装后启动校验文件完整性并自动复用，不重复下载；
/// 3. 首次安装不静默下载；仅在用户确认体积与用途后才开始后台下载，未下载完成前自动降级为 FTS5 + 实体规则直答。
@MainActor
final class LocalModelManager: ObservableObject {
    static let shared = LocalModelManager()

    nonisolated static let downloadPromptShownKey = "localModels.downloadPromptShown"

    @Published private(set) var states: [LocalMLXModelKind: LocalMLXModelState] = [
        .embedding: .notInstalled,
        .generation: .notInstalled,
    ]
    @Published private(set) var totalInstalledBytes: Int64 = 0

    let descriptors: [LocalMLXModelDescriptor]
    private var downloadTask: Task<Void, Never>?

    private init() {
        let profile = AppleSiliconHardwareProfile.current()
        let isLightweight = profile.physicalMemoryGB <= 8
        let genDescriptor = LocalMLXModelDescriptor(
            kind: .generation,
            id: isLightweight ? "qwen2.5-0.5b-4bit" : "qwen2.5-1.5b-4bit",
            displayName: isLightweight ? "Qwen2.5-0.5B-4bit" : "Qwen2.5-1.5B-4bit",
            folderName: isLightweight ? "qwen2.5-0.5b-4bit" : "qwen2.5-1.5b-4bit",
            repoID: isLightweight ? "mlx-community/Qwen2.5-0.5B-Instruct-4bit" : "mlx-community/Qwen2.5-1.5B-Instruct-4bit",
            requiredFiles: ["config.json", "tokenizer.json", "tokenizer_config.json", "model.safetensors"],
            estimatedSizeLabel: isLightweight ? "约 320 MB" : "约 950 MB",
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

    var allModelsInstalled: Bool {
        descriptors.allSatisfy { states[$0.kind]?.isInstalled == true }
    }

    var isDownloadingAny: Bool {
        states.values.contains { $0.isDownloading }
    }

    var shouldPromptDownloadOnEnable: Bool {
        !allModelsInstalled && !isDownloadingAny && !UserDefaults.standard.bool(forKey: Self.downloadPromptShownKey)
    }

    func markDownloadPromptHandled() {
        UserDefaults.standard.set(true, forKey: Self.downloadPromptShownKey)
    }

    /// 校验 ~/Library/Application Support/OneBoard/Models 下的模型完整性，重装或覆盖安装后自动复用。
    func refreshStatus() {
        ScreenMemorySemanticEmbedder.migrateLegacyModelIfNeeded()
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
    }

    /// 用户明确确认体积与用途后，后台下载缺失的本地 MLX 模型（已完整存在的模型自动复用跳过）。
    func startBackgroundDownloadMissingModels() {
        markDownloadPromptHandled()
        guard downloadTask == nil else { return }
        refreshStatus()
        let missing = descriptors.filter { states[$0.kind]?.isInstalled != true }
        guard !missing.isEmpty else { return }

        for desc in missing {
            states[desc.kind] = .downloading(progress: 0)
        }

        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor in
                    self.downloadTask = nil
                    self.refreshStatus()
                }
            }
            for desc in missing {
                if Task.isCancelled { break }
                do {
                    try await Self.download(descriptor: desc) { fraction in
                        Task { @MainActor in
                            self.states[desc.kind] = .downloading(progress: fraction)
                        }
                    }
                    let bytes = Self.directorySize(at: desc.directoryURL)
                    await MainActor.run {
                        self.states[desc.kind] = .installed(bytes: bytes)
                    }
                    AppLogger.shared.info("[LocalModelManager] 模型 \(desc.displayName) 下载并校验完成，已存至 Models 目录")
                } catch {
                    await MainActor.run {
                        self.states[desc.kind] = .failed(error.localizedDescription)
                    }
                    AppLogger.shared.warning("[LocalModelManager] 模型 \(desc.displayName) 下载失败: \(error.localizedDescription)")
                }
            }
        }
    }

    func cancelDownloads() {
        downloadTask?.cancel()
        downloadTask = nil
        refreshStatus()
    }

    nonisolated static func verifyInstalled(descriptor: LocalMLXModelDescriptor) -> Bool {
        let fm = FileManager.default
        let dir = descriptor.directoryURL
        for file in descriptor.requiredFiles {
            let url = dir.appendingPathComponent(file)
            guard fm.fileExists(atPath: url.path),
                  let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber,
                  size.int64Value > 0 else {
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
        let totalCount = Double(max(1, descriptor.requiredFiles.count))

        for (index, file) in descriptor.requiredFiles.enumerated() {
            try Task.checkCancellation()
            let destination = dir.appendingPathComponent(file)
            if fm.fileExists(atPath: destination.path),
               let attrs = try? fm.attributesOfItem(atPath: destination.path),
               let size = attrs[.size] as? NSNumber,
               size.int64Value > 0 {
                onProgress(Double(index + 1) / totalCount)
                continue
            }

            var lastError: Error?
            var succeeded = false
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
                    succeeded = true
                    break
                } catch {
                    lastError = error
                }
            }
            guard succeeded else {
                throw lastError ?? NSError(domain: "LocalModelManager", code: -1)
            }
            onProgress(Double(index + 1) / totalCount)
        }
    }
}
