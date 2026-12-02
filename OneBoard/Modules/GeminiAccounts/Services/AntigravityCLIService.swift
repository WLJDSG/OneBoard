import Foundation
import Darwin

struct AntigravityQuotaBucket: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let groupName: String
    let windowName: String
    let window: String
    let remainingPercent: Int
    let resetAt: Date?
    let detail: String?
    let isDisabled: Bool

    init(
        id: String,
        groupName: String,
        windowName: String,
        window: String,
        remainingPercent: Int,
        resetAt: Date?,
        detail: String?,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.groupName = groupName
        self.windowName = windowName
        self.window = window
        self.remainingPercent = remainingPercent
        self.resetAt = resetAt
        self.detail = detail
        self.isDisabled = isDisabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        groupName = try container.decode(String.self, forKey: .groupName)
        windowName = try container.decode(String.self, forKey: .windowName)
        window = try container.decode(String.self, forKey: .window)
        remainingPercent = try container.decode(Int.self, forKey: .remainingPercent)
        resetAt = try container.decodeIfPresent(Date.self, forKey: .resetAt)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        isDisabled = try container.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
    }

    var displayTitle: String {
        let groupLabel: String
        switch groupName {
        case "Gemini Models":
            groupLabel = L10n.tr("Gemini 模型")
        case "Claude and GPT models":
            groupLabel = "Claude & GPT"
        default:
            groupLabel = groupName
        }

        let windowLabel: String
        switch window.lowercased() {
        case "5h":
            windowLabel = L10n.tr("5 小时")
        case "weekly":
            windowLabel = L10n.tr("每周")
        default:
            windowLabel = windowName
        }

        return "\(groupLabel) · \(windowLabel)"
    }
}

struct AntigravityQuotaSnapshot: Codable, Equatable, Sendable {
    let buckets: [AntigravityQuotaBucket]
    let fetchedAt: Date
    let accountEmail: String?

    init(
        buckets: [AntigravityQuotaBucket],
        fetchedAt: Date,
        accountEmail: String? = nil
    ) {
        self.buckets = buckets
        self.fetchedAt = fetchedAt
        self.accountEmail = accountEmail
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        buckets = try container.decode([AntigravityQuotaBucket].self, forKey: .buckets)
        fetchedAt = try container.decode(Date.self, forKey: .fetchedAt)
        accountEmail = try container.decodeIfPresent(String.self, forKey: .accountEmail)
    }
}

enum AntigravityCLIError: LocalizedError, Equatable {
    case notInstalled
    case authenticationRequired
    case installFailed(String)
    case loginCancelled
    case loginTimedOut
    case sessionAccountMismatch(expected: String, actual: String)
    case commandFailed(String)
    case invalidOutput

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return L10n.tr("未检测到官方 Antigravity CLI（agy），请先点击安装。")
        case .authenticationRequired:
            return L10n.tr("Antigravity CLI 尚未登录，请点击该账号的“重新登录”完成授权；自动刷新不会打开浏览器。")
        case .installFailed(let reason):
            return L10n.format("安装 Antigravity CLI 失败：%@", reason)
        case .loginCancelled:
            return L10n.tr("已取消 Antigravity CLI 登录。")
        case .loginTimedOut:
            return L10n.tr("Antigravity CLI 登录超时（60 秒）。请在浏览器完成授权后，复制页面上的授权码粘贴到输入框并提交。")
        case .sessionAccountMismatch(let expected, let actual):
            return L10n.format("登录到的账号是 %@，与目标账号 %@ 不一致，未保存登录态。", actual, expected)
        case .commandFailed(let reason):
            return L10n.format("读取 Antigravity CLI 额度失败：%@", reason)
        case .invalidOutput:
            return L10n.tr("Antigravity CLI 返回的额度数据格式无效。")
        }
    }
}

struct AntigravityKeychainSession: Equatable, Sendable {
    let email: String
    let token: String
}

