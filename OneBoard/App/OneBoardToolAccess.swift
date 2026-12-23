import AppKit
import GRDB
import OneBoardCore
import OneBoardPersistence

/// 向核心层注入系统会话状态与本机选择器。客户端不能通过 MCP 枚举候选数据。
@MainActor final class OneBoardToolAccess {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var locked = false
    private var sleeping = false
    private var inactive = false
    private var controller: ToolAccessController { .shared }

    private var unavailable: Bool {
        guard let values = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return locked || inactive || sleeping || values["CGSSessionScreenIsLocked"] as? Bool == true
            || values[kCGSessionOnConsoleKey as String] as? Bool == false
    }

    func start() {
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.inactive = true }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.inactive = false }
        observe(workspace, NSWorkspace.willSleepNotification) { $0.sleeping = true }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.sleeping = false }
        HostCapabilityRouter.uiAction = { action, args in
            switch action {
            case "host.open":
                let target = args["target"] as? String ?? "settings"
                if target == "remoteDesktop" {
                    guard InstalledPluginStore.shared.canRunFeature(PanelTool.remoteID) else { return false }
                    SettingsWindowManager.shared.show(pageID: SettingsView.remoteSettingsID)
                    return true
                }
                let tabMap: [String: SettingsTab] = [
                    "settings": .general, "general": .general, "plugins": .plugins,
                    "shortcuts": .hotkeys, "menuBar": .menuLayout, "files": .files,
                    "schedule": .schedule, "clipboard": .history, "screenshot": .screenshotHistory,
                    "ai": .aiModels, "network": .gateway, "appearance": .appearance,
                    "authorization": .authorization, "backup": .iCloud, "apps": .appManager,
                ]
                guard let tab = tabMap[target] else { return false }
                SettingsWindowManager.shared.show(selectedTab: tab)
                return true
            case "host.set_appearance":
                let raw = args["mode"] as? String ?? "system"
                let mode: AppAppearance = raw == "light" ? .light : (raw == "dark" ? .dark : .system)
                UserDefaults.standard.set(mode.rawValue, forKey: AppAppearance.storageKey)
                AppAppearance.applySaved()
                return true
            default:
                return false
            }
        }
        controller.start(paused: unavailable, items: { subject, domain, record in
            // 官方待办沿用 PluginSQLiteDatabase 的历史文件，宿主数据库中的同名表不属于此路由。
            let file = AppStoragePaths.applicationSupportRoot.appendingPathComponent("oneboard.db")
            return try await Self.items(at: file, subject: subject, domain: domain, record: record)
        }, itemsFiltered: { subject, domain, record, completed, limit, offset in
            let file = AppStoragePaths.applicationSupportRoot.appendingPathComponent("oneboard.db")
            return try await Self.items(at: file, subject: subject, domain: domain, record: record,
                                        completed: completed, limit: limit, offset: offset)
        }, reminders: {
            guard UserDefaults.standard.bool(forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
            else { return .local }
            return PermissionManager.shared.hasRemindersPermission ? .synced : .missingPermission
        }, present: {
            SettingsWindowManager.shared.show(selectedTab: .authorization)
        })
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         change: @escaping @MainActor @Sendable (OneBoardToolAccess) -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(self)
                self.controller.setPaused(self.unavailable)
            }
        }
        tokens.append((center, observer))
    }

    func stop() -> Bool {
        for (center, observer) in tokens { center.removeObserver(observer) }
        tokens.removeAll()
        return controller.shutDown()
    }

    @concurrent nonisolated static func items(at file: URL, subject: UUID, domain: UUID,
                                             record: String?, completed: Bool? = nil,
                                             limit: Int = 50, offset: Int = 0) async throws -> [AccessItem] {
        try Task.checkCancellation()
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid() else { return [] }
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(1)
        let database = try DatabaseQueue(path: file.path, configuration: configuration)
        return try await database.read { db in
            guard try db.tableExists("todo_automation_records") else { return [] }
            let clampedLimit = max(1, min(100, limit))
            let clampedOffset = max(0, offset)
            let rows = try Row.fetchAll(db, sql: """
                SELECT a.publicID, a.revision, t.isCompleted,
                       CASE WHEN ? IS NULL THEN substr(t.text, 1, 160) ELSE t.text END AS title
                FROM todo_automation_records a JOIN todos t ON t.id = a.todoID
                WHERE a.subject = ? AND a.domain = ?
                  AND (? IS NULL OR a.publicID = ?)
                  AND (? IS NULL OR t.isCompleted = ?)
                ORDER BY a.todoID DESC LIMIT ? OFFSET ?
                """, arguments: [
                    record, subject.uuidString, domain.uuidString,
                    record, record,
                    completed, completed.map { $0 ? 1 : 0 },
                    clampedLimit, clampedOffset
                ])
            return rows.map { AccessItem(id: $0["publicID"], title: $0["title"],
                                         completed: $0["isCompleted"], revision: $0["revision"]) }
        }
    }
}
