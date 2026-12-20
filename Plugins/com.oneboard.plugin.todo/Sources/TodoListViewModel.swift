import AppKit
import ApplicationServices
import Combine
import SwiftUI

/// 待办列表 ViewModel
@MainActor
final class TodoListViewModel: ObservableObject {
    static let shared = TodoListViewModel()

    @Published var activeItems: [TodoItem] = []
    @Published private(set) var calendarItems: [TodoItem] = []
    @Published var recentlyCompleted: [TodoItem] = []
    @Published var searchQuery: String = ""
    @Published var isSearching: Bool = false
    @Published var feedbackMessage: String?
    @Published var manualAddRequestID = 0

    /// 正在淡出的条目 ID 集合
    @Published var fadingOutIds: Set<Int64> = []

    private let repository: TodoRepository
    private let reminderService: TodoReminderService
    private let appleRemindersSync: AppleRemindersSyncService
    private var searchTask: Task<Void, Never>?

    init(
        repository: TodoRepository = TodoRepository(),
        reminderService: TodoReminderService = .shared,
        appleRemindersSync: AppleRemindersSyncService? = nil,
        loadsOnInit: Bool = true
    ) {
        self.repository = repository
        self.reminderService = reminderService
        self.appleRemindersSync = appleRemindersSync ?? .shared
        if loadsOnInit { Task { await loadActive() } }
    }

    // MARK: - 加载

    func loadActive() async {
        do {
            let items = try await repository.fetchActive(limit: nil)
            calendarItems = items
            activeItems = Array(items.prefix(200))
            if self === Self.shared {
                WidgetSnapshotPublisher.shared.publishSchedule(from: items, immediate: true)
            }
        } catch {
            AppLogger.todo.error("[TodoListViewModel] 加载活跃待办失败: \(error)")
        }
    }

    func loadRecentlyCompleted() async {
        do {
            recentlyCompleted = try await repository.fetchRecentlyCompleted(limit: 20)
        } catch {
            AppLogger.todo.error("[TodoListViewModel] 加载历史失败: \(error)")
        }
    }

    func rescheduleActiveReminders() async {
        guard await reminderService.hasPermission else { return }
        do {
            let items = try await repository.fetchActive(limit: nil)
            for item in items { reminderService.scheduleReminder(for: item) }
        } catch {
            AppLogger.todo.error("[TodoListViewModel] 恢复待办提醒失败: \(error)")
        }
    }

    func syncWithAppleReminders() async {
        _ = await appleRemindersSync.sync(repository: repository)
        await loadActive()
        await loadRecentlyCompleted()
        await rescheduleActiveReminders()
    }

    // MARK: - 添加

    func addTodo(
        text: String,
        sourceAppBundleId: String? = nil,
        priority: Priority = .medium,
        dueDate: Date? = nil,
        listIdentifier: String? = nil,
        listName: String? = nil,
        listColorHex: String? = nil,
        showsFeedback: Bool = false
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let item = TodoItem(
            text: trimmed,
            priority: priority,
            sourceAppBundleId: sourceAppBundleId,
            dueDate: dueDate,
            listIdentifier: listIdentifier,
            listName: listName,
            listColorHex: listColorHex
        )

        Task {
            do {
                let id = try await repository.insert(item)
                var syncItem = item
                syncItem.id = id
                if dueDate != nil {
                    reminderService.scheduleReminder(for: syncItem)
                }
                await appleRemindersSync.pushCreated(id: id, item: syncItem, repository: repository)
                await loadActive()
                if showsFeedback {
                    showFeedback("已添加到待办")
                }
                AppLogger.todo.info("[TodoListViewModel] 已添加待办 #\(id): \(trimmed.prefix(30))")
            } catch {
                if showsFeedback {
                    showFeedback("添加失败：\(error.localizedDescription)")
                }
                AppLogger.todo.error("[TodoListViewModel] 添加待办失败: \(error)")
            }
        }
    }

    // MARK: - 完成

