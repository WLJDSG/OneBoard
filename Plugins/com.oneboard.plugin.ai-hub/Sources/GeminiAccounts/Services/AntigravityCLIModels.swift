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
    func remainingKeychainProtection() async -> TimeInterval
    func syncDesktopAppStorageEmail(_ email: String)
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

    func remainingKeychainProtection() async -> TimeInterval {
        0
    }

    func syncDesktopAppStorageEmail(_ email: String) {}
}

