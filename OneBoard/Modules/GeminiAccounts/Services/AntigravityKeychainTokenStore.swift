import Foundation

/// 读写 AGY CLI 在 macOS 登录钥匙串中的 OAuth token。
///
/// 背景：AGY CLI（`agy`）把登录态存在系统 login keychain 的一个全局
/// generic password item（`service=gemini`, `account=antigravity`），值为
/// `go-keyring-base64:<base64(JSON)>`，JSON 内含 `token.access_token`、
/// `token.refresh_token`、`id_token_email` 等。CLI 没有指定账号的参数，
/// 因此"切换登录账号"和"按账号读取额度"都必须通过覆写这个 item 实现。
///
/// 由于该 item 是全局单例，所有覆写/读取必须串行——本类型用递归锁把
/// "覆写 → 执行 CLI → 回读刷新后的 token → 还原"作为一个原子临界区。
protocol AntigravityKeychainTokenStoring {
    func currentToken() throws -> String?
    func applyToken(_ token: String?) throws
    func email(from token: String) -> String?
    func performSerialized<T>(_ body: () throws -> T) throws -> T
}

struct AntigravityKeychainTokenStore: AntigravityKeychainTokenStoring {
    private static let service = "gemini"
    private static let account = "antigravity"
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
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
                process.arguments = arguments
                let stdout = Pipe()
                process.standardOutput = stdout
                process.standardError = Pipe()
                try process.run()
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    throw AntigravityCLIError.commandFailed(
                        L10n.format("钥匙串操作失败（exit %@）", String(process.terminationStatus))
                    )
                }
                return data
            }
        }
    }

    func currentToken() throws -> String? {
        let data = try run(["find-generic-password", "-w", "-s", Self.service, "-a", Self.account, keychainPath])
        let token = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return token?.isEmpty == false ? token : nil
    }

    func applyToken(_ token: String?) throws {
        if let token, !token.isEmpty {
            _ = try run(["add-generic-password", "-U", "-a", Self.account, "-s", Self.service, "-w", token, keychainPath])
        } else {
            _ = try run(["delete-generic-password", "-s", Self.service, "-a", Self.account, keychainPath])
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
