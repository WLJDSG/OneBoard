import AppKit
@preconcurrency import EventKit
import Foundation

/// 全应用共享单一 EKEventStore，避免重复实例化导致系统变更通知丢失。
final class AppleEventKitStore: @unchecked Sendable {
    static let shared = AppleEventKitStore()
    let eventStore = EKEventStore()
    private init() {}
}

/// 系统提醒事项列表（分组）信息
struct AppleReminderListInfo: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let colorHex: String?
}

/// 跨边界传输的系统提醒事项快照
struct AppleReminderRecord: Equatable, Sendable {
    let identifier: String
    let title: String
    let priority: Priority
    let dueDate: Date?
    let isCompleted: Bool
    let completionDate: Date?
    let listIdentifier: String?
    let listName: String?
    let listColorHex: String?

    init(
        identifier: String,
        title: String,
        priority: Priority,
        dueDate: Date?,
        isCompleted: Bool,
        completionDate: Date?,
        listIdentifier: String? = nil,
        listName: String? = nil,
        listColorHex: String? = nil
    ) {
        self.identifier = identifier
        self.title = title
        self.priority = priority
        self.dueDate = dueDate
        self.isCompleted = isCompleted
        self.completionDate = completionDate
        self.listIdentifier = listIdentifier
        self.listName = listName
        self.listColorHex = listColorHex
    }
}

/// EventKit 提醒事项桥接协议（便于单元测试替换）
protocol AppleRemindersBridge: Sendable {
    var isAuthorized: Bool { get }
    func availableLists() -> [AppleReminderListInfo]
    func createOrUpdate(todo: TodoItem) async -> AppleReminderRecord?
    func delete(identifier: String) async
    func fetchAllIncomplete(listIdentifiers: Set<String>?) async -> [AppleReminderRecord]
    func fetchReminder(identifier: String) async -> AppleReminderRecord?
}

enum AppleReminderPriorityMapper {
    static func eventKitPriority(from priority: Priority) -> Int {
        switch priority {
        case .high: return 1
        case .medium: return 5
        case .low: return 9
        }
    }

    static func priority(fromEventKit value: Int) -> Priority {
        switch value {
        case 1...4: return .high
        case 6...9: return .low
        default: return .medium
        }
    }
}

final class EventKitRemindersBridge: AppleRemindersBridge, @unchecked Sendable {
    private let store: EKEventStore

    init(store: EKEventStore = AppleEventKitStore.shared.eventStore) {
        self.store = store
    }

    var isAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func availableLists() -> [AppleReminderListInfo] {
        guard isAuthorized else { return [] }
        let defaultID = store.defaultCalendarForNewReminders()?.calendarIdentifier
        return store.calendars(for: .reminder)
            .sorted { lhs, rhs in
                let lhsDefault = lhs.calendarIdentifier == defaultID
                let rhsDefault = rhs.calendarIdentifier == defaultID
                if lhsDefault != rhsDefault { return lhsDefault }
                return lhs.title.localizedCompare(rhs.title) == .orderedAscending
            }
            .map { calendar in
                AppleReminderListInfo(
                    id: calendar.calendarIdentifier,
                    title: calendar.title,
                    colorHex: Self.hexString(from: calendar.color)
                )
            }
    }

    func createOrUpdate(todo: TodoItem) async -> AppleReminderRecord? {
        guard isAuthorized else { return nil }
        let allCalendars = store.calendars(for: .reminder)
        let targetCalendar = todo.listIdentifier.flatMap { targetID in
            allCalendars.first(where: { $0.calendarIdentifier == targetID })
        }
        let reminder: EKReminder
        if let identifier = todo.reminderIdentifier,
           let existing = store.calendarItem(withIdentifier: identifier) as? EKReminder {
            reminder = existing
            if let targetCalendar, existing.calendar?.calendarIdentifier != targetCalendar.calendarIdentifier {
                existing.calendar = targetCalendar
            }
        } else {
            guard let calendar = targetCalendar ?? store.defaultCalendarForNewReminders() ?? allCalendars.first else {
                return nil
            }
            reminder = EKReminder(eventStore: store)
            reminder.calendar = calendar
        }

        reminder.title = todo.text
        reminder.priority = AppleReminderPriorityMapper.eventKitPriority(from: todo.priority)
        reminder.isCompleted = todo.isCompleted
        reminder.completionDate = todo.isCompleted ? (todo.completedAt ?? Date()) : nil

        if let dueDate = todo.dueDate {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
            reminder.alarms = [EKAlarm(absoluteDate: dueDate)]
        } else {
            reminder.dueDateComponents = nil
            reminder.alarms = nil
        }

        do {
            try store.save(reminder, commit: true)
            return Self.record(from: reminder)
        } catch {
            AppLogger.todo.error("[AppleRemindersSync] 保存系统提醒事项失败: \(error)")
            return nil
        }
    }

