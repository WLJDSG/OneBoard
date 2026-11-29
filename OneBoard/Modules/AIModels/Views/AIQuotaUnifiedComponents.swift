import SwiftUI

/// 统一的百分比额度进度条（Codex 5h/1w、Claude Code 5h/1w、Google Antigravity Gemini & Codex/Claude 5h/7d 共用）。
struct AIUnifiedQuotaBarRow: View {
    let label: String
    let percent: Int
    var resetAt: Date? = nil
    var resetPrefix: String? = nil
    var isDisabled: Bool = false
    var disabledText: String = L10n.tr("受限")
    var tint: Color = SettingsPalette.accent
    var showsResetLine: Bool = true

    private var effectiveTint: Color {
        if isDisabled { return .secondary.opacity(0.45) }
        return percent <= 20 ? OneBoardColors.warning : tint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(isDisabled ? disabledText : L10n.format("剩余 %@%", String(percent)))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isDisabled ? .secondary : (percent <= 20 ? OneBoardColors.warning : .primary))
            }
            ProgressView(value: Double(isDisabled ? 0 : max(0, min(100, percent))), total: 100)
                .tint(effectiveTint)
            if showsResetLine {
                if isDisabled {
                    Text(L10n.tr("当前窗口已达上限，等待自动重置"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else if let resetAt {
                    let prefix = resetPrefix ?? L10n.tr("重置")
                    Text("\(prefix)：\(resetAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.tr("重置时间待服务端返回"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 统一的余额 + Token 统计四格指标条（DeepSeek 与自定义 API 在「账号与额度」与「AI 服务」复用）。
struct AIUnifiedBalanceMetricsStrip: View {
    let balanceText: String
    let balanceAccent: Bool
    let todayTokens: Int64?
    let totalTokens: Int64?
    let cacheHitTokens: Int64?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("账户余额"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(balanceText)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(balanceAccent ? SettingsPalette.ink : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)

            Divider().padding(.vertical, 10)
            metricCell(title: L10n.tr("当日 Token"), value: todayTokens)
            Divider().padding(.vertical, 10)
            metricCell(title: L10n.tr("累计 Token"), value: totalTokens)
            Divider().padding(.vertical, 10)
            metricCell(title: L10n.tr("缓存命中"), value: cacheHitTokens)
        }
        .frame(height: 56)
        .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func metricCell(title: String, value: Int64?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value.map { $0.formatted() } ?? "—")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
    }
}

/// 统一区分「个人空间」与「团队/组织」标签。
struct AIWorkspaceRoleBadge: View {
    let isPersonal: Bool
    let workspaceLabel: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isPersonal ? "person.fill" : "building.2.fill")
                .font(.system(size: 9.5, weight: .semibold))
            Text(workspaceLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(isPersonal ? SettingsPalette.accent : Color.indigo)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(
            (isPersonal ? SettingsPalette.accent : Color.indigo).opacity(0.10),
            in: Capsule()
        )
    }
}
