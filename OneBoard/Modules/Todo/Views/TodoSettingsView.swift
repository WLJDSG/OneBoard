import SwiftUI

/// 待办设置页
struct TodoSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.todoRetentionDays) private var retentionDays = -1
    @AppStorage(Constants.UserDefaultsKeys.todoAutoRetractDelay) private var autoRetractDelay = 1.0
    @AppStorage(Constants.UserDefaultsKeys.todoShowNotifications) private var showNotifications = true

    var body: some View {
        SettingsForm {
            // 待办设置
            Section {
                LabeledContent(L10n.tr("历史保留天数")) {
                    Picker(L10n.tr("历史保留天数"), selection: $retentionDays) {
                    Text(L10n.tr("7 天")).tag(7)
                    Text(L10n.tr("14 天")).tag(14)
                    Text(L10n.tr("30 天")).tag(30)
                    Text(L10n.tr("90 天")).tag(90)
                    Text(L10n.tr("永久（默认）")).tag(-1)
                }.labelsHidden().frame(width: 230)
                }

                LabeledContent(L10n.tr("面板自动收起延迟")) {
                    Picker(L10n.tr("面板自动收起延迟"), selection: Binding(
                    get: { autoRetractDelay },
                    set: { autoRetractDelay = $0 }
                )) {
                    Text(L10n.tr("0.5 秒")).tag(0.5)
                    Text(L10n.tr("1 秒（默认）")).tag(1.0)
                    Text(L10n.tr("2 秒")).tag(2.0)
                }.labelsHidden().frame(width: 230)
                }

                Toggle(L10n.tr("到期提醒通知"), isOn: Binding(
                    get: { showNotifications },
                    set: { newValue in
                        showNotifications = newValue
                        if newValue {
                            PermissionManager.shared.promptNotificationPermission()
                        }
                    }
                ))
            } header: { Text(L10n.tr("待办设置")) }

        }
    }
}