    func toggleComplete(_ item: TodoItem) {
        guard let id = item.id else { return }
        if item.isCompleted {
            // 取消完成
            Task {
                do {
                    try await repository.markUncompleted(id: id)
                    var restored = item
                    restored.isCompleted = false
                    restored.completedAt = nil
                    reminderService.scheduleReminder(for: restored)
                    await appleRemindersSync.pushUpdated(item: restored, repository: repository)
                    await loadActive()
                } catch {
                    AppLogger.todo.error("[TodoListViewModel] 取消完成失败: \(error)")
                }
            }
        } else {
            // 标记完成，淡出动画
            fadingOutIds.insert(id)
            Task {
                // 先给用户看到勾选状态，再用短动画移出列表。
                try? await Task.sleep(nanoseconds: 650_000_000)

                do {
                    try await repository.markCompleted(id: id)
                    reminderService.cancelReminder(for: id)
                    var completedItem = item
                    completedItem.isCompleted = true
                    completedItem.completedAt = Date()
                    await appleRemindersSync.pushUpdated(item: completedItem, repository: repository)
                    fadingOutIds.remove(id)
                    await loadActive()
                    await loadRecentlyCompleted()
                    AppLogger.todo.info("[TodoListViewModel] 已完成待办 #\(id)")
                } catch {
                    AppLogger.todo.error("[TodoListViewModel] 完成待办失败: \(error)")
                    fadingOutIds.remove(id)
                }
            }
        }
    }

    /// 供桌面小组件 AppIntent 回调：按 ID 立即切换待办完成状态并刷新权威快照。
    func toggleCompleteByID(_ todoIDString: String) async {
        guard let id = Int64(todoIDString) else { return }
        do {
            guard let item = try await repository.fetchByID(id) else {
                await loadActive()
                return
            }
            if item.isCompleted {
                try await repository.markUncompleted(id: id)
                var restored = item
                restored.isCompleted = false
                restored.completedAt = nil
                reminderService.scheduleReminder(for: restored)
                await appleRemindersSync.pushUpdated(item: restored, repository: repository)
            } else {
                try await repository.markCompleted(id: id)
                reminderService.cancelReminder(for: id)
                var completedItem = item
                completedItem.isCompleted = true
                completedItem.completedAt = Date()
                await appleRemindersSync.pushUpdated(item: completedItem, repository: repository)
            }
            await loadActive()
            await loadRecentlyCompleted()
        } catch {
            AppLogger.todo.error("[TodoListViewModel] 小组件切换待办状态失败 #\(id): \(error)")
        }
    }

    // MARK: - 删除

    func delete(_ item: TodoItem) {
        guard let id = item.id else { return }
        Task {
            do {
                try await repository.delete(id: id)
                reminderService.cancelReminder(for: id)
                await appleRemindersSync.pushDeleted(reminderIdentifier: item.reminderIdentifier)
                await loadActive()
                AppLogger.todo.info("[TodoListViewModel] 已删除待办 #\(id)")
            } catch {
                AppLogger.todo.error("[TodoListViewModel] 删除失败: \(error)")
            }
        }
    }

    // MARK: - 优先级

    func setPriority(_ item: TodoItem, priority: Priority) {
        guard let id = item.id else { return }
        Task {
            do {
                try await repository.updatePriority(id: id, priority: priority)
                var updated = item
                updated.priority = priority
                await appleRemindersSync.pushUpdated(item: updated, repository: repository)
                await loadActive()
            } catch {
                AppLogger.todo.error("[TodoListViewModel] 更新优先级失败: \(error)")
            }
        }
    }

    // MARK: - 截止日期

    func setDueDate(_ item: TodoItem, dueDate: Date?) {
        guard let id = item.id else { return }
        Task {
            do {
                try await repository.updateDueDate(id: id, dueDate: dueDate)
                reminderService.cancelReminder(for: id)
                var updated = item
                updated.dueDate = dueDate
                updated.id = id
                // 如果设置了提醒，调度通知
                if dueDate != nil {
                    reminderService.scheduleReminder(for: updated)
                }
                await appleRemindersSync.pushUpdated(item: updated, repository: repository)
                await loadActive()
            } catch {
                AppLogger.todo.error("[TodoListViewModel] 更新截止日期失败: \(error)")
            }
        }
    }

