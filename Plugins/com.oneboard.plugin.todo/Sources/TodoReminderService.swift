import Foundation
import UserNotifications

/// 待办事项提醒服务
@MainActor
final class TodoReminderService {
    private var active = true
    static let shared = TodoReminderService()
    private let defaults: UserDefaults
    private let addRequest: (UNNotificationRequest, @escaping @Sendable (Error?) -> Void) -> Void
    private let removeRequests: ([String]) -> Void
    private let pendingRequests: (@escaping @Sendable ([UNNotificationRequest]) -> Void) -> Void
    private let permissionCheck: () async -> Bool

    init(
        defaults: UserDefaults = .standard,
        addRequest: @escaping (UNNotificationRequest, @escaping @Sendable (Error?) -> Void) -> Void = {
            UNUserNotificationCenter.current().add($0, withCompletionHandler: $1)
        },
        removeRequests: @escaping ([String]) -> Void = {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: $0)
        },
        pendingRequests: @escaping (@escaping @Sendable ([UNNotificationRequest]) -> Void) -> Void = {
            UNUserNotificationCenter.current().getPendingNotificationRequests(completionHandler: $0)
        },
        permissionCheck: @escaping () async -> Bool = {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        }
    ) {
        self.defaults = defaults
        self.addRequest = addRequest
        self.removeRequests = removeRequests
        self.pendingRequests = pendingRequests
        self.permissionCheck = permissionCheck
        if !notificationsEnabled { cancelDisabledTodoReminders() }
    }

    private var notificationsEnabled: Bool {
        active && (defaults.object(forKey: Constants.UserDefaultsKeys.todoShowNotifications) as? Bool ?? true)
    }

    func start() {
        active = true
        cancelDisabledTodoReminders()
    }

    func stop(keepScheduled: Bool) {
        active = false
        if !keepScheduled { cancelDisabledTodoReminders() }
    }

    // MARK: - 权限

    /// 请求通知权限
    func requestPermission() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            AppLogger.todo.error("[TodoReminderService] 通知权限请求失败: \(error)")
            return false
        }
    }

    /// 检查通知权限状态
    var hasPermission: Bool {
        get async {
            guard notificationsEnabled else { return false }
            return await permissionCheck()
        }
    }

    // MARK: - 提醒

    /// 为待办事项调度提醒通知
    func scheduleReminder(for item: TodoItem) {
        guard notificationsEnabled, let dueDate = item.dueDate, dueDate > Date(), !item.isCompleted, let id = item.id else { return }

        let content = UNMutableNotificationContent()
        content.title = "待办提醒"
        content.body = item.text
        content.sound = .default
        content.userInfo = ["todoId": id]

        let triggerDate = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: dueDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerDate, repeats: false)

        let request = UNNotificationRequest(
            identifier: "todo-\(id)",
            content: content,
            trigger: trigger
        )
        addRequest(request) { error in
            if let error {
                AppLogger.todo.error("[TodoReminderService] 调度提醒失败 #\(id): \(error)")
            }
        }
    }

    /// 取消某条待办的提醒
    func cancelReminder(for itemId: Int64) {
        removeRequests(["todo-\(itemId)"])
    }

    /// 关闭待办提醒时只移除本模块的待通知请求，保留其他模块通知。
    func cancelDisabledTodoReminders() {
        guard !notificationsEnabled else { return }
        pendingRequests { [weak self] requests in
            let identifiers = requests.map(\.identifier).filter { $0.hasPrefix("todo-") }
            guard !identifiers.isEmpty else { return }
            Task { @MainActor in
                guard let self, !self.notificationsEnabled else { return }
                self.removeRequests(identifiers)
            }
        }
    }

    /// 批量通知过期待办（启动时调用）
    func notifyOverdue(items: [TodoItem]) {
        guard notificationsEnabled, !items.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "过期待办"
        content.body = "有 \(items.count) 个待办事项已过期，请及时处理"
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "todo-overdue-batch",
            content: content,
            trigger: nil  // 立即发送
        )
        addRequest(request) { error in
            if let error { AppLogger.shared.warning("[TodoReminderService] 调度过期提醒失败: \(error)") }
        }
    }
}
