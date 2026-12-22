import AppKit
import Foundation
import OSLog
import SwiftUI
import UserNotifications

enum L10n {
    static var language: String {
        UserDefaults.standard.string(forKey: "app_language") ?? "zh-Hans"
    }

    static func tr(_ key: String) -> String {
        PluginHostBridge.localize(key)
    }

    static func format(_ key: String, _ args: String...) -> String {
        var result = tr(key)
        for arg in args {
            if let range = result.range(of: "%@") {
                result.replaceSubrange(range, with: arg)
            }
        }
        return result
    }
}

enum AppLogger {
    static let todo = Logger(subsystem: "com.oneboard.mac", category: "Todo")
    static let shared = todo
}

enum Constants {
    enum UserDefaultsKeys {
        static let todoRetentionDays = "todo_retention_days"
        static let todoAutoRetractDelay = "todo_auto_retract_delay"
        static let todoShowNotifications = "todo_show_notifications"
        static let todoSyncWithAppleReminders = "todo_sync_with_apple_reminders"
        static let todoDefaultReminderListID = "todo_default_reminder_list_id"
        static let todoSyncedReminderListIDs = "todo_synced_reminder_list_ids"
        static let calendarWeekStart = "calendar_week_start"
    }
}

enum CalendarWeekStart: String, CaseIterable, Identifiable {
    case monday
    case sunday

    var id: String { rawValue }
    var title: String { self == .monday ? "周一" : "周日" }
    var calendarFirstWeekday: Int { self == .monday ? 2 : 1 }
}

struct CalendarDay: Identifiable, Equatable {
    let date: Date
    let day: Int
    let isInDisplayedMonth: Bool
    let isToday: Bool

    var id: Date { date }
}

struct CalendarGrid {
    let calendar: Calendar

    init(calendar: Calendar = .current, weekStart: CalendarWeekStart) {
        var configured = calendar
        configured.firstWeekday = weekStart.calendarFirstWeekday
        configured.minimumDaysInFirstWeek = 4
        self.calendar = configured
    }

    func days(containing displayedMonth: Date, today: Date = Date()) -> [CalendarDay] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: displayedMonth),
              let firstWeek = calendar.dateInterval(of: .weekOfMonth, for: monthInterval.start),
              let lastDay = calendar.date(byAdding: .day, value: -1, to: monthInterval.end),
              let lastWeek = calendar.dateInterval(of: .weekOfMonth, for: lastDay) else { return [] }
        let end = calendar.date(byAdding: .day, value: 42, to: firstWeek.start) ?? lastWeek.end
        var date = firstWeek.start
        var result: [CalendarDay] = []
        while date < end {
            result.append(CalendarDay(
                date: date,
                day: calendar.component(.day, from: date),
                isInDisplayedMonth: calendar.isDate(date, equalTo: displayedMonth, toGranularity: .month),
                isToday: calendar.isDate(date, inSameDayAs: today)
            ))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return result
    }

    func weekdaySymbols(locale: Locale = .current) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = locale
        let symbols = formatter.veryShortStandaloneWeekdaySymbols ?? formatter.veryShortWeekdaySymbols ?? []
        guard symbols.count == 7 else { return symbols }
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }
}

typealias FeaturePalette = PluginPalette
typealias SettingsPalette = PluginPalette
typealias InterfaceMetrics = PluginMetrics
typealias SettingsPickerOption = PluginPickerOption
typealias SettingsSegmentedPicker = PluginSegmentedPicker
typealias SettingsActionStyle = PluginActionStyle
typealias SettingsForm = PluginSettingsForm
typealias SettingsBackdrop = PluginBackdrop

enum FloatingWindowManager {
    @MainActor
    static func positionAtTopRight(_ panel: NSPanel, offset: CGFloat = 14) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }
        let x = visibleFrame.maxX - panel.frame.width - offset
        let y = visibleFrame.maxY - panel.frame.height - offset
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

enum CalendarPanelWindowManager {
    @MainActor
    static let shared = CalendarPanelProxy()

    @MainActor
    final class CalendarPanelProxy {
        func show() {
            if PluginHostBridge.isPluginEnabled("com.oneboard.plugin.calendar") {
                _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.calendar", action: "show")
            } else {
                TodoSlidePanelWindowManager.shared.show()
            }
        }
    }
}

final class PermissionManager {
    static let shared = PermissionManager()
    private init() {}

    var hasAccessibilityPermission: Bool {
        PluginHostBridge.hasAccessibilityPermission()
    }

    @MainActor
    func promptAccessibilityPermission() {
        PluginHostBridge.promptAccessibilityPermission()
    }
}

// MARK: - App Group Widget Schedule Snapshot

private struct PluginWidgetTodoItem: Codable {
    let id: String
    let title: String
    let dueLabel: String?
    let isOverdue: Bool
    let isCompleted: Bool
}

