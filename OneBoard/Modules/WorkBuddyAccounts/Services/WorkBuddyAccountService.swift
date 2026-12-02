import Foundation

@MainActor
final class WorkBuddyAccountService {
    private let store: WorkBuddyAccountStore
    private let vault: WorkBuddyCredentialVaulting
    private let checkinService: WorkBuddyCheckinProviding
    private let quotaService: WorkBuddyQuotaProviding
    private let deviceAuth: WorkBuddyDeviceAuthProviding
    private let lifecycle: DesktopApplicationLifecycleControlling
    private let now: () -> Date

    init(
        store: WorkBuddyAccountStore = .shared,
        vault: WorkBuddyCredentialVaulting = SQLiteWorkBuddyCredentialVault(),
        checkinService: WorkBuddyCheckinProviding = WorkBuddyCheckinService(),
        quotaService: WorkBuddyQuotaProviding = WorkBuddyQuotaService(),
        deviceAuth: WorkBuddyDeviceAuthProviding = WorkBuddyDeviceAuthService(),
        lifecycle: DesktopApplicationLifecycleControlling? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.vault = vault
        self.checkinService = checkinService
        self.quotaService = quotaService
        self.deviceAuth = deviceAuth
        self.lifecycle = lifecycle ?? SystemDesktopApplicationLifecycleController(
            bundleIdentifier: Constants.workBuddyDesktopBundleIdentifier,
            displayName: "WorkBuddy"
        )
        self.now = now
    }

    /// 网页授权登录：拿 state → 打开官方登录页 → 轮询换 token → 拉取账号信息与额度 → 保存。
    func beginDeviceLogin() async throws -> WorkBuddyDeviceAuthSession {
        try await deviceAuth.beginLogin()
    }

