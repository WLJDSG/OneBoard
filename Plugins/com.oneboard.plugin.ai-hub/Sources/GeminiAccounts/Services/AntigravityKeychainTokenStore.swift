import Foundation

/// 读写 AGY CLI 在 macOS 登录钥匙串中的 OAuth token。
///
/// agy 1.6.1 的 login 可写入 antigravity-unified，而 login --status 与 usage
/// 仍使用 antigravity。两者内容均为 go-keyring-base64 包裹的 JSON。
/// 登录期间由 AntigravityCLIExecutionGate 串行比较前后快照，日常查询只操作活动项。
protocol AntigravityKeychainTokenStoring {
    func currentToken() throws -> String?
    func unifiedToken() throws -> String?
    func applyUnifiedToken(_ token: String?) throws
    func applyToken(_ token: String?) throws
    func email(from token: String) -> String?
    func performSerialized<T>(_ body: () throws -> T) throws -> T
}

struct AntigravityKeychainTokenStore: AntigravityKeychainTokenStoring {
    private static let service = "gemini"
    private static let account = "antigravity"
    private static let unifiedAccount = "antigravity-unified"
    private static let tokenPrefix = "go-keyring-base64:"
    private static let recursiveLock = NSRecursiveLock()

    private let keychainPath: String
    private let runner: @Sendable ([String]) throws -> Data

    init(
        keychainPath: String? = nil,
        runner: (@Sendable ([String]) throws -> Data)? = nil
    ) {
        let resolvedPath = keychainPath
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Keychains/login.keychain-db").path
        self.keychainPath = resolvedPath
        if let runner {
            self.runner = runner
        } else {
            self.runner = { arguments in
                let result = ProcessRunner.run(
                    executablePath: "/usr/bin/security",
                    arguments: arguments,
                    timeout: 10
                )
                // security 的 44 表示没有已存条目，首次登录仍可继续。其他错误不能当作空凭据。
                if !result.timedOut, result.exitCode == 44, arguments.first == "find-generic-password" {
                    return Data()
                }
                guard !result.timedOut, result.exitCode == 0 else {
                    throw AntigravityCLIError.commandFailed(
                        L10n.format("钥匙串操作失败（exit %@）", String(result.exitCode))
                    )
                }
                return result.stdoutData
            }
        }
    }

    func currentToken() throws -> String? { try read(account: Self.account) }
    func unifiedToken() throws -> String? { try read(account: Self.unifiedAccount) }

    private func read(account: String) throws -> String? {
        let data = try run(["find-generic-password", "-w", "-s", Self.service, "-a", account, keychainPath])
        let token = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return token?.isEmpty == false ? token : nil
    }

    func applyToken(_ token: String?) throws { try write(token, account: Self.account) }
    func applyUnifiedToken(_ token: String?) throws { try write(token, account: Self.unifiedAccount) }

    private func write(_ token: String?, account: String) throws {
        if let token, !token.isEmpty {
            _ = try run(["add-generic-password", "-U", "-a", account, "-s", Self.service, "-w", token, keychainPath])
        } else {
            _ = try run(["delete-generic-password", "-s", Self.service, "-a", account, keychainPath])
        }
    }

    func email(from token: String) -> String? {
        Self.decodeToken(token)?["id_token_email"] as? String
    }

    func performSerialized<T>(_ body: () throws -> T) throws -> T {
        Self.recursiveLock.lock()
        defer { Self.recursiveLock.unlock() }
        return try body()
    }

    // MARK: - Token 编解码

