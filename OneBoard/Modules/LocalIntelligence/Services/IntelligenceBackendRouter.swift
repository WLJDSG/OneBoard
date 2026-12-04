import Foundation

/// 智能分析引擎模式：支持纯本地小模型、用户已配置的云端 AI 模型，或两者混合调度。
enum IntelligenceEngineMode: String, CaseIterable, Identifiable, Sendable {
    case localOnly = "localOnly"
    case cloudAI = "cloudAI"
    case hybrid = "hybrid"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localOnly: return "纯本地小模型"
        case .cloudAI: return "已配置云端 AI"
        case .hybrid: return "混合模式"
        }
    }
}

/// 全系 M 芯片硬件探测与内存分层配置，避免 8GB 机型加载过大模型触发 Swap 卡顿。
struct AppleSiliconHardwareProfile: Equatable, Sendable {
    let isAppleSilicon: Bool
    let physicalMemoryGB: Int
    let recommendedModelID: String
    let maxAllowedParametersB: Double

    static func current() -> AppleSiliconHardwareProfile {
        var arm64: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let isARM = (sysctlbyname("hw.optional.arm64", &arm64, &size, nil, 0) == 0 && arm64 == 1)
        let bytes = ProcessInfo.processInfo.physicalMemory
        let gb = max(1, Int((Double(bytes) / 1_073_741_824.0).rounded()))
        return evaluate(isAppleSilicon: isARM, physicalMemoryGB: gb)
    }

