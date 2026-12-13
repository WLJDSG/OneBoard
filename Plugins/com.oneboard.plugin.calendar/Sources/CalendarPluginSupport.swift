import AppKit
import Combine
import EventKit
import Foundation
import OSLog
import SwiftUI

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
    static let calendar = Logger(subsystem: "com.oneboard.mac", category: "Calendar")
    static let todo = calendar
    static let shared = calendar
}

enum AppleEventKitStore {
    static let shared = Store()

    final class Store: @unchecked Sendable {
        let eventStore = EKEventStore()
    }
}

enum Constants {
    enum UserDefaultsKeys {
        static let calendarWeekStart = "calendar_week_start"
        static let calendarShowInMenuBar = "calendar_show_in_menu_bar"
        static let calendarSyncWithAppleCalendar = "calendar_sync_with_apple_calendar"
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

final class PermissionManager {
    static let shared = PermissionManager()
    private init() {}

    var hasCalendarPermission: Bool {
        PluginHostBridge.hasCalendarPermission()
    }
}

struct AppleReminderListInfo: Identifiable, Hashable {
    let id: String
    let title: String
    let colorHex: String?
}

@MainActor
final class AppleRemindersSyncService {
    static let shared = AppleRemindersSyncService()
    var isEnabled: Bool { UserDefaults.standard.bool(forKey: "todo_sync_with_apple_reminders") }
    var defaultListID: String? { UserDefaults.standard.string(forKey: "todo_default_reminder_list_id") }
    func availableLists() -> [AppleReminderListInfo] { [] }
}

private struct CalendarWidgetCountdownItem: Codable {
    let id: String
    let title: String
    let daysRemaining: Int
    let targetDateText: String
}

private struct CalendarWidgetTodoItem: Codable {
    let id: String
    let title: String
    let dueLabel: String?
    let isOverdue: Bool
    let isCompleted: Bool
}

private struct CalendarWidgetScheduleSnapshot: Codable {
    let todayDateText: String
    let lunarText: String
    let countdowns: [CalendarWidgetCountdownItem]
    let todos: [CalendarWidgetTodoItem]
    let pendingCount: Int
    let updatedAt: Date
}

@MainActor
final class WidgetSnapshotPublisher {
    static let shared = WidgetSnapshotPublisher()

    func publishSchedule(from items: [TodoItem], immediate: Bool = false) {
        let now = Date()
        let todayFmt = DateFormatter()
        todayFmt.locale = Locale(identifier: "zh_CN")
        todayFmt.dateFormat = "M月d日 EEEE"
        let todayText = todayFmt.string(from: now)

        let existing = PluginAppGroupStore.readJSON(CalendarWidgetScheduleSnapshot.self, fileName: "widget_schedule_snapshot.json")
        let pending = items.filter { !$0.isCompleted }
        let dueFmt = DateFormatter()
        dueFmt.dateFormat = "MM/dd"
        let widgetTodos: [CalendarWidgetTodoItem]
        let pendingCount: Int
        if items.isEmpty, let existing, !existing.todos.isEmpty {
            widgetTodos = existing.todos
            pendingCount = existing.pendingCount
        } else {
            widgetTodos = Array(pending.prefix(8)).map { item in
                CalendarWidgetTodoItem(
                    id: item.id.map(String.init) ?? UUID().uuidString,
                    title: item.text,
                    dueLabel: item.dueDate.map { dueFmt.string(from: $0) },
                    isOverdue: item.isOverdue,
                    isCompleted: item.isCompleted
                )
            }
            pendingCount = pending.count
        }

        let countdowns: [CalendarWidgetCountdownItem] = {
            guard let data = UserDefaults.standard.data(forKey: "calendar.countdowns"),
                  let saved = try? JSONDecoder().decode([CalendarCountdown].self, from: data) else {
                return existing?.countdowns ?? []
            }
            let cal = Calendar.current
            let startToday = cal.startOfDay(for: now)
            let targetFmt = DateFormatter()
            targetFmt.dateFormat = "yyyy/MM/dd"
            return saved
                .map { item -> (CalendarCountdown, Int) in
                    let targetDay = cal.startOfDay(for: item.date)
                    let days = cal.dateComponents([.day], from: startToday, to: targetDay).day ?? 0
                    return (item, days)
                }
                .sorted { abs($0.1) < abs($1.1) }
                .prefix(4)
                .map { pair in
                    CalendarWidgetCountdownItem(
                        id: pair.0.id.uuidString,
                        title: pair.0.title,
                        daysRemaining: pair.1,
                        targetDateText: targetFmt.string(from: pair.0.date)
                    )
                }
        }()

        let snapshot = CalendarWidgetScheduleSnapshot(
            todayDateText: todayText,
            lunarText: existing?.lunarText ?? "",
            countdowns: countdowns,
            todos: widgetTodos,
            pendingCount: pendingCount,
            updatedAt: now
        )
        PluginAppGroupStore.writeJSON(snapshot, fileName: "widget_schedule_snapshot.json", reloadWidgets: immediate)
    }
}

enum OneBoardPluginCapability {
    case todoQuery
}

@MainActor
final class FeaturePluginRegistry: ObservableObject {
    static let shared = FeaturePluginRegistry()