    // MARK: - 排序

    /// 拖拽排序：移动条目从 source 到 destination
    func moveItem(from source: IndexSet, to destination: Int) {
        var mutableItems = activeItems
        mutableItems.move(fromOffsets: source, toOffset: destination)

        // 更新 sortOrder
        for (index, var item) in mutableItems.enumerated() {
            item.sortOrder = index
        }
        activeItems = mutableItems

        // 异步持久化
        Task {
            do {
                try await repository.updateSortOrders(mutableItems)
            } catch {
                AppLogger.todo.error("[TodoListViewModel] 更新排序失败: \(error)")
            }
        }
    }

    // MARK: - 搜索

    func performSearch() {
        searchTask?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !query.isEmpty else {
            isSearching = false
            Task { await loadActive() }
            return
        }

        isSearching = true
        searchTask = Task {
            // 防抖 300ms
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }

            do {
                let results = try await repository.search(query: query)
                if !Task.isCancelled {
                    activeItems = results
                }
            } catch {
                AppLogger.todo.error("[TodoListViewModel] 搜索失败: \(error)")
            }
        }
    }

    // MARK: - 获取选中文字（通过 AX API）

    func addSelectedTextFromFrontmostApp() {
        let sourceBundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        Task {
            let copiedText = await SelectedTextReader.readSelectedText()
            if !copiedText.isEmpty {
                CalendarPanelWindowManager.shared.show()
                addTodo(text: copiedText, sourceAppBundleId: sourceBundleId, showsFeedback: true)
                return
            }

            addSelectedTextUsingAccessibility(sourceBundleId: sourceBundleId)
        }
    }

    private func addSelectedTextUsingAccessibility(sourceBundleId: String?) {
        #if ONEBOARD_MAC_APP_STORE
        showManualAddPrompt("未检测到选中文字，可手动输入待办")
        #else
        guard PermissionManager.shared.hasAccessibilityPermission else {
            AppLogger.todo.warning("[TodoListViewModel] 缺少辅助功能权限，无法读取选中文字")
            CalendarPanelWindowManager.shared.show()
            showFeedback("需要辅助功能权限才能读取选中文字")
            PermissionManager.shared.promptAccessibilityPermission()
            return
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedApp: CFTypeRef?
        AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &focusedApp)

        guard let app = focusedApp else {
            AppLogger.todo.warning("[TodoListViewModel] 无法获取前台应用")
            showManualAddPrompt("未检测到前台应用，可手动输入待办")
            return
        }

        let appElement = app as! AXUIElement

        // 获取焦点元素
        var focusedElement: CFTypeRef?
        AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedElement)

        guard let element = focusedElement else {
            AppLogger.todo.warning("[TodoListViewModel] 无法获取焦点元素")
            showManualAddPrompt("未检测到可读取的选中文字，可手动输入")
            return
        }

        let focusedEl = element as! AXUIElement

        // 获取选中文字
        var selectedTextValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(focusedEl, kAXSelectedTextAttribute as CFString, &selectedTextValue)

        guard result == .success, let text = selectedTextValue as? String, !text.isEmpty else {
            AppLogger.todo.info("[TodoListViewModel] 未选中文字")
            showManualAddPrompt("未检测到选中文字，可手动输入待办")
            return
        }

        CalendarPanelWindowManager.shared.show()
        addTodo(text: text, sourceAppBundleId: sourceBundleId, showsFeedback: true)
        #endif
    }

    private func showManualAddPrompt(_ message: String) {
        CalendarPanelWindowManager.shared.show()
        showFeedback(message)
        manualAddRequestID += 1
    }

    func showFeedback(_ message: String) {
        feedbackMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if feedbackMessage == message {
                feedbackMessage = nil
            }
        }
    }
}
