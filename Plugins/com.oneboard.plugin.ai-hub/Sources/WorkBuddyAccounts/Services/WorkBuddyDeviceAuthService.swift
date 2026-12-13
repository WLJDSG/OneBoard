import Foundation
import SQLite3

/// WorkBuddy 设备码登录（网页授权，免粘贴 Token/Cookie）。
///
/// 复用桌面端的登录 state 流程（参考 cockpit-tools 已验证的官方接口，无需注册开放平台应用）：
/// 1. `POST https://copilot.tencent.com/v2/plugin/auth/state?platform=workbuddy` → `{ state, authUrl }`
/// 2. 浏览器打开 `authUrl`（附加 `loginSessionId`），用户完成官方登录（微信扫码 / 验证码等）
/// 3. 轮询 `GET /v2/plugin/auth/token?state=...` → 拿到 `accessToken`、`refreshToken`、`expiresAt`、`uid`
/// 4. `GET /v2/plugin/login/account?state=...`（Bearer token）→ 账号信息 / 邮箱 / 企业信息
///
/// 全程用户只需在网页完成一次官方登录，凭据自动落库。
struct WorkBuddyDeviceAuthSession: Sendable {
    let state: String
    let authorizationURL: URL
}

struct WorkBuddyAuthTokenResult: Sendable, Equatable {
    let accessToken: String
    let refreshToken: String?
    let expiresAt: Date?
    let uid: String?
}

struct WorkBuddyAccountInfoResult: Sendable, Equatable {
    let email: String?
    let uid: String?
    let nickname: String?
    let avatarURL: String?
    let enterpriseId: String?
    let enterpriseName: String?
}

enum WorkBuddyDeviceAuthError: LocalizedError, Equatable {
    case invalidResponse
    case loginFailed(String)
    case timedOut
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return L10n.tr("WorkBuddy 登录响应格式无效。")
        case .loginFailed(let message):
            return L10n.format("WorkBuddy 登录失败：%@", message)
        case .timedOut:
            return L10n.tr("登录等待超时，请重试。")
        case .cancelled:
            return L10n.tr("已取消 WorkBuddy 登录。")
        }
    }
}