    func isCapabilityAvailable(_ capability: OneBoardPluginCapability) -> Bool {
        switch capability {
        case .todoQuery:
            return PluginHostBridge.isPluginEnabled("com.oneboard.plugin.todo")
        }
    }
}

@MainActor
final class TodoListViewModel: ObservableObject {
    static let shared = TodoListViewModel()

    @Published var calendarItems: [TodoItem] = []
    @Published var fadingOutIds: Set<Int64> = []
    @Published var manualAddRequestID = UUID()

    func refreshFromTodoPlugin() {
        guard PluginHostBridge.isPluginEnabled("com.oneboard.plugin.todo"),
              let raw = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.todo", action: "queryRange"),
              let data = raw.data(using: .utf8) else {
            calendarItems = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        calendarItems = (try? decoder.decode([TodoItem].self, from: data)) ?? []
    }

    func addTodo(text: String, priority: Priority = .medium, dueDate: Date? = nil, listIdentifier: String? = nil, listName: String? = nil, listColorHex: String? = nil) {
        var payload: [String: Any] = ["text": text, "priority": priority.rawValue]
        if let dueDate { payload["dueDate"] = dueDate.timeIntervalSince1970 }
        if let listIdentifier { payload["listIdentifier"] = listIdentifier }
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let json = String(data: data, encoding: .utf8) {
            _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.todo", action: "addTodo", payloadJSON: json)
        }
        refreshFromTodoPlugin()
    }

    func toggleComplete(_ item: TodoItem) {
        guard let id = item.id else { return }
        let json = "{\"id\":\"\(id)\"}"
        _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.todo", action: "toggleCompleteByID", payloadJSON: json)
        refreshFromTodoPlugin()
    }

    func delete(_ item: TodoItem) {
        guard let id = item.id else { return }
        _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.todo", action: "delete", payloadJSON: "{\"id\":\(id)}")
        refreshFromTodoPlugin()
    }

    func setPriority(_ item: TodoItem, priority: Priority) {
        guard let id = item.id else { return }
        _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.todo", action: "setPriority", payloadJSON: "{\"id\":\(id),\"priority\":\"\(priority.rawValue)\"}")
        refreshFromTodoPlugin()
    }

    func setDueDate(_ item: TodoItem, dueDate: Date?) {
        guard let id = item.id else { return }
        var payload: [String: Any] = ["id": id]
        if let dueDate { payload["dueDate"] = dueDate.timeIntervalSince1970 }
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let json = String(data: data, encoding: .utf8) {
            _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.todo", action: "setDueDate", payloadJSON: json)
        }
        refreshFromTodoPlugin()
    }
}

struct CalendarSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.calendarWeekStart) private var weekStartRaw = CalendarWeekStart.monday.rawValue
    @AppStorage(Constants.UserDefaultsKeys.calendarShowInMenuBar) private var showCalendarInMenuBar = true
    @AppStorage(Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar) private var syncWithAppleCalendar = false

    var body: some View {
        PluginSectionCard {
            PluginSegmentedPicker(
                title: L10n.tr("每周开始于"),
                selection: $weekStartRaw,
                options: CalendarWeekStart.allCases.map { PluginPickerOption($0.rawValue, L10n.tr($0.title)) }
            )
            Toggle(L10n.tr("在菜单栏显示日程"), isOn: $showCalendarInMenuBar)
            Toggle(L10n.tr("同步系统日历"), isOn: Binding(
                get: { syncWithAppleCalendar },
                set: { newValue in
                    if newValue {
                        if PluginHostBridge.hasCalendarPermission() {
                            syncWithAppleCalendar = true
                            AppleCalendarSyncService.shared.reloadCurrentMonth()
                        } else {
                            Task { @MainActor in
                                let granted = await PluginHostBridge.requestCalendarAccess()
                                if granted {
                                    syncWithAppleCalendar = true
                                    AppleCalendarSyncService.shared.reloadCurrentMonth()
                                } else {
                                    syncWithAppleCalendar = false
                                }
                            }
                        }
                    } else {
                        syncWithAppleCalendar = false
                        AppleCalendarSyncService.shared.reloadCurrentMonth()
                    }
                }
            ))
        } header: {
            Text(L10n.tr("日历"))
        }
        .onChange(of: showCalendarInMenuBar) { _, _ in
            CalendarMenuBarController.shared.updateVisibility()
        }
    }
}