protocol AntigravityCLIProviding: Sendable {
    func locateBinary() -> String?
    func installCLI() async throws -> String
    func fetchUsage(homeDirectory: String?) async throws -> AntigravityQuotaSnapshot
    func fetchUsage(homeDirectory: String?, expectedEmail: String?) async throws -> AntigravityQuotaSnapshot
    func loginWithBrowser(
        homeDirectory: String?,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot
    func loginWithBrowser(
        homeDirectory: String?,
        clearKeychainBeforeLogin: Bool,
        expectedEmail: String?,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot
    func loginWithBrowser(
        homeDirectory: String?,
        clearKeychainBeforeLogin: Bool,
        expectedEmail: String?,
        restoreOriginalKeychainAfterSuccess: Bool,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot
    func submitAuthorizationCode(_ code: String)
    func cancelBrowserLogin()
    func captureCurrentTokenIntoAccount(homeDirectory: String) throws
    @discardableResult
    func activateAccountToken(homeDirectory: String) -> Bool
    @discardableResult
    func activateAccountToken(homeDirectory: String, holdSeconds: TimeInterval) async -> Bool
    /// 账号目录缺少 token 时，若当前共享钥匙串恰好属于该账号，把它补写为账号独立凭据。
    @discardableResult
    func restoreCredentialFromCurrentKeychain(homeDirectory: String, matchingEmail: String) -> Bool
    func currentKeychainSession() async -> AntigravityKeychainSession?
}

extension AntigravityCLIProviding {
    func fetchUsage() async throws -> AntigravityQuotaSnapshot {
        try await fetchUsage(homeDirectory: nil)
    }

    func fetchUsage(homeDirectory: String?, expectedEmail: String?) async throws -> AntigravityQuotaSnapshot {
        try await fetchUsage(homeDirectory: homeDirectory)
    }

    func loginWithBrowser(
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        try await loginWithBrowser(homeDirectory: nil, onAuthorizationURL: onAuthorizationURL)
    }

    func loginWithBrowser(
        homeDirectory: String?,
        clearKeychainBeforeLogin: Bool,
        expectedEmail: String?,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        try await loginWithBrowser(homeDirectory: homeDirectory, onAuthorizationURL: onAuthorizationURL)
    }

    func loginWithBrowser(
        homeDirectory: String?,
        clearKeychainBeforeLogin: Bool,
        expectedEmail: String?,
        restoreOriginalKeychainAfterSuccess: Bool,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        try await loginWithBrowser(
            homeDirectory: homeDirectory,
            clearKeychainBeforeLogin: clearKeychainBeforeLogin,
            expectedEmail: expectedEmail,
            onAuthorizationURL: onAuthorizationURL
        )
    }

    func captureCurrentTokenIntoAccount(homeDirectory: String) throws {}

    @discardableResult
    func activateAccountToken(homeDirectory: String) -> Bool { false }

    @discardableResult
    func activateAccountToken(homeDirectory: String, holdSeconds: TimeInterval) async -> Bool {
        activateAccountToken(homeDirectory: homeDirectory)
    }

    @discardableResult
    func restoreCredentialFromCurrentKeychain(homeDirectory: String, matchingEmail: String) -> Bool {
        false
    }

    func currentKeychainSession() async -> AntigravityKeychainSession? {
        nil
    }
}

/// 通过官方 `agy` CLI（`--print /usage --output-format json`）读取个人额度与驱动浏览器登录。
final class AntigravityCLIService: AntigravityCLIProviding, @unchecked Sendable {
    private static let installScriptCommand = "curl -fsSL https://antigravity.google/cli/install.sh | bash"

    static func accountsRootDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let localDir = appSupport.appendingPathComponent("OneBoard/antigravity-accounts", isDirectory: true)
        try? fileManager.createDirectory(at: localDir, withIntermediateDirectories: true)
        return localDir
    }

    static func prepareAccountDirectory(
        accountID: UUID,
        customRoot: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let root = customRoot ?? accountsRootDirectory(fileManager: fileManager)
        let dir = root.appendingPathComponent(accountID.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        ensureKeychainsSymlinkIfNeeded(in: dir, fileManager: fileManager)
        return dir
    }

    /// 将隔离目录的 `Library/Keychains` 链接到用户真实钥匙串目录，避免 macOS 弹出「找不到用于存储“antigravity”的钥匙串」。
    static func ensureKeychainsSymlinkIfNeeded(in homeDirectory: URL, fileManager: FileManager = .default) {
        let realHome = fileManager.homeDirectoryForCurrentUser.standardizedFileURL
        guard homeDirectory.standardizedFileURL != realHome else { return }
        let libraryDir = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        let isolatedKeychains = libraryDir.appendingPathComponent("Keychains", isDirectory: true)
        let realKeychains = realHome.appendingPathComponent("Library/Keychains", isDirectory: true)
        guard fileManager.fileExists(atPath: realKeychains.path) else { return }

        if let attributes = try? fileManager.attributesOfItem(atPath: isolatedKeychains.path) {
            if let fileType = attributes[.type] as? FileAttributeType, fileType == .typeSymbolicLink {
                return
            }
            return
        }
        try? fileManager.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        try? fileManager.createSymbolicLink(at: isolatedKeychains, withDestinationURL: realKeychains)
    }

    static func oauthTokenFileURL(homeDirectory: String? = nil, fileManager: FileManager = .default) -> URL {
        let baseHome: URL
        if let home = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !home.isEmpty {
            baseHome = URL(fileURLWithPath: home, isDirectory: true)
        } else {
            baseHome = fileManager.homeDirectoryForCurrentUser
        }
        return baseHome
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
            .appendingPathComponent("antigravity-oauth-token")
    }

    static func readOAuthTokenData(homeDirectory: String? = nil, fileManager: FileManager = .default) -> Data? {
        let url = oauthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try? Data(contentsOf: url)
    }

    static func writeOAuthTokenData(_ data: Data, homeDirectory: String? = nil, fileManager: FileManager = .default) throws {
        let url = oauthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
        let dir = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: dir.path) {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try data.write(to: url, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: - Per-account AGY keychain token（根治共享钥匙串串号）
    //
    // AGY CLI 的登录态只在系统 login keychain 的全局 item 里，没有账号选择参数。
    // 因此每个账号把自己的 token 单独存一份，查询/切换前覆写钥匙串、用后还原，
    // 并全局串行，才能让 CLI 以正确的账号身份返回额度。

    /// 账号专属 token 文件 URL（独立于桌面端 `antigravity-oauth-token`）。
    static func keychainTokenFileURL(homeDirectory: String, fileManager: FileManager = .default) -> URL {
        URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".gemini/antigravity-cli/keychain-token", isDirectory: false)
    }

    static func readKeychainToken(homeDirectory: String, fileManager: FileManager = .default) -> String? {
        let url = keychainTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let token = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return token?.isEmpty == false ? token : nil
    }

    /// 账号目录里是否存在可用的 AGY 登录凭据。自动额度刷新必须先过这一关，
    /// 不能把“没有凭据”交给 CLI 处理，否则 `agy` 会自行打开浏览器登录页。
    static func hasStoredCredential(homeDirectory: String, fileManager: FileManager = .default) -> Bool {
        let trimmed = homeDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if readKeychainToken(homeDirectory: trimmed, fileManager: fileManager) != nil {
            return true
        }
        guard let data = readOAuthTokenData(homeDirectory: trimmed, fileManager: fileManager) else {
            return false
        }
        return !data.isEmpty
    }

    /// 共享登录态（`agyHomePath == ""`）是否已有当前钥匙串凭据或 OAuth token 文件。
    func hasAvailableCredential(homeDirectory: String?) -> Bool {
        let trimmed = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            return Self.hasStoredCredential(homeDirectory: trimmed, fileManager: fileManager)
        }
        if (try? keychainTokens.currentToken()) != nil {
            return true
        }
        guard let data = Self.readOAuthTokenData(homeDirectory: nil, fileManager: fileManager) else {
            return false
        }
        return !data.isEmpty
    }

    /// 认证提示可能出现在 stderr，也可能出现在 stdout；额度查询路径在检测到后必须立刻终止。
    static func containsAuthenticationPrompt(_ text: String) -> Bool {
        text.contains("Authentication required.")
            || extractAuthorizationURL(from: text) != nil
    }

    static func writeKeychainToken(_ token: String, homeDirectory: String, fileManager: FileManager = .default) throws {
        let url = keychainTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
        let dir = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: dir.path) {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try token.data(using: .utf8)?.write(to: url, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private let now: @Sendable () -> Date
    private let fileManager: FileManager
    private let extraSearchPaths: [String]
    private let keychainTokens: AntigravityKeychainTokenStoring
    private let executionGate: AntigravityCLIExecutionGate
    private let usageRunner: (@Sendable (_ binaryPath: String, _ homeDirectory: String?, _ terminateOnAuthPrompt: Bool) async throws -> UsageCommandResult)?
    private let lock = NSLock()
    private var activeLoginSession: ActiveLoginSession?
    private var activationEpoch: UInt64 = 0

    private final class ActiveLoginSession: @unchecked Sendable {
        let process: Process
        private let lock = NSLock()
        private let stdinPipe: Pipe?
        private var masterFD: Int32
        var isCancelled = false

        init(process: Process, stdinPipe: Pipe? = nil, masterFD: Int32 = -1) {
            self.process = process
            self.stdinPipe = stdinPipe
            self.masterFD = masterFD
        }

        func write(_ data: Data) {
            if let stdinPipe {
                try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
                return
            }
            lock.withLock {
                guard masterFD >= 0 else { return }
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    _ = Darwin.write(masterFD, base, raw.count)
                }
            }
        }

        func closeMaster() {
            lock.withLock {
                if masterFD >= 0 {
                    Darwin.close(masterFD)
                    masterFD = -1
                }
            }
        }
    }

    init(
        fileManager: FileManager = .default,
        extraSearchPaths: [String] = [],
        keychainTokens: AntigravityKeychainTokenStoring = AntigravityKeychainTokenStore(),
        executionGate: AntigravityCLIExecutionGate = .shared,
        usageRunner: (@Sendable (_ binaryPath: String, _ homeDirectory: String?, _ terminateOnAuthPrompt: Bool) async throws -> UsageCommandResult)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileManager = fileManager
        self.extraSearchPaths = extraSearchPaths
        self.keychainTokens = keychainTokens
        self.executionGate = executionGate
        self.usageRunner = usageRunner
        self.now = now
    }

    func locateBinary() -> String? {
        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates = extraSearchPaths + [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":").map(String.init) where !dir.isEmpty {
                candidates.append("\(dir)/agy")
            }
        }
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fileManager.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    func installCLI() async throws -> String {
        let result = try await runShellCommand(
            executablePath: "/bin/bash",
            arguments: ["-c", Self.installScriptCommand],
            timeout: 120
        )
        guard result.exitCode == 0 else {
            let detail = Self.cleanErrorOutput(result.stderrData, fallback: result.stdoutData)
                ?? "exit code \(result.exitCode)"
            throw AntigravityCLIError.installFailed(detail)
        }
        guard let installedPath = locateBinary() else {
            throw AntigravityCLIError.installFailed(L10n.tr("安装脚本已执行，但未找到 agy 可执行文件。"))
        }
        return installedPath
    }

    func fetchUsage(homeDirectory: String? = nil) async throws -> AntigravityQuotaSnapshot {
        try await fetchUsage(homeDirectory: homeDirectory, expectedEmail: nil)
    }

    func fetchUsage(homeDirectory: String? = nil, expectedEmail: String? = nil) async throws -> AntigravityQuotaSnapshot {
        guard let binaryPath = locateBinary() else {
            throw AntigravityCLIError.notInstalled
        }
        let expected = expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedExpected = (expected?.isEmpty == false) ? expected : nil

        // 若刚切换账号并重启桌面端，先等待保护窗口结束，再覆写全局钥匙串去查其他账号额度。
        if let homeDirectory, !homeDirectory.isEmpty,
           let targetToken = Self.readKeychainToken(homeDirectory: homeDirectory, fileManager: fileManager) {
            let targetEmail = keychainTokens.email(from: targetToken)
            let currentEmail = (try? keychainTokens.currentToken()).flatMap { keychainTokens.email(from: $0) }
            let needsSwitch = targetEmail == nil || currentEmail == nil
                || targetEmail?.caseInsensitiveCompare(currentEmail ?? "") != .orderedSame
            if needsSwitch {
                let wait = await executionGate.remainingKeychainProtection(now: now())
                if wait > 0 {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                }
            }
        }

        // 钥匙串 token 是全局单例：覆写→查询→回读→还原必须串行，否则并发查询会串号。
        return try await executionGate.withLock { [self] in
            try Task.checkCancellation()
            // 自动刷新只允许读取已有登录态；没有凭据时必须直接失败，不能启动 agy 的登录流程。
            guard hasAvailableCredential(homeDirectory: homeDirectory) else {
                throw AntigravityCLIError.authenticationRequired
            }
            let startEpoch = lock.withLock { activationEpoch }
            let originalToken = try? keychainTokens.currentToken()
            var appliedAccountToken: String?
            if let homeDirectory, !homeDirectory.isEmpty {
                appliedAccountToken = Self.readKeychainToken(homeDirectory: homeDirectory, fileManager: fileManager)
            }
            if let appliedAccountToken,
               let normalizedExpected,
               let storedEmail = keychainTokens.email(from: appliedAccountToken),
               storedEmail.caseInsensitiveCompare(normalizedExpected) != .orderedSame {
                // 账号专属 keychain-token 已被污染成其他账号时，绝不将其写入系统钥匙串，直接报错提示重新登录。
                throw AntigravityCLIError.sessionAccountMismatch(expected: normalizedExpected, actual: storedEmail)
            }
            // 目标账号有自己的 token 时，覆写钥匙串让 CLI 以该账号身份查询。
            if let appliedAccountToken {
                try keychainTokens.applyToken(appliedAccountToken)
            }
            defer {
                // 查询后还原原本的登录态，避免影响 Antigravity 桌面端等共享该 item 的应用。
                // 若期间发生了显式切换账号，绝不用旧 originalToken 覆盖回去。
                let currentEpoch = lock.withLock { activationEpoch }
                if currentEpoch == startEpoch, let originalToken {
                    try? keychainTokens.applyToken(originalToken)
                }
            }

            let result: UsageCommandResult
            if let usageRunner {
                result = try await usageRunner(binaryPath, homeDirectory, true)
            } else {
                result = try await runUsageCommand(
                    binaryPath: binaryPath,
                    homeDirectory: homeDirectory,
                    timeout: 20,
                    terminateOnAuthPrompt: true,
                    onAuthorizationURL: nil,
                    registerLoginSession: false
                )
            }
            if result.authRequired {
                throw AntigravityCLIError.authenticationRequired
            }
            if result.timedOut {
                throw AntigravityCLIError.commandFailed(L10n.tr("读取额度超时，请重试。"))
            }
            guard result.exitCode == 0 else {
                let detail = Self.cleanErrorOutput(result.stderrData, fallback: result.stdoutData)
                    ?? "exit code \(result.exitCode)"
                throw AntigravityCLIError.commandFailed(detail)
            }

            // CLI 可能自动刷新 token 并写回钥匙串：只有回读到的邮箱与目标账号一致时才回写专属文件，
            // 防止并发桌面端切换导致把另一个账号的 token 覆写进当前账号目录。
            let targetEmail = normalizedExpected ?? appliedAccountToken.flatMap { keychainTokens.email(from: $0) }
            var refreshedEmail: String?
            if appliedAccountToken != nil, let homeDirectory, !homeDirectory.isEmpty,
               let refreshed = try? keychainTokens.currentToken(),
               let currentEmail = keychainTokens.email(from: refreshed) {
                if let targetEmail {
                    if currentEmail.caseInsensitiveCompare(targetEmail) == .orderedSame {
                        try? Self.writeKeychainToken(refreshed, homeDirectory: homeDirectory, fileManager: fileManager)
                        refreshedEmail = currentEmail
                    }
                } else {
                    try? Self.writeKeychainToken(refreshed, homeDirectory: homeDirectory, fileManager: fileManager)
                    refreshedEmail = currentEmail
                }
            }
            var snapshot = try Self.parseUsageJSON(result.stdoutData, now: now())
            let email = refreshedEmail ?? readAuthenticatedEmail(homeDirectory: homeDirectory)
            if let email {
                snapshot = AntigravityQuotaSnapshot(
                    buckets: snapshot.buckets,
                    fetchedAt: snapshot.fetchedAt,
                    accountEmail: email
                )
            }
            return snapshot
        }
    }

    func loginWithBrowser(
        homeDirectory: String? = nil,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        try await loginWithBrowser(
            homeDirectory: homeDirectory,
            clearKeychainBeforeLogin: false,
            expectedEmail: nil,
            restoreOriginalKeychainAfterSuccess: false,
            onAuthorizationURL: onAuthorizationURL
        )
    }

    func loginWithBrowser(
        homeDirectory: String? = nil,
        clearKeychainBeforeLogin: Bool,
        expectedEmail: String? = nil,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        try await loginWithBrowser(
            homeDirectory: homeDirectory,
            clearKeychainBeforeLogin: clearKeychainBeforeLogin,
            expectedEmail: expectedEmail,
            restoreOriginalKeychainAfterSuccess: false,
            onAuthorizationURL: onAuthorizationURL
        )
    }

    func loginWithBrowser(
        homeDirectory: String? = nil,
        clearKeychainBeforeLogin: Bool,
        expectedEmail: String? = nil,
        restoreOriginalKeychainAfterSuccess: Bool = false,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        guard let binaryPath = locateBinary() else {
            throw AntigravityCLIError.notInstalled
        }
        cancelBrowserLogin()
        return try await executionGate.withLock { [self] in
            let originalToken = clearKeychainBeforeLogin ? (try? keychainTokens.currentToken()) : nil
            if clearKeychainBeforeLogin {
                // 临时移除系统钥匙串中的旧登录态，强制 agy 弹出浏览器进行新账号授权。
                try? keychainTokens.applyToken(nil)
            }
            var didSucceed = false
            defer {
                if clearKeychainBeforeLogin, (!didSucceed || restoreOriginalKeychainAfterSuccess), let originalToken {
                    try? keychainTokens.applyToken(originalToken)
                }
            }

            let result: UsageCommandResult
            if let usageRunner {
                result = try await usageRunner(binaryPath, homeDirectory, false)
            } else {
                result = try await runUsageCommand(
                    binaryPath: binaryPath,
                    homeDirectory: homeDirectory,
                    timeout: 90,
                    terminateOnAuthPrompt: false,
                    onAuthorizationURL: onAuthorizationURL,
                    registerLoginSession: true
                )
            }
            if result.cancelled {
                throw AntigravityCLIError.loginCancelled
            }
            if result.timedOut || Self.isTimedOutOutput(stderr: result.stderrData, stdout: result.stdoutData) {
                throw AntigravityCLIError.loginTimedOut
            }
            guard result.exitCode == 0 else {
                let detail = Self.cleanErrorOutput(result.stderrData, fallback: result.stdoutData)
                    ?? "exit code \(result.exitCode)"
                throw AntigravityCLIError.commandFailed(detail)
            }
            let freshToken = try? keychainTokens.currentToken()
            let actualEmail = freshToken.flatMap { keychainTokens.email(from: $0) }
            let expected = expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !expected.isEmpty {
                guard let actualEmail, actualEmail.caseInsensitiveCompare(expected) == .orderedSame else {
                    // 钥匙串里可能仍是上一个账号的静默登录态，绝不能把它写成目标账号凭据。
                    throw AntigravityCLIError.sessionAccountMismatch(
                        expected: expected,
                        actual: actualEmail ?? L10n.tr("未知账号")
                    )
                }
            }
            didSucceed = true
            // 登录成功后，CLI 已把新 token 写入钥匙串：立即捕获到该账号专属文件，
            // 之后查询该账号额度时即可覆写钥匙串、以正确身份读取。
            let loginEmail = actualEmail
            if let homeDirectory, !homeDirectory.isEmpty, let token = freshToken {
                try? Self.writeKeychainToken(token, homeDirectory: homeDirectory, fileManager: fileManager)
            }
            var snapshot = try Self.parseUsageJSON(result.stdoutData, now: now())
            let email = loginEmail ?? readAuthenticatedEmail(homeDirectory: homeDirectory)
            if let email {
                snapshot = AntigravityQuotaSnapshot(
                    buckets: snapshot.buckets,
                    fetchedAt: snapshot.fetchedAt,
                    accountEmail: email
                )
            }
            return snapshot
        }
    }

    /// 把当前钥匙串 token 捕获为指定账号的专属凭据（用于导入本机已登录账号）。
    func captureCurrentTokenIntoAccount(homeDirectory: String) throws {
        guard let token = try keychainTokens.currentToken() else {
            throw AntigravityCLIError.authenticationRequired
        }
        try Self.writeKeychainToken(token, homeDirectory: homeDirectory, fileManager: fileManager)
    }

    /// 覆写钥匙串 token 为目标账号的登录态（用于切换当前登录账号）。
    /// 返回是否成功覆写；账号没有专属 token 时返回 false。
    @discardableResult
    func activateAccountToken(homeDirectory: String) -> Bool {
        guard let token = Self.readKeychainToken(homeDirectory: homeDirectory, fileManager: fileManager) else {
            return false
        }
        do {
            try keychainTokens.applyToken(token)
            lock.withLock { activationEpoch &+= 1 }
            return true
        } catch {
            return false
        }
    }

    /// 串行覆写钥匙串 token 为目标账号的登录态，并在桌面端重启期间保护全局钥匙串不被后台刷新覆写。
    @discardableResult
    func activateAccountToken(homeDirectory: String, holdSeconds: TimeInterval) async -> Bool {
        guard let token = Self.readKeychainToken(homeDirectory: homeDirectory, fileManager: fileManager) else {
            return false
        }
        do {
            return try await executionGate.withLock { [self] in
                try keychainTokens.applyToken(token)
                lock.withLock { activationEpoch &+= 1 }
                if holdSeconds > 0 {
                    await executionGate.protectKeychain(for: holdSeconds, now: now())
                }
                return true
            }
        } catch {
            return false
        }
    }

    /// 兼容旧账号：早期版本只把 token 留在共享钥匙串，没有写入账号目录。
    /// 只有当前钥匙串邮箱与目标账号一致时才回填，避免把 A 的 token 写到 B 名下。
    @discardableResult
    func restoreCredentialFromCurrentKeychain(homeDirectory: String, matchingEmail: String) -> Bool {
        let email = matchingEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty,
              let token = try? keychainTokens.currentToken(),
              let tokenEmail = keychainTokens.email(from: token),
              tokenEmail.caseInsensitiveCompare(email) == .orderedSame else {
            return false
        }
        do {
            try Self.writeKeychainToken(token, homeDirectory: homeDirectory, fileManager: fileManager)
            return true
        } catch {
            return false
        }
    }

    /// 串行读取当前系统钥匙串中的 Antigravity 登录会话，避免在 `fetchUsage` / `loginWithBrowser`
    /// 临时覆写全局钥匙串期间读到中间态。
    func currentKeychainSession() async -> AntigravityKeychainSession? {
        (try? await executionGate.withLock { [self] in
            await Task.detached(priority: .utility) { [self] () -> AntigravityKeychainSession? in
                guard let token = try? keychainTokens.currentToken(),
                      let rawEmail = keychainTokens.email(from: token) else {
                    return nil
                }
                let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !email.isEmpty else { return nil }
                return AntigravityKeychainSession(email: email, token: token)
            }.value
        }) ?? nil
    }

    func submitAuthorizationCode(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let session = lock.withLock { activeLoginSession }
        guard let session, let data = "\(trimmed)\n".data(using: .utf8) else { return }
        session.write(data)
    }

    func cancelBrowserLogin() {
        let session = lock.withLock { () -> ActiveLoginSession? in
            guard let session = activeLoginSession else { return nil }
            session.isCancelled = true
            return session
        }
        if let session, session.process.isRunning {
            session.process.terminate()
        }
    }

    // MARK: - Subprocess Execution

    struct UsageCommandResult: Sendable {
        let exitCode: Int32
        let stdoutData: Data
        let stderrData: Data
        let authRequired: Bool
        let timedOut: Bool
        let cancelled: Bool
    }

    private final class UsageRunState: @unchecked Sendable {
        let lock = NSLock()
        let process = Process()
        var stdoutData = Data()
        var stderrData = Data()
        var authRequired = false
        var timedOut = false
        var didEmitAuthURL = false
        var started = false
        var cancelledByTask = false
        var finished = false
    }

    /// 额度查询子进程的浏览器隔离：在 PATH 前置一个只含 `open`/`xdg-open` 空实现的临时目录。
    /// 这是 `BROWSER` 环境变量之外的兜底；显式登录流程不会创建它。
    private final class BrowserLaunchGuard: @unchecked Sendable {
        let directory: URL?
        private let fileManager: FileManager

        init(fileManager: FileManager) {
            self.fileManager = fileManager
            let dir = fileManager.temporaryDirectory
                .appendingPathComponent("oneboard-agy-no-browser-\(UUID().uuidString)", isDirectory: true)
            do {
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
                let script = "#!/bin/sh\nexit 0\n"
                for name in ["open", "xdg-open"] {
                    let url = dir.appendingPathComponent(name)
                    try script.write(to: url, atomically: true, encoding: .utf8)
                    try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
                directory = dir
            } catch {
                directory = nil
            }
        }

        func cleanup() {
            guard let directory else { return }
            try? fileManager.removeItem(at: directory)
        }

        deinit { cleanup() }
    }

    private func runUsageCommand(
        binaryPath: String,
        homeDirectory: String?,
        timeout: TimeInterval,
        terminateOnAuthPrompt: Bool,
        onAuthorizationURL: (@Sendable (URL) -> Void)?,
        registerLoginSession: Bool
    ) async throws -> UsageCommandResult {
        let browserGuard = terminateOnAuthPrompt ? BrowserLaunchGuard(fileManager: fileManager) : nil
        defer { browserGuard?.cleanup() }
        let state = UsageRunState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = state.process
                process.executableURL = URL(fileURLWithPath: binaryPath)
                process.arguments = ["--print", "/usage", "--output-format", "json"]
                var env = Self.enrichedEnvironment(homeDirectory: homeDirectory)
                if terminateOnAuthPrompt {
                    // 额度查询时禁止 agy 自动拉起默认浏览器打开登录页。
                    env["BROWSER"] = "/usr/bin/true"
                    if let guardDirectory = browserGuard?.directory {
                        env["PATH"] = "\(guardDirectory.path):\(env["PATH"] ?? "")"
                    }
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe

                let ioQueue = DispatchQueue(label: "com.oneboard.antigravity-cli.io")

            func handleStderrChunk(_ chunk: Data) {
                enum Action {
                    case none
                    case terminateAuth
                    case emitURL(URL)
                }
                let action: Action = state.lock.withLock {
                    state.stderrData.append(chunk)
                    guard let text = String(data: state.stderrData, encoding: .utf8) else {
                        return .none
                    }
                    let hasPrompt = Self.containsAuthenticationPrompt(text)
                    if terminateOnAuthPrompt, hasPrompt {
                        state.authRequired = true
                        return .terminateAuth
                    }
                    if !terminateOnAuthPrompt,
                       let url = Self.extractAuthorizationURL(from: text, requireTerminator: true),
                       !state.didEmitAuthURL {
                        state.didEmitAuthURL = true
                        return .emitURL(url)
                    }
                    return .none
                }
                switch action {
                case .none:
                    break
                case .terminateAuth:
                    if process.isRunning { process.terminate() }
                case .emitURL(let url):
                    onAuthorizationURL?(url)
                }
            }

            let loginSession: ActiveLoginSession?
            var ptySlaveHandle: FileHandle?
            var ptyReadSource: DispatchSourceRead?

            if registerLoginSession {
                var masterFD: Int32 = -1
                var slaveFD: Int32 = -1
                if Darwin.openpty(&masterFD, &slaveFD, nil, nil, nil) == 0 {
                    let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
                    ptySlaveHandle = slaveHandle
                    process.standardInput = slaveHandle
                    process.standardError = slaveHandle

                    let session = ActiveLoginSession(process: process, masterFD: masterFD)
                    lock.withLock {
                        activeLoginSession = session
                    }
                    loginSession = session

                    let source = DispatchSource.makeReadSource(fileDescriptor: masterFD, queue: ioQueue)
                    source.setEventHandler {
                        var buffer = [UInt8](repeating: 0, count: 4096)
                        let n = Darwin.read(masterFD, &buffer, buffer.count)
                        if n > 0 {
                            handleStderrChunk(Data(bytes: buffer, count: n))
                        } else {
                            source.cancel()
                        }
                    }
                    source.setCancelHandler {
                        session.closeMaster()
                    }
                    source.resume()
                    ptyReadSource = source
                } else {
                    process.standardError = stderrPipe
                    let stdinPipe = Pipe()
                    process.standardInput = stdinPipe
                    let session = ActiveLoginSession(process: process, stdinPipe: stdinPipe)
                    lock.withLock {
                        activeLoginSession = session
                    }
                    loginSession = session
                }
            } else {
                process.standardInput = FileHandle.nullDevice
                process.standardError = stderrPipe
                loginSession = nil
            }

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                ioQueue.async {
                    let text: String? = state.lock.withLock {
                        state.stdoutData.append(chunk)
                        return String(data: state.stdoutData, encoding: .utf8)
                    }
                    guard terminateOnAuthPrompt, let text, Self.containsAuthenticationPrompt(text) else {
                        return
                    }
                    let shouldTerminate = state.lock.withLock { () -> Bool in
                        guard !state.finished else { return false }
                        state.authRequired = true
                        return true
                    }
                    if shouldTerminate, process.isRunning { process.terminate() }
                }
            }

            if ptyReadSource == nil {
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    ioQueue.async {
                        handleStderrChunk(chunk)
                    }
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                let shouldTerminate = state.lock.withLock { () -> Bool in
                    guard !state.finished else { return false }
                    state.timedOut = true
                    return true
                }
                if shouldTerminate, process.isRunning {
                    process.terminate()
                }
            }

            let activePtySource = ptyReadSource
            process.terminationHandler = { terminated in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                let remainingOut = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                let remainingErr = activePtySource == nil ? ((try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()) : Data()

                ioQueue.async {
                    activePtySource?.cancel()
                    if let loginSession {
                        self.lock.withLock {
                            if self.activeLoginSession === loginSession {
                                self.activeLoginSession = nil
                            }
                        }
                    }
                    let (result, cancelledByTask) = state.lock.withLock { () -> (UsageCommandResult, Bool) in
                        state.finished = true
                        state.stdoutData.append(remainingOut)
                        state.stderrData.append(remainingErr)
                        let cancelled = loginSession?.isCancelled ?? false
                        let commandResult = UsageCommandResult(
                            exitCode: terminated.terminationStatus,
                            stdoutData: state.stdoutData,
                            stderrData: state.stderrData,
                            authRequired: state.authRequired,
                            timedOut: state.timedOut,
                            cancelled: cancelled
                        )
                        return (commandResult, state.cancelledByTask)
                    }
                    if cancelledByTask {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: result)
                    }
                }
            }

            let cancelledBeforeStart = state.lock.withLock { () -> Bool in
                if state.cancelledByTask {
                    state.finished = true
                    return true
                }
                state.started = true
                return false
            }
            if cancelledBeforeStart {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                ptyReadSource?.cancel()
                try? ptySlaveHandle?.close()
                if let loginSession {
                    lock.withLock {
                        if activeLoginSession === loginSession {
                            activeLoginSession = nil
                        }
                    }
                }
                continuation.resume(throwing: CancellationError())
                return
            }

            do {
                try process.run()
                try? ptySlaveHandle?.close()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                ptyReadSource?.cancel()
                try? ptySlaveHandle?.close()
                if let loginSession {
                    lock.withLock {
                        if activeLoginSession === loginSession {
                            activeLoginSession = nil
                        }
                    }
                }
                continuation.resume(throwing: AntigravityCLIError.commandFailed(error.localizedDescription))
            }
        }
        } onCancel: {
            let shouldTerminate = state.lock.withLock { () -> Bool in
                state.cancelledByTask = true
                return state.started && !state.finished
            }
            if shouldTerminate, state.process.isRunning {
                state.process.terminate()
            }
        }
    }

    private struct ShellCommandResult {
        let exitCode: Int32
        let stdoutData: Data
        let stderrData: Data
        let timedOut: Bool
    }

    private final class ShellRunState: @unchecked Sendable {
        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()
        var timedOut = false
        var finished = false
    }

    private func runShellCommand(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ShellCommandResult {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.environment = Self.enrichedEnvironment()

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let state = ShellRunState()
            let ioQueue = DispatchQueue(label: "com.oneboard.antigravity-install.io")

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                ioQueue.async { state.lock.withLock { state.stdoutData.append(chunk) } }
            }
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                ioQueue.async { state.lock.withLock { state.stderrData.append(chunk) } }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                let shouldTerminate = state.lock.withLock { () -> Bool in
                    guard !state.finished else { return false }
                    state.timedOut = true
                    return true
                }
                if shouldTerminate, process.isRunning {
                    process.terminate()
                }
            }

            process.terminationHandler = { terminated in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let remOut = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                let remErr = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
                ioQueue.async {
                    let result = state.lock.withLock { () -> ShellCommandResult in
                        state.finished = true
                        state.stdoutData.append(remOut)
                        state.stderrData.append(remErr)
                        return ShellCommandResult(
                            exitCode: terminated.terminationStatus,
                            stdoutData: state.stdoutData,
                            stderrData: state.stderrData,
                            timedOut: state.timedOut
                        )
                    }
                    continuation.resume(returning: result)
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: AntigravityCLIError.installFailed(error.localizedDescription))
            }
        }
    }

    // MARK: - Pure Parsing Helpers

    static func extractAuthorizationURL(from text: String, requireTerminator: Bool = false) -> URL? {
        guard let range = text.range(of: "https://accounts.google.com/o/oauth2/") else {
            return nil
        }
        let tail = text[range.lowerBound...]
        let end: String.Index
        if let terminator = tail.firstIndex(where: { $0.isWhitespace }) {
            end = terminator
        } else if requireTerminator {
            return nil
        } else {
            end = tail.endIndex
        }
        let candidate = String(tail[..<end])
        return URL(string: candidate)
    }

    static func parseUsageJSON(_ data: Data, now: Date = Date()) throws -> AntigravityQuotaSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let dataNode = command["data"] as? [String: Any],
              let groups = dataNode["groups"] as? [[String: Any]] else {
            throw AntigravityCLIError.invalidOutput
        }

        var buckets: [AntigravityQuotaBucket] = []
        for group in groups {
            let groupName = (group["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !groupName.isEmpty,
                  let rawBuckets = group["buckets"] as? [[String: Any]] else { continue }
            for raw in rawBuckets {
                let id = (raw["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let windowName = (raw["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let window = (raw["window"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !id.isEmpty else { continue }

                let isDisabled = (raw["disabled"] as? Bool) ?? false
                let fraction: Double
                if isDisabled {
                    fraction = 0
                } else if let n = raw["remaining_fraction"] as? NSNumber {
                    fraction = n.doubleValue
                } else if let s = raw["remaining_fraction"] as? String, let parsed = Double(s) {
                    fraction = parsed
                } else {
                    fraction = 0
                }
                let clamped = max(0, min(1, fraction))
                let percent = Int((clamped * 100).rounded())
                let resetAt = (raw["reset_time"] as? String).flatMap(Self.parseISO8601)
                let detail = (raw["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                buckets.append(AntigravityQuotaBucket(
                    id: id,
                    groupName: groupName,
                    windowName: windowName.isEmpty ? window : windowName,
                    window: window,
                    remainingPercent: percent,
                    resetAt: resetAt,
                    detail: detail,
                    isDisabled: isDisabled
                ))
            }
        }

        guard !buckets.isEmpty else {
            throw AntigravityCLIError.invalidOutput
        }

        buckets.sort { lhs, rhs in
            let lp = groupPriority(lhs.groupName)
            let rp = groupPriority(rhs.groupName)
            if lp != rp { return lp < rp }
            if lhs.groupName != rhs.groupName { return lhs.groupName < rhs.groupName }
            let lw = windowPriority(lhs.window)
            let rw = windowPriority(rhs.window)
            if lw != rw { return lw < rw }
            return lhs.id < rhs.id
        }

        return AntigravityQuotaSnapshot(buckets: buckets, fetchedAt: now)
    }

    private static func groupPriority(_ groupName: String) -> Int {
        switch groupName {
        case "Gemini Models": return 0
        case "Claude and GPT models": return 1
        default: return 2
        }
    }

    private static func windowPriority(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h": return 0
        case "weekly": return 1
        default: return 2
        }
    }

    private static func parseISO8601(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    private static func enrichedEnvironment(homeDirectory: String? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let realHome = FileManager.default.homeDirectoryForCurrentUser.path
        let requiredPaths = [
            "\(realHome)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        var parts = (env["PATH"] ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        for path in requiredPaths where !parts.contains(path) {
            parts.append(path)
        }
        env["PATH"] = parts.joined(separator: ":")
        if let homeDirectory = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !homeDirectory.isEmpty {
            ensureKeychainsSymlinkIfNeeded(in: URL(fileURLWithPath: homeDirectory, isDirectory: true))
            env["HOME"] = homeDirectory
            env["XDG_CONFIG_HOME"] = "\(homeDirectory)/.config"
        }
        return env
    }

    private func readAuthenticatedEmail(homeDirectory: String?) -> String? {
        let resolvedHome: String
        if let home = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !home.isEmpty {
            resolvedHome = home
        } else {
            resolvedHome = fileManager.homeDirectoryForCurrentUser.path
        }
        let logURL = URL(fileURLWithPath: resolvedHome, isDirectory: true)
            .appendingPathComponent(".gemini/antigravity-cli/cli.log")
        guard let data = try? Data(contentsOf: logURL),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return Self.parseAuthenticatedEmail(fromLogText: text)
    }

    static func parseAuthenticatedEmail(fromLogText text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline)
        for line in lines.reversed() {
            let textLine = String(line)
            if let range = textLine.range(of: "OAuth: authenticated successfully as ") {
                let tail = String(textLine[range.upperBound...])
                let candidate = tail.split(separator: ",", maxSplits: 1).first
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                if candidate.contains("@"), !candidate.contains(" ") {
                    return candidate
                }
            }
            if let range = textLine.range(of: "applyAuthResult: email=") {
                let tail = String(textLine[range.upperBound...])
                let candidate = tail.split(separator: ",", maxSplits: 1).first
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                if candidate.contains("@"), !candidate.contains(" ") {
                    return candidate
                }
            }
        }
        return nil
    }

    static func isTimedOutOutput(stderr: Data, stdout: Data) -> Bool {
        let combined = [stderr, stdout]
            .compactMap { String(data: $0, encoding: .utf8)?.lowercased() }
            .joined(separator: "\n")
        if combined.contains("run 'agy' to log in") {
            return false
        }
        return combined.contains("authentication timed out")
    }

    private static func cleanErrorOutput(_ primary: Data, fallback: Data) -> String? {
        for data in [primary, fallback] {
            if let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                let singleLine = text
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                return String(singleLine.prefix(240))
            }
        }
        return nil
    }
}