    @discardableResult
    func completeDeviceLogin(
        session: WorkBuddyDeviceAuthSession,
        title: String = "",
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> WorkBuddyAccountProfile {
        let authResult = try await deviceAuth.waitForAuthResult(
            state: session.state,
            isCancelled: isCancelled,
            onProgress: onProgress
        )
        let info = await deviceAuth.fetchAccountInfo(accessToken: authResult.accessToken, state: session.state)
        let resolvedUID = WorkBuddyAccountProfile.clean(info?.uid ?? authResult.uid)
        let resolvedEmail = WorkBuddyAccountProfile.clean(info?.email)
        let resolvedEnterpriseId = WorkBuddyAccountProfile.clean(info?.enterpriseId)
        let resolvedEnterpriseName = WorkBuddyAccountProfile.clean(info?.enterpriseName)
        let credential = WorkBuddyCredential(
            token: authResult.accessToken,
            baseURL: WorkBuddyCredential.defaultBaseURL,
            cookie: nil,
            refreshToken: authResult.refreshToken,
            expiresAt: authResult.expiresAt,
            uid: resolvedUID,
            enterpriseId: resolvedEnterpriseId
        )
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = info?.nickname
            ?? resolvedEmail
            ?? resolvedUID
            ?? L10n.format("WorkBuddy 账号 %@", String(profiles.count + 1))
        let resolvedTitle = cleanTitle.isEmpty ? fallbackTitle : cleanTitle
        return try await saveOrUpdateAccount(
            title: resolvedTitle,
            email: resolvedEmail,
            avatarURL: info?.avatarURL,
            uid: resolvedUID,
            enterpriseId: resolvedEnterpriseId,
            enterpriseName: resolvedEnterpriseName,
            credential: credential
        )
    }

    /// 从本机 WorkBuddy Desktop `state.vscdb` 导入当前已登录账号。
    @discardableResult
    func importLocalDesktopAccount() async throws -> WorkBuddyAccountProfile {
        guard let imported = WorkBuddyDeviceAuthService.importFromLocalDesktop() else {
            throw WorkBuddyAccountError.credentialMissing
        }
        let info = await deviceAuth.fetchAccountInfo(accessToken: imported.token, state: nil)
        let resolvedUID = WorkBuddyAccountProfile.clean(info?.uid ?? imported.uid)
        let resolvedEmail = WorkBuddyAccountProfile.clean(info?.email)
        let resolvedEnterpriseId = WorkBuddyAccountProfile.clean(info?.enterpriseId)
        let resolvedEnterpriseName = WorkBuddyAccountProfile.clean(info?.enterpriseName)
        let credential = WorkBuddyCredential(
            token: imported.token,
            baseURL: WorkBuddyCredential.defaultBaseURL,
            cookie: nil,
            uid: resolvedUID,
            enterpriseId: resolvedEnterpriseId
        )
        let resolvedTitle = resolvedEmail ?? info?.nickname ?? L10n.tr("本机 WorkBuddy")
        return try await saveOrUpdateAccount(
            title: resolvedTitle,
            email: resolvedEmail,
            avatarURL: info?.avatarURL,
            uid: resolvedUID,
            enterpriseId: resolvedEnterpriseId,
            enterpriseName: resolvedEnterpriseName,
            credential: credential
        )
    }

    private func saveOrUpdateAccount(
        title: String,
        email: String?,
        avatarURL: String? = nil,
        uid: String?,
        enterpriseId: String?,
        enterpriseName: String?,
        credential: WorkBuddyCredential
    ) async throws -> WorkBuddyAccountProfile {
        async let statusTask = try? checkinService.fetchCheckinStatus(credential: credential)
        async let quotaTask = try? quotaService.fetchQuota(credential: credential, enterpriseId: enterpriseId)
        let status = await statusTask
        let quota = await quotaTask

        if var existing = findExistingAccount(uid: uid, email: email) {
            if !title.isEmpty, (existing.title.isEmpty || existing.title == existing.uid) {
                existing.title = title
            }
            if let email, !email.isEmpty { existing.email = email }
            if let avatarURL, !avatarURL.isEmpty { existing.avatarURL = avatarURL }
            if let uid, !uid.isEmpty { existing.uid = uid }
            if let enterpriseId, !enterpriseId.isEmpty { existing.enterpriseId = enterpriseId }
            if let enterpriseName, !enterpriseName.isEmpty { existing.enterpriseName = enterpriseName }
            if let quota {
                existing.quotaSnapshot = quota
                existing.planName = quota.paymentType ?? quota.primaryPackage?.packageName ?? existing.planName
            }
            if let status { existing.checkinStatus = status }
            existing.statusError = nil
            existing.updatedAt = now()
            try vault.save(credential, for: existing.id)
            store.update(existing)
            return existing
        }

        let profile = WorkBuddyAccountProfile(
            title: title,
            email: email,
            avatarURL: avatarURL,
            uid: uid,
            planName: quota?.paymentType ?? quota?.primaryPackage?.packageName,
            enterpriseId: enterpriseId,
            enterpriseName: enterpriseName,
            checkinStatus: status,
            quotaSnapshot: quota,
            createdAt: now(),
            updatedAt: now()
        )
        try vault.save(credential, for: profile.id)
        store.add(profile)
        if store.activeAccountID == nil {
            store.activeAccountID = profile.id
        }
        return profile
    }

    private func findExistingAccount(uid: String?, email: String?) -> WorkBuddyAccountProfile? {
        if let uid, !uid.isEmpty,
           let matched = profiles.first(where: { $0.uid == uid }) {
            return matched
        }
        if let email, !email.isEmpty,
           let matched = profiles.first(where: { ($0.email ?? "").caseInsensitiveCompare(email) == .orderedSame }) {
            return matched
        }
        return nil
    }

    var profiles: [WorkBuddyAccountProfile] { store.profiles }
    var activeAccountID: UUID? { store.activeAccountID }
    var autoCheckinEnabled: Bool {
        get { store.autoCheckinEnabled }
        set { store.autoCheckinEnabled = newValue }
    }

    func reorderAccounts(_ ids: [UUID]) {
        let current = profiles
        guard ids.count == current.count, Set(ids) == Set(current.map(\.id)) else { return }
        store.profiles = ids.compactMap { id in current.first { $0.id == id } }
    }

    @discardableResult
    func addAccount(
        title: String,
        credentialInput: String,
        baseURL: String = "https://www.workbuddy.cn"
    ) async throws -> WorkBuddyAccountProfile {
        let credential = try parseCredential(input: credentialInput, baseURL: baseURL)
        let status = try? await checkinService.fetchCheckinStatus(credential: credential)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty
            ? L10n.format("WorkBuddy 账号 %@", String(profiles.count + 1))
            : cleanTitle
        let profile = WorkBuddyAccountProfile(
            title: resolvedTitle,
            checkinStatus: status,
            createdAt: now(),
            updatedAt: now()
        )
        try vault.save(credential, for: profile.id)
        store.add(profile)
        if store.activeAccountID == nil {
            store.activeAccountID = profile.id
        }
        return profile
    }

    func updateProfile(id: UUID, title: String) throws {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw WorkBuddyAccountError.accountNotFound
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            profile.title = trimmed
        }
        profile.updatedAt = now()
        store.update(profile)
    }

