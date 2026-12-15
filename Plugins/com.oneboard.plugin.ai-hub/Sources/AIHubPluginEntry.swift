import AppKit
import Foundation
import SwiftUI

@objc(OneBoardAIHubPluginEntry)
public final class OneBoardAIHubPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        AIModelSwitcherViewModel.shared.reload()
        CodexAccountViewModel.shared.refreshState()
        GeminiAccountViewModel.shared.refreshState()
        DeepSeekAccountViewModel.shared.refreshState()
        WorkBuddyAccountViewModel.shared.refreshState()
        AIHubModelCatalogCache.shared.refreshIfNeeded(force: true)
    }

    @MainActor
    public func deactivate() {
        AntigravityGeminiProxyServer.shared.stop()
        CodexTextBridge.cancel()
        Task.detached(priority: .userInitiated) {
            AIProxyCoordinator.shared.stop()
        }
    }

    @MainActor
    public func receiveEvent(topic: String, payloadJSON: String?) {
        switch topic {
        case "config.synced":
            AIModelSwitcherViewModel.shared.reload()
            CodexAccountViewModel.shared.refreshState()
            GeminiAccountViewModel.shared.refreshState()
        default:
            break
        }
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.aiModels":
            return makePluginSettingsHostingController(AIModelSettingsView(), fullHeight: true)
        case "settings.aiAccounts":
            return makePluginSettingsHostingController(AIAccountsHubView(), fullHeight: true)
        default:
            return nil
        }
    }

    @MainActor
    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "openModels":
            PluginHostBridge.openSettings(tab: "aiModels")
            return "{\"ok\":true}"
        case "openAccounts":
            PluginHostBridge.openSettings(tab: "aiAccounts")
            return "{\"ok\":true}"
        case "listModels":
            AIHubModelCatalogCache.shared.refreshIfNeeded(force: false)
            let selection = UserDefaults.standard.string(forKey: ConfiguredAITranslationService.selectionKey) ?? ""
            var items: [[String: String]] = []
            var seenIDs = Set<String>()

            func appendItem(id: String, title: String, subtitle: String, group: String) {
                guard !id.isEmpty, seenIDs.insert(id).inserted else { return }
                items.append([
                    "id": id,
                    "title": title,
                    "subtitle": subtitle,
                    "group": group,
                ])
            }

            let cache = AIHubModelCatalogCache.shared
            let selectedTarget = BuiltInAISelectionTarget(rawValue: selection)

            // 1. 自定义 API 供应商 & DeepSeek 账号（优先使用在线拉取的模型目录）
            for group in AIModelSwitcherViewModel.shared.customSupplierGroups {
                let identity = [group.presetID ?? "", group.host, group.title].joined(separator: " ").lowercased()
                let isDeepSeek = group.deepSeekAccount != nil || identity.contains("deepseek")
                var models = cache.supplierModels[group.id] ?? []
                if models.isEmpty,
                   let rawModel = group.representative?.model.trimmingCharacters(in: .whitespacesAndNewlines),
                   !rawModel.isEmpty {
                    let normalized = AIUsageViewModel.normalizedModelID(rawModel)
                    let cleaned = isDeepSeek ? normalized.replacingOccurrences(of: "[1M]", with: "") : normalized
                    if !cleaned.isEmpty { models.append(cleaned) }
                }
                if case let .providerModel(pid, m) = selectedTarget, group.representative?.id == pid, !models.contains(m) {
                    models.insert(m, at: 0)
                } else if case let .deepSeekModel(dsid, m) = selectedTarget, group.deepSeekAccount?.id == dsid, !models.contains(m) {
                    models.insert(m, at: 0)
                }
                for model in models {
                    let targetID: String
                    if let rep = group.representative {
                        targetID = BuiltInAISelectionTarget.providerModel(profileID: rep.id, model: model).rawValue
                    } else if let ds = group.deepSeekAccount {
                        targetID = BuiltInAISelectionTarget.deepSeekModel(accountID: ds.id, model: model).rawValue
                    } else {
                        continue
                    }
                    appendItem(id: targetID, title: model, subtitle: group.title, group: group.title)
                }
            }

            // 2. OpenAI / Codex 官方账号（优先使用 CodexTextBridge 在线拉取目录，未完成时回退本地官方目录）
            let officialCodex = OfficialModelCatalog.codexModels()
            for account in CodexAccountStore.shared.profiles where account.accountID != nil {
                var models = cache.codexModels[account.id] ?? officialCodex
                if case let .codex(aid, m) = selectedTarget, aid == account.id, !models.contains(m) {
                    models.insert(m, at: 0)
                }
                let groupTitle = "OpenAI · \(account.displayTitle)"
                for model in models {
                    let id = BuiltInAISelectionTarget.codex(accountID: account.id, model: model).rawValue
                    appendItem(id: id, title: model, subtitle: account.displayTitle, group: groupTitle)
                }
            }

            // 3. Google / Gemini 官方账号（在线拉取 generativelanguage 模型列表，不编造固定列表）
            for account in GeminiAccountStore.shared.profiles {
                var models = cache.geminiModels[account.id] ?? []
                if case let .gemini(aid, m) = selectedTarget, aid == account.id, !models.contains(m) {
                    models.insert(m, at: 0)
                }
                guard !models.isEmpty else { continue }
                let groupTitle = "Gemini · \(account.primaryDisplayTitle)"
                for model in models {
                    let id = BuiltInAISelectionTarget.gemini(accountID: account.id, model: model).rawValue
                    appendItem(id: id, title: model, subtitle: account.primaryDisplayTitle, group: groupTitle)
                }
            }

            // 4. WorkBuddy 账号（在线拉取 /console/enterprises/<scope>/models）
            for account in WorkBuddyAccountStore.shared.profiles {
                var models = cache.workBuddyModels[account.id] ?? []
                if case let .workbuddy(aid, m) = selectedTarget, aid == account.id, !models.contains(m) {
                    models.insert(m, at: 0)
                }
                guard !models.isEmpty else { continue }
                let groupTitle = "WorkBuddy · \(account.displayTitle)"
                for model in models {
                    let id = BuiltInAISelectionTarget.workbuddy(accountID: account.id, model: model).rawValue
                    appendItem(id: id, title: model, subtitle: account.displayTitle, group: groupTitle)
                }
            }

            let payload: [String: Any] = [
                "selection": selection,
                "items": items,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        case "listPaletteItems":
            let items: [[String: String]] = AIProviderStore.shared.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.title,
                    "subtitle": "\(profile.client.title) · \(profile.model)",
                ]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: items),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        case "switchPaletteItem", "switchAIProfile":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawID = obj["id"] as? String,
                  let uuid = UUID(uuidString: rawID) else { return nil }
            Task { @MainActor in
                _ = await AIModelSwitcherViewModel.shared.switchProfile(id: uuid)
            }
            return "{\"ok\":true}"
        case "switchCodexAccount":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawID = obj["id"] as? String,
                  let uuid = UUID(uuidString: rawID) else { return nil }
            Task { @MainActor in
                _ = await CodexAccountViewModel.shared.requestSwitch(id: uuid)
            }
            return "{\"ok\":true}"
        case "switchGeminiAccount":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawID = obj["id"] as? String,
                  let uuid = UUID(uuidString: rawID) else { return nil }
            if GeminiAccountViewModel.shared.requiresAntigravityLogin(id: uuid) {
                PluginHostBridge.openSettings(tab: "aiAccounts")
                return "{\"ok\":false,\"requiresLogin\":true}"
            }
            Task { @MainActor in
                _ = await GeminiAccountViewModel.shared.switchAccount(id: uuid)
            }
            return "{\"ok\":true}"
        case "syncAntigravity":
            Task { @MainActor in
                _ = await GeminiAccountViewModel.shared.syncExternalAntigravityAccount()
            }
            return "{\"ok\":true}"
        case "resumeProxyIfNeeded":
            AIModelSwitcherViewModel.shared.resumeProxyIfNeeded()
            return "{\"ok\":true}"
        case "listSubmenuData":
            let store = AIProviderStore.shared
            let codexStore = CodexAccountStore.shared
            let geminiVM = GeminiAccountViewModel.shared
            let clients: [[String: Any]] = AIClient.allCases.map { client in
                let activeID = store.activeID(for: client)?.uuidString ?? ""
                let profiles = store.profiles.filter { $0.client == client }.map { profile -> [String: Any] in
                    [
                        "id": profile.id.uuidString,
                        "title": profile.title,
                        "model": profile.model,
                        "isActive": profile.id.uuidString == activeID,
                    ]
                }
                return [
                    "client": client.rawValue,
                    "title": client.title,
                    "profiles": profiles,
                ]
            }
            let codexAccounts: [[String: Any]] = codexStore.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.displayTitle,
                    "isActive": codexStore.activeAccountID == profile.id,
                    "isPending": codexStore.pendingAccountID == profile.id,
                ]
            }
            let geminiAccounts: [[String: Any]] = geminiVM.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.primaryDisplayTitle,
                    "isActive": geminiVM.activeAccountID == profile.id,
                ]
            }
            let payload: [String: Any] = [
                "clients": clients,
                "codexAccounts": codexAccounts,
                "geminiAccounts": geminiAccounts,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        default:
            return nil
        }
    }

    @MainActor
    public func completeAIAsync(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) {
        let resolvedSelection = selection.isEmpty
            ? (UserDefaults.standard.string(forKey: ConfiguredAITranslationService.selectionKey) ?? "")
            : selection
        var images: [AIImageAttachment] = []
        if let attachmentsJSON, let data = attachmentsJSON.data(using: .utf8) {
            if let decoded = try? JSONDecoder().decode([AIImageAttachment].self, from: data) {
                images = decoded
            } else if let rawItems = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for item in rawItems {
                    if let name = item["name"] as? String,
                       let b64 = item["base64"] as? String,
                       let rawData = Data(base64Encoded: b64) {
                        let mime = item["mimeType"] as? String ?? "image/png"
                        images.append(AIImageAttachment(id: UUID(), name: name, data: rawData, mimeType: mime))
                    }
                }
            }
        }
        Task.detached(priority: .userInitiated) {
            do {
                let result = try await ConfiguredAISelectionService(selection: resolvedSelection)
                    .complete(prompt: prompt, images: images)
                completion(result, nil)
            } catch {
                completion(nil, error.localizedDescription)
            }
        }
    }
}

