import Foundation

@MainActor
final class CodexAccountService {
    private let store: CodexAccountStore
    private let vault: CodexAuthCacheVaulting
    private let authCacheFile: CodexAuthCacheFileHandling
    private let applicationLifecycle: CodexApplicationLifecycleControlling
    private let statusProvider: CodexAccountStatusProviding
    private let now: () -> Date

    init(
        store: CodexAccountStore = .shared,
        vault: CodexAuthCacheVaulting = SQLiteCodexAuthCacheVault(),
        authCacheFile: CodexAuthCacheFileHandling = CodexAuthCredentialStore(),
        applicationLifecycle: CodexApplicationLifecycleControlling? = nil,
        statusProvider: CodexAccountStatusProviding = CodexAccountStatusService(),
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.vault = vault
        self.authCacheFile = authCacheFile
        self.applicationLifecycle = applicationLifecycle ?? SystemCodexApplicationLifecycleController()
        self.statusProvider = statusProvider
        self.now = now
        // 旧版本可能留下“等待手动退出”状态；新流程不在跨启动间恢复进程操作。
        store.pendingAccountID = nil
    }

    var profiles: [CodexAccountProfile] { store.profiles }
    var activeAccountID: UUID? {
        // Codex 自身也能切换工作区，当前标记不能只信上次保存的 UUID。
        guard let data = try? authCacheFile.read() else { return store.activeAccountID }
        let identity = CodexCredentialIdentity(data)
        guard identity.accountID != nil else { return store.activeAccountID }
        return profiles.first { profile in
            let workspace = CodexCredentialIdentity.clean(profile.accountID)
                ?? (try? vault.load(for: profile.id)).flatMap { CodexCredentialIdentity($0).accountID }
            guard let workspace, workspace == identity.accountID else { return false }
            return identity.email == nil || identity.email == CodexCredentialIdentity.clean(profile.email)?.lowercased()
        }?.id
    }
    var pendingAccountID: UUID? { store.pendingAccountID }
    var isCodexRunning: Bool { applicationLifecycle.isRunning }
    var hasCurrentAuthCache: Bool { authCacheFile.exists }

    func reorderAccounts(_ ids: [UUID]) {
        let current = profiles
        guard ids.count == current.count, Set(ids) == Set(current.map(\.id)) else { return }
        store.profiles = ids.compactMap { id in current.first { $0.id == id } }
    }

    func moveAccount(_ sourceID: UUID, before targetID: UUID) {
        guard sourceID != targetID else { return }
        var ordered = profiles
        guard let sourceIndex = ordered.firstIndex(where: { $0.id == sourceID }) else { return }
        let item = ordered.remove(at: sourceIndex)
        guard let targetIndex = ordered.firstIndex(where: { $0.id == targetID }) else { return }
        ordered.insert(item, at: targetIndex)
        store.profiles = ordered
    }

    @discardableResult
    func saveAuthorizedAccount(requestedEmail: String? = nil, credential: CodexOAuthCredential) throws -> CodexAccountProfile {
        let actual = credential.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard actual.contains("@") else { throw CodexAccountError.oauthInvalidResponse }

        if let rawRequested = requestedEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawRequested.isEmpty {
            let expected = rawRequested.lowercased()
            guard expected.contains("@") else { throw CodexAccountError.invalidEmail }
            guard expected == actual else {
                throw CodexAccountError.oauthAccountMismatch(expected: expected, actual: actual)
            }
        }

        let workspaceID = CodexCredentialIdentity.clean(credential.accountID)
            ?? CodexCredentialIdentity(credential.authCache).accountID
        guard workspaceID != nil else { throw CodexAccountError.oauthInvalidResponse }
        let sameEmail = profiles.filter { CodexCredentialIdentity.clean($0.email)?.lowercased() == actual }
        // 旧记录缺少元数据时从其凭据恢复身份，不能仅凭邮箱覆盖未知工作区。
        let existingProfile = sameEmail.first { profile in
            let savedID = CodexCredentialIdentity.clean(profile.accountID)
                ?? (try? vault.load(for: profile.id)).flatMap { CodexCredentialIdentity($0).accountID }
            return workspaceID != nil && savedID == workspaceID
        }
        if var existing = existingProfile {
            try vault.save(credential.authCache, for: existing.id)
            existing.accountID = workspaceID
            existing.statusError = nil
            existing.planType = credential.planType
            existing.updatedAt = now()
            store.update(existing)
            return existing
        }

        var profile = CodexAccountProfile(
            title: credential.email,
            email: credential.email,
            accountID: workspaceID,
            planType: credential.planType,
            createdAt: now(),
            updatedAt: now()
        )
        try profile.validate()
        try vault.save(credential.authCache, for: profile.id)
        profile.updatedAt = now()
        store.add(profile)
        return profile
    }