    func deleteAccount(id: UUID) throws {
        guard profiles.contains(where: { $0.id == id }) else {
            throw WorkBuddyAccountError.accountNotFound
        }
        try? vault.delete(for: id)
        store.delete(id: id)
    }

    func switchAccount(id: UUID) async throws {
        guard profiles.contains(where: { $0.id == id }) else {
            throw WorkBuddyAccountError.accountNotFound
        }
        _ = try vault.load(for: id)
        let wasRunning = lifecycle.isRunning
        if wasRunning {
            try await lifecycle.closeAndWait()
        }
        store.activeAccountID = id
        if wasRunning {
            try? await lifecycle.launch()
        }
    }

    @discardableResult
    func refreshCheckinStatus(id: UUID) async throws -> WorkBuddyAccountProfile {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw WorkBuddyAccountError.accountNotFound
        }
        var credential = try vault.load(for: id)
        if let refreshToken = credential.refreshToken,
           let expiresAt = credential.expiresAt,
           expiresAt <= now().addingTimeInterval(300),
           let refreshed = try? await deviceAuth.refreshAccessToken(refreshToken) {
            credential.token = refreshed.accessToken
            credential.refreshToken = refreshed.refreshToken ?? refreshToken
            credential.expiresAt = refreshed.expiresAt
            try? vault.save(credential, for: id)
        }
        do {
            let enterpriseId = profile.enterpriseId
            let activeCredential = credential
            async let statusTask = checkinService.fetchCheckinStatus(credential: activeCredential)
            async let quotaTask = try? quotaService.fetchQuota(credential: activeCredential, enterpriseId: enterpriseId)
            let status = try await statusTask
            let quota = await quotaTask
            profile.checkinStatus = status
            if let quota {
                profile.quotaSnapshot = quota
                profile.planName = quota.paymentType ?? quota.primaryPackage?.packageName ?? profile.planName
            }
            profile.statusError = nil
            profile.updatedAt = now()
            store.update(profile)
            return profile
        } catch {
            if let quota = try? await quotaService.fetchQuota(credential: credential, enterpriseId: profile.enterpriseId) {
                profile.quotaSnapshot = quota
                profile.planName = quota.paymentType ?? quota.primaryPackage?.packageName ?? profile.planName
                profile.statusError = nil
                profile.updatedAt = now()
                store.update(profile)
                return profile
            }
            profile.statusError = error.localizedDescription
            store.update(profile)
            throw error
        }
    }

    @discardableResult
    func refreshQuota(id: UUID) async throws -> WorkBuddyAccountProfile {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw WorkBuddyAccountError.accountNotFound
        }
        let credential = try vault.load(for: id)
        do {
            let quota = try await quotaService.fetchQuota(credential: credential, enterpriseId: profile.enterpriseId)
            profile.quotaSnapshot = quota
            profile.planName = quota.paymentType ?? quota.primaryPackage?.packageName ?? profile.planName
            profile.statusError = nil
            profile.updatedAt = now()
            store.update(profile)
            return profile
        } catch {
            profile.statusError = error.localizedDescription
            store.update(profile)
            throw error
        }
    }

    @discardableResult
    func performCheckin(id: UUID) async throws -> WorkBuddyAccountProfile {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw WorkBuddyAccountError.accountNotFound
        }
        let credential = try vault.load(for: id)
        do {
            let status = try await checkinService.claimDailyCheckin(credential: credential)
            profile.checkinStatus = status
            profile.statusError = nil
            profile.updatedAt = now()
            store.update(profile)
            return profile
        } catch {
            profile.statusError = error.localizedDescription
            store.update(profile)
            throw error
        }
    }

    private func parseCredential(input: String, baseURL: String) throws -> WorkBuddyCredential {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WorkBuddyAccountError.emptyCredential
        }
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let token = (json["token"] as? String)
                ?? (json["accessToken"] as? String)
                ?? (json["access_token"] as? String)
                ?? ""
            let cookie = json["cookie"] as? String
            let customBase = (json["baseURL"] as? String) ?? baseURL
            guard !token.isEmpty || !(cookie ?? "").isEmpty else {
                throw WorkBuddyAccountError.emptyCredential
            }
            return WorkBuddyCredential(token: token, baseURL: customBase, cookie: cookie)
        }
        if trimmed.contains("=") && trimmed.contains(";") {
            return WorkBuddyCredential(token: "", baseURL: baseURL, cookie: trimmed)
        }
        return WorkBuddyCredential(token: trimmed, baseURL: baseURL)
    }
}
