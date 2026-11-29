import Foundation

struct GeminiQuotaBucketSnapshot: Codable, Equatable, Sendable, Identifiable {
    let modelID: String
    let tokenType: String?
    let remainingPercent: Int
    let resetAt: Date?

    var id: String {
        if let tokenType, !tokenType.isEmpty {
            return "\(modelID)::\(tokenType)"
        }
        return modelID
    }

    var displayModelName: String {
        Self.formatModelName(modelID)
    }

    static func formatModelName(_ raw: String) -> String {
        let cleaned = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
        let parts = cleaned.split(separator: "-")
        guard !parts.isEmpty else { return cleaned }
        return parts.map { part in
            let token = String(part)
            switch token.lowercased() {
            case "gemini": return "Gemini"
            case "pro": return "Pro"
            case "flash": return "Flash"
            case "lite": return "Lite"
            case "ultra": return "Ultra"
            case "exp": return "Exp"
            case "preview": return "Preview"
            case "thinking": return "Thinking"
            default: return token
            }
        }.joined(separator: " ")
    }
}

struct GeminiAccountStatusSnapshot: Codable, Equatable, Sendable {
    let buckets: [GeminiQuotaBucketSnapshot]
    let tierID: String?
    let tierName: String?
    let projectID: String?
    let fetchedAt: Date
    var antigravityBuckets: [AntigravityQuotaBucket]? = nil

    init(
        buckets: [GeminiQuotaBucketSnapshot],
        tierID: String?,
        tierName: String?,
        projectID: String?,
        fetchedAt: Date,
        antigravityBuckets: [AntigravityQuotaBucket]? = nil
    ) {
        self.buckets = buckets
        self.tierID = tierID
        self.tierName = tierName
        self.projectID = projectID
        self.fetchedAt = fetchedAt
        self.antigravityBuckets = antigravityBuckets
    }

    var lowestRemainingPercent: Int? {
        if let agyLowest = antigravityBuckets?.map(\.remainingPercent).min(), !antigravityBuckets!.isEmpty {
            return agyLowest
        }
        return buckets.map(\.remainingPercent).min()
    }
}

struct GeminiAccountProfile: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var email: String
    var projectID: String?
    var tierName: String?
    var status: GeminiAccountStatusSnapshot?
    var statusError: String?
    var agyHomePath: String?
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        email: String,
        projectID: String? = nil,
        tierName: String? = nil,
        status: GeminiAccountStatusSnapshot? = nil,
        statusError: String? = nil,
        agyHomePath: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        self.projectID = Self.clean(projectID)
        self.tierName = Self.clean(tierName)
        self.status = status
        self.statusError = statusError
        self.agyHomePath = Self.cleanPreservingEmpty(agyHomePath)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 主标题优先展示真实 Google 邮箱；用户自定义别名时保留别名，邮箱由副标题展示。
    var primaryDisplayTitle: String {
        guard !email.isEmpty else { return title }
        if Self.isPlaceholderTitle(title) { return email }
        return title
    }

    var displayTitle: String {
        let primary = primaryDisplayTitle
        if primary.caseInsensitiveCompare(email) == .orderedSame || email.isEmpty {
            return primary
        }
        return "\(primary) · \(email)"
    }

    static func isPlaceholderTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Gemini" || trimmed == "本机 Antigravity"
            || trimmed == L10n.tr("本机 Antigravity") {
            return true
        }
        return trimmed.hasPrefix("Gemini 账号 ") || trimmed.hasPrefix("Gemini Account ")
    }

    var tierBadgeText: String? {
        guard let raw = Self.clean(tierName) ?? Self.clean(status?.tierName) ?? Self.clean(status?.tierID) else {
            return nil
        }
        let lower = raw.lowercased()
        if lower.contains("ultra") { return "ULTRA" }
        if lower.contains("pro") { return "PRO" }
        if lower.contains("standard") { return "STANDARD" }
        if lower.contains("enterprise") { return "ENTERPRISE" }
        if lower.contains("free") { return "FREE" }
        if lower.contains("legacy") { return "LEGACY" }
        return raw.uppercased()
    }

    var quotaGroupsSummary: [(groupTitle: String, fiveHour: Int?, weekly: Int?)] {
        guard let agy = status?.antigravityBuckets, !agy.isEmpty else { return [] }
        let orderedGroups: [(raw: String, title: String)] = [
            ("Gemini Models", L10n.tr("Gemini 模型")),
            ("Claude and GPT models", "Claude & GPT"),
        ]
        var result: [(groupTitle: String, fiveHour: Int?, weekly: Int?)] = []
        for group in orderedGroups {
            let matching = agy.filter { $0.groupName == group.raw }
            guard !matching.isEmpty else { continue }
            let fiveHour = matching.first(where: { $0.window.lowercased() == "5h" })?.remainingPercent
            let weekly = matching.first(where: { $0.window.lowercased() == "weekly" })?.remainingPercent
            result.append((groupTitle: group.title, fiveHour: fiveHour, weekly: weekly))
        }
        return result
    }

    var menuBarSummaryTitle: String {
        let groups = quotaGroupsSummary
        if groups.count >= 2 {
            let summary = groups.map { group in
                let shortName = group.groupTitle.hasPrefix("Gemini") ? "Gemini" : "Claude"
                let parts = [group.fiveHour.map { "\($0)%" }, group.weekly.map { "\($0)%" }].compactMap { $0 }
                return "\(shortName) \(parts.joined(separator: "/"))"
            }.joined(separator: " · ")
            return "\(displayTitle) (\(summary))"
        }
        guard let lowest = status?.lowestRemainingPercent else { return displayTitle }
        return "\(displayTitle) (\(L10n.format("剩余 %@%", String(describing: lowest))))"
    }

    func validate() throws {
        guard !title.isEmpty else { throw GeminiAccountError.invalidTitle }
    }

    static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func cleanPreservingEmpty(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct GeminiOAuthCredential: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    var tokenType: String?
    var scope: String?
    var expiresAt: Date

    var emailFromIDToken: String? {
        guard let idToken else { return nil }
        return Self.jwtEmail(idToken)
    }

    func encodedCLICredentialsData() throws -> Data {
        var object: [String: Any] = [
            "access_token": accessToken,
            "expiry_date": Int64((expiresAt.timeIntervalSince1970 * 1000).rounded()),
            "token_type": tokenType ?? "Bearer",
        ]
        if let refreshToken, !refreshToken.isEmpty { object["refresh_token"] = refreshToken }
        if let idToken, !idToken.isEmpty { object["id_token"] = idToken }
        if let scope, !scope.isEmpty { object["scope"] = scope }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        return data + Data([0x0A])
    }

    static func decodeCLICredentials(from data: Data, now: Date = Date()) throws -> GeminiOAuthCredential {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeminiAccountError.invalidAuthCache
        }
        let accessToken = clean(root["access_token"] as? String) ?? ""
        let refreshToken = clean(root["refresh_token"] as? String)
        guard !accessToken.isEmpty || refreshToken != nil else {
            throw GeminiAccountError.invalidAuthCache
        }
        let expiresAt: Date
        if let raw = number(root["expiry_date"]) {
            let seconds = raw > 10_000_000_000 ? raw / 1000.0 : raw
            expiresAt = Date(timeIntervalSince1970: seconds)
        } else if let expiresIn = number(root["expires_in"]), expiresIn > 0 {
            expiresAt = now.addingTimeInterval(expiresIn)
        } else {
            expiresAt = now
        }
        return GeminiOAuthCredential(
            accessToken: accessToken,
            refreshToken: refreshToken,
            idToken: clean(root["id_token"] as? String),
            tokenType: clean(root["token_type"] as? String),
            scope: clean(root["scope"] as? String),
            expiresAt: expiresAt
        )
    }

    static func jwtEmail(_ token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return clean(payload["email"] as? String)
    }

    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }
}

