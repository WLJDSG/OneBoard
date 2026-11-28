import SwiftUI

/// 待办设置页
struct TodoSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.todoRetentionDays) private var retentionDays = -1
    @AppStorage(Constants.UserDefaultsKeys.todoAutoRetractDelay) private var autoRetractDelay = 1.0
    @AppStorage(Constants.UserDefaultsKeys.todoShowNotifications) private var showNotifications = true
    @AppStorage(Constants.UserDefaultsKeys.todoSyncWithAppleReminders) private var syncWithAppleReminders = false
    @AppStorage(Constants.UserDefaultsKeys.todoDefaultReminderListID) private var defaultReminderListID = ""
    @State private var reminderLists: [AppleReminderListInfo] = []
    @State private var syncedListIDs: Set<String> = []

    var body: some View {
        SettingsForm {
            // 待办设置
            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("历史保留天数"),
                    selection: $retentionDays,
                    options: [
                        SettingsPickerOption(7, L10n.tr("7 天")),
                        SettingsPickerOption(14, L10n.tr("14 天")),
                        SettingsPickerOption(30, L10n.tr("30 天")),
                        SettingsPickerOption(90, L10n.tr("90 天")),
                        SettingsPickerOption(-1, L10n.tr("永久（默认）")),
                    ]
                )

                SettingsDropdownPicker(
                    title: L10n.tr("面板自动收起延迟"),
                    selection: Binding(
                        get: { autoRetractDelay },
                        set: { autoRetractDelay = $0 }
                    ),
                    options: [
                        SettingsPickerOption(0.5, L10n.tr("0.5 秒")),
                        SettingsPickerOption(1.0, L10n.tr("1 秒（默认）")),
                        SettingsPickerOption(2.0, L10n.tr("2 秒")),
                    ]
                )

                Toggle(L10n.tr("到期提醒通知"), isOn: Binding(
                    get: { showNotifications },
                    set: { newValue in
                        showNotifications = newValue
                        if newValue {
                            PermissionManager.shared.promptNotificationPermission()
                            Task { await TodoListViewModel.shared.rescheduleActiveReminders() }
                        } else {
                            TodoReminderService.shared.cancelDisabledTodoReminders()
                        }
                    }
                ))

                Toggle(L10n.tr("同步系统提醒事项"), isOn: Binding(
                    get: { syncWithAppleReminders },
                    set: { newValue in
                        if newValue {
                            if PermissionManager.shared.hasRemindersPermission {
                                syncWithAppleReminders = true
                                refreshReminderLists()
                                Task { await TodoListViewModel.shared.syncWithAppleReminders() }
                            } else {
                                SystemCapabilityViewModel.shared.setRemindersEnabled(true)
                            }
                        } else {
                            syncWithAppleReminders = false
                        }
                    }
                ))

                if syncWithAppleReminders, !reminderLists.isEmpty {
                    SettingsDropdownPicker(
                        title: L10n.tr("默认新建列表"),
                        selection: $defaultReminderListID,
                        options: [SettingsPickerOption("", L10n.tr("系统默认"))] + reminderLists.map { SettingsPickerOption($0.id, $0.title) }
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(L10n.tr("同步分组"))
                                .font(.system(size: 13))
                            Spacer()
                            if !syncedListIDs.isEmpty {
                                Button(L10n.tr("全部列表")) {
                                    syncedListIDs = []
                                    AppleRemindersSyncService.shared.setSyncedListIDs([])
                                    Task { await TodoListViewModel.shared.syncWithAppleReminders() }
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 12))
                            }
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(reminderLists) { list in
                                let selected = syncedListIDs.isEmpty || syncedListIDs.contains(list.id)
                                Button {
                                    toggleSyncedList(list.id)
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(TodoItem.color(fromHex: list.colorHex) ?? .accentColor)
                                            .frame(width: 8, height: 8)
                                        Text(list.title)
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 12))
                                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        selected ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .onAppear { refreshReminderLists() }
        .onChange(of: syncWithAppleReminders) { _, _ in refreshReminderLists() }
    }

    private func refreshReminderLists() {
        reminderLists = AppleRemindersSyncService.shared.availableLists()
        syncedListIDs = AppleRemindersSyncService.shared.syncedListIDs
    }

    private func toggleSyncedList(_ listID: String) {
        let allIDs = Set(reminderLists.map(\.id))
        var next = syncedListIDs.isEmpty ? allIDs : syncedListIDs
        if next.contains(listID) {
            guard next.count > 1 else { return }
            next.remove(listID)
        } else {
            next.insert(listID)
        }
        let persisted = next == allIDs ? Set<String>() : next
        syncedListIDs = persisted
        AppleRemindersSyncService.shared.setSyncedListIDs(persisted)
        Task { await TodoListViewModel.shared.syncWithAppleReminders() }
    }
}
