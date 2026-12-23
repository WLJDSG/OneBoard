import Foundation
import Darwin


extension AntigravityCLIService {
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

    static func groupPriority(_ groupName: String) -> Int {
        switch groupName {
        case "Gemini Models": return 0
        case "Claude and GPT models": return 1
        default: return 2
        }
    }

    static func windowPriority(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h": return 0
        case "weekly": return 1
        default: return 2
        }
    }

    static func parseISO8601(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    static func enrichedEnvironment(homeDirectory: String? = nil, ensureKeychainSymlink: Bool = true) -> [String: String] {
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
            if ensureKeychainSymlink {
                ensureKeychainsSymlinkIfNeeded(in: URL(fileURLWithPath: homeDirectory, isDirectory: true))
            }
            env["HOME"] = homeDirectory
            env["XDG_CONFIG_HOME"] = "\(homeDirectory)/.config"
        }
        return env
    }

    func readAuthenticatedEmail(homeDirectory: String?) -> String? {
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

    /// 将 `agy usage --json` 的瞬时网络/代理/超时/TLS 报错转换为简洁中文提示；非瞬时网络错误返回 nil。
    static func friendlyTransientNetworkError(from text: String) -> String? {
        let lower = text.lowercased()
        let nonNetworkMarkers = [
            "invalid_grant",
            "token has been expired or revoked",
            "unauthorized_client",
            "access_denied",
            "permission_denied",
            "not eligible",
            "ineligible",
            "suspended",
        ]
        if nonNetworkMarkers.contains(where: lower.contains) {
            return nil
        }

        if lower.contains("context deadline exceeded")
            || lower.contains("i/o timeout")
            || lower.contains("tls handshake timeout")
            || lower.contains("timed out") {
            return L10n.tr("网络连接超时，稍后将自动重试。")
        }

        if lower.contains("tls:") || lower.contains("x509:") || lower.contains("certificate") {
            return L10n.tr("网络连接异常（TLS 证书校验失败），请检查代理后重试。")
        }

        let hasEOF = lower.hasSuffix(": eof")
            || lower.contains(": eof ")
            || lower.contains(": eof\n")
            || lower.contains("unexpected eof")
        let dropMarkers = [
            "dial tcp",
            "no such host",
            "connection reset",
            "connection refused",
            "broken pipe",
            "proxyconnect",
            "network is unreachable",
            "client connection lost",
            "server closed idle connection",
        ]
        if hasEOF || dropMarkers.contains(where: lower.contains) {
            return L10n.tr("网络连接中途断开，请检查网络或代理后重试。")
        }
        return nil
    }

    /// 当 `agy usage --json` 仅在 stderr 输出 `Please sign in to view account usage.` 时，
    /// 检查本次新写入的 `cli.log`，区分真实吊销与瞬时网络/超时/TLS 波动。
    static func classifyTransientAuthRefreshError(fromLogText text: String) -> String? {
        let lower = text.lowercased()
        let hardRevocationMarkers = [
            "invalid_grant",
            "token has been expired or revoked",
            "unauthorized_client",
        ]
        if hardRevocationMarkers.contains(where: lower.contains) {
            return nil
        }

        let authTags = [
            "keyring.go",
            "browser.go",
            "keyringauth:",
            "token refresh",
            "token validation",
        ]
        for rawLine in text.split(whereSeparator: \.isNewline).reversed() {
            let line = rawLine.lowercased()
            guard authTags.contains(where: line.contains) else { continue }

            let isRefreshOrValidationFailure = line.contains("token refresh failed")
                || line.contains("token validation failed")

            if line.contains("keyringauth: timed out")
                || (isRefreshOrValidationFailure && (
                    line.contains("i/o timeout")
                    || line.contains("context deadline exceeded")
                    || line.contains("tls handshake timeout")
                )) {
                return L10n.tr("刷新凭据超时（网络波动），稍后将自动重试。")
            }

            if (isRefreshOrValidationFailure || line.contains("keyringauth: saved token invalid"))
                && (line.contains("tls:") || line.contains("x509:") || line.contains("certificate")) {
                return L10n.tr("刷新凭据时网络连接异常（TLS 证书校验失败），请检查代理后重试。")
            }

            if line.contains("token refresh failed due to network error")
                || line.contains("token validation failed due to network error")
                || ((isRefreshOrValidationFailure || line.contains("keyringauth:")) && (
                    line.contains("dial tcp")
                    || line.contains("no such host")
                    || line.contains("connection refused")
                    || line.contains("connection reset")
                    || line.contains("proxyconnect")
                    || line.contains("network is unreachable")
                    || line.contains(": eof")
                    || line.contains("unexpected eof")
                )) {
                return L10n.tr("刷新凭据时网络异常，凭据未失效，网络恢复后将自动重试。")
            }
        }
        return nil
    }

    /// 二次验证只接受 Google 账号验证地址。查询串属于本次登录，不改写、不记录。
    static func verificationURL(in text: String) -> URL? {
        let plain = text.replacingOccurrences(of: #"\x1B\[[0-9;]*m"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\u0026"#, with: "&")
        for match in plain.matches(of: #/https://accounts\.google\.com/(?:v3/)?signin/continue\?[^\s<>"'\x00-\x1F]+/#) {
            let value = String(match.0).trimmingCharacters(in: CharacterSet(charactersIn: ")]},"))
            guard value.utf8.count < 16384,
                  let url = URL(string: value, encodingInvalidCharacters: false),
                  url.host == "accounts.google.com", url.port == nil, url.user == nil, url.password == nil,
                  let query = url.query, !query.isEmpty else { continue }
            return url
        }
        return nil
    }

    /// agy 的 stdout 含一次性链接，stderr 可能回显参数。只输出已知原因及数字状态码。
    static func loginFailure(
        stdout: Data, stderr: Data, exitCode: Int32, submitted: Bool, timedOut: Bool, writeFailed: Bool
    ) -> AntigravityCLIError? {
        if writeFailed { return .loginFailed(L10n.tr("无法将授权码交给 Antigravity CLI，登录进程已关闭。")) }
        if !timedOut, submitted, exitCode == 0 { return nil }
        let raw = [stderr, stdout].map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        let output = raw.lowercased()
            .replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        func has(_ terms: String...) -> Bool { terms.contains(where: output.contains) }
        if timedOut || has("authentication timed out", "login timed out", "authorization code submission timed out") {
            return submitted ? .loginFailed(L10n.tr("授权码已提交，等待 Antigravity 返回登录结果超时。")) : .loginTimedOut
        }
        if has("unknown command", "unknown flag", "flag provided but not defined") { return .loginUnsupported }
        if has("invalid_grant", "invalid authorization code", "malformed auth code") {
            return .loginFailed(L10n.tr("Google 拒绝了授权码（invalid_grant）。请重新登录并使用本次生成的授权码。"))
        }
        if has("state mismatch", "invalid state", "state does not match") {
            return .loginFailed(L10n.tr("授权页与本次登录不匹配，请从当前登录窗口重新打开授权页。"))
        }
        if has("no refresh token", "missing refresh token") {
            return .loginFailed(L10n.tr("Google 未返回刷新凭据，无法保存长期登录状态。"))
        }
        if has("invalid_client", "unauthorized_client", "redirect_uri_mismatch", "unsupported_client") {
            return .loginFailed(L10n.tr("Google 拒绝了 Antigravity 的客户端配置，请更新 CLI 后重试。"))
        }
        if has("verification_required", "validation_required", "verify your account", "verify your identity",
               "requires verification", "verification required", "please verify", "account verification") {
            return .verificationRequired(submitted ? verificationURL(in: raw) : nil)
        }
        if has("terms of service violation", "account is blocked", "account has been suspended") {
            return .loginFailed(L10n.tr("Google 已限制此账号使用 Antigravity，请在官方客户端查看账号状态。"))
        }
        if has("not eligible", "ineligible", "not available in your", "unsupported_country") {
            return .loginFailed(L10n.tr("Antigravity 当前不支持此账号或所在地区。"))
        }
        if has("under provisioning", "still provisioning") {
            return .loginFailed(L10n.tr("Antigravity 正在为此账号开通服务，请稍后重试。"))
        }
        if has("access_denied", "permission_denied", "permissiondenied", "admin_policy_enforced") {
            return .loginFailed(L10n.tr("Google 拒绝了 Antigravity 的访问请求，请检查账号授权和组织策略。"))
        }
        if has("keychain", "keyring", "failed to save token", "failed to store oauth", "failed to save credentials") {
            return .loginFailed(L10n.tr("Antigravity 无法存取登录凭据，请检查登录钥匙串是否已解锁。"))
        }
        if has("dial tcp", "no such host", "connection reset", "connection refused", "deadline exceeded",
               "i/o timeout", "tls handshake", "network error", "network is unreachable", "proxyconnect", "x509:") {
            return .loginNetworkFailure
        }
        if let match = output.firstMatch(of: #/(?:http(?:/[0-9.]+)?|status(?: code)?|error|returned)[:= ]+([45][0-9]{2})\b/#) {
            return .loginFailed(L10n.format("Antigravity 登录请求失败（HTTP %@）。", String(match.1)))
        }
        if has("failed to fetch user info", "failed to get user info") {
            return .loginFailed(L10n.tr("授权码已兑换，但 Antigravity 无法获取 Google 账号信息。"))
        }
        if has("token exchange failed", "failed to exchange") {
            return .loginFailed(L10n.tr("Antigravity 未能用授权码换取 Google 登录凭据。"))
        }
        if has("loadcodeassist", "onboarduser", "failed to resolve project", "failed to load code assist") {
            return .loginFailed(L10n.tr("Antigravity 无法加载此账号的服务方案或项目。"))
        }
        return .loginFailed(submitted
            ? L10n.format("授权码已提交，Antigravity CLI 登录失败（退出码 %@）。", String(exitCode))
            : L10n.format("授权码提交前，Antigravity CLI 已退出（退出码 %@）。", String(exitCode)))
    }

    static func cleanErrorOutput(_ primary: Data, fallback: Data) -> String? {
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
