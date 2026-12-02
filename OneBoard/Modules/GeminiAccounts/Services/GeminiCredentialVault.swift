import Foundation

protocol GeminiCredentialVaulting {
    func save(_ credential: GeminiOAuthCredential, for accountID: UUID) throws
    func load(for accountID: UUID) throws -> GeminiOAuthCredential
    func delete(for accountID: UUID) throws
}

/// 持久化凭据统一保存在 OneBoard SQLite，不接入 macOS Keychain。
struct SQLiteGeminiCredentialVault: GeminiCredentialVaulting {
    private let repository: PrivateDataRepository
    private let namespace = "gemini_account_oauth"

    init(repository: PrivateDataRepository = .shared) {
        self.repository = repository
    }

    func save(_ credential: GeminiOAuthCredential, for accountID: UUID) throws {
        let data = try JSONEncoder().encode(credential)
        try repository.save(data, namespace: namespace, recordID: accountID.uuidString)
    }

    func load(for accountID: UUID) throws -> GeminiOAuthCredential {
        guard let data = try repository.load(namespace: namespace, recordID: accountID.uuidString) else {
            throw GeminiAccountError.authCacheMissing
        }
        return try JSONDecoder().decode(GeminiOAuthCredential.self, from: data)
    }

    func delete(for accountID: UUID) throws {
        try repository.delete(namespace: namespace, recordID: accountID.uuidString)
    }
}

protocol GeminiCLICredentialFileHandling {
    var exists: Bool { get }
    func read() throws -> GeminiOAuthCredential
    func replace(with credential: GeminiOAuthCredential) throws
}

/// 读写本机 Gemini CLI 凭据文件 `~/.gemini/oauth_creds.json`。
final class GeminiCLICredentialFile: GeminiCLICredentialFileHandling {
    let url: URL
    private let fileManager: FileManager

    init(
        geminiHome: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        let resolvedHome = geminiHome.resolvingSymlinksInPath().standardizedFileURL
        self.url = resolvedHome.appendingPathComponent("oauth_creds.json")
        self.fileManager = fileManager
    }

    var exists: Bool {
        fileManager.fileExists(atPath: url.path)
    }

    func read() throws -> GeminiOAuthCredential {
        guard exists else { throw GeminiAccountError.authCacheMissing }
        try validateSafePath(url)
        let data = try Data(contentsOf: url)
        return try GeminiOAuthCredential.decodeCLICredentials(from: data)
    }

    func replace(with credential: GeminiOAuthCredential) throws {
        let data = try credential.encodedCLICredentialsData()
        try validateSafePath(url)
        let directory = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } else {
            try validateSafePath(directory)
        }
        try data.write(to: url, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func validateSafePath(_ target: URL) throws {
        guard let attributes = try? fileManager.attributesOfItem(atPath: target.path) else { return }
        if (attributes[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw GeminiAccountError.unsafeAuthCachePath
        }
    }
}

protocol AntigravityTokenVaulting {
    func save(_ tokenData: Data, for accountID: UUID) throws
    func load(for accountID: UUID) throws -> Data?
    func delete(for accountID: UUID) throws
}

/// 将 Antigravity OAuth token 文件（`antigravity-oauth-token`）统一存入 OneBoard SQLite。
struct SQLiteAntigravityTokenVault: AntigravityTokenVaulting {
    private let repository: PrivateDataRepository
    private let namespace = "antigravity_oauth_token"

    init(repository: PrivateDataRepository = .shared) {
        self.repository = repository
    }

    func save(_ tokenData: Data, for accountID: UUID) throws {
        try repository.save(tokenData, namespace: namespace, recordID: accountID.uuidString)
    }

    func load(for accountID: UUID) throws -> Data? {
        try repository.load(namespace: namespace, recordID: accountID.uuidString)
    }

    func delete(for accountID: UUID) throws {
        try repository.delete(namespace: namespace, recordID: accountID.uuidString)
    }
}
