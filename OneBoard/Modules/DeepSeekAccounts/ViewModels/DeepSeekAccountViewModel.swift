import Foundation

@MainActor
final class DeepSeekAccountViewModel: ObservableObject {
    static let shared = DeepSeekAccountViewModel(startsAutomaticStatusRefresh: true)

    @Published private(set) var profiles: [DeepSeekAccountProfile] = []
    @Published private(set) var refreshingAccountIDs: Set<UUID> = []
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let store: DeepSeekAccountStoring
    private let vault: DeepSeekCredentialVaulting
    private let balanceService: DeepSeekBalanceProviding
    private let importableKeys: @MainActor () -> [(title: String, key: String)]
    private var backgroundTask: Task<Void, Never>?
    private var statusRefreshTask: Task<Void, Never>?

    init(
        store: DeepSeekAccountStoring? = nil,
        vault: DeepSeekCredentialVaulting = SQLiteDeepSeekCredentialVault(),
        balanceService: DeepSeekBalanceProviding = DeepSeekBalanceService(),
        importableKeys: (@MainActor () -> [(title: String, key: String)])? = nil,
        startsAutomaticStatusRefresh: Bool = false
    ) {
        self.store = store ?? DeepSeekAccountStore.shared
        self.vault = vault
        self.balanceService = balanceService
        self.importableKeys = importableKeys ?? Self.aiModelDeepSeekKeys
        profiles = self.store.profiles
        if startsAutomaticStatusRefresh {
            statusRefreshTask = Task { [weak self] in
                await self?.runAccountStatusRefreshLoop()
            }
        }
    }

    func refreshState() {
        profiles = store.profiles
        if NSClassFromString("XCTestCase") == nil {
            WidgetSnapshotPublisher.shared.publishQuotas()
        }
    }

    func apiKey(for id: UUID) -> String? {
        try? vault.load(for: id)
    }

    // MARK: - CRUD

    @discardableResult
    func addAccount(title: String, apiKey: String) async -> Bool {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { errorMessage = DeepSeekAccountError.emptyAPIKey.localizedDescription; return false }
        let existingKeys = Set(store.profiles.compactMap { try? vault.load(for: $0.id) })
        guard !existingKeys.contains(key) else {
            errorMessage = L10n.tr("该 API Key 已存在，请直接使用现有 DeepSeek 账号。")
            return false
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = DeepSeekAccountProfile(
            title: cleanTitle.isEmpty ? L10n.format("DeepSeek %@", String(store.profiles.count + 1)) : cleanTitle,
            maskedKey: DeepSeekAccountProfile.mask(apiKey: key)
        )
        do {
            try vault.save(key, for: profile.id)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        store.profiles = store.profiles + [profile]
        errorMessage = nil
        statusMessage = L10n.format("已添加 %@", profile.title)
        refreshState()
        await refreshAccountStatus(id: profile.id)
        return true
    }

    func updateAccount(id: UUID, title: String, apiKey: String?) async {
        var all = store.profiles
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        errorMessage = nil
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty { all[index].title = cleanTitle }
        var keyChanged = false
        if let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
            let duplicate = store.profiles.contains { other in
                other.id != id && (try? vault.load(for: other.id)) == apiKey
            }
            guard !duplicate else {
                errorMessage = L10n.tr("该 API Key 已存在，请直接使用现有 DeepSeek 账号。")
                return
            }
            do {
                try vault.save(apiKey, for: id)
                all[index].maskedKey = DeepSeekAccountProfile.mask(apiKey: apiKey)
                keyChanged = true
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        all[index].updatedAt = Date()
        store.profiles = all
        refreshState()
        if keyChanged { await refreshAccountStatus(id: id) }
    }

    func deleteAccount(id: UUID) {
        try? vault.delete(for: id)
        store.profiles = store.profiles.filter { $0.id != id }
        statusMessage = L10n.tr("已删除 DeepSeek 账号")
        refreshState()
    }

    func reorderAccounts(_ ids: [UUID]) {
        let current = store.profiles
        guard ids.count == current.count, Set(ids) == Set(current.map(\.id)) else { return }
        store.profiles = ids.compactMap { id in current.first { $0.id == id } }
        refreshState()
    }

    // MARK: - 余额

    func refreshAccountStatus(id: UUID) async {
        guard refreshingAccountIDs.insert(id).inserted else { return }
        defer { refreshingAccountIDs.remove(id); refreshState() }
        let result: Result<DeepSeekBalanceSnapshot, Error>
        do {
            let key = try vault.load(for: id)
            result = .success(try await balanceService.fetchBalance(apiKey: key))
        } catch is CancellationError {
            return
        } catch {
            result = .failure(error)
        }
        var all = store.profiles
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        switch result {
        case .success(let snapshot):
            all[index].status = snapshot
            all[index].statusError = nil
        case .failure(let error):
            all[index].statusError = error.localizedDescription
        }
        store.profiles = all
    }

    func refreshAllAccountStatuses() async {
        for profile in store.profiles {
            guard !Task.isCancelled else { break }
            await refreshAccountStatus(id: profile.id)
        }
    }

    func refreshStatusesInBackground() {
        guard backgroundTask == nil else { return }
        backgroundTask = Task { [weak self] in
            await self?.refreshAllAccountStatuses()
            self?.backgroundTask = nil
        }
    }

    /// 余额变化后由 `refreshState` 写入小组件快照；应用启动后每 15 分钟自动刷新一次，
    /// 不再依赖用户打开 DeepSeek 设置页。
    private func runAccountStatusRefreshLoop() async {
        while !Task.isCancelled {
            await refreshAllAccountStatuses()
            try? await Task.sleep(for: .seconds(900))
        }
    }

    deinit {
        statusRefreshTask?.cancel()
        backgroundTask?.cancel()
    }

    // MARK: - 从 AI 模型导入

    var hasImportableAIModelKeys: Bool { !pendingImports().isEmpty }

    @discardableResult
    func syncFromAIModelsIfNeeded() async -> Int {
        let pending = pendingImports()
        guard !pending.isEmpty else { return 0 }
        var count = 0
        for item in pending where await addAccount(title: item.title, apiKey: item.key) {
            count += 1
        }
        return count
    }

    @discardableResult
    func importFromAIModels() async -> Int {
        let pending = pendingImports()
        var count = 0
        for item in pending where await addAccount(title: item.title, apiKey: item.key) {
            count += 1
        }
        statusMessage = count > 0
            ? L10n.format("已从 AI 模型导入 %@ 个 DeepSeek 账号", String(count))
            : L10n.tr("没有可导入的新 DeepSeek Key")
        return count
    }

    private func pendingImports() -> [(title: String, key: String)] {
        let existing = Set(store.profiles.compactMap { try? vault.load(for: $0.id) })
        var seen = existing
        return importableKeys().filter { seen.insert($0.key).inserted }
    }

    private static func aiModelDeepSeekKeys() -> [(title: String, key: String)] {
        let vault = SQLiteAIProviderSecretVault()
        return AIProviderStore.shared.profiles.compactMap { profile in
            let host = URLComponents(string: profile.baseURL)?.host?.lowercased() ?? ""
            guard host == "api.deepseek.com" || profile.quotaAPI == .deepseek,
                  let key = try? vault.load(for: profile.id), !key.isEmpty else { return nil }
            return (profile.title, key)
        }
    }
}
