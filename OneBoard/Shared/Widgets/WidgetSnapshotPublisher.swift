import Foundation
import WidgetKit

/// WidgetKit 的每日预算通常为 40–70 次重载；这里按 20 分钟节流，
/// 把有限预算留给真正的内容变化，避免高频请求被系统静默丢弃。
private let widgetReloadMinimumInterval: TimeInterval = 20 * 60

@MainActor
final class WidgetSnapshotPublisher {
    static let shared = WidgetSnapshotPublisher()

    private static let batteryKind = "OneBoardDeviceBatteryWidget"
    private static let quotaKind = "OneBoardAIQuotaWidget"
    private static let scheduleKind = "OneBoardScheduleWidget"

    private var pendingQuotaPublish: Task<Void, Never>?
    private var batteryReloadTask: Task<Void, Never>?
    private var quotaReloadTask: Task<Void, Never>?
    private var scheduleReloadTask: Task<Void, Never>?

    private var lastBatterySignature: String?
    private var reloadedBatterySignature: String?
    private var lastBatteryReloadAt = Date.distantPast

    private var lastQuotaSignature: String?
    private var reloadedQuotaSignature: String?
    private var lastQuotaReloadAt = Date.distantPast

    private var lastScheduleSignature: String?
    private var reloadedScheduleSignature: String?
    private var lastScheduleReloadAt = Date.distantPast
    private var widgetActionObserver: NSObjectProtocol?

    private init() {}