    func delete(identifier: String) async {
        guard isAuthorized, let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else { return }
        do {
            try store.remove(reminder, commit: true)
        } catch {
            AppLogger.todo.error("[AppleRemindersSync] 删除系统提醒事项失败: \(error)")
        }
    }

    func fetchAllIncomplete(listIdentifiers: Set<String>?) async -> [AppleReminderRecord] {
        guard isAuthorized else { return [] }
        let targetCalendars: [EKCalendar]?
        if let listIdentifiers, !listIdentifiers.isEmpty {
            let matched = store.calendars(for: .reminder).filter { listIdentifiers.contains($0.calendarIdentifier) }
            if matched.isEmpty { return [] }
            targetCalendars = matched
        } else {
            targetCalendars = nil
        }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: targetCalendars)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let records = (reminders ?? []).map(Self.record(from:))
                continuation.resume(returning: records)
            }
        }
    }

    func fetchReminder(identifier: String) async -> AppleReminderRecord? {
        guard isAuthorized, let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
            return nil
        }
        return Self.record(from: reminder)
    }

    private static func record(from reminder: EKReminder) -> AppleReminderRecord {
        let dueDate = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
        return AppleReminderRecord(
            identifier: reminder.calendarItemIdentifier,
            title: reminder.title ?? "",
            priority: AppleReminderPriorityMapper.priority(fromEventKit: reminder.priority),
            dueDate: dueDate,
            isCompleted: reminder.isCompleted,
            completionDate: reminder.completionDate,
            listIdentifier: reminder.calendar?.calendarIdentifier,
            listName: reminder.calendar?.title,
            listColorHex: hexString(from: reminder.calendar?.color)
        )
    }

    private static func hexString(from color: NSColor?) -> String? {
        guard let srgb = color?.usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(max(0, min(1, srgb.redComponent)) * 255))
        let g = Int(round(max(0, min(1, srgb.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, srgb.blueComponent)) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

/// 待办与 macOS 系统提醒事项（iCloud）双向同步服务
@MainActor
final class AppleRemindersSyncService {
    static let shared = AppleRemindersSyncService()

    private let bridge: AppleRemindersBridge
    private let defaults: UserDefaults
    private var observer: NSObjectProtocol?
    private var debounceTask: Task<Void, Never>?
    private var running = true
    private var generation = UUID()
    private var onChange: (@MainActor () async -> Void)?
    private var isSyncing = false
    private var lastLocalMutationAt: Date = .distantPast

    init(bridge: AppleRemindersBridge = EventKitRemindersBridge(), defaults: UserDefaults = .standard) {
        self.bridge = bridge
        self.defaults = defaults
    }

    var isEnabled: Bool {
        running && defaults.bool(forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders) && bridge.isAuthorized
    }

    var syncedListIDs: Set<String> {
        let stored = defaults.stringArray(forKey: Constants.UserDefaultsKeys.todoSyncedReminderListIDs) ?? []
        return Set(stored.filter { !$0.isEmpty })
    }

    func setSyncedListIDs(_ ids: Set<String>) {
        let sorted = ids.filter { !$0.isEmpty }.sorted()
        defaults.set(sorted, forKey: Constants.UserDefaultsKeys.todoSyncedReminderListIDs)
    }

    var defaultListID: String? {
        let raw = defaults.string(forKey: Constants.UserDefaultsKeys.todoDefaultReminderListID)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw : nil
    }

    func setDefaultListID(_ id: String?) {
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            defaults.removeObject(forKey: Constants.UserDefaultsKeys.todoDefaultReminderListID)
        } else {
            defaults.set(trimmed, forKey: Constants.UserDefaultsKeys.todoDefaultReminderListID)
        }
    }

    func availableLists() -> [AppleReminderListInfo] {
        bridge.availableLists()
    }

    func startObserving(onExternalChange: @escaping @MainActor () async -> Void) {
        running = true
        onChange = onExternalChange
        refreshObservation()
    }

    func stopObserving() {
        running = false
        onChange = nil
        refreshObservation()
    }

    func refreshObservation() {
        guard isEnabled, let onExternalChange = onChange else {
            generation = UUID()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            debounceTask?.cancel()
            debounceTask = nil
            return
        }
        guard observer == nil else { return }
        let session = generation
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == session, self.isEnabled else { return }
                if self.isSyncing || Date().timeIntervalSince(self.lastLocalMutationAt) < 1.0 {
                    return
                }
                self.debounceTask?.cancel()
                self.debounceTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled, self.generation == session, self.isEnabled else { return }
                    await onExternalChange()
                }
            }
        }
    }

    func pushCreated(id: Int64, item: TodoItem, repository: TodoRepository) async {
        guard isEnabled else { return }
        lastLocalMutationAt = Date()
        var targetItem = item
        if targetItem.listIdentifier == nil, let defaultListID {
            targetItem.listIdentifier = defaultListID
        }
        guard let record = await bridge.createOrUpdate(todo: targetItem) else { return }
        do {
            try await repository.updateReminderMetadata(
                id: id,
                reminderIdentifier: record.identifier,
                listIdentifier: record.listIdentifier,
                listName: record.listName,
                listColorHex: record.listColorHex
            )
        } catch {
            AppLogger.todo.error("[AppleRemindersSync] 回写 reminder 元数据失败: \(error)")
        }
    }

    func pushUpdated(item: TodoItem, repository: TodoRepository) async {
        guard isEnabled, let id = item.id else { return }
        lastLocalMutationAt = Date()
        if let record = await bridge.createOrUpdate(todo: item) {
            if item.reminderIdentifier != record.identifier
                || item.listIdentifier != record.listIdentifier
                || item.listName != record.listName
                || item.listColorHex != record.listColorHex {
                try? await repository.updateReminderMetadata(
                    id: id,
                    reminderIdentifier: record.identifier,
                    listIdentifier: record.listIdentifier,
                    listName: record.listName,
                    listColorHex: record.listColorHex
                )
            }
        }
    }

    func pushDeleted(reminderIdentifier: String?) async {
        guard isEnabled, let reminderIdentifier, !reminderIdentifier.isEmpty else { return }
        lastLocalMutationAt = Date()
        await bridge.delete(identifier: reminderIdentifier)
    }

    @discardableResult
    func sync(repository: TodoRepository) async -> Bool {
        guard isEnabled, !isSyncing else { return false }
        isSyncing = true
        defer { isSyncing = false }

        let session = generation
        func current() -> Bool { session == generation && isEnabled && !Task.isCancelled }
        var didChangeLocal = false
        let filterIDs = syncedListIDs
        do {
            // 1. 先推送本地尚未绑定提醒事项 ID 的未完成待办
            let localActive = try await repository.fetchActive(limit: nil)
            for item in localActive where item.reminderIdentifier == nil {
                guard current() else { return didChangeLocal }
                guard let id = item.id else { continue }
                var pushItem = item
                if pushItem.listIdentifier == nil, let defaultListID {
                    pushItem.listIdentifier = defaultListID
                }
                lastLocalMutationAt = Date()
                if let record = await bridge.createOrUpdate(todo: pushItem) {
                    try await repository.updateReminderMetadata(
                        id: id,
                        reminderIdentifier: record.identifier,
                        listIdentifier: record.listIdentifier,
                        listName: record.listName,
                        listColorHex: record.listColorHex
                    )
                    didChangeLocal = true
                }
            }

            // 2. 按所选分组拉取系统未完成提醒事项
            guard current() else { return didChangeLocal }
            let remoteIncomplete = await bridge.fetchAllIncomplete(listIdentifiers: filterIDs.isEmpty ? nil : filterIDs)
            guard current() else { return didChangeLocal }
            var remoteByID: [String: AppleReminderRecord] = [:]
            for remote in remoteIncomplete {
                remoteByID[remote.identifier] = remote
            }

            let linkedItems = try await repository.fetchAllLinkedToReminders()
            var linkedByID: [String: TodoItem] = [:]
            for item in linkedItems {
                if let rid = item.reminderIdentifier {
                    linkedByID[rid] = item
                }
            }

            // 3. 插入或更新远端未完成提醒事项（保留所属分组元数据）
            for remote in remoteIncomplete {
                guard current() else { return didChangeLocal }
                let normalizedTitle = remote.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !normalizedTitle.isEmpty else { continue }

                if let existing = linkedByID[remote.identifier], let id = existing.id {
                    let dueDiff = Self.datesDiffer(existing.dueDate, remote.dueDate)
                    let listChanged = existing.listIdentifier != remote.listIdentifier
                        || existing.listName != remote.listName
                        || existing.listColorHex != remote.listColorHex
                    if existing.text != normalizedTitle
                        || existing.priority != remote.priority
                        || dueDiff
                        || existing.isCompleted != remote.isCompleted
                        || listChanged {
                        try await repository.updateFromReminder(
                            id: id,
                            text: normalizedTitle,
                            priority: remote.priority,
                            dueDate: remote.dueDate,
                            isCompleted: false,
                            completedAt: nil,
                            listIdentifier: remote.listIdentifier,
                            listName: remote.listName,
                            listColorHex: remote.listColorHex
                        )
                        didChangeLocal = true
                    }
                } else {
                    let newItem = TodoItem(
                        text: normalizedTitle,
                        isCompleted: false,
                        priority: remote.priority,
                        dueDate: remote.dueDate,
                        reminderIdentifier: remote.identifier,
                        listIdentifier: remote.listIdentifier,
                        listName: remote.listName,
                        listColorHex: remote.listColorHex
                    )
                    _ = try await repository.insert(newItem)
                    didChangeLocal = true
                }
            }

            // 4. 检查本地已关联但不在本次远端未完成列表里的条目
            for local in linkedItems where !local.isCompleted {
                guard current() else { return didChangeLocal }
                guard let id = local.id, let rid = local.reminderIdentifier else { continue }
                if remoteByID[rid] != nil { continue }

                let fetched = await bridge.fetchReminder(identifier: rid)
                guard current() else { return didChangeLocal }
                if let remote = fetched {
                    if remote.isCompleted {
                        try await repository.updateFromReminder(
                            id: id,
                            text: local.text,
                            priority: local.priority,
                            dueDate: local.dueDate,
                            isCompleted: true,
                            completedAt: remote.completionDate ?? Date(),
                            listIdentifier: remote.listIdentifier ?? local.listIdentifier,
                            listName: remote.listName ?? local.listName,
                            listColorHex: remote.listColorHex ?? local.listColorHex
                        )
                        didChangeLocal = true
                    } else if !filterIDs.isEmpty,
                              let listID = remote.listIdentifier,
                              !filterIDs.contains(listID) {
                        // 用户取消勾选了该分组：仅清理本地视图缓存，不删除系统提醒事项。
                        try await repository.delete(id: id)
                        didChangeLocal = true
                    }
                } else {
                    try await repository.delete(id: id)
                    didChangeLocal = true
                }
            }
        } catch {
            AppLogger.todo.error("[AppleRemindersSync] 双向同步失败: \(error)")
        }

        return didChangeLocal
    }

    private static func datesDiffer(_ lhs: Date?, _ rhs: Date?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return false
        case let (a?, b?): return abs(a.timeIntervalSince(b)) >= 60
        default: return true
        }
    }
}
