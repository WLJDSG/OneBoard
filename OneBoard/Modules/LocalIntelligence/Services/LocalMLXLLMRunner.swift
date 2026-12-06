import Foundation
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

/// 本地 MLX 文本生成推理器：直接从 `~/Library/Application Support/OneBoard/Models/<folderName>`
/// 加载已下载的 4-bit MLX 模型并执行进程内生成，空闲 5 分钟后自动释放统一内存。
actor LocalMLXLLMRunner {
    static let shared = LocalMLXLLMRunner()

    private var loadedFolderName: String?
    private var container: ModelContainer?
    private var lastUsedAt: Date = .distantPast
    private var idleUnloadTask: Task<Void, Never>?
    private let idleTimeout: TimeInterval = 300

    enum RunnerError: LocalizedError {
        case modelNotInstalled(String)

        var errorDescription: String? {
            switch self {
            case .modelNotInstalled(let name):
                return L10n.format("本地模型 %@ 尚未下载完成", name)
            }
        }
    }

    func generate(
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

        let activeContainer: ModelContainer
        if let existing = container, loadedFolderName == folderName {
            activeContainer = existing
        } else {
            container = nil
            loadedFolderName = nil
            let loaded = try await loadModelContainer(
                from: modelDirectory,
                using: #huggingFaceTokenizerLoader()
            )
            container = loaded
            loadedFolderName = folderName
            activeContainer = loaded
        }

        lastUsedAt = Date()
        scheduleIdleUnload()

        let params = GenerateParameters(
            maxTokens: maxTokens,
            temperature: temperature,
            topP: 0.9,
            repetitionPenalty: 1.1
        )
        let session = ChatSession(activeContainer, instructions: instructions, generateParameters: params)
        let output = try await session.respond(to: String(prompt.prefix(10000)))
        lastUsedAt = Date()
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func unload() {
        container = nil
        loadedFolderName = nil
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
    }

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        if Date().timeIntervalSince(lastUsedAt) >= idleTimeout {
            container = nil
            loadedFolderName = nil
        }
    }
}