/// 按需异步拉取并短时缓存各供应商/官方账号的真实模型目录（带 TTL 与并发去重）。
@MainActor
final class AIHubModelCatalogCache {
    static let shared = AIHubModelCatalogCache()

    private(set) var supplierModels: [String: [String]] = [:]
    private(set) var codexModels: [UUID: [String]] = [:]
    private(set) var workBuddyModels: [UUID: [String]] = [:]
    private(set) var geminiModels: [UUID: [String]] = [:]

    private var lastRefreshAt: Date?
    private var refreshTask: Task<Void, Never>?
    private let ttl: TimeInterval = 300

    func refreshIfNeeded(force: Bool = false) {
        guard refreshTask == nil else { return }
        if !force, let lastRefreshAt, Date().timeIntervalSince(lastRefreshAt) < ttl {
            return
        }

        let supplierGroups = AIModelSwitcherViewModel.shared.customSupplierGroups
        let codexAccounts = CodexAccountStore.shared.profiles.filter { $0.accountID != nil }
        let workBuddyAccounts = WorkBuddyAccountStore.shared.profiles
        let geminiAccounts = GeminiAccountStore.shared.profiles

        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.lastRefreshAt = Date()
                self.refreshTask = nil
            }

            await withTaskGroup(of: Void.self) { group in
                for supplier in supplierGroups {
                    group.addTask {
                        let fetched = await Self.fetchSupplierModels(for: supplier)
                        await MainActor.run {
                            if !fetched.isEmpty {
                                self.supplierModels[supplier.id] = fetched
                            }
                        }
                    }
                }
                for account in codexAccounts {
                    group.addTask {
                        if let loaded = try? await CodexTextBridge.models(accountID: account.id), !loaded.isEmpty {
                            let ids = loaded.map(\.id)
                            await MainActor.run {
                                self.codexModels[account.id] = ids
                            }
                        }
                    }
                }
                for account in workBuddyAccounts {
                    group.addTask {
                        let fetched = await Self.fetchWorkBuddyModels(for: account)
                        await MainActor.run {
                            if !fetched.isEmpty {
                                self.workBuddyModels[account.id] = fetched
                            }
                        }
                    }
                }
                for account in geminiAccounts {
                    group.addTask {
                        let fetched = await Self.fetchGeminiModels(for: account)
                        await MainActor.run {
                            if !fetched.isEmpty {
                                self.geminiModels[account.id] = fetched
                            }
                        }
                    }
                }
            }
        }
    }

    private nonisolated static func fetchSupplierModels(
        for group: AIModelSwitcherViewModel.ReusableAPISupplierGroup
    ) async -> [String] {
        do {
            let baseURL: String
            let format: AIUpstreamAPIFormat
            let keyField: ClaudeAPIKeyField
            let apiKey: String
            let customUA: String?
            let headersJSON: String?

            if let rep = group.representative {
                baseURL = rep.baseURL
                format = rep.apiFormat ?? .defaultValue(for: rep.client)
                keyField = rep.claudeAPIKeyField
                apiKey = try SQLiteAIProviderSecretVault().load(for: rep.id)
                customUA = rep.customUserAgent
                headersJSON = rep.requestHeaderOverridesJSON
            } else if let ds = group.deepSeekAccount {
                baseURL = "https://api.deepseek.com/v1"
                format = .openAIChat
                keyField = .authToken
                apiKey = try SQLiteDeepSeekCredentialVault().load(for: ds.id)
                customUA = nil
                headersJSON = nil
            } else {
                return []
            }

            guard let url = AIEndpointResolver.catalogURL(baseURL: baseURL, format: format) else { return [] }
            let fetched = try await AIModelCatalogService().fetch(
                url: url,
                format: format,
                keyField: keyField,
                key: apiKey,
                userAgent: customUA ?? "",
                headersJSON: headersJSON ?? ""
            )
            let identity = [group.presetID ?? "", group.host, group.title].joined(separator: " ").lowercased()
            let isDeepSeek = identity.contains("deepseek")
            var result: [String] = []
            for raw in fetched {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleaned = isDeepSeek ? trimmed.replacingOccurrences(of: "[1M]", with: "") : trimmed
                if !cleaned.isEmpty, !result.contains(cleaned) {
                    result.append(cleaned)
                }
            }
            return result
        } catch {
            return []
        }
    }

    private nonisolated static func fetchWorkBuddyModels(for account: WorkBuddyAccountProfile) async -> [String] {
        guard let cred = try? SQLiteWorkBuddyCredentialVault().load(for: account.id) else { return [] }
        let scope = account.enterpriseId?.isEmpty == false ? account.enterpriseId! : "personal"
        let base = cred.baseURL.hasSuffix("/") ? String(cred.baseURL.dropLast()) : cred.baseURL
        guard let url = URL(string: "\(base)/console/enterprises/\(scope)/models") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(WorkBuddyDeviceAuthService.browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("Bearer \(cred.token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let rawModels = (root["models"] as? [[String: Any]])
            ?? ((root["data"] as? [String: Any])?["models"] as? [[String: Any]])
            ?? []
        return rawModels.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
    }

    private nonisolated static func fetchGeminiModels(for account: GeminiAccountProfile) async -> [String] {
        let accessToken: String
        if let oauth = try? SQLiteGeminiCredentialVault().load(for: account.id), !oauth.accessToken.isEmpty {
            accessToken = oauth.accessToken
        } else if let agyHome = account.agyHomePath, !agyHome.isEmpty,
                  let rawToken = AntigravityCLIService.readKeychainToken(homeDirectory: agyHome),
                  let extracted = AntigravityKeychainTokenStore.accessToken(from: rawToken), !extracted.isEmpty {
            accessToken = extracted
        } else {
            return []
        }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else {
            return []
        }
        var result: [String] = []
        for entry in models {
            guard let methods = entry["supportedGenerationMethods"] as? [String],
                  methods.contains("generateContent"),
                  let rawName = entry["name"] as? String else {
                continue
            }
            let id = rawName.hasPrefix("models/") ? String(rawName.dropFirst("models/".count)) : rawName
            if !id.isEmpty, !result.contains(id) {
                result.append(id)
                if result.count >= 20 { break }
            }
        }
        return result
    }
}
