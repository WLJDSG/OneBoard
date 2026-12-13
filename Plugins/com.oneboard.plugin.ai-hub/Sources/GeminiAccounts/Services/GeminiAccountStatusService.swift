import Foundation

struct GeminiAccountStatusRefreshResult: Equatable, Sendable {
    let status: GeminiAccountStatusSnapshot
    let tierName: String?
    let projectID: String?
    let refreshedCredential: GeminiOAuthCredential?
    var quotaWarning: String? = nil
}

protocol GeminiAccountStatusProviding {
    func prepareCredential(_ credential: GeminiOAuthCredential) async throws -> GeminiOAuthCredential
    func fetchUserEmail(accessToken: String) async throws -> String?
    func refreshStatus(
        credential: GeminiOAuthCredential,
        cachedProjectID: String?
    ) async throws -> GeminiAccountStatusRefreshResult
}

/// 通过 Google Cloud Code Assist 接口查询 Gemini 账号方案与各模型剩余额度。
final class GeminiAccountStatusService: GeminiAccountStatusProviding {
    private static let tokenEndpoint = SystemGeminiOAuthAuthorizer.tokenEndpoint
    private static let userInfoEndpoint = SystemGeminiOAuthAuthorizer.userInfoEndpoint
    private static let loadCodeAssistEndpoint = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
    private static let retrieveQuotaEndpoint = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!
    private static let fetchAvailableModelsEndpoint = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels")!

    private let session: URLSession
    private let now: () -> Date

    init(session: URLSession = .shared, now: @escaping () -> Date = Date.init) {
        self.session = session
        self.now = now
    }

    func prepareCredential(_ credential: GeminiOAuthCredential) async throws -> GeminiOAuthCredential {
        guard needsRefresh(credential) else { return credential }
        return try await refreshAccessToken(credential)
    }

