import Foundation

/// 标识是桌面已有配置的一部分，宿主与扩展必须使用同一组值。
enum OneBoardWidgetKind: String, CaseIterable, Sendable {
    case battery = "OneBoardDeviceBatteryWidget"
    case quota = "OneBoardAIQuotaWidget"
    case schedule = "OneBoardScheduleWidget"
}

struct WidgetAirPodsBattery: Codable, Equatable, Sendable {
    let left: Int?
    let right: Int?
    let caseLevel: Int?

    var hasAnyValue: Bool {
        left != nil || right != nil || caseLevel != nil
    }

    /// 与蓝牙采集口径一致。只有充电仓读数时不把它当作耳机电量。
    var earLevel: Int? { [left, right].compactMap { $0 }.min() }
}

struct WidgetBatteryDevice: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let kindRaw: String
    let percent: Int
    let isCharging: Bool
    let detailText: String?
    let sourceLabel: String
    let airPods: WidgetAirPodsBattery?

    init(
        id: String,
        name: String,
        kindRaw: String,
        percent: Int,
        isCharging: Bool,
        detailText: String?,
        sourceLabel: String,
        airPods: WidgetAirPodsBattery? = nil
    ) {
        self.id = id
        self.name = name
        self.kindRaw = kindRaw
        self.percent = percent
        self.isCharging = isCharging
        self.detailText = detailText
        self.sourceLabel = sourceLabel
        self.airPods = airPods
    }

    /// 优先使用结构化三端电量，同时兼容旧版快照中仅保存在 `detailText` 里的 "L 100% · R 90% · 盒 48%" 格式。
    var resolvedAirPods: WidgetAirPodsBattery? {
        if let airPods, airPods.hasAnyValue {
            return airPods
        }
        guard kindRaw == "airpods", let detail = detailText, !detail.isEmpty else { return nil }
        var left: Int?
        var right: Int?
        var caseLevel: Int?
        for rawPart in detail.components(separatedBy: " · ") {
            let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            if part.hasPrefix("L "), let value = Self.parseDetailPercent(String(part.dropFirst(2))) {
                left = value
            } else if part.hasPrefix("R "), let value = Self.parseDetailPercent(String(part.dropFirst(2))) {
                right = value
            } else if part.hasPrefix("盒 "), let value = Self.parseDetailPercent(String(part.dropFirst(2))) {
                caseLevel = value
            } else if part.hasPrefix("仓 "), let value = Self.parseDetailPercent(String(part.dropFirst(2))) {
                caseLevel = value
            }
        }
        let parsed = WidgetAirPodsBattery(left: left, right: right, caseLevel: caseLevel)
        return parsed.hasAnyValue ? parsed : nil
    }

    private static func parseDetailPercent(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "%", with: "")
        guard let value = Int(digits), value >= 0 else { return nil }
        return min(100, value)
    }
}

struct WidgetBatterySnapshot: Codable, Equatable, Sendable {
    let devices: [WidgetBatteryDevice]
    let uptimeText: String
    let updatedAt: Date

    /// 只包含小组件实际绘制的内容，忽略 `updatedAt`，用于判断是否需要请求 WidgetKit 重载。
    var displaySignature: String {
        let devicePart = devices.map {
            let podsPart = $0.airPods.map {
                "\($0.left.map(String.init) ?? "-")/\($0.right.map(String.init) ?? "-")/\($0.caseLevel.map(String.init) ?? "-")"
            } ?? ""
            return [$0.id, $0.name, $0.kindRaw, String($0.percent), $0.isCharging ? "1" : "0", $0.detailText ?? "", $0.sourceLabel, podsPart]
                .map { $0.replacingOccurrences(of: "\u{1F}", with: " ") }
                .joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        return devicePart + "\u{1D}" + uptimeText
    }
}

struct WidgetQuotaRingItem: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String
    let percent: Int
    let isDisabled: Bool
    let resetText: String?
    var window: String? = nil

    /// 旧快照可能只写了模型组名，不能根据排序或重置时间推断周期。
    var period: String? {
        if let window, !window.isEmpty { return window.lowercased() }
        switch label.lowercased().replacingOccurrences(of: " ", with: "") {
        case "5小时", "5h", "gemini5h": return "5h"
        case "7天", "7d", "gemini7d", "weekly": return "weekly"
        default: return nil
        }
    }
}