    func updateProfile(id: UUID, title: String) throws {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw CodexAccountError.accountNotFound
        }
        profile.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        try profile.validate()
        profile.updatedAt = now()
        store.update(profile)
    }

    func refreshActiveAuthCache() throws {
        guard let activeID = activeAccountID,
              var profile = profiles.first(where: { $0.id == activeID }) else {
            throw CodexAccountError.authCacheNotSaved
        }
        let data = try authCacheFile.read()
        guard CodexCredentialIdentity(data).matches(profile) else { throw CodexAccountError.workspaceMismatch }
        try vault.save(data, for: activeID)
        profile.updatedAt = now()
        store.update(profile)
    }

    @discardableResult
    func refreshAccountStatus(id: UUID) async throws -> CodexAccountProfile {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw CodexAccountError.accountNotFound
        }
        let savedData = try vault.load(for: id)
        var data = savedData
        profile.accountID = CodexCredentialIdentity.clean(profile.accountID) ?? CodexCredentialIdentity(savedData).accountID
        // 当前账号以 Codex auth.json 为最新权威；读取后同步回 OneBoard SQLite，
        // 这样 Codex 自己完成过 token 轮换时不会继续使用旧 refresh token。
        let currentData = authCacheFile.exists ? try authCacheFile.read() : nil
        let isCurrentWorkspace = currentData.map {
            CodexCredentialIdentity($0).matches(profile) && (profile.accountID != nil || activeAccountID == id)
        } ?? false
        if isCurrentWorkspace, let currentData {
            try validateAuthCache(currentData)
            data = currentData
            if data != savedData {
                try vault.save(data, for: id)
                profile.updatedAt = now()
            }
        }
        let canRefreshCredential = !isCurrentWorkspace || !isCodexRunning

        do {
            let result = try await statusProvider.refreshStatus(
                authCache: data,
                accountID: profile.accountID,
                allowCredentialRefresh: canRefreshCredential
            )
            if let refreshed = result.refreshedAuthCache {
                guard CodexCredentialIdentity(refreshed).matches(profile) else { throw CodexAccountError.workspaceMismatch }
                try vault.save(refreshed, for: id)
                if isCurrentWorkspace, let current = try? authCacheFile.read(),
                   current == data {
                    try authCacheFile.replace(with: refreshed)
                }
                profile.updatedAt = now()
            }
            profile.workspaceName = result.workspaceName ?? profile.workspaceName
            profile.planType = result.planType ?? profile.planType
            profile.status = result.status
            profile.statusError = nil
            store.update(profile)
            return profile
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            profile.statusError = error.localizedDescription
            store.update(profile)
            throw error
        }
    }

    func deleteAccount(id: UUID) throws {
        guard profiles.contains(where: { $0.id == id }) else {
            throw CodexAccountError.accountNotFound
        }
        try vault.delete(for: id)
        store.delete(id: id)
    }

    func requestSwitch(to targetID: UUID) async throws -> CodexAccountSwitchOutcome {
        guard let target = profiles.first(where: { $0.id == targetID }) else {
            throw CodexAccountError.accountNotFound
        }
        if activeAccountID == targetID,
           let current = try? authCacheFile.read(), CodexCredentialIdentity(current).matches(target) {
            store.pendingAccountID = nil
            return .alreadyActive
        }

        // 关闭 Codex 前就加载并校验目标凭据，避免无效请求影响当前会话。
        let storedTargetData = try vault.load(for: targetID)
        try validateAuthCache(storedTargetData)
        guard CodexCredentialIdentity(storedTargetData).matches(target) else { throw CodexAccountError.workspaceMismatch }
        // 切换前自动续期目标凭据。此时目标账号尚未交给 Codex，不会与当前账号争用凭据。
        let targetData = try await statusProvider.prepareCredential(storedTargetData)
        try validateAuthCache(targetData)
        guard CodexCredentialIdentity(targetData).matches(target) else { throw CodexAccountError.workspaceMismatch }
        if targetData != storedTargetData {
            try vault.save(targetData, for: targetID)
            if var profile = profiles.first(where: { $0.id == targetID }) {
                profile.updatedAt = now()
                store.update(profile)
            }
        }
        store.pendingAccountID = targetID
        do {
            try await applicationLifecycle.closeAndWait()
            guard !isCodexRunning else {
                throw CodexAccountError.applicationCloseFailed
            }
            try performSwitch(to: targetID, targetData: targetData)
        } catch {
            store.pendingAccountID = nil
            throw error
        }
        try await applicationLifecycle.launch()
        return .switched
    }

    private func performSwitch(to targetID: UUID, targetData: Data) throws {
        if let activeID = activeAccountID {
            if authCacheFile.exists {
                let currentData = try authCacheFile.read()
                if let profile = profiles.first(where: { $0.id == activeID }),
                   CodexCredentialIdentity(currentData).matches(profile) {
                    try vault.save(currentData, for: activeID)
                }
            }
        }

        try authCacheFile.replace(with: targetData)
        store.activeAccountID = targetID
        store.pendingAccountID = nil

        if var profile = profiles.first(where: { $0.id == targetID }) {
            profile.updatedAt = now()
            store.update(profile)
        }
    }

    private func validateAuthCache(_ data: Data) throws {
        guard !data.isEmpty,
              (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            throw CodexAccountError.invalidAuthCache
        }
    }
}
