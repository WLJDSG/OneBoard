import Foundation

protocol WorkBuddyCheckinProviding: Sendable {
    func fetchCheckinStatus(credential: WorkBuddyCredential) async throws -> WorkBuddyCheckinStatus
    func claimDailyCheckin(credential: WorkBuddyCredential) async throws -> WorkBuddyCheckinStatus
}

/// 对接 WorkBuddy 官方 `/billing/meter/checkin-activity-status` 与 `/billing/meter/daily-checkin` 接口。
final class WorkBuddyCheckinService: WorkBuddyCheckinProviding {
    private let session: URLSession
    private let now: @Sendable () -> Date

    init(session: URLSession = .shared, now: @escaping @Sendable () -> Date = { Date() }) {
        self.session = session
        self.now = now
    }

    func fetchCheckinStatus(credential: WorkBuddyCredential) async throws -> WorkBuddyCheckinStatus {
        let root = try await post(path: "/billing/meter/checkin-activity-status", credential: credential)
        let dataNode = root["data"] as? [String: Any] ?? [:]
        let todayCheckedIn = (dataNode["today_checked_in"] as? Bool)
            ?? (dataNode["todayCheckedIn"] as? Bool)
            ?? false
        let currentDate = now()
        return WorkBuddyCheckinStatus(
            active: (dataNode["active"] as? Bool) ?? (dataNode["Active"] as? Bool) ?? true,
            todayCheckedIn: todayCheckedIn,
            streakDays: Self.intValue(dataNode["streak_days"] ?? dataNode["streakDays"]) ?? 0,
            dailyCredit: Self.intValue(dataNode["daily_credit"] ?? dataNode["dailyCredit"]) ?? 100,
            todayCredit: Self.intValue(dataNode["today_credit"] ?? dataNode["todayCredit"]) ?? (todayCheckedIn ? 100 : 0),
            totalCredits: Self.intValue(dataNode["total_credits"] ?? dataNode["totalCredits"]),
            checkedInDateKey: todayCheckedIn ? WorkBuddyAccountProfile.todayDateKey(date: currentDate) : nil,
            lastError: nil,
            updatedAt: currentDate
        )
    }

    func claimDailyCheckin(credential: WorkBuddyCredential) async throws -> WorkBuddyCheckinStatus {
        let root = try await post(path: "/billing/meter/daily-checkin", credential: credential)
        let credit = Self.intValue(root["credit"])
            ?? Self.intValue((root["data"] as? [String: Any])?["credit"])
            ?? 100
        let streak = Self.intValue(root["streak_days"])
            ?? Self.intValue((root["data"] as? [String: Any])?["streak_days"])
            ?? 1
        let status = try? await fetchCheckinStatus(credential: credential)
        let currentDate = now()
        return WorkBuddyCheckinStatus(
            active: status?.active ?? true,
            todayCheckedIn: true,
            streakDays: status?.streakDays ?? streak,
            dailyCredit: status?.dailyCredit ?? credit,
            todayCredit: status?.todayCredit ?? credit,
            totalCredits: status?.totalCredits,
            checkedInDateKey: WorkBuddyAccountProfile.todayDateKey(date: currentDate),
            lastError: nil,
            updatedAt: currentDate
        )
    }

    private func post(path: String, credential: WorkBuddyCredential) async throws -> [String: Any] {
        let normalizedBase = credential.baseURL.hasSuffix("/")
            ? String(credential.baseURL.dropLast())
            : credential.baseURL
        guard let url = URL(string: "\(normalizedBase)\(path)") else {
            throw WorkBuddyAccountError.invalidBaseURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = Data("{}".utf8)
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

        let (data, response) = try await session.data(for: request)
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

    private static func intValue(_ raw: Any?) -> Int? {
        if let intVal = raw as? Int { return intVal }
        if let num = raw as? NSNumber { return num.intValue }
        if let str = raw as? String { return Int(str) }
        return nil
    }
}
