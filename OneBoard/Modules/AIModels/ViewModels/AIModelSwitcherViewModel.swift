import Foundation

@MainActor
final class AIModelSwitcherViewModel: ObservableObject {
    static let shared = AIModelSwitcherViewModel()

    @Published private(set) var profiles: [AIProviderProfile] = []
    @Published private(set) var isSwitching = false
    @Published private(set) var switchingProfileID: UUID?
    @Published var statusMessage: String?

    private var officialCredentialRefreshTask: Task<Void, Never>?
    private let store: AIProviderStore
    private let vault: AIProviderSecretVaulting
    private let writer: AIModelConfigurationWriting
    private let proxyCoordinator: AIProxyCoordinating
    private let applicationLifecycle: CodexApplicationLifecycleControlling
    private let externalProviderImporter: ExternalProviderImporter
    private let antigravityProxy: AntigravityProxyServing

    init(
        store: AIProviderStore = .shared,
        vault: AIProviderSecretVaulting = SQLiteAIProviderSecretVault(),
        writer: AIModelConfigurationWriting = AIModelConfigurationWriter(),
        proxyCoordinator: AIProxyCoordinating = AIProxyCoordinator.shared,
        applicationLifecycle: CodexApplicationLifecycleControlling? = nil,
        externalProviderImporter: ExternalProviderImporter = ExternalProviderImporter(),
        antigravityProxy: AntigravityProxyServing = AntigravityGeminiProxyServer.shared
    ) {
        self.store = store
        self.vault = vault
        self.writer = writer
        self.proxyCoordinator = proxyCoordinator
        self.applicationLifecycle = applicationLifecycle ?? SystemCodexApplicationLifecycleController()
        self.externalProviderImporter = externalProviderImporter
        self.antigravityProxy = antigravityProxy
        reload()
    }

    deinit { officialCredentialRefreshTask?.cancel() }

    func profiles(for client: AIClient) -> [AIProviderProfile] {
        profiles.filter { $0.client == client }
    }

    func customProfiles(for client: AIClient) -> [AIProviderProfile] {
        profiles.filter { $0.client == client && $0.kind == .custom }
    }

    var claudeOfficialProfiles: [AIProviderProfile] {
        profiles.filter { $0.client == .claude && $0.kind == .official && $0.officialAccountID != nil }
    }

    func activeID(for client: AIClient) -> UUID? {
        store.activeID(for: client)
    }

    var configuredToolProfiles: [AIProviderProfile] {
        AIConfiguredModelSelection.available(profiles, hasKey: hasSavedAPIKey)
    }

    func hasSavedAPIKey(for profile: AIProviderProfile) -> Bool {
        vault.contains(profileID: profile.id)
    }

    func savedAPIKey(for profile: AIProviderProfile) -> String? {
        guard profile.kind == .custom else { return nil }
        return try? vault.load(for: profile.id)
    }

    func save(_ profile: AIProviderProfile, apiKey: String?) async throws {
        let wasActive = store.activeID(for: profile.client) == profile.id
        var validated = try profile.validated()
        validated.updatedAt = Date()
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if validated.kind == .custom {
            guard !trimmedKey.isEmpty || vault.contains(profileID: validated.id) else {
                throw AIModelSwitchError.apiKeyMissing
            }
            if !trimmedKey.isEmpty { try vault.save(trimmedKey, for: validated.id) }
        } else {
            try vault.delete(for: validated.id)
        }
        store.save(validated)
        reload()
        if wasActive {
            _ = await switchProfile(id: validated.id)
        } else {
            statusMessage = "已保存 \(validated.title)"
        }
    }

    func saveAndSwitch(_ profile: AIProviderProfile, apiKey: String?) async throws {
        try await save(profile, apiKey: apiKey)
        guard store.activeID(for: profile.client) != profile.id else { return }
        let message = await switchProfile(id: profile.id)
        guard store.activeID(for: profile.client) == profile.id else {
            throw AIModelSwitchError.activationFailed(message)
        }
    }