struct WidgetQuotaRow: Identifiable {
    let name: String
    let values: [WidgetQuotaRingItem]
    var id: String { name }
    var short: WidgetQuotaRingItem? { values.first { $0.period == "5h" } }
    var weekly: WidgetQuotaRingItem? { values.first { $0.period == "weekly" } }
    var hasUnknownPeriod: Bool { values.contains { $0.period != "5h" && $0.period != "weekly" } }
}

struct WidgetQuotaVendorItem: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let vendorKey: String
    let vendorTitle: String
    let accountTitle: String
    let isActive: Bool
    let rings: [WidgetQuotaRingItem]
    let badgeText: String?
    let balanceText: String?

    var quotaRows: [WidgetQuotaRow] {
        var names: [String] = []
        var groups: [String: [WidgetQuotaRingItem]] = [:]
        for ring in rings {
            let name: String
            switch (vendorKey, ring.label) {
            case ("codex", _): name = ""
            case ("gemini", "Gemini Models"), ("gemini", "Gemini 5h"), ("gemini", "Gemini 7d"): name = "Gemini"
            case ("gemini", "Claude and GPT models"): name = "Claude/GPT"
            default: name = ring.label
            }
            if groups[name] == nil { names.append(name) }
            groups[name, default: []].append(ring)
        }
        return names.map { WidgetQuotaRow(name: $0, values: groups[$0] ?? []) }
    }

    var accountLabel: String? {
        let title = accountTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !["", ".", "-"].contains(title), title.caseInsensitiveCompare(vendorTitle) != .orderedSame else { return nil }
        // 兼容旧版“标题 · 邮箱”和“标题 · 工作区 · 编号”。
        let parts = title.components(separatedBy: " · ")
        return parts.first(where: { $0.contains("@") }) ?? parts.first
    }
}

struct WidgetQuotaSnapshot: Codable, Equatable, Sendable {
    let items: [WidgetQuotaVendorItem]
    let updatedAt: Date

    /// 只包含小组件实际绘制的内容，忽略 `updatedAt`，用于判断是否需要请求 WidgetKit 重载。
    var displaySignature: String {
        items.map { item in
            let rings = item.rings.map {
                [$0.id, $0.label, String($0.percent), $0.isDisabled ? "1" : "0", $0.resetText ?? "", $0.window ?? ""]
                    .joined(separator: "\u{1F}")
            }.joined(separator: "\u{1E}")
            return [
                item.id, item.vendorKey, item.vendorTitle, item.accountTitle,
                item.isActive ? "1" : "0", item.badgeText ?? "", item.balanceText ?? "", rings
            ].joined(separator: "\u{1F}")
        }.joined(separator: "\u{1D}")
    }
}

struct WidgetCountdownItem: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let daysRemaining: Int
    let targetDateText: String
}

struct WidgetTodoItem: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let dueLabel: String?
    let isOverdue: Bool
    let isCompleted: Bool
}

struct WidgetScheduleSnapshot: Codable, Equatable, Sendable {
    let todayDateText: String
    let lunarText: String
    let countdowns: [WidgetCountdownItem]
    let todos: [WidgetTodoItem]
    let pendingCount: Int
    let updatedAt: Date

