import AppIntents
import SwiftUI
import WidgetKit

@main
struct OneBoardWidgetBundle: WidgetBundle {
    var body: some Widget {
        DeviceBatteryWidget()
        AIQuotaWidget()
        ScheduleWidget()
    }
}

// 扩展单独编译。串行读取系统请求的快照，避免阻塞主线程或同时解码多份数据。
private let widgetSnapshotQueue = DispatchQueue(label: "com.oneboard.mac.widgets.snapshots", qos: .utility)

private struct DesktopWidgetContainer<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    let content: (WidgetFamily) -> Content

    var body: some View {
        content(family).containerBackground(.fill.tertiary, for: .widget)
    }
}

// MARK: - 设备电量小组件

struct DeviceBatteryEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetBatterySnapshot
}

struct DeviceBatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> DeviceBatteryEntry {
        DeviceBatteryEntry(date: Date(), snapshot: Self.sampleSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (DeviceBatteryEntry) -> Void) {
        let preview = context.isPreview
        widgetSnapshotQueue.async { completion(Self.entry(preview: preview)) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<DeviceBatteryEntry>) -> Void) {
        widgetSnapshotQueue.async {
            let entry = Self.entry(preview: false)
            let nextUpdate = entry.date.addingTimeInterval(WidgetSnapshotStore.timelineInterval)
            completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
        }
    }

    private static func entry(preview: Bool) -> DeviceBatteryEntry {
        let now = Date()
        let snapshot = preview ? sampleSnapshot : WidgetSnapshotStore.loadBattery()
        return DeviceBatteryEntry(date: now, snapshot: snapshot ?? WidgetBatterySnapshot(devices: [], uptimeText: "", updatedAt: now))
    }

    private static var sampleSnapshot: WidgetBatterySnapshot {
        WidgetBatterySnapshot(
            devices: [
                WidgetBatteryDevice(id: "mac", name: "MacBook", kindRaw: "mac", percent: 82, isCharging: false, detailText: nil, sourceLabel: "实时"),
                WidgetBatteryDevice(id: "iphone", name: "iPhone", kindRaw: "iphone", percent: 94, isCharging: true, detailText: "Wi-Fi", sourceLabel: "Wi-Fi"),
                WidgetBatteryDevice(id: "ipad", name: "iPad Pro", kindRaw: "ipad", percent: 19, isCharging: false, detailText: "USB", sourceLabel: "USB"),
                WidgetBatteryDevice(
                    id: "airpods",
                    name: "AirPods Pro",
                    kindRaw: "airpods",
                    percent: 68,
                    isCharging: false,
                    detailText: "L 68% · R 100% · 盒 98%",
                    sourceLabel: "实时",
                    airPods: WidgetAirPodsBattery(left: 68, right: 100, caseLevel: 98)
                ),
            ],
            uptimeText: "3 天 12 小时",
            updatedAt: Date()
        )
    }
}

struct DeviceBatteryWidget: Widget {
    let kind = OneBoardWidgetKind.battery.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DeviceBatteryProvider()) { entry in
            DesktopWidgetContainer { family in
                DeviceBatteryWidgetView(snapshot: entry.snapshot, family: family)
            }
        }
        .configurationDisplayName("设备电量")
        .description("实时查看 Mac、iPhone、iPad 与耳机电量。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - 供应商额度小组件

struct AIQuotaEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetQuotaSnapshot
}

struct AIQuotaProvider: TimelineProvider {
    func placeholder(in context: Context) -> AIQuotaEntry {
        AIQuotaEntry(date: Date(), snapshot: Self.sampleSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (AIQuotaEntry) -> Void) {
        let preview = context.isPreview
        widgetSnapshotQueue.async { completion(Self.entry(preview: preview)) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<AIQuotaEntry>) -> Void) {
        widgetSnapshotQueue.async {
            let entry = Self.entry(preview: false)
            let nextUpdate = entry.date.addingTimeInterval(WidgetSnapshotStore.timelineInterval)
            completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
        }
    }

    private static func entry(preview: Bool) -> AIQuotaEntry {
        let now = Date()
        let snapshot = preview ? sampleSnapshot : WidgetSnapshotStore.loadQuota()
        return AIQuotaEntry(date: now, snapshot: snapshot ?? WidgetQuotaSnapshot(items: [], updatedAt: now))
    }

    private static var sampleSnapshot: WidgetQuotaSnapshot {
        WidgetQuotaSnapshot(
            items: [
                WidgetQuotaVendorItem(
                    id: "codex-1",
                    vendorKey: "codex",
                    vendorTitle: "OpenAI",
                    accountTitle: "user@icloud.com",
                    isActive: true,
                    rings: [WidgetQuotaRingItem(id: "1", label: "7 天", percent: 92, isDisabled: false, resetText: "12/06")],
                    badgeText: "FREE",
                    balanceText: nil
                ),
                WidgetQuotaVendorItem(
                    id: "gemini-1",
                    vendorKey: "gemini",
                    vendorTitle: "Google",
                    accountTitle: "user@gmail.com",
                    isActive: true,
                    rings: [
                        WidgetQuotaRingItem(id: "g1", label: "Gemini 5h", percent: 75, isDisabled: false, resetText: "23:40"),
                        WidgetQuotaRingItem(id: "g2", label: "Gemini 7d", percent: 45, isDisabled: false, resetText: "12/06"),
                    ],
                    badgeText: nil,
                    balanceText: nil
                ),
                WidgetQuotaVendorItem(
                    id: "wb-1",
                    vendorKey: "workbuddy",
                    vendorTitle: "WorkBuddy",
                    accountTitle: "WorkBuddy",
                    isActive: true,
                    rings: [],
                    badgeText: "free",
                    balanceText: "固定积分 100 · 今日已签 +100"
                ),
            ],
            updatedAt: Date()
        )
    }
}

struct AIQuotaWidget: Widget {
    let kind = OneBoardWidgetKind.quota.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AIQuotaProvider()) { entry in
            DesktopWidgetContainer { family in
                AIQuotaWidgetView(snapshot: entry.snapshot, family: family)
            }
        }
        .configurationDisplayName("供应商额度")
        .description("实时查看 OpenAI、Google、WorkBuddy 与 DeepSeek 额度。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - 日程与待办交互式桌面小组件（macOS 15+ AppIntents）

struct ToggleTodoFromWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "切换待办完成状态"
    static let description = IntentDescription("在桌面小组件中直接勾选或取消待办事项，并通知 OneBoard 主应用同步落库。")

    @Parameter(title: "待办 ID")
    var todoID: String

    init() {
        self.todoID = ""
    }

    init(todoID: String) {
        self.todoID = todoID
    }

    func perform() async throws -> some IntentResult {
        guard !todoID.isEmpty else { return .result() }
        WidgetSnapshotStore.appendPendingTodoToggle(todoID: todoID)
        DistributedNotificationCenter.default().post(
            name: WidgetSnapshotStore.todoActionDistributedNotification,
            object: nil
        )
        WidgetCenter.shared.reloadTimelines(ofKind: OneBoardWidgetKind.schedule.rawValue)
        return .result()
    }
}

struct ScheduleEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetScheduleSnapshot
}

struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry {
        ScheduleEntry(date: Date(), snapshot: Self.sampleSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        let snapshot = WidgetSnapshotStore.loadSchedule() ?? Self.sampleSnapshot
        let now = Date()
        completion(ScheduleEntry(date: now, snapshot: snapshot.forDisplay(at: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.loadSchedule() ?? WidgetScheduleSnapshot(
            todayDateText: Self.todayText(),
            lunarText: "",
            countdowns: [],
            todos: [],
            pendingCount: 0,
            updatedAt: Date()
        )
        let now = Date()
        var entries = [ScheduleEntry(date: now, snapshot: snapshot.forDisplay(at: now))]
        if let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end {
            entries.append(ScheduleEntry(date: midnight, snapshot: snapshot.forDisplay(at: midnight)))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(WidgetSnapshotStore.timelineInterval))))
    }

    private static func todayText() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: Date())
    }

    private static var sampleSnapshot: WidgetScheduleSnapshot {
        WidgetScheduleSnapshot(
            todayDateText: todayText(),
            lunarText: "农历冬月十三",
            countdowns: [
                WidgetCountdownItem(id: "c1", title: "版本发布", daysRemaining: 5, targetDateText: "12/08"),
                WidgetCountdownItem(id: "c2", title: "年度总结", daysRemaining: 28, targetDateText: "12/31")
            ],
            todos: [
                WidgetTodoItem(id: "t1", title: "完成 Phase 3 桌面小组件联调", dueLabel: "今天", isOverdue: false, isCompleted: false),
                WidgetTodoItem(id: "t2", title: "补充本地化校验", dueLabel: "今天", isOverdue: false, isCompleted: true),
                WidgetTodoItem(id: "t3", title: "整理发布说明", dueLabel: "明天", isOverdue: false, isCompleted: false)
            ],
            pendingCount: 2,
            updatedAt: Date()
        )
    }
}

struct ScheduleWidget: Widget {
    let kind = OneBoardWidgetKind.schedule.rawValue

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScheduleProvider()) { entry in
            ScheduleWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("今日日程与待办")
        .description("查看今日农历、倒数日，并在桌面直接勾选待办事项。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct ScheduleWidgetView: View {
    let entry: ScheduleEntry
    @Environment(\.widgetFamily) private var family

    private var todoLimit: Int {
        switch family {
        case .systemSmall: return 2
        case .systemMedium: return 3
        default: return 6
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.blue)
                Text(entry.snapshot.todayDateText)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                if family != .systemSmall, !entry.snapshot.lunarText.isEmpty {
                    Text(entry.snapshot.lunarText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("待办 \(entry.snapshot.pendingCount)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if !entry.snapshot.countdowns.isEmpty, family != .systemSmall {
                HStack(spacing: 6) {
                    ForEach(entry.snapshot.countdowns.prefix(family == .systemLarge ? 3 : 2)) { item in
                        HStack(spacing: 4) {
                            Text(item.title)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                            Text("\(item.daysRemaining)天")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(.orange)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
            }

            if entry.snapshot.todos.isEmpty {
                Spacer()
                Text("今日待办已全部完成")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(entry.snapshot.todos.prefix(todoLimit)) { todo in
                        Button(intent: ToggleTodoFromWidgetIntent(todoID: todo.id)) {
                            HStack(spacing: 6) {
                                Image(systemName: todo.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(todo.isCompleted ? .green : (todo.isOverdue ? .red : .secondary))
                                Text(todo.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .strikethrough(todo.isCompleted)
                                    .foregroundStyle(todo.isCompleted ? .secondary : .primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let due = todo.dueLabel, !due.isEmpty, family != .systemSmall {
                                    Text(due)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(todo.isOverdue && !todo.isCompleted ? .red : .secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
    }
}