private struct PluginWidgetScheduleSnapshot: Codable {
    let todayDateText: String
    let lunarText: String
    let countdowns: [PluginWidgetCountdownItem]
    let todos: [PluginWidgetTodoItem]
    let pendingCount: Int
    let updatedAt: Date
}

private struct PluginWidgetCountdownItem: Codable {
    let id: String
    let title: String
    let daysRemaining: Int
    let targetDateText: String
}

@MainActor
final class WidgetSnapshotPublisher {
    static let shared = WidgetSnapshotPublisher()

    func publishSchedule(from items: [TodoItem], immediate: Bool = false) {
        let existing = PluginAppGroupStore.readJSON(PluginWidgetScheduleSnapshot.self, fileName: "widget_schedule_snapshot.json")
        let pending = items.filter { !$0.isCompleted }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd"
        let widgetTodos = Array(pending.prefix(8)).map { item in
            PluginWidgetTodoItem(
                id: item.id.map(String.init) ?? UUID().uuidString,
                title: item.text,
                dueLabel: item.dueDate.map { formatter.string(from: $0) },
                isOverdue: item.isOverdue,
                isCompleted: item.isCompleted
            )
        }
        let todayFmt = DateFormatter()
        todayFmt.locale = Locale(identifier: "zh_CN")
        todayFmt.dateFormat = "M月d日 EEEE"
        let snapshot = PluginWidgetScheduleSnapshot(
            todayDateText: existing?.todayDateText ?? todayFmt.string(from: Date()),
            lunarText: existing?.lunarText ?? "",
            countdowns: existing?.countdowns ?? [],
            todos: widgetTodos,
            pendingCount: pending.count,
            updatedAt: Date()
        )
        PluginAppGroupStore.writeJSON(snapshot, fileName: "widget_schedule_snapshot.json", reloadWidgets: immediate)
    }
}

struct TodoSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.todoRetentionDays) private var retentionDays = -1
    @AppStorage(Constants.UserDefaultsKeys.todoShowNotifications) private var showNotifications = true
    @AppStorage(Constants.UserDefaultsKeys.todoSyncWithAppleReminders) private var syncWithAppleReminders = false
    @AppStorage(Constants.UserDefaultsKeys.todoDefaultReminderListID) private var defaultReminderListID = ""
    @State private var reminderLists: [AppleReminderListInfo] = []
    @State private var syncedListIDs: Set<String> = []

    var body: some View {
        PluginSectionCard {
            PluginDropdownPicker(
                title: L10n.tr("历史保留天数"),
                selection: $retentionDays,
                options: [
                    PluginPickerOption(7, L10n.tr("7 天")),
                    PluginPickerOption(14, L10n.tr("14 天")),
                    PluginPickerOption(30, L10n.tr("30 天")),
                    PluginPickerOption(90, L10n.tr("90 天")),
                    PluginPickerOption(-1, L10n.tr("永久（默认）")),
                ]
            )

            Toggle(L10n.tr("到期提醒通知"), isOn: Binding(
                get: { showNotifications },
                set: { newValue in
                    showNotifications = newValue
                    if newValue {
                        Task {
                            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                            await TodoListViewModel.shared.rescheduleActiveReminders()
                        }
                    } else {
                        TodoReminderService.shared.cancelDisabledTodoReminders()
                    }
                }
            ))

            Toggle(L10n.tr("同步系统提醒事项"), isOn: Binding(
                get: { syncWithAppleReminders },
                set: { newValue in
                    if newValue {
                        if PluginHostBridge.hasRemindersPermission() {
                            syncWithAppleReminders = true
                            AppleRemindersSyncService.shared.refreshObservation()
                            refreshReminderLists()
                            Task { await TodoListViewModel.shared.syncWithAppleReminders() }
                        } else {
                            Task { @MainActor in
                                let granted = await PluginHostBridge.requestRemindersAccess()
                                if granted {
                                    syncWithAppleReminders = true
                                    AppleRemindersSyncService.shared.refreshObservation()
                                    refreshReminderLists()
                                    await TodoListViewModel.shared.syncWithAppleReminders()
                                } else {
                                    syncWithAppleReminders = false
                                }
                            }
                        }
                    } else {
                        syncWithAppleReminders = false
                        AppleRemindersSyncService.shared.refreshObservation()
                    }
                }
            ))

            if syncWithAppleReminders, !reminderLists.isEmpty {
                PluginDropdownPicker(
                    title: L10n.tr("默认新建列表"),
                    selection: $defaultReminderListID,
                    options: [PluginPickerOption("", L10n.tr("系统默认"))] + reminderLists.map { PluginPickerOption($0.id, $0.title) }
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
        } header: {
            Text(L10n.tr("待办"))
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
