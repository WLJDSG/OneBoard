import OneBoardCore
import OneBoardTextTools
import Foundation

/// 智能分析引擎模式：支持纯本地小模型、用户已配置的云端 AI 模型，或两者混合调度。
public enum IntelligenceEngineMode: String, CaseIterable, Identifiable, Sendable {
    case localOnly = "localOnly"
    case cloudAI = "cloudAI"
    case hybrid = "hybrid"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .localOnly: return "纯本地小模型"
        case .cloudAI: return "已配置云端 AI"
        case .hybrid: return "混合模式"
        }
    }
}

/// 全系 M 芯片硬件探测与内存分层配置，避免 8GB 机型加载过大模型触发 Swap 卡顿。
public struct AppleSiliconHardwareProfile: Equatable, Sendable {
    public let isAppleSilicon: Bool
    public let physicalMemoryGB: Int
    public let recommendedModelID: String
    public let maxAllowedParametersB: Double

    static public func current() -> AppleSiliconHardwareProfile {
        var arm64: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let isARM = (sysctlbyname("hw.optional.arm64", &arm64, &size, nil, 0) == 0 && arm64 == 1)
        let bytes = ProcessInfo.processInfo.physicalMemory
        let gb = max(1, Int((Double(bytes) / 1_073_741_824.0).rounded()))
        return evaluate(isAppleSilicon: isARM, physicalMemoryGB: gb)
    }

    static public func evaluate(isAppleSilicon: Bool, physicalMemoryGB: Int) -> AppleSiliconHardwareProfile {
        guard isAppleSilicon else {
            return AppleSiliconHardwareProfile(
                isAppleSilicon: false,
                physicalMemoryGB: physicalMemoryGB,
                recommendedModelID: "l1-rules-only",
                maxAllowedParametersB: 0
            )
        }
        if physicalMemoryGB <= 8 {
            return AppleSiliconHardwareProfile(
                isAppleSilicon: true,
                physicalMemoryGB: physicalMemoryGB,
                recommendedModelID: "qwen2.5:0.5b",
                maxAllowedParametersB: 0.8
            )
        }
        return AppleSiliconHardwareProfile(
            isAppleSilicon: true,
            physicalMemoryGB: physicalMemoryGB,
                recommendedModelID: "qwen2.5:1.5b",
                maxAllowedParametersB: 3.0
        )
    }
}

/// 本地推理服务（Ollama）运行状态，用于设置页与调用前自动拉起。
public enum LocalServiceStatus: Equatable {
    case unknown
    case checking
    case running
    case starting
    case unavailable
}

/// 自有目录本地推理引擎安装状态（存放在 `~/Library/Application Support/OneBoard/LocalIntelligence`）。
public enum LocalRuntimeInstallState: Equatable {
    case notInstalled
    case downloading(progress: Double)
    case installed
    case failed(String)
}

public enum IntelligenceRouterError: LocalizedError {
    case dailyCloudLimitReached(Int)
    case localSidecarUnavailable
    case memoryPressureAbort

    public var errorDescription: String? {
        switch self {
        case .dailyCloudLimitReached(let cap):
            return L10n.format("已达到今日云端后台分析上限（%@ 次）", String(cap))
        case .localSidecarUnavailable:
            return L10n.tr("本机离线推理模型尚未就绪，请在「设置 → 本地知识库」确认本地推理引擎与模型已就绪")
        case .memoryPressureAbort:
            return L10n.tr("系统内存紧张，已自动暂停本次本地推理以保证流畅")
        }
    }
}

/// 统一智能分析路由：上层（屏幕时光机、剪贴板语义打标、步骤润色）只调用此路由，
/// 底层按用户设置自动在本地 MLX Sidecar 与已配置云端 AI 间切换，并执行强制脱敏与日限流保护。
@MainActor
public final class IntelligenceBackendRouter: ObservableObject {
    static public let shared = IntelligenceBackendRouter()