protocol WorkBuddyDeviceAuthProviding: Sendable {
    func beginLogin() async throws -> WorkBuddyDeviceAuthSession
    func waitForToken(
        state: String,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> String
    func waitForAuthResult(
        state: String,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> WorkBuddyAuthTokenResult
    func fetchAccountEmail(accessToken: String, state: String) async -> String?
    func fetchAccountInfo(accessToken: String, state: String?) async -> WorkBuddyAccountInfoResult?
    func refreshAccessToken(_ refreshToken: String) async throws -> WorkBuddyAuthTokenResult
}

extension WorkBuddyDeviceAuthProviding {
    func waitForAuthResult(
        state: String,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> WorkBuddyAuthTokenResult {
        let token = try await waitForToken(state: state, isCancelled: isCancelled, onProgress: onProgress)
        return WorkBuddyAuthTokenResult(accessToken: token, refreshToken: nil, expiresAt: nil, uid: nil)
    }

    func fetchAccountInfo(accessToken: String, state: String?) async -> WorkBuddyAccountInfoResult? {
        guard let email = await fetchAccountEmail(accessToken: accessToken, state: state ?? "") else {
            return nil
        }
        return WorkBuddyAccountInfoResult(email: email, uid: nil, nickname: nil, avatarURL: nil, enterpriseId: nil, enterpriseName: nil)
    }

    func refreshAccessToken(_ refreshToken: String) async throws -> WorkBuddyAuthTokenResult {
        throw WorkBuddyDeviceAuthError.invalidResponse
    }
}

final class WorkBuddyDeviceAuthService: WorkBuddyDeviceAuthProviding {
    static let defaultBaseURL = WorkBuddyCredential.defaultBaseURL
    // WorkBuddy 与 CodeBuddy 共用同一网关校验，缺少浏览器 User-Agent 会返回 403 / code=10085。
    static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private let baseURL: String
    private let dataLoader: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async -> Void

    init(
        baseURL: String = WorkBuddyDeviceAuthService.defaultBaseURL,
        session: URLSession = .shared,
        dataLoader: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { interval in
            try? await Task.sleep(for: .milliseconds(Int(interval * 1000)))
        }
    ) {
        self.baseURL = baseURL
        self.dataLoader = dataLoader ?? { request in try await session.data(for: request) }
        self.now = now
        self.sleep = sleep
    }

    func beginLogin() async throws -> WorkBuddyDeviceAuthSession {
        let normalized = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(normalized)/v2/plugin/auth/state?platform=workbuddy") else {
            throw WorkBuddyDeviceAuthError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data("{}".utf8)
        let (data, response) = try await dataLoader(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]),
              let payload = root["data"] as? [String: Any],
              let state = payload["state"] as? String, !state.isEmpty,
              let authURLString = payload["authUrl"] as? String,
              let rawURL = URL(string: authURLString) else {
            throw WorkBuddyDeviceAuthError.invalidResponse
        }
        let decoratedURL = Self.decorateAuthURL(rawURL, loginSessionId: "wb_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())")
        return WorkBuddyDeviceAuthSession(state: state, authorizationURL: decoratedURL)
    }

    func waitForToken(
        state: String,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let result = try await waitForAuthResult(state: state, isCancelled: isCancelled, onProgress: onProgress)
        return result.accessToken
    }

    func waitForAuthResult(
        state: String,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> WorkBuddyAuthTokenResult {
        let normalized = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(normalized)/v2/plugin/auth/token?state=\(state)") else {
            throw WorkBuddyDeviceAuthError.invalidResponse
        }
        let deadline = now().addingTimeInterval(180) // 3 分钟，足够用户扫码登录
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("true", forHTTPHeaderField: "X-No-Authorization")
        request.setValue("true", forHTTPHeaderField: "X-No-User-Id")

        while true {
            if isCancelled() { throw WorkBuddyDeviceAuthError.cancelled }
            if now() > deadline { throw WorkBuddyDeviceAuthError.timedOut }

            let (data, response) = try await dataLoader(request)
            guard let http = response as? HTTPURLResponse else {
                throw WorkBuddyDeviceAuthError.invalidResponse
            }
            let root = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let code = Self.intValue(root["code"])
            if code == 0, let payload = root["data"] as? [String: Any],
               let token = (payload["accessToken"] as? String)
                   ?? (payload["access_token"] as? String), !token.isEmpty {
                return Self.parseTokenPayload(payload, accessToken: token, now: now())
            }
            // code=11217 / "login ing..." 表示用户尚未完成网页登录，继续轮询。
            let message = root["msg"] as? String ?? L10n.tr("等待网页登录…")
            onProgress(message)
            guard (200..<300).contains(http.statusCode) else {
                throw WorkBuddyDeviceAuthError.loginFailed("HTTP \(http.statusCode)")
            }
            await sleep(1.5)
        }
    }

    func fetchAccountEmail(accessToken: String, state: String) async -> String? {
        await fetchAccountInfo(accessToken: accessToken, state: state)?.email
    }

    func fetchAccountInfo(accessToken: String, state: String?) async -> WorkBuddyAccountInfoResult? {
        let normalized = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        let query = state.flatMap { $0.isEmpty ? nil : "?state=\($0)" } ?? ""
        guard let url = URL(string: "\(normalized)/v2/plugin/login/account\(query)") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("true", forHTTPHeaderField: "X-No-User-Id")
        request.setValue("true", forHTTPHeaderField: "X-No-Enterprise-Id")
        request.setValue("true", forHTTPHeaderField: "X-No-Department-Info")
        guard let result = try? await dataLoader(request),
              let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = (try? JSONSerialization.jsonObject(with: result.0) as? [String: Any]) else {
            return nil
        }
        let dataNode = (root["data"] as? [String: Any]) ?? root
        let userNode = dataNode["user"] as? [String: Any]
        let email = WorkBuddyAccountProfile.clean(
            (dataNode["email"] as? String)
                ?? (userNode?["email"] as? String)
                ?? (root["email"] as? String)
        )
        let uid = WorkBuddyAccountProfile.clean(
            Self.stringScalar(dataNode["uid"])
                ?? Self.stringScalar(userNode?["uid"])
                ?? Self.stringScalar(dataNode["userId"])
        )
        let nickname = WorkBuddyAccountProfile.clean(
            (dataNode["nickname"] as? String)
                ?? (userNode?["nickname"] as? String)
                ?? (dataNode["name"] as? String)
        )
        let avatarURL = WorkBuddyAccountProfile.clean(
            (dataNode["avatar"] as? String)
                ?? (dataNode["avatarUrl"] as? String)
                ?? (dataNode["headImgUrl"] as? String)
                ?? (userNode?["avatar"] as? String)
                ?? (userNode?["avatarUrl"] as? String)
                ?? (userNode?["headImgUrl"] as? String)
        )
        let enterpriseId = WorkBuddyAccountProfile.clean(
            Self.stringScalar(dataNode["enterpriseId"])
                ?? Self.stringScalar(dataNode["enterprise_id"])
                ?? Self.stringScalar(userNode?["enterpriseId"])
        )
        let enterpriseName = WorkBuddyAccountProfile.clean(
            (dataNode["enterpriseName"] as? String)
                ?? (dataNode["enterprise_name"] as? String)
                ?? (userNode?["enterpriseName"] as? String)
        )
        return WorkBuddyAccountInfoResult(
            email: email,
            uid: uid,
            nickname: nickname,
            avatarURL: avatarURL,
            enterpriseId: enterpriseId,
            enterpriseName: enterpriseName
        )
    }

    func refreshAccessToken(_ refreshToken: String) async throws -> WorkBuddyAuthTokenResult {
        let normalized = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(normalized)/v2/plugin/auth/token/refresh") else {
            throw WorkBuddyDeviceAuthError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["refreshToken": refreshToken])
        let (data, response) = try await dataLoader(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]),
              Self.intValue(root["code"]) == 0,
              let payload = root["data"] as? [String: Any],
              let token = (payload["accessToken"] as? String) ?? (payload["access_token"] as? String),
              !token.isEmpty else {
            throw WorkBuddyDeviceAuthError.loginFailed(L10n.tr("刷新 WorkBuddy 登录态失败"))
        }
        return Self.parseTokenPayload(payload, accessToken: token, now: now())
    }