    /// AGY CLI 把 OAuth 凭据以 `go-keyring-base64:<base64(JSON)>` 存入钥匙串。
    static func decodeToken(_ token: String) -> [String: Any]? {
        let base64: String
        if token.hasPrefix(tokenPrefix) {
            base64 = String(token.dropFirst(tokenPrefix.count))
        } else {
            base64 = token
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    static func encodeToken(_ json: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(json),
              let data = try? JSONSerialization.data(withJSONObject: json) else {
            return nil
        }
        return tokenPrefix + data.base64EncodedString()
    }

    /// 从 token JSON 中提取 access token（用于校验/日志脱敏，不打印密钥本身）。
    static func accessToken(from token: String) -> String? {
        guard let json = decodeToken(token),
              let nested = json["token"] as? [String: Any] else { return nil }
        return nested["access_token"] as? String
    }

    /// 去掉可选的 `go-keyring-base64:` 前缀并解码为原始 JSON 字节（保留原始字段精度）。
    static func rawJSONData(fromEncodedToken token: String) -> Data? {
        let base64: String
        if token.hasPrefix(tokenPrefix) {
            base64 = String(token.dropFirst(tokenPrefix.count))
        } else {
            base64 = token
        }
        guard let data = Data(base64Encoded: base64),
              let obj = try? JSONSerialization.jsonObject(with: data),
              obj is [String: Any] else {
            return nil
        }
        return data
    }

    /// 将原始 JSON 字节编码回 `go-keyring-base64:` 格式，供系统钥匙串切换使用。
    static func encodedToken(fromRawJSONData data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              obj is [String: Any] else {
            return nil
        }
        return tokenPrefix + data.base64EncodedString()
    }

    /// 从纯 JSON 凭据文件中解析账号邮箱。
    static func email(fromRawJSONData data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["id_token_email"] as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 从纯 JSON 凭据文件中解析 `token.expiry`（ISO8601）。
    static func expiryDate(fromRawJSONData data: Data) -> Date? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nested = json["token"] as? [String: Any],
              let raw = nested["expiry"] as? String else {
            return nil
        }
        return AntigravityCLIService.parseISO8601(raw)
    }

    /// 从纯 JSON 凭据文件中解析 `token.refresh_token`。
    static func refreshToken(fromRawJSONData data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nested = json["token"] as? [String: Any],
              let raw = nested["refresh_token"] as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 判断外部钥匙串传入的 token 是否应覆盖本地隔离目录已保存的 token。
    /// 避免系统钥匙串中已过期的旧 access_token 反向覆盖独立文件模式刚刚续期的新凭据。
    static func shouldOverwriteStoredToken(_ storedEncoded: String?, with incomingEncoded: String) -> Bool {
        guard let storedEncoded else { return true }
        if storedEncoded == incomingEncoded { return false }
        guard let incomingRaw = rawJSONData(fromEncodedToken: incomingEncoded),
              isValidRawJSONCredential(incomingRaw) else {
            return false
        }
        guard let storedRaw = rawJSONData(fromEncodedToken: storedEncoded),
              isValidRawJSONCredential(storedRaw) else {
            return true
        }
        if let storedEmail = email(fromRawJSONData: storedRaw),
           let incomingEmail = email(fromRawJSONData: incomingRaw),
           storedEmail.caseInsensitiveCompare(incomingEmail) != .orderedSame {
            return true
        }
        if let storedRefresh = refreshToken(fromRawJSONData: storedRaw),
           let incomingRefresh = refreshToken(fromRawJSONData: incomingRaw),
           storedRefresh != incomingRefresh {
            return true
        }
        let storedExpiry = expiryDate(fromRawJSONData: storedRaw)
        let incomingExpiry = expiryDate(fromRawJSONData: incomingRaw)
        switch (storedExpiry, incomingExpiry) {
        case let (storedDate?, incomingDate?):
            return incomingDate > storedDate
        case (nil, _?):
            return true
        case (_?, nil):
            return false
        case (nil, nil):
            return false
        }
    }

    /// 判断纯 JSON 凭据文件是否包含有效结构（字典且含 `token` 对象）。
    static func isValidRawJSONCredential(_ data: Data) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nested = json["token"] as? [String: Any] else {
            return false
        }
        return !nested.isEmpty
    }

    /// 判断纯 JSON 凭据文件是否标记为 `unified`（对应 `antigravity-oauth-token-unified`）。
    static func isUnifiedRawJSONCredential(_ data: Data) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return (json["unified"] as? Bool) == true
    }

    private func run(_ arguments: [String]) throws -> Data {
        try runner(arguments)
    }
}

/// 串行闸门：钥匙串 token 是全局单例，并行的"覆写→查询→还原"会互相踩踏。
/// 用它把整个临界区（含 await）串行化。
actor AntigravityCLIExecutionGate {
    static let shared = AntigravityCLIExecutionGate()
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var keychainProtectedUntil: Date = .distantPast

    func withLock<T>(_ body: () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        return try await body()
    }

    func protectKeychain(for duration: TimeInterval, now: Date = Date()) {
        guard duration > 0 else { return }
        let until = now.addingTimeInterval(duration)
        if until > keychainProtectedUntil {
            keychainProtectedUntil = until
        }
    }

    func remainingKeychainProtection(now: Date = Date()) -> TimeInterval {
        max(0, keychainProtectedUntil.timeIntervalSince(now))
    }

    private func acquire() async {
        if isLocked {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            isLocked = true
        }
    }

    private func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            isLocked = false
        }
    }
}
