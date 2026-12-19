import Foundation
import MLX
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

/// 本地 MLX 文本生成推理器：直接从 `~/Library/Application Support/OneBoard/Models/<folderName>`
/// 加载已下载的 4-bit MLX 模型并执行进程内生成，限制 Metal 缓冲池上限并在卸载时主动回收统一内存。
public actor LocalMLXLLMRunner {
    public static let shared = LocalMLXLLMRunner()

    /// 限制 MLX Metal 缓存池上限（64 MB），既保留推理热路径复用，又避免释放后囤积数 GB 统一内存。
    private static let mlxCacheLimitBytes = 64 * 1024 * 1024

    private var loadedFolderName: String?
    private var container: ModelContainer?
    private var lastUsedAt: Date = .distantPast
    private var idleUnloadTask: Task<Void, Never>?
    private let idleTimeout: TimeInterval = 180

    enum RunnerError: LocalizedError {
        case modelNotInstalled(String)

        public var errorDescription: String? {
            switch self {
            case .modelNotInstalled(let name):
                return L10n.format("本地模型 %@ 尚未下载完成", name)
            }
        }
    }

    public func generate(
        prompt: String,
        instructions: String? = nil,
        modelDirectory: URL,
        folderName: String,
        maxTokens: Int = 512,
        temperature: Float = 0.15
    ) async throws -> String {
        let configURL = modelDirectory.appendingPathComponent("config.json")
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            throw RunnerError.modelNotInstalled(folderName)
        }

        Memory.cacheLimit = Self.mlxCacheLimitBytes

        let activeContainer: ModelContainer
        if let existing = container, loadedFolderName == folderName {
            activeContainer = existing
        } else {
            if container != nil {
                container = nil
                loadedFolderName = nil
                Memory.clearCache()
            }
            let loaded: ModelContainer
            do {
                loaded = try await loadModelContainer(
                    from: modelDirectory,
                    using: #huggingFaceTokenizerLoader()
                )
            } catch {
                Memory.clearCache()
                throw error
            }
            container = loaded
            loadedFolderName = folderName
            activeContainer = loaded
        }

        lastUsedAt = Date()
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        defer {
            lastUsedAt = Date()
            scheduleIdleUnload()
        }

        let params = GenerateParameters(
            maxTokens: maxTokens,
            temperature: temperature,
            topP: 0.9,
            repetitionPenalty: 1.1
        )
        let session = ChatSession(activeContainer, instructions: instructions, generateParameters: params)
        let output = try await session.respond(to: String(prompt.prefix(10000)))
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func unload() {
        guard container != nil else { return }
        container = nil
        loadedFolderName = nil
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        Memory.clearCache()
    }

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        let timeoutNanos = UInt64(idleTimeout * 1_000_000_000)
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanos)
            guard !Task.isCancelled, let self else { return }
            await self.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        if Date().timeIntervalSince(lastUsedAt) >= idleTimeout {
            unload()
        }
    }
}
