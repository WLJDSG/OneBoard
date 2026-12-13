import Foundation

@MainActor
final class AIUsageViewModel: ObservableObject {
    @Published private(set) var snapshots: [UUID: AIQuotaSnapshot] = [:]
    @Published private(set) var errors: [UUID: String] = [:]
    @Published private(set) var localToday: [UUID: AITokenTotals] = [:]
    @Published private(set) var localTotal: [UUID: AITokenTotals] = [:]
    @Published private(set) var isRefreshing = false
    @Published private(set) var refreshingProfileIDs: Set<UUID> = []
    @Published private(set) var quickModels: [UUID: [String]] = [:]
    @Published private(set) var quickModelErrors: [UUID: String] = [:]
    @Published private(set) var loadingModelProfileIDs: Set<UUID> = []
    private var identities: [UUID: String] = [:]
    private var modelCacheKeys: [UUID: String] = [:]
    private var requestedModelKeys: [UUID: String] = [:]
    private let repository = PrivateDataRepository.shared
    private let vault = SQLiteAIProviderSecretVault()

    func loadLocal(_ profiles: [AIProviderProfile]) {
        for profile in profiles where profile.kind == .custom {
            guard let key = try? vault.load(for: profile.id) else {
                snapshots[profile.id] = nil
                localToday[profile.id] = nil
                localTotal[profile.id] = nil
                continue
            }
            let identity = AIUsageIdentity.make(profile: profile, key: key)
            let quotaIdentity = AIUsageIdentity.quota(profile: profile, key: key)
            if identities[profile.id] != quotaIdentity {
                errors[profile.id] = nil
                identities[profile.id] = quotaIdentity
            }
            localToday[profile.id] = try? AIUsageStore.shared.totals(credentialID: identity, day: Date())
            localTotal[profile.id] = try? AIUsageStore.shared.totals(credentialID: identity)
            if profile.quotaAPI != AIQuotaAPI.none,
               let data = try? repository.load(namespace: "ai_quota", recordID: quotaIdentity),
               let snapshot = try? JSONDecoder().decode(AIQuotaSnapshot.self, from: data) {
                snapshots[profile.id] = snapshot
            } else { snapshots[profile.id] = nil }
        }
    }