    /// 时间线跨日时按目标日期重算，保留原始快照的更新时间。
    func forDisplay(at date: Date, calendar: Calendar = .current) -> Self {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "M月d日 EEEE"
        let title = formatter.string(from: date)
        formatter.dateFormat = "yyyy/MM/dd"
        let today = calendar.startOfDay(for: date)
        let adjusted = countdowns.map { item -> WidgetCountdownItem in
            guard let target = formatter.date(from: item.targetDateText),
                  let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: target)).day else { return item }
            return WidgetCountdownItem(id: item.id, title: item.title, daysRemaining: days, targetDateText: item.targetDateText)
        }.sorted { abs($0.daysRemaining) < abs($1.daysRemaining) }
        return Self(todayDateText: title, lunarText: title == todayDateText ? lunarText : "",
                    countdowns: adjusted, todos: todos, pendingCount: pendingCount, updatedAt: updatedAt)
    }

    var displaySignature: String {
        let countdownPart = countdowns.map {
            [$0.id, $0.title, String($0.daysRemaining), $0.targetDateText].joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        let todoPart = todos.map {
            [$0.id, $0.title, $0.dueLabel ?? "", $0.isOverdue ? "1" : "0", $0.isCompleted ? "1" : "0"]
                .joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        return [todayDateText, lunarText, String(pendingCount), countdownPart, todoPart].joined(separator: "\u{1D}")
    }
}

struct WidgetTodoPendingAction: Codable, Equatable, Sendable {
    let todoID: String
    let requestedAt: Date
}

enum WidgetSnapshotStore {
    static let timelineInterval: TimeInterval = 30 * 60
    static let appGroupID = "2P7R7KYFWG.com.oneboard.mac.widgets"
    static let batteryFileName = "widget_battery_snapshot.json"
    static let quotaFileName = "widget_quota_snapshot.json"
    static let scheduleFileName = "widget_schedule_snapshot.json"
    static let todoPendingActionsFileName = "widget_todo_pending_actions.json"
    static let todoActionDistributedNotification = Notification.Name("com.oneboard.mac.widget.todoActionPending")

    private static var containerDirectory: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url
        }
        // 非沙盒主应用在本地签名下 containerURL 可能返回 nil，直接回退到标准 Group Containers 目录。
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(appGroupID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    static func saveBattery(_ snapshot: WidgetBatterySnapshot) {
        save(snapshot, fileName: batteryFileName)
    }

    static func loadBattery() -> WidgetBatterySnapshot? {
        load(WidgetBatterySnapshot.self, fileName: batteryFileName)
    }

    static func saveQuota(_ snapshot: WidgetQuotaSnapshot) {
        save(snapshot, fileName: quotaFileName)
    }

    static func loadQuota() -> WidgetQuotaSnapshot? {
        load(WidgetQuotaSnapshot.self, fileName: quotaFileName)
    }

    static func saveSchedule(_ snapshot: WidgetScheduleSnapshot) {
        save(snapshot, fileName: scheduleFileName)
    }

    static func loadSchedule() -> WidgetScheduleSnapshot? {
        load(WidgetScheduleSnapshot.self, fileName: scheduleFileName)
    }

    /// Widget Extension 不直接写主应用 SQLite，只写入 App Group 待处理队列并乐观更新快照。
    static func appendPendingTodoToggle(todoID: String) {
        var queue = load([WidgetTodoPendingAction].self, fileName: todoPendingActionsFileName) ?? []
        queue.append(WidgetTodoPendingAction(todoID: todoID, requestedAt: Date()))
        save(queue, fileName: todoPendingActionsFileName)
        applyOptimisticTodoToggle(todoID: todoID)
    }

    /// 供主应用一次性取出并清空 Widget 待处理勾选队列。
    static func drainPendingTodoActions() -> [WidgetTodoPendingAction] {
        let queue = load([WidgetTodoPendingAction].self, fileName: todoPendingActionsFileName) ?? []
        guard !queue.isEmpty else { return [] }
        save([WidgetTodoPendingAction](), fileName: todoPendingActionsFileName)
        return queue
    }

    /// 在 Widget 侧点击勾选后立即乐观更新本地快照，保证零延迟视觉反馈。
    static func applyOptimisticTodoToggle(todoID: String) {
        guard let current = loadSchedule() else { return }
        let updatedTodos = current.todos.map { item -> WidgetTodoItem in
            guard item.id == todoID else { return item }
            return WidgetTodoItem(
                id: item.id,
                title: item.title,
                dueLabel: item.dueLabel,
                isOverdue: item.isOverdue,
                isCompleted: !item.isCompleted
            )
        }
        let pendingCount = updatedTodos.filter { !$0.isCompleted }.count
        saveSchedule(WidgetScheduleSnapshot(
            todayDateText: current.todayDateText,
            lunarText: current.lunarText,
            countdowns: current.countdowns,
            todos: updatedTodos,
            pendingCount: pendingCount,
            updatedAt: Date()
        ))
    }

    private static func save<T: Encodable>(_ value: T, fileName: String) {
        WidgetSnapshotFiles(directory: containerDirectory).save(value, fileName: fileName)
    }

    private static func load<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        WidgetSnapshotFiles(directory: containerDirectory).load(type, fileName: fileName)
    }
}

/// 快照文件与 App Group 的定位分开，读写时始终使用传入的目录。
struct WidgetSnapshotFiles: Sendable {
    let directory: URL

    func save<T: Encodable>(_ value: T, fileName: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
    }

    func load<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode(type, from: data) else {
            return nil
        }
        return decoded
    }
}