    static func evaluate(isAppleSilicon: Bool, physicalMemoryGB: Int) -> AppleSiliconHardwareProfile {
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
enum LocalServiceStatus: Equatable {
    case unknown
    case checking
    case running
    case starting
    case unavailable
}

enum IntelligenceRouterError: LocalizedError {
    case dailyCloudLimitReached(Int)
    case localSidecarUnavailable
    case memoryPressureAbort

    var errorDescription: String? {
        switch self {
        case .dailyCloudLimitReached(let cap):
            return L10n.format("已达到今日云端后台分析上限（%@ 次）", String(cap))
        case .localSidecarUnavailable:
            return L10n.tr("本机离线模型尚未就绪，可在「设置 → 本地知识库」切换为已配置的云端 AI 模型或启动本地推理服务")
        case .memoryPressureAbort:
            return L10n.tr("系统内存紧张，已自动暂停本次本地推理以保证流畅")
        }
    }
}

/// 统一智能分析路由：上层（屏幕时光机、剪贴板语义打标、步骤润色）只调用此路由，
/// 底层按用户设置自动在本地 MLX Sidecar 与已配置云端 AI 间切换，并执行强制脱敏与日限流保护。
@MainActor
final class IntelligenceBackendRouter: ObservableObject {
    static let shared = IntelligenceBackendRouter()

    static let modeKey = "intelligence.engineMode"
    static let localModelKey = "intelligence.localModelID"
    static let localPortKey = "intelligence.localPort"
    static let cloudSelectionKey = "intelligence.cloudModelSelection"
    static let cloudPreMaskKey = "intelligence.cloudPreMaskEnabled"
    static let cloudDailyCapKey = "intelligence.cloudDailyCap"
    static let cloudDailyCountKey = "intelligence.cloudDailyCount"
    static let cloudDailyDateKey = "intelligence.cloudDailyDate"

    @Published var mode: IntelligenceEngineMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) }
    }
    @Published var localModelID: String {
        didSet { UserDefaults.standard.set(localModelID, forKey: Self.localModelKey) }
    }
    @Published var localPort: Int {
        didSet { UserDefaults.standard.set(localPort, forKey: Self.localPortKey) }
    }
    @Published var cloudModelSelection: String {
        didSet { UserDefaults.standard.set(cloudModelSelection, forKey: Self.cloudSelectionKey) }
    }
    @Published var cloudPreMaskEnabled: Bool {
        didSet { UserDefaults.standard.set(cloudPreMaskEnabled, forKey: Self.cloudPreMaskKey) }
    }
    @Published var cloudDailyCap: Int {
        didSet { UserDefaults.standard.set(cloudDailyCap, forKey: Self.cloudDailyCapKey) }
    }

    /// 本地推理服务状态；由探测与自动拉起流程更新，不需要用户手动启动。
    @Published private(set) var localServiceStatus: LocalServiceStatus = .unknown
    @Published private(set) var localServiceLastCheckedAt: Date?
    private static let ollamaBinaryPath = "/Applications/Ollama.app/Contents/Resources/ollama"
    private var localServiceProcess: Process?

    let hardwareProfile: AppleSiliconHardwareProfile

    private init() {
        let profile = AppleSiliconHardwareProfile.current()
        self.hardwareProfile = profile
        let defaults = UserDefaults.standard
        self.mode = IntelligenceEngineMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "")
            ?? (profile.isAppleSilicon ? .hybrid : .cloudAI)
        self.localModelID = defaults.string(forKey: Self.localModelKey) ?? profile.recommendedModelID
        let savedPort = defaults.integer(forKey: Self.localPortKey)
        self.localPort = (1024...65535).contains(savedPort) ? savedPort : 11434
        self.cloudModelSelection = defaults.string(forKey: Self.cloudSelectionKey)
            ?? defaults.string(forKey: "textTools.aiProviderID")
            ?? ""
        self.cloudPreMaskEnabled = defaults.object(forKey: Self.cloudPreMaskKey) as? Bool ?? true
        let savedCap = defaults.integer(forKey: Self.cloudDailyCapKey)
        self.cloudDailyCap = savedCap > 0 ? savedCap : 50
    }

    var todayCloudCallCount: Int {
        let today = Self.todayStamp()
        let savedDate = UserDefaults.standard.string(forKey: Self.cloudDailyDateKey)
        guard savedDate == today else { return 0 }
        return UserDefaults.standard.integer(forKey: Self.cloudDailyCountKey)
    }

    // MARK: - 本地推理服务生命周期

    /// 主动刷新本地服务状态（快速探测，不拉起）。
    func refreshLocalServiceStatus() async {
        let port = localPort
        let reachable = await Task.detached(priority: .utility) {
            await Self.probeLocalService(port: port)
        }.value
        localServiceStatus = reachable ? .running : .unavailable
        localServiceLastCheckedAt = Date()
    }

    /// 需要本地推理时调用：探测不到就尝试自动拉起，避免用户手动敲命令。
    func ensureLocalServiceReady() async {
        let port = localPort
        if await Task.detached(priority: .utility) { await Self.probeLocalService(port: port) }.value {
            localServiceStatus = .running
            localServiceLastCheckedAt = Date()
            return
        }
        guard FileManager.default.fileExists(atPath: Self.ollamaBinaryPath) else {
            localServiceStatus = .unavailable
            localServiceLastCheckedAt = Date()
            return
        }
        localServiceStatus = .starting
        localServiceLastCheckedAt = Date()
        if localServiceProcess == nil || !(localServiceProcess?.isRunning ?? false) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: Self.ollamaBinaryPath)
            process.arguments = ["serve"]
            var env = ProcessInfo.processInfo.environment
            env["OLLAMA_HOST"] = "127.0.0.1:\(port)"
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

    nonisolated private static func probeLocalService(port: Int) async -> Bool {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/api/tags"
        guard let url = components.url else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.0
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func complete(
        prompt: String,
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
            return try await runLocalSidecarCompletion(prompt: prompt)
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
        let response: String
        if !selection.isEmpty, BuiltInAISelectionTarget(rawValue: selection) != nil {
            response = try await ConfiguredAISelectionService(selection: selection).complete(prompt: safePrompt, images: [])
        } else {
            let uuid = UUID(uuidString: selection)
            response = try await ConfiguredAITranslationService(providerID: uuid).complete(prompt: safePrompt)
        }

        if isBackgroundIdle {
            incrementTodayCloudCallCount()
        }
        return response
    }

    private func runLocalSidecarCompletion(prompt: String) async throws -> String {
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
        request.timeoutInterval = 8.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": localModelID,
            "messages": [
                ["role": "user", "content": String(prompt.prefix(1600))]
            ],
            "max_tokens": 180,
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
