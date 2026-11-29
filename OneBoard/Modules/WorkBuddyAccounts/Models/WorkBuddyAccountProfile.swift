import Foundation

struct WorkBuddyCheckinStatus: Codable, Equatable, Sendable {
    var active: Bool
    var todayCheckedIn: Bool
    var streakDays: Int
    var dailyCredit: Int
    var todayCredit: Int
    var totalCredits: Int?
    var checkedInDateKey: String?
    var lastError: String?
    var updatedAt: Date
}

struct WorkBuddyQuotaPackage: Codable, Equatable, Sendable, Identifiable {
    let id: String
    var packageName: String
    var totalCapacity: Double
    var remainingCapacity: Double
    var isUnlimited: Bool
    var resetAt: Date?

    var remainingPercent: Int {
        if isUnlimited { return 100 }
        guard totalCapacity > 0 else { return 0 }
        let ratio = max(0, min(1, remainingCapacity / totalCapacity))
        return Int((ratio * 100).rounded())
    }

    var usedCapacity: Double {
        max(0, totalCapacity - remainingCapacity)
    }
}

struct WorkBuddyQuotaSnapshot: Codable, Equatable, Sendable {
    var packages: [WorkBuddyQuotaPackage]
    var paymentType: String?
    var dosageNotifyCode: String?
    var dosageNotifyMessage: String?
    var isEnterprise: Bool
    var fetchedAt: Date

    var primaryPackage: WorkBuddyQuotaPackage? {
        subscriptionPackages.first ?? packages.first(where: { $0.isUnlimited || $0.totalCapacity > 0 }) ?? packages.first
    }

    /// 有周期重置时间或无限额度的订阅 / 企业配额包。
    var subscriptionPackages: [WorkBuddyQuotaPackage] {
        packages.filter { $0.resetAt != nil || $0.isUnlimited }
    }

    /// 所有非周期固定 / 赠送积分包的剩余额度之和（不区分具体包名）。
    var fixedRemainingCredits: Double? {
        let fixed = packages.filter { $0.resetAt == nil && !$0.isUnlimited }
        guard !fixed.isEmpty else { return nil }
        return fixed.reduce(0) { $0 + max(0, $1.remainingCapacity) }
    }
}

struct WorkBuddyAccountProfile: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var email: String?
    var avatarURL: String?
    var uid: String?
    var userID: String?
    var planName: String?
    var enterpriseId: String?
    var enterpriseName: String?
    var checkinStatus: WorkBuddyCheckinStatus?
    var quotaSnapshot: WorkBuddyQuotaSnapshot?
    var statusError: String?
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        email: String? = nil,
        avatarURL: String? = nil,
        uid: String? = nil,
        userID: String? = nil,
        planName: String? = nil,
        enterpriseId: String? = nil,
        enterpriseName: String? = nil,
        checkinStatus: WorkBuddyCheckinStatus? = nil,
        quotaSnapshot: WorkBuddyQuotaSnapshot? = nil,
        statusError: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.email = Self.clean(email)
        self.avatarURL = Self.clean(avatarURL)
        self.uid = Self.clean(uid)
        self.userID = Self.clean(userID)
        self.planName = Self.clean(planName)
        self.enterpriseId = Self.clean(enterpriseId)
        self.enterpriseName = Self.clean(enterpriseName)
        self.checkinStatus = checkinStatus
        self.quotaSnapshot = quotaSnapshot
        self.statusError = statusError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return email ?? userID ?? uid ?? "WorkBuddy"
    }

    static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func todayDateKey(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

struct WorkBuddyCredential: Codable, Equatable, Sendable {
    static let defaultBaseURL = "https://copilot.tencent.com"

    var token: String
    var baseURL: String
    var cookie: String?
    var refreshToken: String?
    var expiresAt: Date?
    var uid: String?
    var enterpriseId: String?

    init(
        token: String,
        baseURL: String = WorkBuddyCredential.defaultBaseURL,
        cookie: String? = nil,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        uid: String? = nil,
        enterpriseId: String? = nil
    ) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = cleanedBase.isEmpty ? Self.defaultBaseURL : cleanedBase
        self.cookie = WorkBuddyAccountProfile.clean(cookie)
        self.refreshToken = WorkBuddyAccountProfile.clean(refreshToken)
        self.expiresAt = expiresAt
        self.uid = WorkBuddyAccountProfile.clean(uid)
        self.enterpriseId = WorkBuddyAccountProfile.clean(enterpriseId)
    }
}

enum WorkBuddyAccountError: LocalizedError, Equatable {
    case emptyCredential
    case invalidBaseURL
    case accountNotFound
    case credentialMissing
    case networkFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyCredential:
            return L10n.tr("请输入有效的 WorkBuddy 登录凭证（Token 或 Cookie）。")
        case .invalidBaseURL:
            return L10n.tr("WorkBuddy 服务地址格式无效。")
        case .accountNotFound:
            return L10n.tr("未找到对应的 WorkBuddy 账号。")
        case .credentialMissing:
            return L10n.tr("该账号缺少已保存的登录凭证，请重新添加。")
        case .networkFailed(let reason):
            return L10n.format("WorkBuddy 接口请求失败：%@", reason)
        }
    }
}
