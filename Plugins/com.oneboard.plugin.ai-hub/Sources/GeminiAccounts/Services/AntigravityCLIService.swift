import Foundation
import Darwin


final class AntigravityCLIService: AntigravityCLIProviding, @unchecked Sendable {
    static let installScriptCommand = "curl -fsSL https://antigravity.google/cli/install.sh | bash"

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

    let now: @Sendable () -> Date
    let fileManager: FileManager
    let extraSearchPaths: [String]
    let keychainTokens: AntigravityKeychainTokenStoring
    let executionGate: AntigravityCLIExecutionGate
    let desktopAppStorageURL: URL
    let usageRunner: (@Sendable (_ binaryPath: String, _ homeDirectory: String?, _ terminateOnAuthPrompt: Bool) async throws -> UsageCommandResult)?
    let lock = NSLock()
    var activeLoginSession: ActiveLoginSession?
    var activationEpoch: UInt64 = 0

    final class ActiveLoginSession: @unchecked Sendable {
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
        desktopAppStorageURL: URL? = nil,
        usageRunner: (@Sendable (_ binaryPath: String, _ homeDirectory: String?, _ terminateOnAuthPrompt: Bool) async throws -> UsageCommandResult)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileManager = fileManager
        self.extraSearchPaths = extraSearchPaths
        self.keychainTokens = keychainTokens
        self.executionGate = executionGate
        self.desktopAppStorageURL = desktopAppStorageURL ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Antigravity/app_storage.json", isDirectory: false)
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
            let originalEmail = originalToken.flatMap { keychainTokens.email(from: $0) }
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
            let targetEmailForOverride = normalizedExpected ?? appliedAccountToken.flatMap { keychainTokens.email(from: $0) }
            var didOverrideKeychain = false
            // 目标账号有自己的 token 且与当前钥匙串不同时，才覆写钥匙串让 CLI 以该账号身份查询。
            if let appliedAccountToken, appliedAccountToken != originalToken {
                try keychainTokens.applyToken(appliedAccountToken)
                didOverrideKeychain = true
            }
            defer {
                // 查询后仅当期间未发生外部或手动切换账号时，才还原原本的登录态。
                let currentEpoch = lock.withLock { activationEpoch }
                if didOverrideKeychain, currentEpoch == startEpoch, let originalToken {
                    let currentAfterEmail = (try? keychainTokens.currentToken())
                        .flatMap { keychainTokens.email(from: $0) }
                    let matchesTarget = targetEmailForOverride.map { target in
                        currentAfterEmail?.caseInsensitiveCompare(target) == .orderedSame
                    } ?? false
                    let matchesOriginal = originalEmail.map { orig in
                        currentAfterEmail?.caseInsensitiveCompare(orig) == .orderedSame
                    } ?? false
                    if currentAfterEmail == nil || matchesTarget || matchesOriginal {
                        try? keychainTokens.applyToken(originalToken)
                    }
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

    func remainingKeychainProtection() async -> TimeInterval {
        await executionGate.remainingKeychainProtection(now: now())
    }

    func syncDesktopAppStorageEmail(_ email: String) {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              fileManager.fileExists(atPath: desktopAppStorageURL.path),
              let data = try? Data(contentsOf: desktopAppStorageURL),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = json["agy.onboarding.lastLoginUsername"] as? String else {
            return
        }
        guard current.caseInsensitiveCompare(trimmed) != .orderedSame else { return }
        json["agy.onboarding.lastLoginUsername"] = trimmed
        guard let updatedData = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else {
            return
        }
        try? updatedData.write(to: desktopAppStorageURL, options: .atomic)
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
}
