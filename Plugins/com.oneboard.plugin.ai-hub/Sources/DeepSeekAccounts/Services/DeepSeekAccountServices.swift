import Foundation

// MARK: - 凭据（仅 SQLite，不接入 Keychain）

protocol DeepSeekCredentialVaulting: Sendable {
    func save(_ apiKey: String, for accountID: UUID) throws
    func load(for accountID: UUID) throws -> String
    func delete(for accountID: UUID) throws
}

struct SQLiteDeepSeekCredentialVault: DeepSeekCredentialVaulting, @unchecked Sendable {
    private let repository: PrivateDataRepository
    private let namespace = "deepseek_account_api_key"

    init(repository: PrivateDataRepository = .shared) {
        self.repository = repository
    }

    func save(_ apiKey: String, for accountID: UUID) throws {
        try repository.save(Data(apiKey.utf8), namespace: namespace, recordID: accountID.uuidString)
    }

    func load(for accountID: UUID) throws -> String {
        guard let data = try repository.load(namespace: namespace, recordID: accountID.uuidString),
              let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            throw DeepSeekAccountError.credentialMissing
        }
        return value
    }

    func delete(for accountID: UUID) throws {
        try repository.delete(namespace: namespace, recordID: accountID.uuidString)
    }
}

// MARK: - 账号元数据

protocol DeepSeekAccountStoring: AnyObject {
    var profiles: [DeepSeekAccountProfile] { get set }
}

final class DeepSeekAccountStore: DeepSeekAccountStoring, @unchecked Sendable {
    static let shared = DeepSeekAccountStore(repository: .shared)

    private let repository: PrivateDataRepository?
    private let defaults: UserDefaults?
    private let key: String
    private let lock = NSLock()

    init(repository: PrivateDataRepository, key: String = Constants.UserDefaultsKeys.deepseekAccountProfiles) {
        self.repository = repository
        self.defaults = nil
        self.key = key
    }

    init(defaults: UserDefaults, key: String = Constants.UserDefaultsKeys.deepseekAccountProfiles) {
        self.repository = nil
        self.defaults = defaults
        self.key = key
    }

    var profiles: [DeepSeekAccountProfile] {
        get {
            lock.withLock {
                let data = repository.flatMap { try? $0.loadState(key: key) } ?? defaults?.data(forKey: key)
                guard let data else { return [] }
                return (try? JSONDecoder().decode([DeepSeekAccountProfile].self, from: data)) ?? []
            }
        }
        set {
            lock.withLock {
                guard let data = try? JSONEncoder().encode(newValue) else { return }
                if let repository { try? repository.saveState(data, key: key) }
                else { defaults?.set(data, forKey: key) }
            }
        }
    }
}

// MARK: - 余额查询

protocol DeepSeekBalanceProviding: Sendable {
    func fetchBalance(apiKey: String) async throws -> DeepSeekBalanceSnapshot
}

final class DeepSeekBalanceService: DeepSeekBalanceProviding, @unchecked Sendable {
    static let endpoint = URL(string: "https://api.deepseek.com/user/balance")!
    private let session: URLSession
    private let now: @Sendable () -> Date

    init(session: URLSession = .shared, now: @escaping @Sendable () -> Date = { Date() }) {
        self.session = session
        self.now = now
    }

    func fetchBalance(apiKey: String) async throws -> DeepSeekBalanceSnapshot {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DeepSeekAccountError.emptyAPIKey }
        var request = URLRequest(url: Self.endpoint)
        request.timeoutInterval = 15
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DeepSeekAccountError.requestFailed(error.localizedDescription.replacingOccurrences(of: key, with: "[已隐藏]"))
        }
        guard let http = response as? HTTPURLResponse else { throw DeepSeekAccountError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let nested = root?["error"] as? [String: Any]
            let message = (nested?["message"] ?? root?["message"]) as? String
            let detail = message.map { String($0.replacingOccurrences(of: key, with: "[已隐藏]").prefix(240)) }
            throw DeepSeekAccountError.requestFailed("HTTP \(http.statusCode)" + (detail.map { "：\($0)" } ?? ""))
        }
        return try Self.parseBalance(data, now: now())
    }

    static func parseBalance(_ data: Data, now: Date = Date()) throws -> DeepSeekBalanceSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let infos = root["balance_infos"] as? [[String: Any]] else {
            throw DeepSeekAccountError.invalidResponse
        }
        func text(_ value: Any?) -> String {
            if let s = value as? String { return s }
            if let n = value as? NSNumber { return n.stringValue }
            return "0"
        }
        let parsed = infos.compactMap { info -> DeepSeekBalanceInfo? in
            guard let currency = info["currency"] as? String, !currency.isEmpty else { return nil }
            return DeepSeekBalanceInfo(
                currency: currency,
                totalBalance: text(info["total_balance"]),
                grantedBalance: text(info["granted_balance"]),
                toppedUpBalance: text(info["topped_up_balance"])
            )
        }
        let available = (root["is_available"] as? Bool) ?? !parsed.isEmpty
        return DeepSeekBalanceSnapshot(isAvailable: available, balanceInfos: parsed, fetchedAt: now)
    }
}
