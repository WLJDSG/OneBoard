import OneBoardCore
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

    /// 距离下一次允许请求重载的间隔；调用方用同一个节流窗口避免耗尽快照预算。
    nonisolated static func reloadDelay(since lastReload: Date, now: Date = Date()) -> TimeInterval {
        max(0, widgetReloadMinimumInterval - now.timeIntervalSince(lastReload))
    }

    /// 主应用被唤醒或激活时补一次重载：前台请求通常不计入后台预算，
    /// 可把休眠期间排队的最后一次变化立即反映到小组件。
    func reloadWidgetsIfNeeded() {
        handleExternalSnapshotChange(flush: true)
    }

    private func flushPendingChanges() {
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

    /// 插件写入 App Group 快照后统一走签名去重与 20 分钟预算节流，避免高频轮询打穿 WidgetKit 每日配额。
    // 一个读任务和一个合并的尾随请求。激活时也读盘，恢复插件静默写入的快照。
    private let pendingReads = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private var reading = false
    private var shouldFlush = false

    func handleExternalSnapshotChange(flush: Bool = false) {
        shouldFlush = shouldFlush || flush
        pendingReads.tryEnqueue(taskId: "widget.external.snapshots")
        guard !reading else { return }
        reading = true
        Task {
            while pendingReads.dequeue() != nil {
                let snapshots = await Self.readSnapshots()
                guard pendingReads.pendingCount == 0 else { continue }
                handleExternalSnapshots(battery: snapshots.0, quota: snapshots.1, schedule: snapshots.2)
                if shouldFlush { flushPendingChanges() }
                shouldFlush = false
            }
            reading = false
        }
    }

    private nonisolated static func readSnapshots() async -> (WidgetBatterySnapshot?, WidgetQuotaSnapshot?, WidgetScheduleSnapshot?) {
        (WidgetSnapshotStore.loadBattery(), WidgetSnapshotStore.loadQuota(), WidgetSnapshotStore.loadSchedule())
    }

    func handleExternalSnapshots(
        battery: WidgetBatterySnapshot?,
        quota: WidgetQuotaSnapshot?,
        schedule: WidgetScheduleSnapshot?
    ) {
        if let battery {
            let signature = battery.displaySignature
            if signature != lastBatterySignature {
                lastBatterySignature = signature
                requestBatteryReloadIfNeeded()
            }
        }
        if let quota {
            let signature = quota.displaySignature
            if signature != lastQuotaSignature {
                lastQuotaSignature = signature
                requestQuotaReloadIfNeeded()
            }
        }
        if let schedule {
            let signature = schedule.displaySignature
            if signature != lastScheduleSignature {
                lastScheduleSignature = signature
                requestScheduleReloadIfNeeded()
            }
        }
    }

    func publishSchedule(_ snapshot: WidgetScheduleSnapshot, immediate: Bool = false) {
        WidgetSnapshotStore.saveSchedule(snapshot)
        let signature = snapshot.displaySignature
        guard signature != lastScheduleSignature || immediate else { return }
        lastScheduleSignature = signature
        if immediate {
            performScheduleReload()
        } else {
            requestScheduleReloadIfNeeded()
        }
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
        scheduleReloadTask?.cancel()
        scheduleReloadTask = nil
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
        batteryReloadTask?.cancel()
        batteryReloadTask = nil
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
        quotaReloadTask?.cancel()
        quotaReloadTask = nil
        lastQuotaReloadAt = Date()
        reloadedQuotaSignature = lastQuotaSignature
        WidgetCenter.shared.reloadTimelines(ofKind: Self.quotaKind)
    }

    private static func makeQuotaSnapshot() -> WidgetQuotaSnapshot {
        WidgetQuotaSnapshot(items: [], updatedAt: Date())
    }

    private static func shortReset(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd HH:mm"
        return formatter.string(from: date)
    }
}
