import Foundation

struct AIProviderQuotaPresentation: Equatable {
    enum Tone: Equatable {
        case normal
        case unavailable
        case warning
    }

    let text: String
    let tone: Tone
    let detail: String?

    init(text: String, tone: Tone, detail: String? = nil) {
        self.text = text
        self.tone = tone
        self.detail = detail
    }

    static func make(
        profile: AIProviderProfile,
        activeCodexAccount: CodexAccountProfile?
    ) -> AIProviderQuotaPresentation {
        guard profile.client == .codex, profile.kind == .official else {
            return AIProviderQuotaPresentation(text: L10n.tr("额度：暂未接入此供应商查询"), tone: .unavailable)
        }
        guard let account = activeCodexAccount else {
            return AIProviderQuotaPresentation(text: L10n.tr("额度：尚未关联 Codex 账号"), tone: .unavailable)
        }
        if let status = account.status {
            var parts: [String] = []
            if let plan = account.planType, !plan.isEmpty { parts.append(plan.uppercased()) }
            if let window = status.fiveHour {
                parts.append("\(QuotaWindowDuration.label(minutes: window.windowMinutes)) \(window.remainingPercent)%")
            }
            if let window = status.weekly {
                parts.append("\(QuotaWindowDuration.label(minutes: window.windowMinutes)) \(window.remainingPercent)%")
            }
            parts.append(account.title)
            let summary = L10n.format("额度：%@", parts.joined(separator: " · "))
            if let error = account.statusError {
                return AIProviderQuotaPresentation(
                    text: summary + " · " + L10n.tr("刷新失败 · 上次成功值"),
                    tone: .warning,
                    detail: error + "\n" + L10n.tr("上次成功") + " " + status.fetchedAt.formatted(date: .abbreviated, time: .shortened)
                )
            }
            return AIProviderQuotaPresentation(
                text: summary,
                tone: .normal
            )
        }
        if let error = account.statusError {
            return AIProviderQuotaPresentation(text: L10n.tr("额度：读取失败"), tone: .warning, detail: error)
        }
        return AIProviderQuotaPresentation(text: L10n.tr("额度：尚未同步，请在 Codex 账号页刷新"), tone: .unavailable)
    }
}