    func fetchUserEmail(accessToken: String) async throws -> String? {
        guard !accessToken.isEmpty else { return nil }
        var request = URLRequest(url: Self.userInfoEndpoint)
        request.timeoutInterval = 15
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await perform(request)
        guard (200..<300).contains(response.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return GeminiAccountProfile.clean(root["email"] as? String)
    }

    func refreshStatus(
        credential: GeminiOAuthCredential,
        cachedProjectID: String?
    ) async throws -> GeminiAccountStatusRefreshResult {
        var active = credential
        var refreshed: GeminiOAuthCredential?

        if needsRefresh(active) {
            active = try await refreshAccessToken(active)
            refreshed = active
        }

        var loadResult = try await loadCodeAssist(accessToken: active.accessToken, cachedProjectID: cachedProjectID)
        if loadResult.statusCode == 401, refreshed == nil {
            active = try await refreshAccessToken(active)
            refreshed = active
            loadResult = try await loadCodeAssist(accessToken: active.accessToken, cachedProjectID: cachedProjectID)
        }

        let codeAssist = (200..<300).contains(loadResult.statusCode)
            ? Self.parseCodeAssistMetadata(loadResult.data)
            : CodeAssistMetadata.empty
        let projectID = GeminiAccountProfile.clean(cachedProjectID) ?? codeAssist.projectID

        var quotaResult = try await retrieveUserQuota(accessToken: active.accessToken, projectID: projectID)
        if quotaResult.statusCode == 401, refreshed == nil {
            active = try await refreshAccessToken(active)
            refreshed = active
            quotaResult = try await retrieveUserQuota(accessToken: active.accessToken, projectID: projectID)
        }

        var buckets: [GeminiQuotaBucketSnapshot] = []
        var lastErrorResult = quotaResult
        var didFetchValidQuota = false

        if (200..<300).contains(quotaResult.statusCode) {
            buckets = try Self.parseQuotaBuckets(quotaResult.data)
            didFetchValidQuota = true
        }

        if !didFetchValidQuota || buckets.isEmpty {
            let modelsResult = try await fetchAvailableModels(accessToken: active.accessToken, projectID: projectID)
            if (200..<300).contains(modelsResult.statusCode) {
                let modelBuckets = try Self.parseAvailableModelsQuota(modelsResult.data)
                if !modelBuckets.isEmpty || !didFetchValidQuota {
                    buckets = modelBuckets
                    didFetchValidQuota = true
                }
            } else if !didFetchValidQuota {
                lastErrorResult = modelsResult
            }
        }

        let tierName = codeAssist.tierName ?? codeAssist.tierID

        guard didFetchValidQuota else {
            if lastErrorResult.statusCode == 403 {
                if let tier = tierName {
                    let status = GeminiAccountStatusSnapshot(
                        buckets: [],
                        tierID: codeAssist.tierID,
                        tierName: tier,
                        projectID: projectID,
                        fetchedAt: now()
                    )
                    return GeminiAccountStatusRefreshResult(
                        status: status,
                        tierName: tier,
                        projectID: projectID,
                        refreshedCredential: refreshed,
                        quotaWarning: L10n.format(
                            "已识别订阅方案（%@）；但 Google 已对个人账号停用旧版 Gemini CLI 额度接口（HTTP 403），暂无法读取模型剩余百分比。企业/标准版可在“编辑”中填写 Google Cloud Project ID 后刷新。",
                            tier
                        )
                    )
                }
                if codeAssist.ineligibleReasonCode == "UNSUPPORTED_CLIENT" {
                    let status = GeminiAccountStatusSnapshot(
                        buckets: [],
                        tierID: nil,
                        tierName: nil,
                        projectID: projectID,
                        fetchedAt: now()
                    )
                    return GeminiAccountStatusRefreshResult(
                        status: status,
                        tierName: nil,
                        projectID: projectID,
                        refreshedCredential: refreshed,
                        quotaWarning: L10n.tr(
                            "Google 已停用个人账号的旧版 Gemini CLI 额度接口（UNSUPPORTED_CLIENT / HTTP 403），暂无法读取个人账号剩余百分比。企业/标准版可在“编辑”中填写 Google Cloud Project ID 后刷新。"
                        )
                    )
                }
            }
            let detail = Self.extractErrorDetail(from: lastErrorResult.data, secret: active.accessToken)
            let message = detail.map { "HTTP \(lastErrorResult.statusCode)：\($0)" }
                ?? "服务返回 HTTP \(lastErrorResult.statusCode)"
            throw GeminiAccountError.accountStatusUnavailable(message)
        }

        let status = GeminiAccountStatusSnapshot(
            buckets: buckets,
            tierID: codeAssist.tierID,
            tierName: tierName,
            projectID: projectID,
            fetchedAt: now()
        )
        return GeminiAccountStatusRefreshResult(
            status: status,
            tierName: tierName,
            projectID: projectID,
            refreshedCredential: refreshed
        )
    }

    private func needsRefresh(_ credential: GeminiOAuthCredential) -> Bool {
        credential.accessToken.isEmpty || credential.expiresAt <= now().addingTimeInterval(300)
    }

    private func refreshAccessToken(_ credential: GeminiOAuthCredential) async throws -> GeminiOAuthCredential {
        guard let refreshToken = GeminiAccountProfile.clean(credential.refreshToken) else {
            throw GeminiAccountError.credentialRefreshFailed("缺少 refresh token，请重新授权")
        }
        var request = URLRequest(url: Self.tokenEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: SystemGeminiOAuthAuthorizer.clientID),
            URLQueryItem(name: "client_secret", value: SystemGeminiOAuthAuthorizer.clientSecret),
        ]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        let (data, http) = try await perform(request)
        guard (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = GeminiAccountProfile.clean(root["access_token"] as? String) else {
            let detail = Self.extractErrorDetail(from: data, secret: refreshToken)
            let message = detail.map { "HTTP \(http.statusCode)：\($0)" } ?? "服务返回 HTTP \(http.statusCode)，请重新授权"
            throw GeminiAccountError.credentialRefreshFailed(message)
        }
        let expiresIn = (root["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return GeminiOAuthCredential(
            accessToken: accessToken,
            refreshToken: GeminiAccountProfile.clean(root["refresh_token"] as? String) ?? refreshToken,
            idToken: GeminiAccountProfile.clean(root["id_token"] as? String) ?? credential.idToken,
            tokenType: GeminiAccountProfile.clean(root["token_type"] as? String) ?? credential.tokenType ?? "Bearer",
            scope: GeminiAccountProfile.clean(root["scope"] as? String) ?? credential.scope,
            expiresAt: now().addingTimeInterval(expiresIn)
        )
    }

    private func loadCodeAssist(
        accessToken: String,
        cachedProjectID: String?
    ) async throws -> (data: Data, statusCode: Int) {
        var request = URLRequest(url: Self.loadCodeAssistEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = [
            "metadata": [
                "ideType": "IDE_UNSPECIFIED",
                "platform": "PLATFORM_UNSPECIFIED",
                "pluginType": "GEMINI",
            ]
        ]
        if let projectID = GeminiAccountProfile.clean(cachedProjectID) {
            body["cloudaicompanionProject"] = projectID
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        return (data, response.statusCode)
    }

    private func retrieveUserQuota(accessToken: String, projectID: String?) async throws -> (data: Data, statusCode: Int) {
        var request = URLRequest(url: Self.retrieveQuotaEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = [:]
        if let projectID = GeminiAccountProfile.clean(projectID) {
            body["project"] = projectID
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        return (data, response.statusCode)
    }

    private func fetchAvailableModels(accessToken: String, projectID: String?) async throws -> (data: Data, statusCode: Int) {
        var request = URLRequest(url: Self.fetchAvailableModelsEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = [:]
        if let projectID = GeminiAccountProfile.clean(projectID) {
            body["project"] = projectID
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await perform(request)
        return (data, response.statusCode)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw GeminiAccountError.accountStatusUnavailable("未收到有效 HTTP 响应")
            }
            return (data, http)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as GeminiAccountError {
            throw error
        } catch {
            throw GeminiAccountError.accountStatusUnavailable(error.localizedDescription)
        }
    }

    // MARK: - Parsing

    static func parseCodeAssistMetadata(_ data: Data) -> CodeAssistMetadata {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .empty
        }
        let projectID: String?
        if let raw = root["cloudaicompanionProject"] as? String {
            projectID = GeminiAccountProfile.clean(raw)
        } else if let obj = root["cloudaicompanionProject"] as? [String: Any] {
            projectID = GeminiAccountProfile.clean(obj["id"] as? String)
                ?? GeminiAccountProfile.clean(obj["projectId"] as? String)
        } else {
            projectID = nil
        }

        let paidTier = root["paidTier"] as? [String: Any]
        let currentTier = root["currentTier"] as? [String: Any]
        let tierID = GeminiAccountProfile.clean(paidTier?["id"] as? String)
            ?? GeminiAccountProfile.clean(currentTier?["id"] as? String)
        let tierName = GeminiAccountProfile.clean(paidTier?["name"] as? String)
            ?? GeminiAccountProfile.clean(currentTier?["name"] as? String)
            ?? tierID

        let firstIneligible = (root["ineligibleTiers"] as? [[String: Any]])?.first
        let ineligibleReasonCode = GeminiAccountProfile.clean(firstIneligible?["reasonCode"] as? String)
        let ineligibleReasonMessage = GeminiAccountProfile.clean(firstIneligible?["reasonMessage"] as? String)

        return CodeAssistMetadata(
            projectID: projectID,
            tierID: tierID,
            tierName: tierName,
            ineligibleReasonCode: ineligibleReasonCode,
            ineligibleReasonMessage: ineligibleReasonMessage
        )
    }

    static func parseQuotaBuckets(_ data: Data) throws -> [GeminiQuotaBucketSnapshot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeminiAccountError.accountStatusUnavailable("额度响应格式无效")
        }
        let rawBuckets = root["buckets"] as? [[String: Any]] ?? []
        var grouped: [String: GeminiQuotaBucketSnapshot] = [:]

        for item in rawBuckets {
            guard let modelID = GeminiAccountProfile.clean((item["modelId"] ?? item["model_id"]) as? String),
                  let fraction = doubleValue(item["remainingFraction"] ?? item["remaining_fraction"]),
                  fraction.isFinite else {
                continue
            }
            let clamped = min(max(fraction, 0), 1)
            let percent = Int((clamped * 100).rounded())
            let tokenType = GeminiAccountProfile.clean((item["tokenType"] ?? item["token_type"]) as? String)
            let resetAt = parseDate(item["resetTime"] ?? item["reset_time"])
            let bucket = GeminiQuotaBucketSnapshot(
                modelID: modelID,
                tokenType: tokenType,
                remainingPercent: percent,
                resetAt: resetAt
            )
            // 同一模型若返回多个分桶，取更保守的剩余比例并保留较早重置时间。
            if let existing = grouped[modelID] {
                if bucket.remainingPercent < existing.remainingPercent {
                    grouped[modelID] = bucket
                } else if bucket.remainingPercent == existing.remainingPercent,
                          let newReset = bucket.resetAt,
                          existing.resetAt == nil || newReset < existing.resetAt! {
                    grouped[modelID] = bucket
                }
            } else {
                grouped[modelID] = bucket
            }
        }

        return grouped.values.sorted(by: compareBuckets)
    }

    static func parseAvailableModelsQuota(_ data: Data) throws -> [GeminiQuotaBucketSnapshot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GeminiAccountError.accountStatusUnavailable("额度响应格式无效")
        }
        guard let models = root["models"] as? [String: [String: Any]] else {
            return []
        }
        var buckets: [GeminiQuotaBucketSnapshot] = []
        for (modelID, info) in models {
            guard let cleanID = GeminiAccountProfile.clean(modelID),
                  let quotaInfo = info["quotaInfo"] as? [String: Any] else {
                continue
            }
            let resetAt = parseDate(quotaInfo["resetTime"] ?? quotaInfo["reset_time"])
            let fraction = doubleValue(quotaInfo["remainingFraction"] ?? quotaInfo["remaining_fraction"])
            // Proto3 会省略默认值 0.0：若存在 resetTime 但缺少 remainingFraction，说明当前已耗尽（0%）。
            let resolvedFraction: Double
            if let fraction, fraction.isFinite {
                resolvedFraction = min(max(fraction, 0), 1)
            } else if resetAt != nil {
                resolvedFraction = 0
            } else {
                continue
            }
            buckets.append(
                GeminiQuotaBucketSnapshot(
                    modelID: cleanID,
                    tokenType: nil,
                    remainingPercent: Int((resolvedFraction * 100).rounded()),
                    resetAt: resetAt
                )
            )
        }
        return buckets.sorted(by: compareBuckets)
    }

    private static func compareBuckets(_ lhs: GeminiQuotaBucketSnapshot, _ rhs: GeminiQuotaBucketSnapshot) -> Bool {
        let lp = bucketSortPriority(lhs.modelID)
        let rp = bucketSortPriority(rhs.modelID)
        if lp != rp { return lp < rp }
        return lhs.modelID.localizedStandardCompare(rhs.modelID) == .orderedDescending
    }

    private static func bucketSortPriority(_ modelID: String) -> Int {
        let lower = modelID.lowercased()
        if lower.contains("ultra") { return 0 }
        if lower.contains("pro") { return 1 }
        if lower.contains("flash") && !lower.contains("lite") { return 2 }
        if lower.contains("lite") { return 3 }
        return 4
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private static func parseDate(_ value: Any?) -> Date? {
        if let timestamp = doubleValue(value) {
            let seconds = timestamp > 10_000_000_000 ? timestamp / 1000.0 : timestamp
            return Date(timeIntervalSince1970: seconds)
        }
        guard let raw = GeminiAccountProfile.clean(value as? String) else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }

    private static func extractErrorDetail(from data: Data, secret: String) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let nested = root["error"] as? [String: Any]
        let raw = (nested?["message"] as? String)
            ?? (root["error_description"] as? String)
            ?? (root["message"] as? String)
            ?? (root["error"] as? String)
        guard let raw = GeminiAccountProfile.clean(raw) else { return nil }
        let sanitized = secret.isEmpty ? raw : raw.replacingOccurrences(of: secret, with: "[已隐藏]")
        return String(sanitized.prefix(240))
    }
}

struct CodeAssistMetadata: Equatable, Sendable {
    let projectID: String?
    let tierID: String?
    let tierName: String?
    let ineligibleReasonCode: String?
    let ineligibleReasonMessage: String?

    init(
        projectID: String?,
        tierID: String?,
        tierName: String?,
        ineligibleReasonCode: String? = nil,
        ineligibleReasonMessage: String? = nil
    ) {
        self.projectID = projectID
        self.tierID = tierID
        self.tierName = tierName
        self.ineligibleReasonCode = ineligibleReasonCode
        self.ineligibleReasonMessage = ineligibleReasonMessage
    }

    static let empty = CodeAssistMetadata(projectID: nil, tierID: nil, tierName: nil)
}