    func publishBattery(from devices: [DeviceBatterySnapshot]) {
        let sorted = devices.sorted {
            if $0.kind.sortPriority != $1.kind.sortPriority {
                return $0.kind.sortPriority < $1.kind.sortPriority
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let items = sorted.map { device in
            WidgetBatteryDevice(
                id: device.id,
                name: device.name,
                kindRaw: device.kind.rawValue,
                percent: device.level,
                isCharging: device.isCharging,
                detailText: device.airPods?.summaryText ?? (device.source == .localMac ? nil : device.freshnessLabel()),
                sourceLabel: device.freshnessLabel(),
                airPods: device.airPods.map {
                    WidgetAirPodsBattery(left: $0.left, right: $0.right, caseLevel: $0.caseLevel)
                }
            )
        }
        let snapshot = WidgetBatterySnapshot(
            devices: items,
            uptimeText: MacStatusModel.uptimeText(ProcessInfo.processInfo.systemUptime),
            updatedAt: Date()
        )
        // 快照仍然每次轮询都写盘；WidgetKit 重载只在绘制内容变化时发起。
        WidgetSnapshotStore.saveBattery(snapshot)
        let signature = snapshot.displaySignature
        guard signature != lastBatterySignature else { return }
        lastBatterySignature = signature
        requestBatteryReloadIfNeeded()
    }

    /// 距离下一次允许请求重载的间隔；调用方用同一个节流窗口避免耗尽快照预算。
    nonisolated static func reloadDelay(since lastReload: Date, now: Date = Date()) -> TimeInterval {
        max(0, widgetReloadMinimumInterval - now.timeIntervalSince(lastReload))
    }

    /// 主应用被唤醒或激活时补一次重载：前台请求通常不计入后台预算，
    /// 可把休眠期间排队的最后一次变化立即反映到小组件。
    func reloadWidgetsIfNeeded() {
        if lastBatterySignature != reloadedBatterySignature {
            performBatteryReload()
        }
        if lastQuotaSignature != reloadedQuotaSignature {
            performQuotaReload()
        }
        if lastScheduleSignature != reloadedScheduleSignature {
            performScheduleReload()
        }
    }

    func publishSchedule(_ snapshot: WidgetScheduleSnapshot, immediate: Bool = false) {
        WidgetSnapshotStore.saveSchedule(snapshot)
        let signature = snapshot.displaySignature
        guard signature != lastScheduleSignature || immediate else { return }
        lastScheduleSignature = signature
        if immediate {
            scheduleReloadTask?.cancel()
            scheduleReloadTask = nil
            performScheduleReload()
        } else {
            requestScheduleReloadIfNeeded()
        }
    }

    /// 根据当前活跃待办与本地倒数日配置生成并发布桌面日程小组件快照。
    func publishSchedule(from activeTodos: [TodoItem], immediate: Bool = false) {
        let now = Date()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)

        let isEnglish = L10n.language == "en"
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: isEnglish ? "en_US" : "zh_CN")
        dateFormatter.dateFormat = isEnglish ? "MMM d, EEE" : "M月d日 EEEE"
        let todayDateText = dateFormatter.string(from: now)

        let lunarInfo = ChineseCalendarInfo.cached(for: now, calendar: cal)
        let lunarText = isEnglish ? (lunarInfo.festival ?? lunarInfo.term ?? "") : "农历\(lunarInfo.lunar)"

        let countdownData = UserDefaults.standard.data(forKey: "calendar.countdowns") ?? Data()
        let rawCountdowns = (try? JSONDecoder().decode([CalendarCountdown].self, from: countdownData)) ?? []
        let targetDateFormatter = DateFormatter()
        targetDateFormatter.dateFormat = "MM/dd"

        let countdownItems: [WidgetCountdownItem] = rawCountdowns
            .compactMap { item -> (Int, WidgetCountdownItem)? in
                let targetDay = cal.startOfDay(for: item.date)
                let days = cal.dateComponents([.day], from: todayStart, to: targetDay).day ?? -1
                guard days >= 0 else { return nil }
                return (
                    days,
                    WidgetCountdownItem(
                        id: item.id.uuidString,
                        title: item.title,
                        daysRemaining: days,
                        targetDateText: targetDateFormatter.string(from: item.date)
                    )
                )
            }
            .sorted { $0.0 < $1.0 }
            .prefix(5)
            .map(\.1)

        let todoItems: [WidgetTodoItem] = activeTodos
            .compactMap { item -> WidgetTodoItem? in
                guard let id = item.id else { return nil }
                let dueInfo = Self.widgetDueLabel(for: item.dueDate, now: now, calendar: cal, formatter: targetDateFormatter)
                return WidgetTodoItem(
                    id: String(id),
                    title: item.text,
                    dueLabel: dueInfo.label,
                    isOverdue: dueInfo.isOverdue,
                    isCompleted: item.isCompleted
                )
            }
            .prefix(12)
            .map { $0 }

        let snapshot = WidgetScheduleSnapshot(
            todayDateText: todayDateText,
            lunarText: lunarText,
            countdowns: countdownItems,
            todos: todoItems,
            pendingCount: activeTodos.filter { !$0.isCompleted }.count,
            updatedAt: now
        )
        publishSchedule(snapshot, immediate: immediate)
    }

    private static func widgetDueLabel(
        for dueDate: Date?,
        now: Date,
        calendar: Calendar,
        formatter: DateFormatter
    ) -> (label: String?, isOverdue: Bool) {
        guard let dueDate else { return (nil, false) }
        let startOfToday = calendar.startOfDay(for: now)
        let startOfDue = calendar.startOfDay(for: dueDate)
        if startOfDue < startOfToday {
            return (L10n.tr("已逾期"), true)
        }
        if calendar.isDateInToday(dueDate) {
            return (L10n.tr("今天"), dueDate < now)
        }
        if calendar.isDateInTomorrow(dueDate) {
            return (L10n.tr("明天"), false)
        }
        return (formatter.string(from: dueDate), false)
    }

