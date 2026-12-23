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

    static func unifiedOAuthTokenFileURL(homeDirectory: String? = nil, fileManager: FileManager = .default) -> URL {
        let baseHome: URL
        if let home = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !home.isEmpty {
            baseHome = URL(fileURLWithPath: home, isDirectory: true)
        } else {
            baseHome = fileManager.homeDirectoryForCurrentUser
        }
        return baseHome
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
            .appendingPathComponent("antigravity-oauth-token-unified")
    }

    static func readOAuthTokenData(homeDirectory: String? = nil, fileManager: FileManager = .default) -> Data? {
        let url = oauthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try? Data(contentsOf: url)
    }

    static func readUnifiedOAuthTokenData(homeDirectory: String? = nil, fileManager: FileManager = .default) -> Data? {
        let url = unifiedOAuthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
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

    static func writeUnifiedOAuthTokenData(_ data: Data, homeDirectory: String? = nil, fileManager: FileManager = .default) throws {
        let url = unifiedOAuthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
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
        if let unifiedData = readUnifiedOAuthTokenData(homeDirectory: trimmed, fileManager: fileManager),
           !unifiedData.isEmpty {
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
        if let unifiedData = Self.readUnifiedOAuthTokenData(homeDirectory: nil, fileManager: fileManager),
           !unifiedData.isEmpty {
            return true
        }
        guard let data = Self.readOAuthTokenData(homeDirectory: nil, fileManager: fileManager) else {
            return false
        }
        return !data.isEmpty
    }

    /// 认证提示可能出现在 stderr，也可能出现在 stdout；额度查询路径在检测到后必须立刻终止。
    static func containsAuthenticationPrompt(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("authentication required")
            || text.localizedCaseInsensitiveContains("please sign in to view account usage")
            || text.localizedCaseInsensitiveContains("not signed in")
            || text.localizedCaseInsensitiveContains("invalid_grant")
            || text.localizedCaseInsensitiveContains("token has been expired or revoked")
            || text.localizedCaseInsensitiveContains("token expired")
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
        // 同步生成独立文件凭据，供 AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 额度查询使用。
        if let rawJSON = AntigravityKeychainTokenStore.rawJSONData(fromEncodedToken: token) {
            try? writeOAuthTokenData(rawJSON, homeDirectory: homeDirectory, fileManager: fileManager)
            let unifiedURL = unifiedOAuthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
            if AntigravityKeychainTokenStore.isUnifiedRawJSONCredential(rawJSON) {
                try? writeUnifiedOAuthTokenData(rawJSON, homeDirectory: homeDirectory, fileManager: fileManager)
            } else if fileManager.fileExists(atPath: unifiedURL.path) {
                // 移除旧的 unified 文件，避免 agy 优先读取陈旧凭据而忽略刚写入的新 token。
                try? fileManager.removeItem(at: unifiedURL)
            }
        }
    }

    private enum IsolatedCredentialSource: Int {
        case unified = 3
        case legacy = 2
        case keychain = 1
    }

    private struct IsolatedCredentialCandidate {
        let source: IsolatedCredentialSource
        let data: Data
        let url: URL
    }

    private func isNewerCandidate(
        _ lhs: IsolatedCredentialCandidate,
        than rhs: IsolatedCredentialCandidate
    ) -> Bool {
        let lhsExpiry = AntigravityKeychainTokenStore.expiryDate(fromRawJSONData: lhs.data)
        let rhsExpiry = AntigravityKeychainTokenStore.expiryDate(fromRawJSONData: rhs.data)
        if let lhsExpiry, let rhsExpiry, lhsExpiry != rhsExpiry {
            return lhsExpiry > rhsExpiry
        }
        let lhsMod = (try? fileManager.attributesOfItem(atPath: lhs.url.path)[.modificationDate]) as? Date ?? .distantPast
        let rhsMod = (try? fileManager.attributesOfItem(atPath: rhs.url.path)[.modificationDate]) as? Date ?? .distantPast
        if lhsMod != rhsMod {
            return lhsMod > rhsMod
        }
        return lhs.source.rawValue > rhs.source.rawValue
    }

    /// 为独立文件凭据模式准备 `$HOME/.gemini/antigravity-cli/antigravity-oauth-token`（兼容 `-unified`）。
    /// 仅从账号自有目录读取，禁止回退到系统钥匙串或用户真实 HOME。
    func prepareIsolatedFileToken(homeDirectory: String, expectedEmail: String?) throws -> Data {
        let trimmedHome = homeDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHome.isEmpty else {
            throw AntigravityCLIError.authenticationRequired
        }
        let unifiedURL = Self.unifiedOAuthTokenFileURL(homeDirectory: trimmedHome, fileManager: fileManager)
        let oauthURL = Self.oauthTokenFileURL(homeDirectory: trimmedHome, fileManager: fileManager)
        let kcURL = Self.keychainTokenFileURL(homeDirectory: trimmedHome, fileManager: fileManager)

        var candidates: [IsolatedCredentialCandidate] = []
        if let rawUnified = Self.readUnifiedOAuthTokenData(homeDirectory: trimmedHome, fileManager: fileManager),
           AntigravityKeychainTokenStore.isValidRawJSONCredential(rawUnified) {
            candidates.append(IsolatedCredentialCandidate(source: .unified, data: rawUnified, url: unifiedURL))
        }
        if let rawFileData = Self.readOAuthTokenData(homeDirectory: trimmedHome, fileManager: fileManager),
           AntigravityKeychainTokenStore.isValidRawJSONCredential(rawFileData) {
            candidates.append(IsolatedCredentialCandidate(source: .legacy, data: rawFileData, url: oauthURL))
        }
        if let kcTokenString = Self.readKeychainToken(homeDirectory: trimmedHome, fileManager: fileManager),
           let kcData = AntigravityKeychainTokenStore.rawJSONData(fromEncodedToken: kcTokenString),
           AntigravityKeychainTokenStore.isValidRawJSONCredential(kcData) {
            candidates.append(IsolatedCredentialCandidate(source: .keychain, data: kcData, url: kcURL))
        }

        guard !candidates.isEmpty else {
            throw AntigravityCLIError.authenticationRequired
        }

        let normalizedExpected: String? = {
            guard let e = expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !e.isEmpty else {
                return nil
            }
            return e
        }()

        func matchesExpected(_ data: Data) -> Bool {
            guard let normalizedExpected else { return true }
            guard let email = AntigravityKeychainTokenStore.email(fromRawJSONData: data) else { return true }
            return email.caseInsensitiveCompare(normalizedExpected) == .orderedSame
        }

        let matching = candidates.filter { matchesExpected($0.data) }
        guard !matching.isEmpty else {
            let actual = candidates
                .compactMap { AntigravityKeychainTokenStore.email(fromRawJSONData: $0.data) }
                .first ?? ""
            throw AntigravityCLIError.sessionAccountMismatch(expected: normalizedExpected ?? "", actual: actual)
        }

        var selected = matching[0]
        for candidate in matching.dropFirst() {
            if isNewerCandidate(candidate, than: selected) {
                selected = candidate
            }
        }

        // agy 优先读取 antigravity-oauth-token-unified，确保磁盘状态与选中的最新凭据一致。
        if fileManager.fileExists(atPath: unifiedURL.path) {
            if selected.source != .unified {
                if AntigravityKeychainTokenStore.isUnifiedRawJSONCredential(selected.data) {
                    try Self.writeUnifiedOAuthTokenData(selected.data, homeDirectory: trimmedHome, fileManager: fileManager)
                } else {
                    try? fileManager.removeItem(at: unifiedURL)
                    try Self.writeOAuthTokenData(selected.data, homeDirectory: trimmedHome, fileManager: fileManager)
                }
            }
        } else if selected.source != .legacy {
            try Self.writeOAuthTokenData(selected.data, homeDirectory: trimmedHome, fileManager: fileManager)
        }
        return selected.data
    }

    /// 额度查询完成后，若 `agy` 自动续期了文件凭据（兼容 `-unified`）且邮箱匹配，同步编码回写 `keychain-token`，
    /// 保证后续「切换账号」写入系统钥匙串时使用最新凭据。
    @discardableResult
    func syncRefreshedFileTokenToKeychainStore(homeDirectory: String, expectedEmail: String?) -> String? {
        let unifiedURL = Self.unifiedOAuthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
        let oauthURL = Self.oauthTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)

        var candidates: [IsolatedCredentialCandidate] = []
        if let unifiedData = Self.readUnifiedOAuthTokenData(homeDirectory: homeDirectory, fileManager: fileManager),
           AntigravityKeychainTokenStore.isValidRawJSONCredential(unifiedData) {
            candidates.append(IsolatedCredentialCandidate(source: .unified, data: unifiedData, url: unifiedURL))
        }
        if let fileData = Self.readOAuthTokenData(homeDirectory: homeDirectory, fileManager: fileManager),
           AntigravityKeychainTokenStore.isValidRawJSONCredential(fileData) {
            candidates.append(IsolatedCredentialCandidate(source: .legacy, data: fileData, url: oauthURL))
        }
        guard var chosen = candidates.first else {
            return nil
        }
        for candidate in candidates.dropFirst() {
            if isNewerCandidate(candidate, than: chosen) {
                chosen = candidate
            }
        }

        let email = AntigravityKeychainTokenStore.email(fromRawJSONData: chosen.data)
        if let expected = expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expected.isEmpty,
           let email,
           email.caseInsensitiveCompare(expected) != .orderedSame {
            // 邮箱不符时拒绝回写，防止污染账号凭据文件。
            return email
        }
        if let encoded = AntigravityKeychainTokenStore.encodedToken(fromRawJSONData: chosen.data) {
            let existing = Self.readKeychainToken(homeDirectory: homeDirectory, fileManager: fileManager)
            if existing != encoded {
                let url = Self.keychainTokenFileURL(homeDirectory: homeDirectory, fileManager: fileManager)
                let dir = url.deletingLastPathComponent()
                if !fileManager.fileExists(atPath: dir.path) {
                    try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                }
                try? encoded.data(using: .utf8)?.write(to: url, options: .atomic)
                try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
        }
        return email
    }

    private struct CLILogIdentity: Equatable {
        let resolvedPath: String
        let inode: UInt64?
        let modificationDate: Date?
        let size: UInt64?
    }

    private func cliLogIdentity(homeDirectory: String) -> CLILogIdentity? {
        let logURL = URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".gemini/antigravity-cli/cli.log")
            .resolvingSymlinksInPath()
        guard fileManager.fileExists(atPath: logURL.path) else { return nil }
        let attrs = try? fileManager.attributesOfItem(atPath: logURL.path)
        let inode = (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value
        let modDate = attrs?[.modificationDate] as? Date
        let size = (attrs?[.size] as? NSNumber)?.uint64Value
        return CLILogIdentity(resolvedPath: logURL.path, inode: inode, modificationDate: modDate, size: size)
    }

    private func readFreshTransientAuthErrorFromLog(homeDirectory: String, before: CLILogIdentity?) -> String? {
        guard let after = cliLogIdentity(homeDirectory: homeDirectory),
              after != before else {
            return nil
        }
        let maxBytes: UInt64 = 32_768
        let data: Data
        if let size = after.size, size > maxBytes,
           let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: after.resolvedPath)) {
            defer { try? handle.close() }
            try? handle.seek(toOffset: size - maxBytes)
            data = (try? handle.readToEnd()) ?? Data()
        } else if let fullData = try? Data(contentsOf: URL(fileURLWithPath: after.resolvedPath)) {
            data = fullData
        } else {
            return nil
        }
        let text = String(decoding: data, as: UTF8.self)
        return Self.classifyTransientAuthRefreshError(fromLogText: text)
    }

    private func resolveUsageAuthError(
        stdout: Data,
        stderr: Data,
        homeDirectory: String,
        logBefore: CLILogIdentity?
    ) -> AntigravityCLIError {
        let combined = [stderr, stdout].map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n").lowercased()
        if combined.contains("invalid_grant")
            || combined.contains("token has been expired or revoked")
            || combined.contains("unauthorized_client") {
            return .authenticationRequired
        }
        if let transient = readFreshTransientAuthErrorFromLog(homeDirectory: homeDirectory, before: logBefore) {
            return .commandFailed(transient)
        }
        return .authenticationRequired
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
        let stdinPipe = Pipe()
        var isCancelled = false
        var submitted = false
        var writeFailed = false

        init(process: Process) {
            self.process = process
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

    /// 通过 `AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1` 使用账号独立文件凭据查询额度。
    /// 全程不读写 macOS 系统登录钥匙串，禁止回退到共享钥匙串，支持多账号安全并发查询。
    func fetchUsage(homeDirectory: String? = nil, expectedEmail: String? = nil) async throws -> AntigravityQuotaSnapshot {
        guard let binaryPath = locateBinary() else {
            throw AntigravityCLIError.notInstalled
        }
        guard let trimmedHome = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedHome.isEmpty else {
            throw AntigravityCLIError.authenticationRequired
        }
        let expected = expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedExpected = (expected?.isEmpty == false) ? expected : nil

        try Task.checkCancellation()
        _ = try prepareIsolatedFileToken(homeDirectory: trimmedHome, expectedEmail: normalizedExpected)

        var successResult: UsageCommandResult?
        for attempt in 0..<2 {
            try Task.checkCancellation()
            let canRetry = attempt == 0
            let logBefore = cliLogIdentity(homeDirectory: trimmedHome)
            let result: UsageCommandResult
            if let usageRunner {
                result = try await usageRunner(binaryPath, trimmedHome, true)
            } else {
                result = try await runCLICommand(
                    binaryPath: binaryPath,
                    homeDirectory: trimmedHome,
                    timeout: 20,
                    onAuthorizationURL: nil
                )
            }
            if result.authRequired {
                let err = resolveUsageAuthError(
                    stdout: result.stdoutData,
                    stderr: result.stderrData,
                    homeDirectory: trimmedHome,
                    logBefore: logBefore
                )
                if canRetry, case .commandFailed = err {
                    try await Task.sleep(for: .milliseconds(450))
                    continue
                }
                throw err
            }
            if result.timedOut {
                if canRetry {
                    try await Task.sleep(for: .milliseconds(450))
                    continue
                }
                throw AntigravityCLIError.commandFailed(L10n.tr("读取额度超时，请重试。"))
            }
            guard result.exitCode == 0 else {
                let detail = Self.cleanErrorOutput(result.stderrData, fallback: result.stdoutData)
                    ?? "exit code \(result.exitCode)"
                if Self.containsAuthenticationPrompt(detail)
                    || detail.localizedCaseInsensitiveContains("unauthenticated") {
                    let err = resolveUsageAuthError(
                        stdout: result.stdoutData,
                        stderr: result.stderrData,
                        homeDirectory: trimmedHome,
                        logBefore: logBefore
                    )
                    if canRetry, case .commandFailed = err {
                        try await Task.sleep(for: .milliseconds(450))
                        continue
                    }
                    throw err
                }
                if let friendly = Self.friendlyTransientNetworkError(from: detail) {
                    if canRetry {
                        try await Task.sleep(for: .milliseconds(450))
                        continue
                    }
                    throw AntigravityCLIError.commandFailed(friendly)
                }
                throw AntigravityCLIError.commandFailed(detail)
            }
            successResult = result
            break
        }
        guard let result = successResult else {
            throw AntigravityCLIError.commandFailed(L10n.tr("网络连接中途断开，请检查网络或代理后重试。"))
        }

        let refreshedEmail = syncRefreshedFileTokenToKeychainStore(
            homeDirectory: trimmedHome,
            expectedEmail: normalizedExpected
        )
        var snapshot = try Self.parseUsageJSON(result.stdoutData, now: now())
        let email = refreshedEmail ?? readAuthenticatedEmail(homeDirectory: trimmedHome)
        if let email {
            snapshot = AntigravityQuotaSnapshot(
                buckets: snapshot.buckets,
                fetchedAt: snapshot.fetchedAt,
                accountEmail: email
            )
        }
        return snapshot
    }

    private func loginKeychainTokens() throws -> (active: String?, unified: String?) {
        do {
            return try (keychainTokens.currentToken(), keychainTokens.unifiedToken())
        } catch AntigravityCLIError.commandFailed(let detail) {
            throw AntigravityCLIError.loginFailed(detail)
        }
    }

    /// 登录只负责获取并保存身份。额度通过原有的只读刷新路径单独查询。
    func loginWithBrowser(
        homeDirectory: String?,
        expectedEmail: String?,
        restoreOriginalKeychainAfterSuccess: Bool,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> String {
        guard let binaryPath = locateBinary() else { throw AntigravityCLIError.notInstalled }
        return try await executionGate.withLock { [self] in
            try Task.checkCancellation()
            // login --no-browser 即使已有会话也会生成新的授权链接，无需先删除钥匙串。
            let before = try loginKeychainTokens()
            try Task.checkCancellation()
            let result = try await runCLICommand(
                binaryPath: binaryPath,
                homeDirectory: homeDirectory,
                timeout: 60,
                onAuthorizationURL: onAuthorizationURL
            )
            if result.cancelled || Task.isCancelled { throw AntigravityCLIError.loginCancelled }
            let after = try loginKeychainTokens()
            // 不能固定优先某个钥匙串项，另一种 CLI 可能只更新其中一个。
            let newUnified = after.unified != before.unified ? after.unified : nil
            let newActive = after.active != before.active ? after.active : nil
            guard let token = newUnified ?? newActive else {
                if after.active == nil && after.unified == nil {
                    throw AntigravityCLIError.loginFailed(L10n.tr("Antigravity CLI 已退出，但钥匙串里没有登录凭据。"))
                }
                throw AntigravityCLIError.loginFailed(L10n.tr("Antigravity 未写入新凭据，钥匙串中仍是原账号。"))
            }
            var saved = false
            var changedActive = newActive == token ? newActive : nil
            defer {
                if !saved || restoreOriginalKeychainAfterSuccess {
                    if let changedActive, (try? keychainTokens.currentToken()) == changedActive {
                        try? keychainTokens.applyToken(before.active)
                    }
                    if let newUnified, (try? keychainTokens.unifiedToken()) == newUnified {
                        try? keychainTokens.applyUnifiedToken(before.unified)
                    }
                }
            }
            try Task.checkCancellation()
            guard let email = keychainTokens.email(from: token)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  email.contains("@") else {
                throw AntigravityCLIError.loginFailed(L10n.tr("Antigravity 登录凭据中缺少账号邮箱，无法保存账号。"))
            }
            if let expected = expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
               !expected.isEmpty, email.caseInsensitiveCompare(expected) != .orderedSame {
                throw AntigravityCLIError.sessionAccountMismatch(expected: expected, actual: email)
            }
            // 给非当前账号续登时只保存其独立凭据。激活新账号前复核活动项，避免覆盖外部切换。
            if !restoreOriginalKeychainAfterSuccess, token != after.active {
                guard newActive == nil, try keychainTokens.currentToken() == before.active else {
                    throw AntigravityCLIError.loginFailed(L10n.tr("登录期间 Antigravity 当前账号发生变化，请重新登录。"))
                }
                do {
                    try keychainTokens.applyToken(token)
                    changedActive = token
                    guard try keychainTokens.currentToken() == token else {
                        throw AntigravityCLIError.loginFailed(L10n.tr("Antigravity 未能启用新账号的登录凭据。"))
                    }
                } catch AntigravityCLIError.commandFailed(let detail) {
                    throw AntigravityCLIError.loginFailed(detail)
                }
            }
            if let homeDirectory, !homeDirectory.isEmpty {
                do {
                    try Self.writeKeychainToken(token, homeDirectory: homeDirectory, fileManager: fileManager)
                } catch {
                    throw AntigravityCLIError.loginFailed(L10n.format("无法保存 Antigravity 账号凭据（文件错误 %@）。", String((error as NSError).code)))
                }
            }
            saved = true
            return email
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
            if (try? keychainTokens.unifiedToken()) != nil {
                try? keychainTokens.applyUnifiedToken(token)
            }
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
                if (try? keychainTokens.unifiedToken()) != nil {
                    try? keychainTokens.applyUnifiedToken(token)
                }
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
        guard !trimmed.isEmpty, trimmed.utf8.count <= 4096, !trimmed.contains(where: \.isNewline) else { return }
        let session = lock.withLock { () -> ActiveLoginSession? in
            guard let session = activeLoginSession, !session.isCancelled, !session.submitted else { return nil }
            session.submitted = true
            return session
        }
        guard let session else { return }
        do {
            try session.stdinPipe.fileHandleForWriting.write(contentsOf: Data("\(trimmed)\n".utf8))
        } catch {
            lock.withLock { session.writeFailed = true }
            if session.process.isRunning { session.process.terminate() }
        }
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