    static public let modeKey = "intelligence.engineMode"
    static public let localModelKey = "intelligence.localModelID"
    static public let selectedInferenceModelKey = "intelligence.selectedInferenceModelID"
    static public let localPortKey = "intelligence.localPort"
    static public let cloudSelectionKey = "intelligence.cloudModelSelection"
    static public let cloudPreMaskKey = "intelligence.cloudPreMaskEnabled"
    static public let cloudDailyCapKey = "intelligence.cloudDailyCap"
    static public let cloudDailyCountKey = "intelligence.cloudDailyCount"
    static public let cloudDailyDateKey = "intelligence.cloudDailyDate"

    @Published public var mode: IntelligenceEngineMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) }
    }
    @Published public var localModelID: String {
        didSet { UserDefaults.standard.set(localModelID, forKey: Self.localModelKey) }
    }
    @Published public var selectedInferenceModelID: String {
        didSet { UserDefaults.standard.set(selectedInferenceModelID, forKey: Self.selectedInferenceModelKey) }
    }
    @Published public var localPort: Int {
        didSet { UserDefaults.standard.set(localPort, forKey: Self.localPortKey) }
    }
    @Published public var cloudModelSelection: String {
        didSet { UserDefaults.standard.set(cloudModelSelection, forKey: Self.cloudSelectionKey) }
    }
    @Published public var cloudPreMaskEnabled: Bool {
        didSet { UserDefaults.standard.set(cloudPreMaskEnabled, forKey: Self.cloudPreMaskKey) }
    }
    @Published public var cloudDailyCap: Int {
        didSet { UserDefaults.standard.set(cloudDailyCap, forKey: Self.cloudDailyCapKey) }
    }

    /// 本地推理服务状态；由探测与自动拉起流程更新，不需要用户手动启动。
    @Published public private(set) var localServiceStatus: LocalServiceStatus = .unknown
    @Published public private(set) var localServiceLastCheckedAt: Date?
    @Published public private(set) var runtimeInstallState: LocalRuntimeInstallState = .notInstalled
    @Published public private(set) var isLocalModelReady: Bool = false
    @Published public private(set) var modelPullState: LocalRuntimeInstallState = .notInstalled
    @Published public private(set) var pulledOllamaModels: Set<String> = []
    private var localServiceProcess: Process?
    private var runtimeInstallTask: Task<Void, Never>?
    private var modelPullTask: Task<Void, Never>?

    /// OneBoard 自有目录中的推理引擎路径（不依赖 `/Applications` 中的外部 App）。
    static public var ownedOllamaBinaryURL: URL {
        AppStoragePaths.localIntelligenceRuntimeDir
            .appendingPathComponent("ollama", isDirectory: true)
            .appendingPathComponent("ollama", isDirectory: false)
    }

    static public var ownedOllamaModelsDir: URL {
        AppStoragePaths.localIntelligenceRuntimeDir.appendingPathComponent("models", isDirectory: true)
    }

    /// 优先使用 OneBoard 自有目录的引擎，其次兼容用户本机已有的命令行/App 路径。
    private static func resolvedOllamaBinaryPath() -> String? {
        let candidates = [
            ownedOllamaBinaryURL.path,
            "/opt/homebrew/bin/ollama",
            "/usr/local/bin/ollama",
            "/Applications/Ollama.app/Contents/Resources/ollama"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public var isLocalRuntimeInstalled: Bool {
        Self.resolvedOllamaBinaryPath() != nil
    }

    public let hardwareProfile: AppleSiliconHardwareProfile

    private init() {
        let profile = AppleSiliconHardwareProfile.current()
        self.hardwareProfile = profile
        let defaults = UserDefaults.standard
        self.mode = IntelligenceEngineMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "")
            ?? .localOnly
        self.localModelID = defaults.string(forKey: Self.localModelKey) ?? profile.recommendedModelID
        let defaultOptionID = LocalModelManager.shared.recommendedInferenceModel(for: profile).id
        self.selectedInferenceModelID = defaults.string(forKey: Self.selectedInferenceModelKey) ?? defaultOptionID
        let savedPort = defaults.integer(forKey: Self.localPortKey)
        self.localPort = (1024...65535).contains(savedPort) ? savedPort : 11434
        self.cloudModelSelection = defaults.string(forKey: Self.cloudSelectionKey)
            ?? defaults.string(forKey: "textTools.aiProviderID")
            ?? ""
        self.cloudPreMaskEnabled = defaults.object(forKey: Self.cloudPreMaskKey) as? Bool ?? true
        let savedCap = defaults.integer(forKey: Self.cloudDailyCapKey)
        self.cloudDailyCap = savedCap > 0 ? savedCap : 50
        self.runtimeInstallState = Self.resolvedOllamaBinaryPath() != nil ? .installed : .notInstalled
    }

    public var todayCloudCallCount: Int {
        let today = Self.todayStamp()
        let savedDate = UserDefaults.standard.string(forKey: Self.cloudDailyDateKey)
        guard savedDate == today else { return 0 }
        return UserDefaults.standard.integer(forKey: Self.cloudDailyCountKey)
    }

    // MARK: - 本地推理服务生命周期

    /// 主动刷新本地服务与推理模型状态（快速探测，不拉起）。
    public func refreshLocalServiceStatus() async {
        let port = localPort
        let modelID = localModelID
        let (reachable, hasModel) = await Task.detached(priority: .utility) {
            await Self.probeLocalServiceAndModel(port: port, modelID: modelID)
        }.value
        localServiceStatus = reachable ? .running : .unavailable
        isLocalModelReady = hasModel
        if hasModel {
            modelPullState = .installed
        } else if case .installed = modelPullState {
            modelPullState = .notInstalled
        }
        localServiceLastCheckedAt = Date()
    }

    /// 需要本地推理时调用：探测不到就尝试自动拉起，避免用户手动敲命令。
    public func ensureLocalServiceReady() async {
        let port = localPort
        let modelID = localModelID
        let (reachable, hasModel) = await Task.detached(priority: .utility) {
            await Self.probeLocalServiceAndModel(port: port, modelID: modelID)
        }.value
        if reachable {
            localServiceStatus = .running
            isLocalModelReady = hasModel
            if hasModel { modelPullState = .installed }
            localServiceLastCheckedAt = Date()
            return
        }
        guard let binaryPath = Self.resolvedOllamaBinaryPath() else {
            localServiceStatus = .unavailable
            localServiceLastCheckedAt = Date()
            return
        }
        localServiceStatus = .starting
        localServiceLastCheckedAt = Date()
        if localServiceProcess == nil || !(localServiceProcess?.isRunning ?? false) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binaryPath)
            process.arguments = ["serve"]
            var env = ProcessInfo.processInfo.environment
            env["OLLAMA_HOST"] = "127.0.0.1:\(port)"
            let legacyModelsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ollama/models").path
            if !FileManager.default.fileExists(atPath: legacyModelsDir) {
                try? FileManager.default.createDirectory(at: Self.ownedOllamaModelsDir, withIntermediateDirectories: true)
                env["OLLAMA_MODELS"] = Self.ownedOllamaModelsDir.path
            }
            process.environment = env
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                localServiceProcess = process
            } catch {
                localServiceStatus = .unavailable
                return
            }
        }
        // 最多等 4 秒，期间每 200ms 探一次；模型首次加载慢不影响调用方继续等待。
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if await Task.detached(priority: .utility) { await Self.probeLocalService(port: port) }.value {
                localServiceStatus = .running
                localServiceLastCheckedAt = Date()
                return
            }
        }
        localServiceStatus = .unavailable
        localServiceLastCheckedAt = Date()
    }

    /// 将 Ollama 命令行推理引擎下载并解压到 OneBoard 自有目录（`~/Library/Application Support/OneBoard/LocalIntelligence/ollama`），
    /// 不在 `/Applications` 安装额外 App。
    public func installLocalRuntime() {
        if case .downloading = runtimeInstallState { return }
        if Self.resolvedOllamaBinaryPath() != nil {
            runtimeInstallState = .installed
            return
        }
        runtimeInstallState = .downloading(progress: 0.05)
        let targetDir = Self.ownedOllamaBinaryURL.deletingLastPathComponent()
        let binaryURL = Self.ownedOllamaBinaryURL
        runtimeInstallTask = Task {
            do {
                let archiveURL = URL(string: "https://github.com/ollama/ollama/releases/latest/download/ollama-darwin.tgz")!
                let (downloadedURL, response) = try await URLSession.shared.download(from: archiveURL)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw NSError(domain: "OneBoard.LocalRuntime", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("下载推理引擎失败，请检查网络连接")])
                }
                await MainActor.run {
                    self.runtimeInstallState = .downloading(progress: 0.75)
                }
                try await Task.detached(priority: .utility) {
                    let fm = FileManager.default
                    try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
                    let result = ProcessRunner.run(
                        executablePath: "/usr/bin/tar",
                        arguments: ["-xzf", downloadedURL.path, "-C", targetDir.path],
                        timeout: 60
                    )
                    try? fm.removeItem(at: downloadedURL)
                    guard !result.timedOut, result.exitCode == 0, fm.fileExists(atPath: binaryURL.path) else {
                        throw NSError(domain: "OneBoard.LocalRuntime", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.tr("解压推理引擎失败")])
                    }
                    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryURL.path)
                }.value
                self.runtimeInstallState = .installed
                await self.ensureLocalServiceReady()
            } catch is CancellationError {
                self.runtimeInstallState = .notInstalled
            } catch {
                self.runtimeInstallState = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelRuntimeInstall() {
        runtimeInstallTask?.cancel()
        runtimeInstallTask = nil
        runtimeInstallState = Self.resolvedOllamaBinaryPath() != nil ? .installed : .notInstalled
    }

    /// 通过本地引擎拉取默认推理模型（存放在 OneBoard 自有目录或本地模型库）。
    public func pullLocalModel() {
        if case .downloading = modelPullState { return }
        modelPullState = .downloading(progress: 0.1)
        let targetModel = localModelID
        let port = localPort
        modelPullTask = Task {
            await self.ensureLocalServiceReady()
            guard self.localServiceStatus == .running else {
                self.modelPullState = .failed(L10n.tr("本地推理服务未能启动"))
                return
            }
            var components = URLComponents()
            components.scheme = "http"
            components.host = "127.0.0.1"
            components.port = port
            components.path = "/api/pull"
            guard let url = components.url else {
                self.modelPullState = .failed(L10n.tr("无效的服务地址"))
                return
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 600
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: [
                "name": targetModel,
                "stream": false
            ])
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    self.modelPullState = .failed(L10n.tr("拉取推理模型失败，请检查网络"))
                    return
                }
                self.isLocalModelReady = true
                self.modelPullState = .installed
            } catch is CancellationError {
                self.modelPullState = .notInstalled
            } catch {
                self.modelPullState = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelModelPull() {
        modelPullTask?.cancel()
        modelPullTask = nil
        modelPullState = isLocalModelReady ? .installed : .notInstalled
    }

    public func selectInferenceModel(_ option: LocalInferenceModelOption) {
        selectedInferenceModelID = option.id
        if option.backend == .ollama {
            localModelID = option.modelIdentifier
            Task { await self.refreshLocalServiceStatus() }
        }
    }

    public var activeInferenceOption: LocalInferenceModelOption {
        LocalModelManager.shared.inferenceOption(for: selectedInferenceModelID)
            ?? LocalModelManager.shared.recommendedInferenceModel(for: hardwareProfile)
    }

    public func pullOllamaModel(_ modelIdentifier: String) {
        localModelID = modelIdentifier
        pullLocalModel()
    }

    nonisolated private static func probeLocalService(port: Int) async -> Bool {
        await probeLocalServiceAndModel(port: port, modelID: "").reachable
    }

    nonisolated private static func probeLocalServiceAndModel(port: Int, modelID: String) async -> (reachable: Bool, hasModel: Bool) {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/api/tags"
        guard let url = components.url else { return (false, false) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.0
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return (false, false) }
            guard !modelID.isEmpty,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = json["models"] as? [[String: Any]] else {
                return (true, false)
            }
            let target = modelID.lowercased()
            let hasModel = models.contains { item in
                let name = ((item["name"] as? String) ?? (item["model"] as? String) ?? "").lowercased()
                return name == target || name.hasPrefix(target)
            }
            return (true, hasModel)
        } catch {
            return (false, false)
        }
    }

    public func complete(
        prompt: String,
        systemInstructions: String? = nil,
        preferCloudInHybrid: Bool = false,
        isBackgroundIdle: Bool = false
    ) async throws -> String {
        let useCloud: Bool
        switch mode {
        case .localOnly:
            useCloud = false
        case .cloudAI:
            useCloud = true
        case .hybrid:
            useCloud = preferCloudInHybrid && !isBackgroundIdle
        }

        if useCloud {
            return try await runCloudCompletion(prompt: prompt, isBackgroundIdle: isBackgroundIdle)
        } else {
            return try await runLocalSidecarCompletion(prompt: prompt, systemInstructions: systemInstructions)
        }
    }

    private func runCloudCompletion(prompt: String, isBackgroundIdle: Bool) async throws -> String {
        if isBackgroundIdle {
            let count = todayCloudCallCount
            guard count < cloudDailyCap else {
                throw IntelligenceRouterError.dailyCloudLimitReached(cloudDailyCap)
            }
        }

        let truncated = String(prompt.prefix(2400))
        let safePrompt = cloudPreMaskEnabled
            ? LocalTextTransformService.redact(truncated, options: .all).output
            : truncated

        let selection = cloudModelSelection.trimmingCharacters(in: .whitespacesAndNewlines)
        let response = try await OneBoardModuleHooks.completeWithCloudSelection(selection, safePrompt)

        if isBackgroundIdle {
            incrementTodayCloudCallCount()
        }
        return response
    }

    private func runLocalSidecarCompletion(prompt: String, systemInstructions: String? = nil) async throws -> String {
        let option = activeInferenceOption
        if option.backend == .mlx {
            do {
                return try await LocalMLXLLMRunner.shared.generate(
                    prompt: prompt,
                    instructions: systemInstructions,
                    modelDirectory: option.mlxDirectoryURL,
                    folderName: option.modelIdentifier
                )
            } catch {
                AppLogger.shared.error("[LocalMLX] 推理失败(\(option.modelIdentifier, privacy: .public)): \(error.localizedDescription, privacy: .public)")
                throw IntelligenceRouterError.localSidecarUnavailable
            }
        }

        if localServiceStatus != .running {
            await ensureLocalServiceReady()
        }
        guard localServiceStatus == .running else {
            throw IntelligenceRouterError.localSidecarUnavailable
        }
        var components = URLComponents()
        components.scheme = "http"
        components.host = "localhost"
        components.port = localPort
        components.path = "/v1/chat/completions"
        guard let url = components.url else {
            throw IntelligenceRouterError.localSidecarUnavailable
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [[String: String]] = []
        if let systemInstructions, !systemInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(["role": "system", "content": systemInstructions])
        }
        messages.append(["role": "user", "content": String(prompt.prefix(5000))])

        let payload: [String: Any] = [
            "model": localModelID,
            "messages": messages,
            "max_tokens": 512,
            "temperature": 0.2,
            "frequency_penalty": 0.65,
            "presence_penalty": 0.35,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, resp) = try await URLSession.shared.data(for: request)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw IntelligenceRouterError.localSidecarUnavailable
            }
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[String: Any]],
               let first = choices.first,
               let message = first["message"] as? [String: Any],
               let content = message["content"] as? String {
                return content.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            throw IntelligenceRouterError.localSidecarUnavailable
        } catch {
            throw IntelligenceRouterError.localSidecarUnavailable
        }
    }

    private func incrementTodayCloudCallCount() {
        let today = Self.todayStamp()
        let current = todayCloudCallCount
        UserDefaults.standard.set(today, forKey: Self.cloudDailyDateKey)
        UserDefaults.standard.set(current + 1, forKey: Self.cloudDailyCountKey)
    }

    private static func todayStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
