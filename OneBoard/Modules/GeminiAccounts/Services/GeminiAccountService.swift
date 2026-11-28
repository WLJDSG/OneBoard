import Foundation

@MainActor
final class GeminiAccountService {
    private let store: GeminiAccountStore
    private let vault: GeminiCredentialVaulting
    private let cliFile: GeminiCLICredentialFileHandling
    private let statusProvider: GeminiAccountStatusProviding
    private let now: () -> Date

    init(
        store: GeminiAccountStore = .shared,
        vault: GeminiCredentialVaulting = SQLiteGeminiCredentialVault(),
        cliFile: GeminiCLICredentialFileHandling = GeminiCLICredentialFile(),
        statusProvider: GeminiAccountStatusProviding = GeminiAccountStatusService(),
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.vault = vault
        self.cliFile = cliFile
        self.statusProvider = statusProvider
        self.now = now
    }

    var profiles: [GeminiAccountProfile] { store.profiles }
    var hasLocalCLICredentials: Bool { cliFile.exists }

    var activeAccountID: UUID? {
        if let local = try? cliFile.read(),
           let localEmail = local.emailFromIDToken?.lowercased(),
           let matched = profiles.first(where: { $0.email.lowercased() == localEmail }) {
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
        if var existing = profiles.first(where: { $0.id == id }) {
            existing.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.agyHomePath = GeminiAccountProfile.cleanPreservingEmpty(agyHomePath)
            existing.status = status
            existing.statusError = nil
            existing.updatedAt = now()
            store.update(existing)
            store.activeAccountID = existing.id
            return existing
        }
        let profile = GeminiAccountProfile(
            id: id,
            title: title,
            email: "",
            status: status,
            agyHomePath: agyHomePath,
            createdAt: now(),
            updatedAt: now()
        )
        store.add(profile)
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

    func deleteAccount(id: UUID) throws {
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw GeminiAccountError.accountNotFound
        }
        if let agyHomePath = profile.agyHomePath, !agyHomePath.isEmpty {
            try? FileManager.default.removeItem(atPath: agyHomePath)
        }
        try? vault.delete(for: id)
        store.delete(id: id)
        if store.profiles.isEmpty {
            store.antigravityQuota = nil
        }
    }
}
