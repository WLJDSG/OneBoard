import Foundation

protocol WorkBuddyCredentialVaulting {
    func save(_ credential: WorkBuddyCredential, for accountID: UUID) throws
    func load(for accountID: UUID) throws -> WorkBuddyCredential
    func delete(for accountID: UUID) throws
}

/// 将 WorkBuddy 登录凭证统一保存在 OneBoard SQLite，不接入 macOS Keychain。
struct SQLiteWorkBuddyCredentialVault: WorkBuddyCredentialVaulting {
    private let repository: PrivateDataRepository
    private let namespace = "workbuddy_account_auth"

    init(repository: PrivateDataRepository = .shared) {
        self.repository = repository
    }

    func save(_ credential: WorkBuddyCredential, for accountID: UUID) throws {
        let data = try JSONEncoder().encode(credential)
        try repository.save(data, namespace: namespace, recordID: accountID.uuidString)
    }

    func load(for accountID: UUID) throws -> WorkBuddyCredential {
        guard let data = try repository.load(namespace: namespace, recordID: accountID.uuidString) else {
            throw WorkBuddyAccountError.credentialMissing
        }
        return try JSONDecoder().decode(WorkBuddyCredential.self, from: data)
    }

    func delete(for accountID: UUID) throws {
        try repository.delete(namespace: namespace, recordID: accountID.uuidString)
    }
}
