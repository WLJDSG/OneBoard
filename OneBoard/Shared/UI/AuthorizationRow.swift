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

    var body: some View {
        HStack(spacing: 12) {
            if let iconColor {
                SettingsBadgeIcon(symbol: icon, color: iconColor, size: 32)
            } else {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(SettingsPalette.accent)
                    .frame(width: 32, height: 32)
                    .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(L10n.tr(title)).fontWeight(.medium)
                    Text(L10n.tr(status)).font(.system(size: 10, weight: .medium))
                        .foregroundStyle(connected ? SettingsPalette.teal : .secondary)
                }
                if !detail.isEmpty { Text(L10n.tr(detail)).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            actions
        }.padding(.vertical, 4).buttonStyle(SettingsActionStyle())
    }
}
