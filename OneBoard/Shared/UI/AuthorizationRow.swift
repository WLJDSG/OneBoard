import SwiftUI

/// 系统权限与目录连接共用一行：用途、当前状态、明确的下一步。
struct AuthorizationRow<Actions: View>: View {
    let title: String
    let icon: String
    var iconColor: Color? = nil
    let detail: String
    let status: String
    var connected = false
    @ViewBuilder var actions: Actions
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let titleID = "authRow:title:\(title)"
        let statusID = "authRow:status:\(title)"
        let detailID = "authRow:detail:\(title)"
        let iconID = "authRow:icon:\(icon)"
        let titleOv = themeManager.resolvedOverride(elementID: titleID, role: "cardTitle", pageID: envPageID)
        let statusOv = themeManager.resolvedOverride(elementID: statusID, role: "statusBadge", pageID: envPageID)
        let detailOv = themeManager.resolvedOverride(elementID: detailID, role: "cardSubtitle", pageID: envPageID)
        let iconOv = themeManager.resolvedOverride(elementID: iconID, role: "icon", pageID: envPageID)

        HStack(spacing: 12) {
            if let iconColor {
                SettingsBadgeIcon(symbol: icon, color: iconColor, size: 32, targetID: iconID)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 18 * CGFloat(iconOv?.fontScale ?? 1.0)))
                    .foregroundStyle((iconOv?.accentHex ?? iconOv?.textColorHex).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? SettingsPalette.accent)
                    .frame(width: 32, height: 32)
                    .background(
                        iconOv?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? SettingsPalette.accent.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: CGFloat(iconOv?.cornerRadius ?? 8), style: .continuous)
                    )
                    .opacity(iconOv?.isHidden == true ? 0.25 : (iconOv?.opacity ?? 1.0))
                    .liveCanvasTarget(id: iconID, kind: .icon, label: L10n.tr("图标"))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(L10n.tr(title))
                        .font(OneBoardFontResolver.font(size: 13 * style.fontScale * (titleOv?.fontScale ?? 1.0), weight: .medium, style: style))
                        .foregroundStyle(titleOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                        .opacity(titleOv?.isHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: titleID, kind: .cardTitle, label: L10n.tr("卡片标题"))
                    Text(L10n.tr(status))
                        .font(.system(size: 10 * CGFloat(statusOv?.fontScale ?? 1.0), weight: .medium))
                        .foregroundStyle(statusOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? (connected ? SettingsPalette.teal : .secondary))
                        .opacity(statusOv?.isHidden == true ? 0.25 : (statusOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: statusID, kind: .statusBadge, label: L10n.tr("状态徽章"))
                }
                if !detail.isEmpty {
                    Text(L10n.tr(detail))
                        .font(OneBoardFontResolver.font(size: 11 * style.fontScale * (detailOv?.fontScale ?? 1.0), style: style))
                        .foregroundStyle(detailOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                        .opacity(detailOv?.isHidden == true ? 0.25 : (detailOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: detailID, kind: .cardSubtitle, label: L10n.tr("说明文字"))
                }
            }
            Spacer(minLength: 8)
            actions
        }.padding(.vertical, 4).buttonStyle(SettingsActionStyle())
    }
}
