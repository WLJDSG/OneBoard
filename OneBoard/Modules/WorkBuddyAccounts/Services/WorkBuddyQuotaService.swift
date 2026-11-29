import Foundation

protocol WorkBuddyQuotaProviding: Sendable {
    func fetchQuota(credential: WorkBuddyCredential, enterpriseId: String?) async throws -> WorkBuddyQuotaSnapshot
}

/// 对接 WorkBuddy 官方计费与额度接口（参考 cockpit-tools 已验证协议）：
/// - `POST /v2/billing/meter/get-dosage-notify`
/// - `POST /v2/billing/meter/get-payment-type`
/// - `POST /v2/billing/meter/get-user-resource`
/// - `POST /v2/billing/meter/get-enterprise-user-usage`（企业账号回退）
final class WorkBuddyQuotaService: WorkBuddyQuotaProviding {
    private let dataLoader: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let now: @Sendable () -> Date

    init(
        session: URLSession = .shared,
        dataLoader: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.dataLoader = dataLoader ?? { request in try await session.data(for: request) }
        self.now = now
    }

    func fetchQuota(credential: WorkBuddyCredential, enterpriseId: String? = nil) async throws -> WorkBuddyQuotaSnapshot {
        let resolvedEnterpriseId = WorkBuddyAccountProfile.clean(enterpriseId ?? credential.enterpriseId)
        async let dosageTask = try? post(
            path: "/v2/billing/meter/get-dosage-notify",
            body: [:],
            credential: credential,
            enterpriseId: resolvedEnterpriseId
        )
        async let paymentTask = try? post(
            path: "/v2/billing/meter/get-payment-type",
            body: [:],
            credential: credential,
            enterpriseId: resolvedEnterpriseId
        )

        let resourceBody: [String: Any] = [
            "PageNumber": 1,
            "PageSize": 100,
            "ProductCode": "p_tcaca",
            "Status": [0, 3],
            "OnlyValidPeriod": true,
        ]
        var packages: [WorkBuddyQuotaPackage] = []
        var isEnterprise = false
        var resourceError: Error?

        do {
            let root = try await post(
                path: "/v2/billing/meter/get-user-resource",
                body: resourceBody,
                credential: credential,
                enterpriseId: resolvedEnterpriseId
            )
            packages = Self.parseResourcePackages(from: root)
        } catch {
            resourceError = error
        }

        if packages.isEmpty, let eid = resolvedEnterpriseId {
            do {
                let entRoot = try await post(
                    path: "/v2/billing/meter/get-enterprise-user-usage",
                    body: [:],
                    credential: credential,
                    enterpriseId: eid
                )
                if let entPkg = Self.parseEnterprisePackage(from: entRoot) {
                    packages = [entPkg]
                    isEnterprise = true
                    resourceError = nil
                }
            } catch {
                if resourceError == nil {
                    resourceError = error
                }
            }
        }

        let dosage = await dosageTask
        let payment = await paymentTask
        if packages.isEmpty, dosage == nil, payment == nil, let resourceError {
            throw resourceError
        }

        let dosageData = dosage?["data"] as? [String: Any]
        let notifyCode = WorkBuddyAccountProfile.clean(dosageData?["dosageNotifyCode"] as? String)
        let notifyMsg = WorkBuddyAccountProfile.clean(
            (dosageData?["dosageNotifyZh"] as? String) ?? (dosageData?["dosageNotifyEn"] as? String)
        )
        let paymentData = payment?["data"] as? [String: Any]
        let paymentType = WorkBuddyAccountProfile.clean(
            (paymentData?["paymentType"] as? String)
                ?? (paymentData?["packageName"] as? String)
                ?? (paymentData?["planName"] as? String)
        )

        return WorkBuddyQuotaSnapshot(
            packages: packages,
            paymentType: paymentType,
            dosageNotifyCode: notifyCode,
            dosageNotifyMessage: notifyMsg,
            isEnterprise: isEnterprise,
            fetchedAt: now()
        )
    }

