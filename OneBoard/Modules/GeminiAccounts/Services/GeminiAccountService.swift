import Foundation

enum ExternalAntigravitySyncResult: Equatable {
    case unchanged
    case activatedExisting(UUID, tokenUpdated: Bool)
    case importedNew(UUID)
}

enum ExternalAntigravityDesktopAlignment: Equatable {
    case noDesktopMatch
    case aligned(ExternalAntigravitySyncResult, keychainHomeToActivate: String?)
}

@MainActor
final class GeminiAccountService {
    private let store: GeminiAccountStore
    private let vault: GeminiCredentialVaulting
    private let antigravityTokenVault: AntigravityTokenVaulting
    private let cliFile: GeminiCLICredentialFileHandling
    private let statusProvider: GeminiAccountStatusProviding
    private let now: () -> Date
    private let modelConfigWriter: AIModelConfigurationWriting
    private let antigravityLifecycle: DesktopApplicationLifecycleControlling?
    private let antigravityCLI: AntigravityCLIProviding

    init(
        store: GeminiAccountStore = .shared,
        vault: GeminiCredentialVaulting = SQLiteGeminiCredentialVault(),
        antigravityTokenVault: AntigravityTokenVaulting = SQLiteAntigravityTokenVault(),
        cliFile: GeminiCLICredentialFileHandling = GeminiCLICredentialFile(),
        statusProvider: GeminiAccountStatusProviding = GeminiAccountStatusService(),
        now: @escaping () -> Date = Date.init,
        modelConfigWriter: AIModelConfigurationWriting = AIModelConfigurationWriter(),
        antigravityLifecycle: DesktopApplicationLifecycleControlling? = nil,
        antigravityCLI: AntigravityCLIProviding = AntigravityCLIService()
    ) {
        self.store = store
        self.vault = vault
        self.antigravityTokenVault = antigravityTokenVault
        self.cliFile = cliFile
        self.statusProvider = statusProvider
        self.now = now
        self.modelConfigWriter = modelConfigWriter
        self.antigravityLifecycle = antigravityLifecycle
        self.antigravityCLI = antigravityCLI
    }

    var profiles: [GeminiAccountProfile] { store.profiles }
    var hasLocalCLICredentials: Bool { cliFile.exists }

    var activeAccountID: UUID? {
        // 已选中的 Antigravity 隔离账号优先，避免被本机 Gemini CLI 凭据库反向覆盖。
        if let stored = store.activeAccountID,
           let storedProfile = profiles.first(where: { $0.id == stored }),
           storedProfile.agyHomePath != nil {
            return stored
        }
        if let local = try? cliFile.read(),
           let localEmail = local.emailFromIDToken?.lowercased(),
           let matched = profiles.first(where: { $0.agyHomePath == nil && $0.email.lowercased() == localEmail }) {
            return matched.id
        }
        return store.activeAccountID
    }

    func reorderAccounts(_ ids: [UUID]) {
        let current = profiles
        guard ids.count == current.count, Set(ids) == Set(current.map(\.id)) else { return }
        store.profiles = ids.compactMap { id in current.first { $0.id == id } }
    }

    @discardableResult
    func saveAuthorizedAccount(
        requestedEmail: String?,
        result: GeminiOAuthAuthorizationResult
    ) throws -> GeminiAccountProfile {
        let actual = result.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard actual.contains("@") else { throw GeminiAccountError.oauthInvalidResponse }

        if let requested = GeminiAccountProfile.clean(requestedEmail)?.lowercased() {
            guard requested.contains("@") else { throw GeminiAccountError.invalidEmail }
            guard requested == actual else {
                throw GeminiAccountError.oauthAccountMismatch(expected: requested, actual: actual)
            }
        }

        if var existing = profiles.first(where: { $0.email.lowercased() == actual }) {
            try vault.save(result.credential, for: existing.id)
            existing.statusError = nil
            existing.updatedAt = now()
            store.update(existing)
            return existing
        }

        var profile = GeminiAccountProfile(
            title: result.email,
            email: result.email,
            createdAt: now(),
            updatedAt: now()
        )
        try profile.validate()
        try vault.save(result.credential, for: profile.id)
        profile.updatedAt = now()
        store.add(profile)
        return profile
    }