    /// 监听桌面小组件通过 AppIntent 写入的待办勾选队列并交由主应用安全落库。
    func startObservingWidgetTodoActions(onToggle: @escaping @MainActor (String) async -> Void) {
        if let existing = widgetActionObserver {
            DistributedNotificationCenter.default().removeObserver(existing)
        }
        widgetActionObserver = DistributedNotificationCenter.default().addObserver(
            forName: WidgetSnapshotStore.todoActionDistributedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.consumePendingWidgetTodoActions(onToggle: onToggle)
            }
        }
        Task { @MainActor [weak self] in
            await self?.consumePendingWidgetTodoActions(onToggle: onToggle)
        }
    }

    func consumePendingWidgetTodoActions(onToggle: @escaping @MainActor (String) async -> Void) async {
        let actions = WidgetSnapshotStore.drainPendingTodoActions()
        for action in actions {
            await onToggle(action.todoID)
        }
    }

    private func requestScheduleReloadIfNeeded() {
        guard lastScheduleSignature != reloadedScheduleSignature else { return }
        let delay = Self.reloadDelay(since: lastScheduleReloadAt)
        guard delay > 0 else {
            performScheduleReload()
            return
        }
        guard scheduleReloadTask == nil else { return }
        scheduleReloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.scheduleReloadTask = nil
            guard self.lastScheduleSignature != self.reloadedScheduleSignature else { return }
            self.performScheduleReload()
        }
    }

    private func performScheduleReload() {
        lastScheduleReloadAt = Date()
        reloadedScheduleSignature = lastScheduleSignature
        WidgetCenter.shared.reloadTimelines(ofKind: Self.scheduleKind)
    }

    private func requestBatteryReloadIfNeeded() {
        guard lastBatterySignature != reloadedBatterySignature else { return }
        let delay = Self.reloadDelay(since: lastBatteryReloadAt)
        guard delay > 0 else {
            performBatteryReload()
            return
        }
        guard batteryReloadTask == nil else { return }
        batteryReloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.batteryReloadTask = nil
            guard self.lastBatterySignature != self.reloadedBatterySignature else { return }
            self.performBatteryReload()
        }
    }

    private func performBatteryReload() {
        lastBatteryReloadAt = Date()
        reloadedBatterySignature = lastBatterySignature
        WidgetCenter.shared.reloadTimelines(ofKind: Self.batteryKind)
    }

    /// 异步防抖发布额度快照，且直接读取 Store，避免 ViewModel.shared 初始化期 dispatch_once 死锁。
    func publishQuotas() {
        pendingQuotaPublish?.cancel()
        pendingQuotaPublish = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.writeQuotaSnapshotNow()
        }
    }

    private func writeQuotaSnapshotNow() {
        let snapshot = Self.makeQuotaSnapshot()
        WidgetSnapshotStore.saveQuota(snapshot)
        let signature = snapshot.displaySignature
        guard signature != lastQuotaSignature else { return }
        lastQuotaSignature = signature
        requestQuotaReloadIfNeeded()
    }

    private func requestQuotaReloadIfNeeded() {
        guard lastQuotaSignature != reloadedQuotaSignature else { return }
        let delay = Self.reloadDelay(since: lastQuotaReloadAt)
        guard delay > 0 else {
            performQuotaReload()
            return
        }
        guard quotaReloadTask == nil else { return }
        quotaReloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.quotaReloadTask = nil
            guard self.lastQuotaSignature != self.reloadedQuotaSignature else { return }
            self.performQuotaReload()
        }
    }

    private func performQuotaReload() {
        lastQuotaReloadAt = Date()
        reloadedQuotaSignature = lastQuotaSignature
        WidgetCenter.shared.reloadTimelines(ofKind: Self.quotaKind)
    }

    private static func makeQuotaSnapshot() -> WidgetQuotaSnapshot {
        var items: [WidgetQuotaVendorItem] = []

        // OpenAI / Codex
        let codexStore = CodexAccountStore.shared
        for account in codexStore.profiles {
            var rings: [WidgetQuotaRingItem] = []
            if let five = account.status?.fiveHour {
                rings.append(WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-5h",
                    label: "5 小时",
                    percent: five.remainingPercent,
                    isDisabled: five.remainingPercent == 0,
                    resetText: five.resetAt.map { shortReset($0) }
                ))
            }
            if let weekly = account.status?.weekly {
                rings.append(WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-1w",
                    label: "7 天",
                    percent: weekly.remainingPercent,
                    isDisabled: weekly.remainingPercent == 0,
                    resetText: weekly.resetAt.map { shortReset($0) }
                ))
            }
            items.append(WidgetQuotaVendorItem(
                id: "codex-\(account.id.uuidString)",
                vendorKey: "codex",
                vendorTitle: "OpenAI",
                accountTitle: account.title,
                isActive: codexStore.activeAccountID == account.id,
                rings: rings,
                badgeText: account.planType,
                balanceText: nil
            ))
        }

        // Google / Antigravity
        let geminiStore = GeminiAccountStore.shared
        for account in geminiStore.profiles {
            let buckets = account.status?.antigravityBuckets ?? []
            let rings = buckets.prefix(4).map { bucket in
                WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-\(bucket.id)",
                    label: bucket.groupName.contains("Gemini")
                        ? "Gemini \(bucket.window.lowercased() == "5h" ? "5h" : "7d")"
                        : "Claude \(bucket.window.lowercased() == "5h" ? "5h" : "7d")",
                    percent: bucket.remainingPercent,
                    isDisabled: bucket.isDisabled,
                    resetText: bucket.resetAt.map { shortReset($0) }
                )
            }
            items.append(WidgetQuotaVendorItem(
                id: "gemini-\(account.id.uuidString)",
                vendorKey: "gemini",
                vendorTitle: "Google",
                accountTitle: account.primaryDisplayTitle,
                isActive: geminiStore.activeAccountID == account.id,
                rings: rings,
                badgeText: account.tierBadgeText,
                balanceText: nil
            ))
        }

        // WorkBuddy
        let workbuddyStore = WorkBuddyAccountStore.shared
        for account in workbuddyStore.profiles {
            var rings: [WidgetQuotaRingItem] = []
            if let sub = account.quotaSnapshot?.subscriptionPackages.first {
                rings.append(WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-\(sub.id)",
                    label: sub.packageName,
                    percent: sub.remainingPercent,
                    isDisabled: false,
                    resetText: sub.resetAt.map { shortReset($0) }
                ))
            }
            let fixed = account.quotaSnapshot?.fixedRemainingCredits.map { "固定积分 \(Int($0))" }
            let checkin = account.checkinStatus.map {
                $0.todayCheckedIn ? "今日已签 +\($0.todayCredit)" : "今日待签"
            }
            let summary = [fixed, checkin].compactMap { $0 }.joined(separator: " · ")
            items.append(WidgetQuotaVendorItem(
                id: "workbuddy-\(account.id.uuidString)",
                vendorKey: "workbuddy",
                vendorTitle: "WorkBuddy",
                accountTitle: account.displayTitle,
                isActive: workbuddyStore.activeAccountID == account.id,
                rings: rings,
                badgeText: account.planName ?? account.enterpriseName,
                balanceText: summary.isEmpty ? nil : summary
            ))
        }

        // DeepSeek
        let deepseekStore = DeepSeekAccountStore.shared
        for account in deepseekStore.profiles {
            let balance = account.status?.balanceInfos.first.map { $0.formatted($0.totalBalance) }
            items.append(WidgetQuotaVendorItem(
                id: "deepseek-\(account.id.uuidString)",
                vendorKey: "deepseek",
                vendorTitle: "DeepSeek",
                accountTitle: account.title,
                isActive: true,
                rings: [],
                badgeText: nil,
                balanceText: balance ?? account.statusError
            ))
        }

        return WidgetQuotaSnapshot(items: items, updatedAt: Date())
    }

    private static func shortReset(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd HH:mm"
        return formatter.string(from: date)
    }
}
