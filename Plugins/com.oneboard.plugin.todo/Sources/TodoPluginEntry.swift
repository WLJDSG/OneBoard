import AppKit
import Foundation
import SwiftUI

/// 待办原生 `.bundle` 插件入口。
@MainActor
@objc(OneBoardTodoPluginEntry)
public final class OneBoardTodoPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        TodoServiceProvider.register()
        _ = TodoListViewModel.shared
        Task { @MainActor in
            AppleRemindersSyncService.shared.startObserving {
                await TodoListViewModel.shared.syncWithAppleReminders()
            }
            await TodoListViewModel.shared.syncWithAppleReminders()
            await TodoRepository().applyRetentionPolicy()
            if let overdue = try? await TodoRepository().fetchOverdue(), !overdue.isEmpty {
                TodoReminderService.shared.notifyOverdue(items: overdue)
            }
        }
        PluginHostBridge.log(level: "info", "Todo native plugin activated")
    }

    public func deactivate() {
        TodoSlidePanelWindowManager.shared.hide()
        TodoReminderService.shared.cancelDisabledTodoReminders()
        PluginHostBridge.log(level: "info", "Todo native plugin deactivated")
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.schedule.todo" else { return nil }
        return NSHostingController(rootView: TodoSettingsView())
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "toggle":
            TodoSlidePanelWindowManager.shared.toggle()
            return "{\"ok\":true}"
        case "show":
            TodoSlidePanelWindowManager.shared.show()
            return "{\"ok\":true}"
        case "close":
            TodoSlidePanelWindowManager.shared.hide()
            return "{\"ok\":true}"
        case "addTodo":
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let text = obj["text"] as? String {
                TodoListViewModel.shared.addTodo(
                    text: text,
                    sourceAppBundleId: obj["sourceAppBundleId"] as? String
                )
            } else {
                TodoListViewModel.shared.addSelectedTextFromFrontmostApp()
            }
            return "{\"ok\":true}"
        case "toggleCompleteByID":
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let todoID = obj["id"] as? String {
                Task { @MainActor in
                    await TodoListViewModel.shared.toggleCompleteByID(todoID)
                }
            }
            return "{\"ok\":true}"
        case "delete":
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let id = obj["id"] as? Int64,
               let item = TodoListViewModel.shared.calendarItems.first(where: { $0.id == id }) {
                TodoListViewModel.shared.delete(item)
            }
            return "{\"ok\":true}"
        case "setPriority":
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let id = obj["id"] as? Int64,
               let raw = obj["priority"] as? String,
               let priority = Priority(rawValue: raw),
               let item = TodoListViewModel.shared.calendarItems.first(where: { $0.id == id }) {
                TodoListViewModel.shared.setPriority(item, priority: priority)
            }
            return "{\"ok\":true}"
        case "setDueDate":
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let id = obj["id"] as? Int64,
               let item = TodoListViewModel.shared.calendarItems.first(where: { $0.id == id }) {
                let dueDate: Date? = (obj["dueDate"] as? Double).map { Date(timeIntervalSince1970: $0) }
                TodoListViewModel.shared.setDueDate(item, dueDate: dueDate)
            }
            return "{\"ok\":true}"
        case "summary":
            let count = TodoListViewModel.shared.activeItems.count
            return "{\"activeCount\":\(count)}"
        case "queryRange":
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let items = TodoListViewModel.shared.calendarItems
            if let data = try? encoder.encode(items), let json = String(data: data, encoding: .utf8) {
                return json
            }
            return "[]"
        case "applyRetention":
            Task { @MainActor in
                await TodoRepository().applyRetentionPolicy()
            }
            return "{\"ok\":true}"
        case "rescheduleReminders":
            Task { @MainActor in
                TodoReminderService.shared.cancelDisabledTodoReminders()
                await TodoListViewModel.shared.rescheduleActiveReminders()
            }
            return "{\"ok\":true}"
        default:
            return nil
        }
    }

    public func receiveEvent(topic: String, payloadJSON: String?) {
        switch topic {
        case "config.synced", "capability.changed":
            Task { @MainActor in
                TodoReminderService.shared.cancelDisabledTodoReminders()
                await TodoListViewModel.shared.rescheduleActiveReminders()
            }
        case "system.didWake":
            Task { @MainActor in
                WidgetSnapshotPublisher.shared.publishSchedule(from: TodoListViewModel.shared.calendarItems, immediate: false)
            }
        default:
            break
        }
    }
}