    @discardableResult
    func importLocalCLIAccount() async throws -> GeminiAccountProfile {
        var credential = try cliFile.read()
        var email = credential.emailFromIDToken
        if email == nil {
            credential = try await statusProvider.prepareCredential(credential)
            if let tokenEmail = credential.emailFromIDToken {
                email = tokenEmail
            } else {
                email = try await statusProvider.fetchUserEmail(accessToken: credential.accessToken)
            }
        }
        guard let resolvedEmail = GeminiAccountProfile.clean(email) else {
            throw GeminiAccountError.oauthInvalidResponse
        }
        let profile = try saveAuthorizedAccount(
            requestedEmail: nil,
            result: GeminiOAuthAuthorizationResult(email: resolvedEmail, credential: credential)
        )
        store.activeAccountID = profile.id
        return profile
    }

    func updateProfile(id: UUID, title: String, projectID: String? = nil) throws {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw GeminiAccountError.accountNotFound
        }
        profile.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.projectID = GeminiAccountProfile.clean(projectID)
        try profile.validate()
        profile.updatedAt = now()
        store.update(profile)
    }

    func switchAccount(id: UUID) async throws {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw GeminiAccountError.accountNotFound
        }
        if profile.agyHomePath != nil {
            try await switchAntigravityAccount(profile)
            return
        }
        var credential = try vault.load(for: id)
        let prepared = try await statusProvider.prepareCredential(credential)
        if prepared != credential {
            credential = prepared
            try vault.save(credential, for: id)
            profile.updatedAt = now()
            store.update(profile)
        }
        try cliFile.replace(with: credential)
        store.activeAccountID = id
    }

    /// 参考 Codex 切换流程：备份当前凭据、关闭 Antigravity 客户端、原子替换本机 `antigravity-oauth-token` 并按需重启。
    private func switchAntigravityAccount(_ target: GeminiAccountProfile) async throws {
        let targetHome = target.agyHomePath?.trimmingCharacters(in: .whitespacesAndNewlines)
        // 隔离账号必须有独立 AGY 凭据；否则覆写钥匙串时只会失败，界面却已切到新账号。
        // 先尝试从当前共享钥匙串回填（旧版本漏存 token 的账号），再决定是否要求重新登录。
        if let targetHome, !targetHome.isEmpty {
            if AntigravityCLIService.readKeychainToken(homeDirectory: targetHome) == nil {
                _ = antigravityCLI.restoreCredentialFromCurrentKeychain(
                    homeDirectory: targetHome,
                    matchingEmail: target.email
                )
            }
            guard let storedToken = AntigravityCLIService.readKeychainToken(homeDirectory: targetHome) else {
                throw AntigravityCLIError.authenticationRequired
            }
            let expectedEmail = target.email.trimmingCharacters(in: .whitespacesAndNewlines)
            if !expectedEmail.isEmpty,
               let storedEmail = AntigravityKeychainTokenStore().email(from: storedToken),
               storedEmail.caseInsensitiveCompare(expectedEmail) != .orderedSame {
                throw AntigravityCLIError.sessionAccountMismatch(expected: expectedEmail, actual: storedEmail)
            }
        }

        let targetToken = (try? antigravityTokenVault.load(for: target.id))
            ?? AntigravityCLIService.readOAuthTokenData(homeDirectory: target.agyHomePath)

        if let currentID = store.activeAccountID,
           currentID != target.id,
           let currentLocalToken = AntigravityCLIService.readOAuthTokenData(homeDirectory: nil) {
            try? antigravityTokenVault.save(currentLocalToken, for: currentID)
        }

        let lifecycle: DesktopApplicationLifecycleControlling?
        if let injected = antigravityLifecycle {
            lifecycle = injected
        } else if NSClassFromString("XCTestCase") != nil {
            lifecycle = nil
        } else {
            lifecycle = SystemDesktopApplicationLifecycleController(
                bundleIdentifier: Constants.antigravityDesktopBundleIdentifier,
                displayName: "Antigravity"
            )
        }
        let wasRunning = lifecycle?.isRunning ?? false
        if wasRunning {
            try await lifecycle?.closeAndWait()
        }

        do {
            // 必须在重启 Antigravity 之前覆写系统钥匙串 token，否则重启后仍会读取旧账号登录态。
            if let targetHome, !targetHome.isEmpty {
                let holdSeconds: TimeInterval = wasRunning ? 8 : 0
                guard await antigravityCLI.activateAccountToken(homeDirectory: targetHome, holdSeconds: holdSeconds) else {
                    throw AntigravityCLIError.authenticationRequired
                }
            }

            if let targetToken {
                try? antigravityTokenVault.save(targetToken, for: target.id)
                try AntigravityCLIService.writeOAuthTokenData(targetToken, homeDirectory: nil)
            }

            try? modelConfigWriter.clearAntigravityCustomModel()
            store.activeAccountID = target.id
        } catch {
            if wasRunning {
                try? await lifecycle?.launch()
            }
            throw error
        }

        if wasRunning {
            try? await lifecycle?.launch()
        }
    }

    @discardableResult
    func refreshAccountStatus(id: UUID) async throws -> GeminiAccountProfile {
        guard var profile = profiles.first(where: { $0.id == id }) else {
            throw GeminiAccountError.accountNotFound
        }
        let savedCredential = try vault.load(for: id)
        var credential = savedCredential

        if let local = try? cliFile.read(),
           let localEmail = local.emailFromIDToken?.lowercased(),
           localEmail == profile.email.lowercased(),
           local.expiresAt > savedCredential.expiresAt {
            credential = local
            try vault.save(credential, for: id)
            profile.updatedAt = now()
        }

        do {
            let result = try await statusProvider.refreshStatus(
                credential: credential,
                cachedProjectID: profile.projectID
            )
            if let refreshed = result.refreshedCredential {
                try vault.save(refreshed, for: id)
                if activeAccountID == id, cliFile.exists {
                    try? cliFile.replace(with: refreshed)
                }
                profile.updatedAt = now()
            }
            profile.tierName = result.tierName ?? profile.tierName
            profile.projectID = result.projectID ?? profile.projectID
            if let warning = result.quotaWarning {
                if profile.status?.buckets.isEmpty ?? true {
                    profile.status = result.status
                }
                profile.statusError = warning
            } else {
                profile.status = result.status
                profile.statusError = nil
            }
            store.update(profile)
            return profile
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            profile.statusError = error.localizedDescription
            store.update(profile)
            throw error
        }
    }

    @discardableResult
    func saveAntigravityAccount(
        id: UUID,
        title: String,
        agyHomePath: String,
        snapshot: AntigravityQuotaSnapshot
    ) -> GeminiAccountProfile {
        let status = GeminiAccountStatusSnapshot(
            buckets: [],
            tierID: nil,
            tierName: nil,
            projectID: nil,
            fetchedAt: snapshot.fetchedAt,
            antigravityBuckets: snapshot.buckets
        )
        let resolvedEmail = GeminiAccountProfile.clean(snapshot.accountEmail) ?? ""
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)

        let matchedByID = profiles.first(where: { $0.id == id })
        let matchedByEmail = !resolvedEmail.isEmpty
            ? profiles.first(where: { !$0.email.isEmpty && $0.email.caseInsensitiveCompare(resolvedEmail) == .orderedSame })
            : nil
        if var existing = matchedByID ?? matchedByEmail {
            let matchedViaEmail = matchedByID == nil
            // 按 id 命中已有账号时只补空邮箱，不覆盖；按邮箱去重命中时保留原账号并同步新凭据。
            if existing.email.isEmpty, !resolvedEmail.isEmpty {
                existing.email = resolvedEmail
                if Self.isPlaceholderTitle(existing.title) {
                    existing.title = resolvedEmail
                }
            } else if !trimmedTitle.isEmpty, Self.isPlaceholderTitle(existing.title) {
                existing.title = trimmedTitle
            }
            if matchedViaEmail, let existingHome = existing.agyHomePath, !existingHome.isEmpty, !agyHomePath.isEmpty, existingHome != agyHomePath {
                if let newKeychainToken = AntigravityCLIService.readKeychainToken(homeDirectory: agyHomePath) {
                    try? AntigravityCLIService.writeKeychainToken(newKeychainToken, homeDirectory: existingHome)
                }
            } else {
                existing.agyHomePath = GeminiAccountProfile.cleanPreservingEmpty(agyHomePath)
            }
            existing.status = status
            existing.statusError = nil
            existing.updatedAt = now()
            store.update(existing)
            if let tokenData = AntigravityCLIService.readOAuthTokenData(homeDirectory: agyHomePath.isEmpty ? nil : agyHomePath) {
                try? antigravityTokenVault.save(tokenData, for: existing.id)
            }
            store.activeAccountID = existing.id
            return existing
        }

        let effectiveTitle = !resolvedEmail.isEmpty ? resolvedEmail : (trimmedTitle.isEmpty ? "Gemini" : trimmedTitle)
        let profile = GeminiAccountProfile(
            id: id,
            title: effectiveTitle,
            email: resolvedEmail,
            status: status,
            agyHomePath: agyHomePath,
            createdAt: now(),
            updatedAt: now()
        )
        store.add(profile)
        if let tokenData = AntigravityCLIService.readOAuthTokenData(homeDirectory: agyHomePath.isEmpty ? nil : agyHomePath) {
            try? antigravityTokenVault.save(tokenData, for: profile.id)
        }
        store.activeAccountID = profile.id
        return profile
    }

    func updateAntigravityAccountStatus(
        id: UUID,
        snapshot: AntigravityQuotaSnapshot?,
        error: String?
    ) {
        guard var profile = profiles.first(where: { $0.id == id }) else { return }
        if let snapshot {
            // 只补空邮箱，绝不覆盖已有邮箱：CLI 经共享钥匙串返回的邮箱可能属于另一个账号，
            // 覆盖会掩盖串号，让 A 的额度显示在 B 的名下。
            if profile.email.isEmpty,
               let resolvedEmail = GeminiAccountProfile.clean(snapshot.accountEmail) {
                profile.email = resolvedEmail
                if Self.isPlaceholderTitle(profile.title) {
                    profile.title = resolvedEmail
                }
            }
            profile.status = GeminiAccountStatusSnapshot(
                buckets: [],
                tierID: profile.status?.tierID,
                tierName: profile.status?.tierName,
                projectID: profile.projectID,
                fetchedAt: snapshot.fetchedAt,
                antigravityBuckets: snapshot.buckets
            )
            profile.statusError = nil
        } else {
            profile.statusError = error
        }
        store.update(profile)
    }

    private static func isPlaceholderTitle(_ title: String) -> Bool {
        GeminiAccountProfile.isPlaceholderTitle(title)
    }

    @discardableResult
    func syncExternalAntigravitySession(
        _ session: AntigravityKeychainSession,
        customRoot: URL? = nil
    ) -> ExternalAntigravitySyncResult {
        guard let email = GeminiAccountProfile.clean(session.email),
              email.contains("@") else {
            return .unchanged
        }

        let emailMatches = profiles.filter {
            !$0.email.isEmpty && $0.email.caseInsensitiveCompare(email) == .orderedSame
        }
        if var existing = emailMatches.first(where: { $0.agyHomePath != nil }) ?? emailMatches.first {
            var tokenUpdated = false
            if let home = existing.agyHomePath?.trimmingCharacters(in: .whitespacesAndNewlines),
               !home.isEmpty {
                let stored = AntigravityCLIService.readKeychainToken(homeDirectory: home)
                if stored != session.token,
                   (try? AntigravityCLIService.writeKeychainToken(session.token, homeDirectory: home)) != nil {
                    tokenUpdated = true
                }
            } else if existing.agyHomePath == nil {
                if let accountDir = try? AntigravityCLIService.prepareAccountDirectory(
                    accountID: existing.id,
                    customRoot: customRoot
                ),
                   (try? AntigravityCLIService.writeKeychainToken(session.token, homeDirectory: accountDir.path)) != nil {
                    existing.agyHomePath = accountDir.path
                    tokenUpdated = true
                }
            }

            let activeChanged = store.activeAccountID != existing.id
            if activeChanged {
                store.activeAccountID = existing.id
            }
            if tokenUpdated {
                existing.updatedAt = now()
                existing.statusError = nil
                store.update(existing)
            }
            if activeChanged || tokenUpdated {
                if let tokenData = AntigravityCLIService.readOAuthTokenData(homeDirectory: nil) {
                    try? antigravityTokenVault.save(tokenData, for: existing.id)
                }
                return .activatedExisting(existing.id, tokenUpdated: tokenUpdated)
            }
            return .unchanged
        }

        let accountID = UUID()
        guard let accountDir = try? AntigravityCLIService.prepareAccountDirectory(
            accountID: accountID,
            customRoot: customRoot
        ) else {
            return .unchanged
        }
        do {
            try AntigravityCLIService.writeKeychainToken(session.token, homeDirectory: accountDir.path)
        } catch {
            try? FileManager.default.removeItem(at: accountDir)
            return .unchanged
        }
        if let tokenData = AntigravityCLIService.readOAuthTokenData(homeDirectory: nil) {
            try? antigravityTokenVault.save(tokenData, for: accountID)
        }
        let timestamp = now()
        let profile = GeminiAccountProfile(
            id: accountID,
            title: email,
            email: email,
            status: nil,
            agyHomePath: accountDir.path,
            createdAt: timestamp,
            updatedAt: timestamp
        )
        store.add(profile)
        store.activeAccountID = profile.id
        return .importedNew(profile.id)
    }

    @discardableResult
    func alignExternalAntigravityDesktopAccount(
        desktopEmail: String,
        keychainSession: AntigravityKeychainSession?
    ) -> ExternalAntigravityDesktopAlignment {
        guard let email = GeminiAccountProfile.clean(desktopEmail),
              email.contains("@") else {
            return .noDesktopMatch
        }

        let emailMatches = profiles.filter {
            !$0.email.isEmpty && $0.email.caseInsensitiveCompare(email) == .orderedSame
        }
        guard let existing = emailMatches.first(where: { $0.agyHomePath != nil }) ?? emailMatches.first else {
            return .noDesktopMatch
        }

        if let keychainSession,
           let sessionEmail = GeminiAccountProfile.clean(keychainSession.email),
           sessionEmail.caseInsensitiveCompare(email) == .orderedSame {
            let syncResult = syncExternalAntigravitySession(keychainSession)
            return .aligned(syncResult, keychainHomeToActivate: nil)
        }

        let activeChanged = store.activeAccountID != existing.id
        if activeChanged {
            store.activeAccountID = existing.id
        }

        var keychainHomeToActivate: String?
        if let home = existing.agyHomePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !home.isEmpty,
           let storedToken = AntigravityCLIService.readKeychainToken(homeDirectory: home) {
            let storedEmail = AntigravityKeychainTokenStore().email(from: storedToken)
            if storedEmail == nil || storedEmail?.caseInsensitiveCompare(email) == .orderedSame {
                keychainHomeToActivate = home
            }
        }

        let syncResult: ExternalAntigravitySyncResult = activeChanged
            ? .activatedExisting(existing.id, tokenUpdated: false)
            : .unchanged
        return .aligned(syncResult, keychainHomeToActivate: keychainHomeToActivate)
    }

    func deleteAccount(id: UUID) throws {
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw GeminiAccountError.accountNotFound
        }
        if let agyHomePath = profile.agyHomePath, !agyHomePath.isEmpty {
            try? FileManager.default.removeItem(atPath: agyHomePath)
        }
        try? vault.delete(for: id)
        try? antigravityTokenVault.delete(for: id)
        store.delete(id: id)
        if store.profiles.isEmpty {
            store.antigravityQuota = nil
        }
    }
}