enum GeminiAccountError: LocalizedError, Equatable {
    case accountNotFound
    case authCacheMissing
    case invalidAuthCache
    case invalidTitle
    case invalidEmail
    case unsafeAuthCachePath
    case oauthCallbackUnavailable
    case oauthSessionExpired
    case oauthCancelled
    case oauthAuthorizationFailed(String)
    case oauthTokenExchangeFailed(String)
    case oauthInvalidResponse
    case oauthAccountMismatch(expected: String, actual: String)
    case credentialRefreshFailed(String)
    case accountStatusUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .accountNotFound:
            return L10n.tr("没有找到这个 Gemini 账号。")
        case .authCacheMissing:
            return L10n.tr("没有检测到本机 Gemini CLI 登录凭据（~/.gemini/oauth_creds.json）。")
        case .invalidAuthCache:
            return L10n.tr("Gemini 登录凭据格式无效，未执行保存或切换。")
        case .invalidTitle:
            return L10n.tr("账号名称不能为空。")
        case .invalidEmail:
            return L10n.tr("请输入有效的 Google 账号邮箱。")
        case .unsafeAuthCachePath:
            return L10n.tr("Gemini 登录凭据路径是符号链接，为避免覆盖其他文件，已停止操作。")
        case .oauthCallbackUnavailable:
            return L10n.tr("无法启动 Gemini 授权回调，请检查本机网络权限后重试。")
        case .oauthSessionExpired:
            return L10n.tr("Gemini 授权会话已失效，请重新发起授权。")
        case .oauthCancelled:
            return L10n.tr("已取消 Gemini 授权。")
        case .oauthAuthorizationFailed(let reason):
            return L10n.format("Gemini 授权失败：%@", reason)
        case .oauthTokenExchangeFailed(let reason):
            return L10n.format("Gemini 授权交换凭据失败：%@", reason)
        case .oauthInvalidResponse:
            return L10n.tr("Gemini 授权返回的账号信息不完整，未保存账号。")
        case .oauthAccountMismatch(let expected, let actual):
            return L10n.format("浏览器授权的账号是 %@，与填写的 %@ 不一致，未保存。", actual, expected)
        case .credentialRefreshFailed(let reason):
            return L10n.format("Gemini 登录凭据自动续期失败：%@", reason)
        case .accountStatusUnavailable(let reason):
            return L10n.format("暂时无法读取 Gemini 额度：%@", reason)
        }
    }
}