    private func post(
        path: String,
        body: [String: Any],
        credential: WorkBuddyCredential,
        enterpriseId: String?
    ) async throws -> [String: Any] {
        let normalizedBase = credential.baseURL.hasSuffix("/")
            ? String(credential.baseURL.dropLast())
            : credential.baseURL
        guard let url = URL(string: "\(normalizedBase)\(path)") else {
            throw WorkBuddyAccountError.invalidBaseURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue(WorkBuddyDeviceAuthService.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !credential.token.isEmpty {
            let bearer = credential.token.hasPrefix("Bearer ") ? credential.token : "Bearer \(credential.token)"
            request.setValue(bearer, forHTTPHeaderField: "Authorization")
        }
        if let cookie = credential.cookie, !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let enterpriseId, !enterpriseId.isEmpty {
            request.setValue(enterpriseId, forHTTPHeaderField: "X-Enterprise-Id")
            request.setValue(enterpriseId, forHTTPHeaderField: "X-Tenant-Id")
        }

        let (data, response) = try await dataLoader(request)
        guard let http = response as? HTTPURLResponse else {
            throw WorkBuddyAccountError.networkFailed(L10n.tr("无效响应"))
        }
        let root = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(http.statusCode) else {
            let msg = (root["msg"] as? String) ?? (root["message"] as? String) ?? "HTTP \(http.statusCode)"
            throw WorkBuddyAccountError.networkFailed(msg)
        }
        if let code = Self.intValue(root["code"]), code != 0 {
            let msg = (root["msg"] as? String) ?? (root["message"] as? String) ?? "code \(code)"
            throw WorkBuddyAccountError.networkFailed(msg)
        }
        return root
    }

    static func parseResourcePackages(from root: [String: Any]) -> [WorkBuddyQuotaPackage] {
        let candidates: [[[String: Any]]?] = [
            (root["data"] as? [String: Any])?["resources"] as? [[String: Any]],
            ((root["data"] as? [String: Any])?["data"] as? [String: Any])?["resources"] as? [[String: Any]],
            (((root["data"] as? [String: Any])?["Response"] as? [String: Any])?["Data"] as? [String: Any])?["Accounts"] as? [[String: Any]],
            ((((root["data"] as? [String: Any])?["data"] as? [String: Any])?["Response"] as? [String: Any])?["Data"] as? [String: Any])?["Accounts"] as? [[String: Any]],
            ((root["Response"] as? [String: Any])?["Data"] as? [String: Any])?["Accounts"] as? [[String: Any]],
        ]
        guard let items = candidates.compactMap({ $0 }).first else {
            return []
        }

        return items.enumerated().compactMap { index, item in
            let name = WorkBuddyAccountProfile.clean(
                (item["PackageName"] as? String)
                    ?? (item["packageName"] as? String)
                    ?? (item["PackageCode"] as? String)
            ) ?? L10n.tr("默认资源包")
            let isUnlimited = (item["Unlimited"] as? Bool)
                ?? (item["unlimited"] as? Bool)
                ?? false
            let total = doubleValue(
                item["CycleCapacitySizePrecise"]
                    ?? item["cycleCapacitySizePrecise"]
                    ?? item["CapacitySizePrecise"]
                    ?? item["TotalCapacity"]
            ) ?? 0
            let remain = doubleValue(
                item["CycleCapacityRemainPrecise"]
                    ?? item["cycleCapacityRemainPrecise"]
                    ?? item["CapacityRemainPrecise"]
                    ?? item["RemainCapacity"]
            ) ?? (isUnlimited ? total : 0)
            let resetAt = parseDate(item["CycleResetTime"] ?? item["cycleResetTime"] ?? item["ExpireTime"])
            let id = WorkBuddyAccountProfile.clean(
                (item["PackageCode"] as? String) ?? (item["ResourceId"] as? String)
            ) ?? "\(name)-\(index)"
            return WorkBuddyQuotaPackage(
                id: id,
                packageName: name,
                totalCapacity: total,
                remainingCapacity: remain,
                isUnlimited: isUnlimited,
                resetAt: resetAt
            )
        }
    }

    static func parseEnterprisePackage(from root: [String: Any]) -> WorkBuddyQuotaPackage? {
        let dataNode = ((root["data"] as? [String: Any])?["data"] as? [String: Any])
            ?? (root["data"] as? [String: Any])
            ?? root
        let isUnlimited = (dataNode["unlimited"] as? Bool) ?? (dataNode["Unlimited"] as? Bool) ?? false
        guard let limit = doubleValue(dataNode["limitNum"] ?? dataNode["limit_num"]) else {
            return nil
        }
        let used = doubleValue(dataNode["credit"] ?? dataNode["used_num"] ?? dataNode["usedNum"]) ?? 0
        let remain = isUnlimited ? limit : max(0, limit - used)
        let resetAt = parseDate(dataNode["cycleResetTime"] ?? dataNode["cycle_reset_time"])
        return WorkBuddyQuotaPackage(
            id: "enterprise",
            packageName: L10n.tr("企业版额度"),
            totalCapacity: limit,
            remainingCapacity: remain,
            isUnlimited: isUnlimited,
            resetAt: resetAt
        )
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let val = raw as? Double { return val }
        if let val = raw as? Int { return Double(val) }
        if let num = raw as? NSNumber { return num.doubleValue }
        if let str = raw as? String { return Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let val = raw as? Int { return val }
        if let num = raw as? NSNumber { return num.intValue }
        if let str = raw as? String { return Int(str) }
        return nil
    }

    private static func parseDate(_ raw: Any?) -> Date? {
        guard let ts = doubleValue(raw), ts > 0 else { return nil }
        let seconds = ts > 100_000_000_000 ? ts / 1000.0 : ts
        return Date(timeIntervalSince1970: seconds)
    }
}
