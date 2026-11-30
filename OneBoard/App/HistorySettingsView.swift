import SwiftUI

/// 剪贴板与截图/录屏历史的统一保留策略设置页。
struct HistorySettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.maxClipboardItems) private var maxClipboardItems = Constants.defaultMaxClipboardItems
    @AppStorage(Constants.UserDefaultsKeys.retentionDays) private var clipboardRetentionDays = Constants.defaultRetentionDays
    @AppStorage(Constants.UserDefaultsKeys.screenshotHistoryRetentionDays) private var screenshotHistoryRetentionDays = Constants.defaultScreenshotHistoryRetentionDays
    @AppStorage(Constants.UserDefaultsKeys.screenshotHistoryMaxCount) private var screenshotHistoryMaxCount = Constants.defaultScreenshotHistoryMaxCount

    var body: some View {
        SettingsForm {
            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("历史记录容量"),
                    selection: $maxClipboardItems,
                    options: [
                        SettingsPickerOption(100, L10n.tr("100 条")),
                        SettingsPickerOption(200, L10n.tr("200 条（默认）")),
                        SettingsPickerOption(500, L10n.tr("500 条")),
                        SettingsPickerOption(1000, L10n.tr("1000 条")),
                    ]
                )
                SettingsDropdownPicker(
                    title: L10n.tr("保留时长"),
                    selection: $clipboardRetentionDays,
                    options: [
                        SettingsPickerOption(7, L10n.tr("7 天")),
                        SettingsPickerOption(14, L10n.tr("14 天")),
                        SettingsPickerOption(30, L10n.tr("30 天（默认）")),
                        SettingsPickerOption(90, L10n.tr("90 天")),
                        SettingsPickerOption(-1, L10n.tr("永久")),
                    ]
                )
            } header: {
                Text(L10n.tr("剪贴板历史"))
            } footer: {
                Text(L10n.tr("超出容量或保留时长的普通记录会自动清理；收藏内容不受影响。"))
            }

            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("保留时长"),
                    selection: $screenshotHistoryRetentionDays,
                    options: [
                        SettingsPickerOption(7, L10n.tr("7 天")),
                        SettingsPickerOption(30, L10n.tr("30 天（默认）")),
                        SettingsPickerOption(90, L10n.tr("90 天")),
                        SettingsPickerOption(-1, L10n.tr("永久保留")),
                    ]
                )
                SettingsDropdownPicker(
                    title: L10n.tr("最多保留条数"),
                    selection: $screenshotHistoryMaxCount,
                    options: [
                        SettingsPickerOption(50, L10n.tr("50 条")),
                        SettingsPickerOption(100, L10n.tr("100 条（默认）")),
                        SettingsPickerOption(200, L10n.tr("200 条")),
                        SettingsPickerOption(500, L10n.tr("500 条")),
                    ]
                )
            } header: {
                Text(L10n.tr("截图与录屏历史"))
            } footer: {
                Text(L10n.tr("修改后立即按新规则清理超出的截图与录屏记录。"))
            }
        }
        .onChange(of: maxClipboardItems) { _, _ in applyClipboardRetention() }
        .onChange(of: clipboardRetentionDays) { _, _ in applyClipboardRetention() }
        .onChange(of: screenshotHistoryRetentionDays) { _, _ in
            ScreenshotHistoryStore.shared.applyRetentionPolicy()
        }
        .onChange(of: screenshotHistoryMaxCount) { _, _ in
            ScreenshotHistoryStore.shared.applyRetentionPolicy()
        }
    }

    private func applyClipboardRetention() {
        Task {
            await ClipboardRepository().applyRetentionPolicy()
        }
    }
}
