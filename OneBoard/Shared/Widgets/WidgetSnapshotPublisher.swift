import OneBoardCore
import Foundation
import WidgetKit

/// 每个小组件独立计时。插件通知、唤醒、激活与延后补刷走同一个判断。
struct WidgetReloadBudget {
    enum Decision: Equatable {
        case unchanged
        case wait(TimeInterval)
        case reload
    }

    private(set) var lastSignature: String?
    private var lastReload = Date.distantPast
    private let kind: OneBoardWidgetKind

    init(kind: OneBoardWidgetKind) { self.kind = kind }

    mutating func consider(_ signature: String, now: Date, immediate: Bool = false) -> Decision {
        guard immediate || signature != lastSignature else { return .unchanged }
        let delay = WidgetSnapshotPublisher.reloadDelay(since: lastReload, now: now, kind: kind)
        if !immediate, delay > 0 { return .wait(delay) }
        lastSignature = signature
        lastReload = now
        return .reload
    }
}

/// WidgetKit 重启时可能暂时查询不到配置。查询失败时保留按内容变化补刷的能力。
struct WidgetConfigurationCache {
    private(set) var kinds: Set<OneBoardWidgetKind>?
    private var expiresAt = Date.distantPast

    func needsRefresh(at now: Date) -> Bool { now >= expiresAt }

    mutating func update(_ configured: [String]?, at now: Date) {
        kinds = configured.map { Set($0.compactMap(OneBoardWidgetKind.init(rawValue:))) }
        expiresAt = now.addingTimeInterval(configured == nil ? 60 : 5 * 60)
    }

    func contains(_ kind: OneBoardWidgetKind) -> Bool {
        kinds?.contains(kind) ?? true
    }
}

@MainActor
final class WidgetSnapshotPublisher {
    static let shared = WidgetSnapshotPublisher()

    private var budgets: [OneBoardWidgetKind: WidgetReloadBudget] = [:]
    private var pendingReloads: [OneBoardWidgetKind: Task<Void, Never>] = [:]
    private var widgetActionObserver: NSObjectProtocol?
    private var configuration = WidgetConfigurationCache()
    private var startupTask: Task<Void, Never>?
    private var startupFinished = false
    private var checkedInitialConfiguration = false
    private let pendingReads = ResourceManager.BoundedTaskScheduler(capacity: 1)
    private var reading = false

    private init() {}

    nonisolated static func reloadDelay(since lastReload: Date, now: Date = Date(),
                                       kind: OneBoardWidgetKind = .battery) -> TimeInterval {
        let elapsed = now.timeIntervalSince(lastReload)
        // 日程由用户增删、勾选等操作触发。短时间内的连续编辑合并后重读最终值。
        let interval: TimeInterval = kind == .schedule ? 2 : 20 * 60
        // 回拨系统时钟后不能把待办重载推迟数天。
        return elapsed < 0 ? 0 : max(0, interval - elapsed)
    }

    /// 等宿主检查旧扩展后再收取启动阶段各插件的最新快照，避免先用上次退出时的值耗掉刷新机会。
    func finishStartup() {
        guard !startupFinished, startupTask == nil else { return }
        startupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.startupTask = nil
            self.startupFinished = true
            self.handleExternalSnapshotChange()
        }
    }

    func reloadWidgetsIfNeeded() {
        handleExternalSnapshotChange()
    }

    /// 等待启动期间无需积压请求，首次读取涵盖这段时间内的所有原子写入。
    func handleExternalSnapshotChange() {
        guard startupFinished else { return }
        pendingReads.tryEnqueue(taskId: "widget.external.snapshots")
        guard !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            while pendingReads.dequeue() != nil {
                await refreshConfigurationIfNeeded()
                let snapshots = await Self.readSnapshots(for: configuration)
                guard pendingReads.pendingCount == 0 else { continue }
                for snapshot in snapshots {
                    considerReload(snapshot)
                }
            }
        }
    }

    private func refreshConfigurationIfNeeded() async {
        guard configuration.needsRefresh(at: Date()) else { return }
        let widgets = try? await WidgetCenter.shared.currentConfigurations()
        configuration.update(widgets?.map(\.kind), at: Date())
        for kind in OneBoardWidgetKind.allCases where !configuration.contains(kind) {
            pendingReloads.removeValue(forKey: kind)?.cancel()
            budgets[kind] = nil
        }
        guard !checkedInitialConfiguration else { return }
        checkedInitialConfiguration = true
        guard configuration.kinds?.isEmpty == true else { return }
        // 系统重建扩展注册时第一次查询可能为空。只复查一次，不常驻轮询。
        startupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, !Task.isCancelled else { return }
            self.startupTask = nil
            self.configuration = WidgetConfigurationCache()
            self.handleExternalSnapshotChange()
        }
    }

    private struct Snapshot: Sendable {
        let kind: OneBoardWidgetKind
        let signature: String
        let updatedAt: Date
    }

    // 读取和签名都在主线程外执行。未添加到桌面的小组件不读盘、不请求重载。
    private nonisolated static func readSnapshots(for configuration: WidgetConfigurationCache) async -> [Snapshot] {
        var result: [Snapshot] = []
        if configuration.contains(.battery), let battery = WidgetSnapshotStore.loadBattery() {
            result.append(Snapshot(kind: .battery, signature: battery.displaySignature, updatedAt: battery.updatedAt))
        }
        if configuration.contains(.quota), let quota = WidgetSnapshotStore.loadQuota() {
            result.append(Snapshot(kind: .quota, signature: quota.displaySignature, updatedAt: quota.updatedAt))
        }
        if configuration.contains(.schedule), let schedule = WidgetSnapshotStore.loadSchedule() {
            result.append(Snapshot(kind: .schedule, signature: schedule.displaySignature, updatedAt: schedule.updatedAt))
        }
        return result
    }

    private func considerReload(_ snapshot: Snapshot, immediate: Bool = false) {
        let kind = snapshot.kind
        let now = Date()
        let firstRequest = budgets[kind] == nil
        switch budgets[kind, default: WidgetReloadBudget(kind: kind)].consider(snapshot.signature, now: now,
                                                                             immediate: immediate) {
        case .unchanged:
            pendingReloads.removeValue(forKey: kind)?.cancel()
        case .wait(let delay):
            guard pendingReloads[kind] == nil else { return }
            pendingReloads[kind] = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled else { return }
                self.pendingReloads[kind] = nil
                // 到期时重新检查实际配置和磁盘内容，避免推送已被后续写入覆盖的旧值。
                self.handleExternalSnapshotChange()
            }
        case .reload:
            pendingReloads.removeValue(forKey: kind)?.cancel()
            if firstRequest, configuration.kinds?.contains(kind) == true {
                let age = Int(max(0, now.timeIntervalSince(snapshot.updatedAt)))
                AppLogger.app.notice("[Widgets] 请求刷新 \(kind.rawValue, privacy: .public)，快照已生成 \(age) 秒")
            }
            WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
        }
    }

    func publishSchedule(_ snapshot: WidgetScheduleSnapshot, immediate: Bool = false) {
        WidgetSnapshotStore.saveSchedule(snapshot)
        guard startupFinished, configuration.contains(.schedule) else { return }
        considerReload(Snapshot(kind: .schedule, signature: snapshot.displaySignature, updatedAt: snapshot.updatedAt), immediate: immediate)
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
}
