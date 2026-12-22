import AppKit
import Foundation
import SwiftUI

/// 待办原生 `.bundle` 插件入口。
@MainActor
@objc(OneBoardTodoPluginEntry)
public final class OneBoardTodoPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    private var startup: Task<Void, Never>?
    private var active = false
    private let automation = PluginAutomationTasks()
    private lazy var automationRepository = TodoRepository()

    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        guard !active else { return }
        active = true
        if NSApp.servicesProvider == nil { TodoServiceProvider.register() }
        TodoReminderService.shared.start()
        AppleRemindersSyncService.shared.startObserving {
            await TodoListViewModel.shared.syncWithAppleReminders()
        }
        startup = Task { @MainActor in
            guard !Task.isCancelled else { return }
            await TodoListViewModel.shared.syncWithAppleReminders()
            guard !Task.isCancelled else { return }
            await TodoRepository().applyRetentionPolicy()
            if let overdue = try? await TodoRepository().fetchOverdue(), !Task.isCancelled, !overdue.isEmpty {
                TodoReminderService.shared.notifyOverdue(items: overdue)
            }
        }
        PluginHostBridge.log(level: "info", "Todo native plugin activated")
    }

    public func deactivate() {
        active = false
        automation.cancelAll()
        startup?.cancel()
        startup = nil
        AppleRemindersSyncService.shared.stopObserving()
        TodoSlidePanelWindowManager.shared.hide()
        if NSApp.servicesProvider is TodoServiceProvider { NSApp.servicesProvider = nil }
        // Normal host shutdown keeps notifications scheduled for future due dates.
        TodoReminderService.shared.stop(keepScheduled: PluginHostBridge.isPluginEnabled("com.oneboard.plugin.todo"))
        PluginHostBridge.log(level: "info", "Todo native plugin deactivated")
    }

    public func performAutomation(_ id: String, requestJSON: String, beginCommit: @escaping @Sendable () -> Bool,
                                  completion: @escaping @Sendable (String) -> Void) {
        guard active else { completion(PluginAutomationError.denied.response); return }
        let repository = automationRepository
        automation.start(id, completion: completion) { [weak self] in
            let result = try await TodoAutomation.perform(requestJSON, repository: repository, beginCommit: beginCommit)
            if result.changed { await self?.reloadAfterCommit() }
            return result.response
        }
    }

    private func reloadAfterCommit() async {
        guard active else { return }
        await TodoListViewModel.shared.loadActive()
        guard active else { return }
        await TodoListViewModel.shared.loadRecentlyCompleted()
    }

    public func cancelAutomation(_ id: String) { automation.cancel(id) }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.schedule.todo" else { return nil }
        return NSHostingController(rootView: TodoSettingsView())
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        guard active else { return nil }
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
        guard active else { return }
        switch topic {
        case "config.synced", "capability.changed":
            AppleRemindersSyncService.shared.refreshObservation()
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