    /// 从本机 WorkBuddy 桌面端 `state.vscdb` 只读导入已登录 Token。
    static func importFromLocalDesktop(
        stateDBURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> (token: String, uid: String?)? {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let dbURL = stateDBURL ?? appSupport
            .appendingPathComponent("WorkBuddy/User/globalStorage/state.vscdb", isDirectory: false)
        guard fileManager.fileExists(atPath: dbURL.path) else { return nil }

        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT key, value FROM ItemTable WHERE key LIKE '%workbuddy%' OR key LIKE '%auth%' OR key LIKE '%token%'"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        var rows: [(String, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let key = PluginSQLiteDatabase.columnText(stmt, index: 0),
               let value = PluginSQLiteDatabase.columnText(stmt, index: 1) {
                rows.append((key, value))
            }
        }

        for (_, rawValue) in rows {
            if let data = rawValue.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data),
               let extracted = extractTokenAndUID(from: json) {
                return extracted
            }
        }
        return nil
    }

    private static func extractTokenAndUID(from json: Any) -> (token: String, uid: String?)? {
        if let dict = json as? [String: Any] {
            let token = (dict["accessToken"] as? String)
                ?? (dict["access_token"] as? String)
                ?? (dict["token"] as? String)
            if let token = WorkBuddyAccountProfile.clean(token), token.count >= 12 {
                let uid = WorkBuddyAccountProfile.clean(stringScalar(dict["uid"]) ?? stringScalar(dict["userId"]))
                return (token, uid)
            }
            for value in dict.values {
                if let nested = extractTokenAndUID(from: value) {
                    return nested
                }
            }
        } else if let array = json as? [Any] {
            for item in array {
                if let nested = extractTokenAndUID(from: item) {
                    return nested
                }
            }
        }
        return nil
    }

    private static func decorateAuthURL(_ url: URL, loginSessionId: String) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == "loginSessionId" }) {
            items.append(URLQueryItem(name: "loginSessionId", value: loginSessionId))
        }
        components.queryItems = items
        return components.url ?? url
    }

    private static func parseTokenPayload(_ payload: [String: Any], accessToken: String, now: Date) -> WorkBuddyAuthTokenResult {
        let refreshToken = WorkBuddyAccountProfile.clean(
            (payload["refreshToken"] as? String) ?? (payload["refresh_token"] as? String)
        )
        let uid = WorkBuddyAccountProfile.clean(
            stringScalar(payload["uid"]) ?? stringScalar(payload["userId"])
        )
        var expiresAt: Date?
        if let rawAt = intValue(payload["expiresAt"] ?? payload["expires_at"]), rawAt > 0 {
            let seconds = rawAt > 100_000_000_000 ? TimeInterval(rawAt) / 1000.0 : TimeInterval(rawAt)
            expiresAt = Date(timeIntervalSince1970: seconds)
        } else if let rawIn = intValue(payload["expiresIn"] ?? payload["expires_in"]), rawIn > 0 {
            expiresAt = now.addingTimeInterval(TimeInterval(rawIn))
        }
        return WorkBuddyAuthTokenResult(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            uid: uid
        )
    }

    static func isMeaningfulDisplayName(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    private static func stringScalar(_ raw: Any?) -> String? {
        if let s = raw as? String { return s }
        if let n = raw as? NSNumber { return n.stringValue }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let number = raw as? NSNumber { return number.intValue }
        if let string = raw as? String { return Int(string) }
        return nil
    }
}
