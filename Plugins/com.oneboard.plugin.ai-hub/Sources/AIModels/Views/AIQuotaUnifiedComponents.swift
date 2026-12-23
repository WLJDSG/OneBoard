import SwiftUI

/// 圆环额度进度指示器（统一用于 Codex、Google/Antigravity 及总览多账号卡片）。
struct AIUnifiedQuotaRingView: View {
    let percent: Int
    var isDisabled: Bool = false
    var tint: Color = SettingsPalette.accent
    var size: CGFloat = 36
    var lineWidth: CGFloat = 3.5

    private var clampedPercent: Int {
        isDisabled ? 0 : max(0, min(100, percent))
    }

    private var effectiveTint: Color {
        if isDisabled { return .secondary.opacity(0.45) }
        return clampedPercent <= 20 ? OneBoardColors.warning : tint
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(clampedPercent) / 100.0)
                .stroke(effectiveTint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(clampedPercent)%")
                .font(.system(size: max(9, size * 0.27), weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isDisabled ? .secondary : (clampedPercent <= 20 ? OneBoardColors.warning : .primary))
        }
        .frame(width: size, height: size)
    }
}

/// 紧凑型圆环额度格（用于总览卡片多账号四格/双格展示：模型组 + 圆环 + 窗口名）。
struct AIUnifiedQuotaRingTile: View {
    let groupLabel: String?
    let windowLabel: String
    let percent: Int
    var isDisabled: Bool = false
    var tint: Color = SettingsPalette.accent

    var body: some View {
        VStack(spacing: 5) {
            if let groupLabel, !groupLabel.isEmpty {
                Text(groupLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            AIUnifiedQuotaRingView(
                percent: percent,
                isDisabled: isDisabled,
                tint: tint,
                size: 36,
                lineWidth: 3.4
            )
            Text(windowLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// 统一格式化额度更新时间与重置时间，避免跨天旧数据只显示时分造成误导。
enum AIQuotaTimeFormatter {
    static func updatedText(fetchedAt: Date, now: Date = Date(), isFallback: Bool = false) -> String {
        let elapsed = max(0, now.timeIntervalSince(fetchedAt))
        let relative: String
        if elapsed < 60 {
            relative = isFallback ? L10n.tr("刚刚") : L10n.tr("刚刚更新")
        } else if elapsed < 3600 {
            let minutes = max(1, Int(elapsed / 60))
            relative = L10n.format("%@ 分钟前", String(minutes))
        } else {
            let formatter = DateFormatter()
            if Calendar.current.isDate(fetchedAt, inSameDayAs: now) {
                formatter.dateFormat = "HH:mm"
                relative = L10n.format("今天 %@", formatter.string(from: fetchedAt))
            } else {
                formatter.dateFormat = "MM/dd HH:mm"
                relative = formatter.string(from: fetchedAt)
            }
        }
        if isFallback {
            return L10n.format("上次成功 · %@", relative)
        }
        if elapsed < 60 {
            return relative
        }
        return L10n.format("更新于 %@", relative)
    }

    static func compactResetTime(_ date: Date, relativeTo now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : "MM/dd HH:mm"
        return formatter.string(from: date)
    }
}

/// 统一的百分比额度展示（Codex 5h/1w、Claude Code 5h/1w、Google Antigravity Gemini & Codex/Claude 5h/7d 共用）。
struct AIUnifiedQuotaBarRow: View {
    let label: String
    let percent: Int
    var resetAt: Date? = nil
    var resetPrefix: String? = nil
    var isDisabled: Bool = false
    var disabledText: String = L10n.tr("受限")
    var tint: Color = SettingsPalette.accent
    var showsResetLine: Bool = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(spacing: 12) {
                AIUnifiedQuotaRingView(
                    percent: percent,
                    isDisabled: isDisabled,
                    tint: tint,
                    size: 40,
                    lineWidth: 4.0
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isDisabled {
                            Text(disabledText)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(OneBoardColors.warning)
                        }
                    }
                    if showsResetLine {
                        if isDisabled {
                            Text(L10n.tr("当前窗口已达上限，等待自动重置"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.68))
                                .lineLimit(1)
                        } else if let resetAt {
                            if resetAt <= context.date {
                                Text(L10n.tr("已到重置时间，待刷新"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .lineLimit(1)
                            } else {
                                let prefix = resetPrefix ?? L10n.tr("重置")
                                Text("\(prefix)：\(AIQuotaTimeFormatter.compactResetTime(resetAt, relativeTo: context.date))")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.primary.opacity(0.72))
                                    .lineLimit(1)
                            }
                        } else {
                            Text(L10n.tr("重置时间待服务端返回"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            metricCell(title: L10n.tr("本机当日 Token"), value: todayTokens)
            Divider().padding(.vertical, 10)
            metricCell(title: L10n.tr("本机累计 Token"), value: totalTokens)
            Divider().padding(.vertical, 10)
            metricCell(title: L10n.tr("本机缓存命中"), value: cacheHitTokens)
        }
        .frame(height: 60)
        .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .help(L10n.tr("Token 仅统计经 OneBoard 的请求；平台全量用量请查看供应商后台"))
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