    func delete(_ profile: AIProviderProfile) {
        do {
            if profile.client == .antigravity, store.activeID(for: .antigravity) == profile.id {
                clearAntigravityCustomSelection()
            }
            try vault.delete(for: profile.id)
            if profile.client == .claude, let id = profile.officialAccountID { try ClaudeAccountCredentialStore().delete(id: id) }
            store.delete(id: profile.id)
            reload()
            statusMessage = "已删除 \(profile.title)；当前活动配置文件未改动"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func reorderProfiles(_ ids: [UUID], client: AIClient) {
        let current = profiles.filter { $0.client == client }
        guard ids.count == current.count, Set(ids) == Set(current.map(\.id)) else { return }
        var remaining = ids.compactMap { id in current.first { $0.id == id } }.makeIterator()
        store.profiles = profiles.map { $0.client == client ? remaining.next()! : $0 }
        reload()
    }

    func moveProfile(_ sourceID: UUID, before targetID: UUID) {
        guard sourceID != targetID,
              let source = profiles.first(where: { $0.id == sourceID }),
              source.client == profiles.first(where: { $0.id == targetID })?.client else { return }
        var ordered = profiles
        guard let sourceIndex = ordered.firstIndex(where: { $0.id == sourceID }) else { return }
        let item = ordered.remove(at: sourceIndex)
        guard let targetIndex = ordered.firstIndex(where: { $0.id == targetID }) else { return }
        ordered.insert(item, at: targetIndex)
        store.profiles = ordered
        reload()
    }

    func cloneDraft(from profile: AIProviderProfile) -> AIProviderProfile {
        var copy = profile
        copy.id = UUID()
        copy.title = profile.title + " " + L10n.tr("副本")
        copy.sourceIdentifier = nil
        let now = Date()
        copy.createdAt = now
        copy.updatedAt = now
        return copy
    }

    func quickSwitchModel(_ newModel: String, for profile: AIProviderProfile) async {
        let trimmed = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != profile.model else { return }
        var updated = profile
        updated.model = trimmed
        do {
            try await save(updated, apiKey: nil)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @discardableResult
    func switchProfile(id: UUID) async -> String {
        guard !isSwitching else { return "正在切换，请稍后重试" }
        guard let profile = profiles.first(where: { $0.id == id }) else {
            let message = AIModelSwitchError.profileNotFound.localizedDescription
            statusMessage = message
            return message
        }
        isSwitching = true
        switchingProfileID = id
        defer {
            isSwitching = false
            switchingProfileID = nil
        }
        let previousActiveIDs = Dictionary(uniqueKeysWithValues: AIClient.allCases.compactMap { client in
            store.activeID(for: client).map { (client, $0) }
        })
        let codexWasRunning = profile.client == .codex && applicationLifecycle.isRunning
        do {
            if profile.client == .antigravity {
                let message = switchAntigravity(profile: profile)
                statusMessage = message
                return message
            }
            var apiKey = profile.kind == .custom ? try vault.load(for: profile.id) : nil
            if profile.kind == .official, let accountID = profile.officialAccountID {
                if profile.client == .codex {
                    let accounts = CodexAccountViewModel.shared
                    if accounts.activeAccountID != accountID {
                        let message = await accounts.requestSwitch(id: accountID)
                        guard accounts.activeAccountID == accountID else { throw AIModelSwitchError.activationFailed(message) }
                    }
                } else {
                    let store = ClaudeAccountCredentialStore()
                    guard let saved = try store.load(id: accountID) else { throw AIProviderQuotaError("请重新登录 Claude Code 官方账号") }
                    let fresh = try await ClaudeAccountAuthorization().refreshed(saved)
                    try store.save(fresh, id: accountID)
                    apiKey = fresh.accessToken
                }
            }
            let routing: AIProxyRouting?
            if profile.kind == .custom, let apiKey {
                routing = try proxyCoordinator.prepare(
                    switching: profile,
                    apiKey: apiKey,
                    profiles: profiles,
                    activeIDs: previousActiveIDs,
                    secretLoader: { try self.vault.load(for: $0) }
                )
            } else {
                routing = nil
            }
            if codexWasRunning {
                try await applicationLifecycle.closeAndWait()
                guard !applicationLifecycle.isRunning else {
                    throw CodexAccountError.applicationCloseFailed
                }
            }
            try writer.apply(profile, apiKey: apiKey, routing: routing)
            store.setActiveID(profile.id, for: profile.client)
            if codexWasRunning {
                do {
                    try await applicationLifecycle.launch()
                } catch {
                    let message = "已切换 Codex 到 \(profile.title) / \(profile.model)，但 Codex 重新打开失败，请手动打开"
                    statusMessage = message
                    return message
                }
            }
            let suffix: String
            if profile.client == .codex {
                suffix = codexWasRunning ? "；Codex 已重新打开" : "；下次启动 Codex 时生效"
            } else {
                suffix = "；新会话生效"
            }
            let message = "已切换 \(profile.client.title) 到 \(profile.title) / \(profile.model)\(suffix)"
            statusMessage = message
            return message
        } catch {
            try? proxyCoordinator.restore(
                profiles: profiles,
                activeIDs: previousActiveIDs,
                secretLoader: { try self.vault.load(for: $0) }
            )
            if codexWasRunning, !applicationLifecycle.isRunning {
                try? await applicationLifecycle.launch()
            }
            let message = error.localizedDescription
            statusMessage = message
            return message
        }
    }

    /// Antigravity 第三方模型走独立的 Swift 本地代理，不混入 Codex / Claude 的 Rust 代理。
    private func switchAntigravity(profile: AIProviderProfile) -> String {
        do {
            guard profile.kind == .custom else {
                throw AIModelSwitchError.invalidConfiguration("Antigravity 第三方模型需要自定义 API 配置")
            }
            let apiKey = try vault.load(for: profile.id)
            let port = try antigravityProxy.start(profile: profile, apiKey: apiKey)
            try writer.applyAntigravity(
                profile,
                apiKey: nil,
                routing: AIProxyRouting(baseURL: "http://127.0.0.1:\(port)")
            )
            store.setActiveID(profile.id, for: .antigravity)
            return "已切换 Antigravity CLI（agy）到 \(profile.title) / \(profile.model)；仅 CLI 生效，新终端生效"
        } catch {
            antigravityProxy.stop()
            if let previousID = store.activeID(for: .antigravity),
               let previous = profiles.first(where: { $0.id == previousID && $0.kind == .custom }),
               let key = try? vault.load(for: previousID),
               let port = try? antigravityProxy.start(profile: previous, apiKey: key) {
                try? writer.applyAntigravity(
                    previous,
                    apiKey: nil,
                    routing: AIProxyRouting(baseURL: "http://127.0.0.1:\(port)")
                )
            }
            return error.localizedDescription
        }
    }

    /// 切回官方 Google 账号时清空第三方选中态，保证两种模式互斥高亮。
    func clearAntigravityCustomSelection() {
        antigravityProxy.stop()
        try? writer.clearAntigravityCustomModel()
        store.setActiveID(nil, for: .antigravity)
    }

    private func resumeAntigravityProxyIfNeeded() {
        guard let id = store.activeID(for: .antigravity),
              let profile = profiles.first(where: { $0.id == id && $0.kind == .custom }),
              let key = try? vault.load(for: id) else { return }
        do {
            let port = try antigravityProxy.start(profile: profile, apiKey: key)
            try writer.applyAntigravity(
                profile,
                apiKey: nil,
                routing: AIProxyRouting(baseURL: "http://127.0.0.1:\(port)")
            )
        } catch {
            statusMessage = "恢复 Antigravity 本地代理失败：\(error.localizedDescription)"
        }
    }

    func restoreBackup(for client: AIClient) {
        do {
            try writer.restoreBackup(for: client)
            store.setActiveID(nil, for: client)
            statusMessage = "已恢复 \(client.title) 的 OneBoard 初次切换前备份"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func resumeProxyIfNeeded() {
        startOfficialCredentialRefresh()
        resumeAntigravityProxyIfNeeded()
        let activeProfiles = AIClient.allCases
            .filter { $0 != .antigravity }
            .compactMap { client -> AIProviderProfile? in
                guard let id = store.activeID(for: client) else { return nil }
                return profiles.first { $0.id == id && $0.kind == .custom }
            }
        guard let first = activeProfiles.first else { return }
        do {
            let firstKey = try vault.load(for: first.id)
            let activeIDs = Dictionary(uniqueKeysWithValues: activeProfiles.map { ($0.client, $0.id) })
            let firstRouting = try proxyCoordinator.prepare(
                switching: first,
                apiKey: firstKey,
                profiles: profiles,
                activeIDs: activeIDs,
                secretLoader: { try self.vault.load(for: $0) }
            )
            let proxyRoot = first.client == .codex
                ? String(firstRouting.baseURL.dropLast(3))
                : firstRouting.baseURL
            for profile in activeProfiles {
                let key = profile.id == first.id ? firstKey : try vault.load(for: profile.id)
                let baseURL = profile.client == .codex
                    ? proxyRoot + "/v1"
                    : proxyRoot
                try writer.apply(profile, apiKey: key, routing: AIProxyRouting(baseURL: baseURL))
            }
        } catch {
            statusMessage = "恢复本地代理失败：\(error.localizedDescription)"
        }
    }

    /// 仅续期活动 Claude 账号，新会话读取更新后的官方 OAuth token。
    private func startOfficialCredentialRefresh() {
        guard officialCredentialRefreshTask == nil else { return }
        officialCredentialRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self, !self.isSwitching,
                   let activeID = self.store.activeID(for: .claude),
                   let profile = self.profiles.first(where: { $0.id == activeID && $0.kind == .official }),
                   let accountID = profile.officialAccountID,
                   let credential = try? ClaudeAccountCredentialStore().load(id: accountID),
                   credential.expiresAt.timeIntervalSinceNow < 300 {
                    _ = await self.switchProfile(id: profile.id)
                }
                try? await Task.sleep(for: .seconds(240))
            }
        }
    }

    func importFromExternalProvider() {
        do {
            let summary = try OneBoardMaintenance.importExternalProvider(
                store: store,
                vault: vault,
                importer: externalProviderImporter
            )
            reload()
            let skipped = summary.skippedNames.isEmpty
                ? ""
                : "；跳过缺少必要字段的：\(summary.skippedNames.joined(separator: "、"))"
            statusMessage = "已从 CC Switch 导入 \(summary.importedCount) 个配置\(skipped)。未改动 CC Switch 和当前运行配置"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    struct ReusableAPISupplierGroup: Identifiable {
        let id: String
        let title: String
        let host: String
        let presetID: String?
        let profilesByClient: [AIClient: AIProviderProfile]
        let representative: AIProviderProfile?
        let deepSeekAccount: DeepSeekAccountProfile?

        var enabledClients: [AIClient] {
            AIClient.allCases.filter { profilesByClient[$0] != nil }
        }

        /// DeepSeek 官方账号在「供应商 → DeepSeek」单独管理，不再作为自定义 API 供应商重复展示。
        var isDeepSeek: Bool {
            if presetID?.lowercased() == "deepseek" { return true }
            if host.lowercased().contains("deepseek") { return true }
            if representative?.quotaAPI == .deepseek { return true }
            return deepSeekAccount != nil
        }
    }

    var customSupplierGroups: [ReusableAPISupplierGroup] {
        var orderedKeys: [String] = []
        var grouped: [String: [AIProviderProfile]] = [:]
        for profile in profiles where profile.kind == .custom {
            let key = Self.supplierCanonicalKey(for: profile)
            if grouped[key] == nil { orderedKeys.append(key) }
            grouped[key, default: []].append(profile)
        }

        var result: [ReusableAPISupplierGroup] = orderedKeys.compactMap { key in
            guard let list = grouped[key], let first = list.first else { return nil }
            var byClient: [AIClient: AIProviderProfile] = [:]
            for item in list where byClient[item.client] == nil {
                byClient[item.client] = item
            }
            let host = URLComponents(string: first.baseURL)?.host ?? first.baseURL
            return ReusableAPISupplierGroup(
                id: key,
                title: first.title,
                host: host,
                presetID: first.presetID,
                profilesByClient: byClient,
                representative: first,
                deepSeekAccount: nil
            )
        }

        for ds in DeepSeekAccountViewModel.shared.profiles {
            let hasDeepSeek = result.contains { group in
                group.presetID == "deepseek"
                    || group.host.lowercased().contains("deepseek")
                    || group.title.localizedCaseInsensitiveCompare(ds.title) == .orderedSame
            }
            if !hasDeepSeek {
                result.append(ReusableAPISupplierGroup(
                    id: "deepseek::\(ds.id.uuidString)",
                    title: ds.title,
                    host: "api.deepseek.com",
                    presetID: "deepseek",
                    profilesByClient: [:],
                    representative: nil,
                    deepSeekAccount: ds
                ))
            }
        }
        return result
    }

    private static func supplierCanonicalKey(for profile: AIProviderProfile) -> String {
        let host = (URLComponents(string: profile.baseURL)?.host ?? profile.baseURL).lowercased()
        let preset = (profile.presetID ?? "").lowercased()
        let title = profile.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(preset)::\(host)::\(title)"
    }

    static func adaptedEndpointAndFormat(
        from sourceBaseURL: String,
        presetID: String?,
        fallbackFormat: AIUpstreamAPIFormat?,
        targetClient: AIClient
    ) -> (baseURL: String, format: AIUpstreamAPIFormat) {
        if let preset = AIProviderPreset.find(presetID) {
            return (preset.address(for: targetClient), preset.apiFormat(for: targetClient))
        }
        let format = fallbackFormat ?? .recommendedValue(for: targetClient, baseURL: sourceBaseURL)
        return (sourceBaseURL, format)
    }

    @discardableResult
    func linkSupplier(
        from source: AIProviderProfile,
        to targetClient: AIClient,
        modelOverride: String? = nil
    ) async throws -> AIProviderProfile {
        let resolvedModel = modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? modelOverride!.trimmingCharacters(in: .whitespacesAndNewlines)
            : source.model
        if let existing = profiles.first(where: {
            $0.client == targetClient
                && $0.kind == .custom
                && Self.supplierCanonicalKey(for: $0) == Self.supplierCanonicalKey(for: source)
                && $0.model.localizedCaseInsensitiveCompare(resolvedModel) == .orderedSame
        }) {
            return existing
        }
        let apiKey = try vault.load(for: source.id)
        let adapted = Self.adaptedEndpointAndFormat(
            from: source.baseURL,
            presetID: source.presetID,
            fallbackFormat: nil,
            targetClient: targetClient
        )
        let now = Date()
        let linked = AIProviderProfile(
            id: UUID(),
            client: targetClient,
            kind: .custom,
            title: source.title,
            note: source.note,
            websiteURL: source.websiteURL,
            baseURL: adapted.baseURL,
            model: resolvedModel,
            quotaAPI: source.quotaAPI,
            quotaURL: source.quotaURL,
            presetID: source.presetID,
            apiFormat: adapted.format,
            isFullURL: false,
            customUserAgent: source.customUserAgent,
            requestHeaderOverridesJSON: source.requestHeaderOverridesJSON,
            requestBodyOverridesJSON: source.requestBodyOverridesJSON,
            promptCacheKey: source.promptCacheKey,
            promptCacheRouting: source.promptCacheRouting,
            impersonateClaudeCode: source.impersonateClaudeCode,
            maxOutputTokens: source.maxOutputTokens,
            endpointAutoSelect: source.endpointAutoSelect,
            customEndpoints: source.customEndpoints,
            claudeAPIKeyField: source.claudeAPIKeyField,
            createdAt: now,
            updatedAt: now
        )
        try await save(linked, apiKey: apiKey)
        return linked
    }

    @discardableResult
    func linkDeepSeekAccount(
        _ account: DeepSeekAccountProfile,
        to targetClient: AIClient,
        modelOverride: String? = nil
    ) async throws -> AIProviderProfile {
        guard let apiKey = DeepSeekAccountViewModel.shared.apiKey(for: account.id), !apiKey.isEmpty else {
            throw AIModelSwitchError.apiKeyMissing
        }
        let adapted = Self.adaptedEndpointAndFormat(
            from: "https://api.deepseek.com/v1",
            presetID: "deepseek",
            fallbackFormat: nil,
            targetClient: targetClient
        )
        let now = Date()
        let resolvedModel = modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? modelOverride!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "deepseek-flash"
        if let existing = profiles.first(where: {
            $0.client == targetClient
                && $0.kind == .custom
                && ($0.presetID == "deepseek" || $0.baseURL.lowercased().contains("deepseek"))
                && $0.model.localizedCaseInsensitiveCompare(resolvedModel) == .orderedSame
        }) {
            return existing
        }
        let profile = AIProviderProfile(
            id: UUID(),
            client: targetClient,
            kind: .custom,
            title: account.title,
            note: L10n.tr("来自供应商库"),
            websiteURL: "https://platform.deepseek.com",
            baseURL: adapted.baseURL,
            model: resolvedModel,
            quotaAPI: .deepseek,
            presetID: "deepseek",
            apiFormat: adapted.format,
            createdAt: now,
            updatedAt: now
        )
        try await save(profile, apiKey: apiKey)
        return profile
    }

    func unlinkClient(_ client: AIClient, fromGroup group: ReusableAPISupplierGroup) {
        guard let target = group.profilesByClient[client] else { return }
        delete(target)
    }

    func saveSupplierAcrossClients(
        baseProfile: AIProviderProfile,
        apiKey: String?,
        clients: Set<AIClient>,
        activateClients: Set<AIClient>
    ) async throws {
        let targets = clients.isEmpty ? [baseProfile.client] : clients
        for client in AIClient.allCases where targets.contains(client) {
            if client == baseProfile.client {
                if activateClients.contains(client) {
                    try await saveAndSwitch(baseProfile, apiKey: apiKey)
                } else {
                    try await save(baseProfile, apiKey: apiKey)
                }
            } else {
                let adapted = Self.adaptedEndpointAndFormat(
                    from: baseProfile.baseURL,
                    presetID: baseProfile.presetID,
                    fallbackFormat: nil,
                    targetClient: client
                )
                let now = Date()
                var copy = baseProfile
                copy.id = UUID()
                copy.client = client
                copy.baseURL = adapted.baseURL
                copy.apiFormat = adapted.format
                copy.createdAt = now
                copy.updatedAt = now
                let effectiveKey: String?
                if let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    effectiveKey = apiKey
                } else {
                    effectiveKey = try? vault.load(for: baseProfile.id)
                }
                if activateClients.contains(client) {
                    try await saveAndSwitch(copy, apiKey: effectiveKey)
                } else {
                    try await save(copy, apiKey: effectiveKey)
                }
            }
        }
    }

    func activateOfficialAccount(for client: AIClient, accountID: UUID?) async {
        guard client != .antigravity else { return }
        if let existing = profiles.first(where: {
            $0.client == client && $0.kind == .official && $0.officialAccountID == accountID
        }) {
            _ = await switchProfile(id: existing.id)
            return
        }
        let defaultModel: String
        let title: String
        if client == .codex {
            let codexAccount = CodexAccountViewModel.shared.profiles.first { $0.id == accountID }
            title = codexAccount.map { "\($0.title) · \($0.workspaceKindLabel)" } ?? "ChatGPT / Codex"
            defaultModel = profiles.first(where: { $0.client == .codex })?.model ?? "gpt-5.4"
        } else {
            title = "Claude Code"
            defaultModel = "sonnet"
        }
        var created = AIProviderProfile(
            client: client,
            kind: .official,
            title: title,
            model: defaultModel
        )
        created.officialAccountID = accountID
        do {
            try await saveAndSwitch(created, apiKey: nil)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    /// 清理无效的 Codex 官方账号影子/占位记录（`officialAccountID == nil` 或指向已删除账号），避免列表与计数失真。
    func pruneOrphanedCodexOfficialProfiles(validAccountIDs: Set<UUID>) {
        let orphanedIDs = store.profiles.compactMap { profile -> UUID? in
            guard profile.client == .codex, profile.kind == .official else { return nil }
            guard let accountID = profile.officialAccountID, validAccountIDs.contains(accountID) else {
                return profile.id
            }
            return nil
        }
        guard !orphanedIDs.isEmpty else { return }
        for id in orphanedIDs {
            store.delete(id: id)
        }
        reload()
    }

    /// 删除 Codex 官方账号时联动清理关联的内部切换配置，防止留下孤儿记录。
    func removeCodexOfficialProfiles(forAccountID accountID: UUID) {
        let matchingIDs = store.profiles.compactMap { profile -> UUID? in
            guard profile.client == .codex,
                  profile.kind == .official,
                  profile.officialAccountID == accountID else { return nil }
            return profile.id
        }
        guard !matchingIDs.isEmpty else { return }
        for id in matchingIDs {
            store.delete(id: id)
        }
        reload()
    }

    func reload() {
        profiles = store.profiles
    }
}
