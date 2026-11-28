import Foundation

struct DeepSeekBalanceInfo: Codable, Equatable, Sendable, Identifiable {
    let currency: String
    let totalBalance: String
    let grantedBalance: String
    let toppedUpBalance: String

    var id: String { currency }

    var symbol: String {
        switch currency.uppercased() {
        case "CNY": return "¥"
        case "USD": return "$"
        default: return currency.uppercased() + " "
        }
    }

    func formatted(_ raw: String) -> String {
        guard let value = Double(raw), value.isFinite else { return symbol + raw }
        return symbol + String(format: "%.2f", value)
    }
}

struct DeepSeekBalanceSnapshot: Codable, Equatable, Sendable {
    let isAvailable: Bool
    let balanceInfos: [DeepSeekBalanceInfo]
    let fetchedAt: Date
}

struct DeepSeekAccountProfile: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var maskedKey: String
    let createdAt: Date
    var updatedAt: Date
    var status: DeepSeekBalanceSnapshot?
    var statusError: String?

    init(
        id: UUID = UUID(),
        title: String,
        maskedKey: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        status: DeepSeekBalanceSnapshot? = nil,
        statusError: String? = nil
    ) {
        self.id = id
        self.title = title
        self.maskedKey = maskedKey
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.status = status
        self.statusError = statusError
    }

    static func mask(apiKey: String) -> String {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 8 else { return "••••" }
        let prefix = trimmed.hasPrefix("sk-") ? "sk-" : String(trimmed.prefix(3))
        return prefix + "••••" + String(trimmed.suffix(4))
    }
}

enum DeepSeekAccountError: LocalizedError, Equatable {
    case emptyAPIKey
    case accountNotFound
    case credentialMissing
    case invalidResponse
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyAPIKey: return L10n.tr("请输入 DeepSeek API Key。")
        case .accountNotFound: return L10n.tr("没有找到这个 DeepSeek 账号。")
        case .credentialMissing: return L10n.tr("DeepSeek API Key 丢失，请编辑账号重新填写。")
        case .invalidResponse: return L10n.tr("DeepSeek 余额接口返回的数据格式无效。")
        case .requestFailed(let reason): return L10n.format("读取 DeepSeek 余额失败：%@", reason)
        }
    }
}