    func refresh(_ profiles: [AIProviderProfile]) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        loadLocal(profiles)
        // 相同源、Key 和额度接口的配置复用查询；手动切换额度地址不得沿用旧快照。
        var fetched: [String: AIQuotaSnapshot] = [:]
        for profile in profiles where profile.kind == .custom {
            await refreshSingle(profile, fetchedCache: &fetched)
        }
    }

    func refresh(profile: AIProviderProfile) async {
        guard profile.kind == .custom, !refreshingProfileIDs.contains(profile.id) else { return }
        loadLocal([profile])
        var fetched: [String: AIQuotaSnapshot] = [:]
        await refreshSingle(profile, fetchedCache: &fetched)
    }

    func loadQuickModels(for profile: AIProviderProfile, force: Bool = false) async {
        if profile.kind == .official {
            let presets = profile.client == .codex
                ? OfficialModelCatalog.codexModels()
                : ["sonnet", "opus", "haiku"]
            quickModels[profile.id] = Self.mergeQuickModels(presets, for: profile)
            quickModelErrors[profile.id] = nil
            return
        }

        let format = profile.apiFormat ?? .defaultValue(for: profile.client)
        let cacheKey = "\(profile.baseURL)|\(format.rawValue)|\(profile.claudeAPIKeyField.rawValue)"

        // 连接或协议改变时丢弃旧目录，先展示常用模型，避免沿用上一连接的列表。
        if requestedModelKeys[profile.id] != cacheKey {
            requestedModelKeys[profile.id] = cacheKey
            modelCacheKeys[profile.id] = nil
            quickModels[profile.id] = Self.fallbackModels(for: profile)
            quickModelErrors[profile.id] = nil
        } else if quickModels[profile.id]?.isEmpty ?? true {
            quickModels[profile.id] = Self.fallbackModels(for: profile)
        }

        // 同一连接已成功拉取过则复用；重试（force）始终重新请求在线目录。
        if !force, modelCacheKeys[profile.id] == cacheKey,
           let cached = quickModels[profile.id], !cached.isEmpty {
            return
        }
        guard !loadingModelProfileIDs.contains(profile.id) else { return }

        guard let url = AIEndpointResolver.catalogURL(baseURL: profile.baseURL, format: format) else {
            quickModelErrors[profile.id] = Self.catalogErrorMessage("无法解析该协议的模型目录地址")
            return
        }
        guard let key = try? vault.load(for: profile.id) else {
            quickModelErrors[profile.id] = Self.catalogErrorMessage("未找到可用的 API Key，无法刷新模型目录")
            return
        }

        loadingModelProfileIDs.insert(profile.id)
        quickModelErrors[profile.id] = nil
        defer { loadingModelProfileIDs.remove(profile.id) }
        do {
            let models = try await AIModelCatalogService().fetch(
                url: url,
                format: format,
                keyField: profile.claudeAPIKeyField,
                key: key,
                userAgent: profile.customUserAgent ?? "",
                headersJSON: profile.requestHeaderOverridesJSON ?? ""
            )
            // 编辑或删除期间的旧结果不回填。
            guard AIProviderStore.shared.profiles.first(where: { $0.id == profile.id }) == profile else { return }
            applyQuickModelResult(.success(models), for: profile)
            modelCacheKeys[profile.id] = cacheKey
        } catch is CancellationError {
            // 取消刷新不落为错误，保留已展示的常用模型。
        } catch {
            guard AIProviderStore.shared.profiles.first(where: { $0.id == profile.id }) == profile else { return }
            applyQuickModelResult(.failure(error), for: profile)
            modelCacheKeys[profile.id] = nil
        }
    }

    /// 目录结果统一落到界面状态：成功时与兜底去重合并，失败时透传可读错误并保留常用模型。
    func applyQuickModelResult(_ result: Result<[String], Error>, for profile: AIProviderProfile) {
        let resolved = Self.applyQuickModels(result, current: quickModels[profile.id] ?? [], for: profile)
        quickModels[profile.id] = resolved.models
        quickModelErrors[profile.id] = resolved.error
    }

    /// DeepSeek 已于 2026-07-24 停用 deepseek-chat / deepseek-reasoner，
    /// 二者曾分别对应 V4-Flash 的非思考/思考模式。统一迁移到当前正式模型 deepseek-flash，
    /// 让历史配置与线上目录中残留的旧别名也能正常使用。
    static func normalizedModelID(_ id: String) -> String {
        switch id.lowercased() {
        case "deepseek-chat", "deepseek-reasoner":
            return "deepseek-flash"
        default:
            return id
        }
    }

    /// 打开浮窗时立即可用的模型：当前配置模型优先，DeepSeek 追加常用预设。
    static func fallbackModels(for profile: AIProviderProfile) -> [String] {
        var result: [String] = []
        let current = normalizedModelID(profile.model.trimmingCharacters(in: .whitespacesAndNewlines))
        if !current.isEmpty { result.append(current) }
        if isDeepSeek(profile) {
            for candidate in ["deepseek-flash", "deepseek-v4-pro"] where !result.contains(candidate) {
                result.append(candidate)
            }
        }
        return result
    }

    /// 合并当前已展示列表与线上目录，保留顺序、去掉空白项和重复项，并归一化已停用的模型别名。
    static func mergeQuickModels(_ fetched: [String], for profile: AIProviderProfile) -> [String] {
        var merged = fallbackModels(for: profile)
        for candidate in fetched {
            let normalized = normalizedModelID(candidate.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !normalized.isEmpty, !merged.contains(normalized) else { continue }
            merged.append(normalized)
        }
        return merged
    }

    static func applyQuickModels(
        _ result: Result<[String], Error>,
        current: [String],
        for profile: AIProviderProfile
    ) -> (models: [String], error: String?) {
        switch result {
        case .success(let fetched):
            return (mergeQuickModels(current + fetched, for: profile), nil)
        case .failure(let error):
            return (mergeQuickModels(current, for: profile), catalogErrorMessage(error.localizedDescription))
        }
    }

    /// 错误不再静默吞掉，同时明确告知已回退到常用模型。
    static func catalogErrorMessage(_ reason: String) -> String {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = trimmed.isEmpty ? "在线目录刷新失败" : String(trimmed.prefix(200))
        return "\(detail) · 已显示常用模型"
    }

    private static func isDeepSeek(_ profile: AIProviderProfile) -> Bool {
        [profile.presetID ?? "", profile.title, profile.baseURL, profile.model]
            .joined(separator: " ")
            .lowercased()
            .contains("deepseek")
    }

    private func refreshSingle(_ profile: AIProviderProfile, fetchedCache: inout [String: AIQuotaSnapshot]) async {
        refreshingProfileIDs.insert(profile.id)
        defer { refreshingProfileIDs.remove(profile.id) }
        do {
            let key = try vault.load(for: profile.id)
            guard profile.quotaAPI != AIQuotaAPI.none else { errors[profile.id] = nil; return }
            let identity = AIUsageIdentity.quota(profile: profile, key: key)
            let snapshot: AIQuotaSnapshot
            if let cached = fetchedCache[identity] { snapshot = cached }
            else {
                snapshot = try await AIProviderUsageService().query(profile: profile, key: key)
                fetchedCache[identity] = snapshot
                try repository.save(JSONEncoder().encode(snapshot), namespace: "ai_quota", recordID: identity)
            }
            // 编辑或删除期间的旧结果不回填。
            guard AIProviderStore.shared.profiles.first(where: { $0.id == profile.id }) == profile,
                  (try? vault.load(for: profile.id)) == key else { return }
            snapshots[profile.id] = snapshot
            errors[profile.id] = nil
        } catch {
            guard AIProviderStore.shared.profiles.first(where: { $0.id == profile.id }) == profile else { return }
            errors[profile.id] = error.localizedDescription
        }
    }
}
