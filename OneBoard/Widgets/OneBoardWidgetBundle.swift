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

// MARK: - 设备电量小组件

struct DeviceBatteryEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetBatterySnapshot
}

struct DeviceBatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> DeviceBatteryEntry {
        DeviceBatteryEntry(date: Date(), snapshot: Self.sampleSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (DeviceBatteryEntry) -> Void) {
        let snapshot = WidgetSnapshotStore.loadBattery() ?? Self.sampleSnapshot
        completion(DeviceBatteryEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DeviceBatteryEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.loadBattery() ?? WidgetBatterySnapshot(devices: [], uptimeText: "", updatedAt: Date())
        let entry = DeviceBatteryEntry(date: Date(), snapshot: snapshot)
        // 主应用会按需重载；这里只做 30 分钟兜底重读，避免时间线本身耗尽 WidgetKit 每日预算。
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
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
    let kind = "OneBoardDeviceBatteryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DeviceBatteryProvider()) { entry in
            DeviceBatteryWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("设备电量")
        .description("实时查看 Mac、iPhone、iPad 与耳机电量。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct DeviceBatteryWidgetView: View {
    let entry: DeviceBatteryEntry
    @Environment(\.widgetFamily) private var family

    private var maxCount: Int {
        switch family {
        case .systemSmall: return 2
        case .systemMedium: return 4
        default: return 8
        }
    }

    private var visibleDevices: [WidgetBatteryDevice] {
        Array(entry.snapshot.devices.prefix(maxCount))
    }

    private var columns: [GridItem] {
        let maxCols = family == .systemSmall ? 2 : 4
        let count = max(1, min(visibleDevices.count, maxCols))
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "battery.100percent")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("设备电量")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                if family != .systemSmall, !entry.snapshot.uptimeText.isEmpty {
                    Text("运行 \(entry.snapshot.uptimeText)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if visibleDevices.isEmpty {
                Spacer()
                Text("打开 OneBoard 同步设备电量")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                Spacer(minLength: 0)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(visibleDevices) { device in
                        if let pods = device.resolvedAirPods {
                            airPodsBreakdownItem(device, pods: pods)
                        } else {
                            batteryRingItem(device)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
    }

    private func batteryRingItem(_ device: WidgetBatteryDevice) -> some View {
        let clamped = max(0, min(100, device.percent))
        let tint: Color = {
            if clamped <= 20 { return .orange }
            if device.isCharging || clamped >= 98 { return .green }
            return .blue
        }()
        let ringSize: CGFloat = family == .systemSmall ? 46 : 48

        return VStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 4.5)
                Circle()
                    .trim(from: 0, to: CGFloat(clamped) / 100.0)
                    .stroke(tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol(for: device.kindRaw))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .frame(width: ringSize, height: ringSize)

            Text("\(clamped)%")
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(clamped <= 20 ? .orange : .primary)
                .lineLimit(1)

            VStack(spacing: 1) {
                Text(compactDeviceName(device.name))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if let sub = compactDetailText(device), !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// AirPods 采用紧凑三角「开口圆环仪表盘」布局（上仓、左下左耳、右下右耳）：
    /// 电量数字直接嵌入各自 270° 开口圆环底部缺口中，无外部悬浮文字，视觉简洁且与 MacBook/iPhone 高度和底部基线完全对齐。
    private func airPodsBreakdownItem(_ device: WidgetBatteryDevice, pods: WidgetAirPodsBattery) -> some View {
        let isSmall = family == .systemSmall
        let gaugeSize: CGFloat = isSmall ? 26 : 30
        let hSpacing: CGFloat = isSmall ? 4 : 6
        let vSpacing: CGFloat = isSmall ? 2 : 3
        // 对齐标准设备列的「圆环 + 主百分比」总高度（48 + 4 + 16 = 68pt；小号为 66pt）
        let visualBlockHeight: CGFloat = isSmall ? 66 : 68

        return VStack(spacing: 4) {
            VStack(spacing: vSpacing) {
                airPodsGaugeRing(
                    symbolName: "airpodspro.chargingcase.wireless.fill",
                    symbolSize: isSmall ? 9.5 : 10.5,
                    level: pods.caseLevel,
                    size: gaugeSize
                )

                HStack(spacing: hSpacing) {
                    airPodsGaugeRing(
                        symbolName: "airpodpro.left",
                        symbolSize: isSmall ? 10 : 11.5,
                        level: pods.left,
                        size: gaugeSize
                    )
                    airPodsGaugeRing(
                        symbolName: "airpodpro.right",
                        symbolSize: isSmall ? 10 : 11.5,
                        level: pods.right,
                        size: gaugeSize
                    )
                }
            }
            .frame(height: visualBlockHeight, alignment: .center)

            VStack(spacing: 1) {
                Text(compactDeviceName(device.name))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if !device.sourceLabel.isEmpty {
                    Text(device.sourceLabel)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func airPodsGaugeRing(
        symbolName: String,
        symbolSize: CGFloat,
        level: Int?,
        size: CGFloat
    ) -> some View {
        let clamped = level.map { max(0, min(100, $0)) }
        let tint: Color = {
            guard let clamped else { return Color.primary.opacity(0.14) }
            if clamped <= 20 { return .orange }
            if clamped >= 98 { return .green }
            return .blue
        }()
        let lineWidth: CGFloat = family == .systemSmall ? 2.5 : 2.8
        let arcSpan: CGFloat = 0.72
        let startDegrees: Double = 140.4

        return ZStack {
            Circle()
                .trim(from: 0, to: arcSpan)
                .stroke(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(startDegrees))

            if let clamped, clamped > 0 {
                Circle()
                    .trim(from: 0, to: arcSpan * CGFloat(clamped) / 100.0)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(startDegrees))
            }

            Image(systemName: symbolName)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(clamped == nil ? Color.secondary.opacity(0.45) : Color.primary)
                .offset(y: -1.5)

            VStack {
                Spacer(minLength: 0)
                Text(clamped.map { "\($0)" } ?? "--")
                    .font(.system(size: family == .systemSmall ? 7 : 8, weight: .bold).monospacedDigit())
                    .foregroundStyle(
                        clamped == nil ? Color.secondary.opacity(0.55) :
                        (clamped! <= 20 ? Color.orange : Color.primary)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .offset(y: 1.5)
        }
        .frame(width: size, height: size)
    }

    private func compactDeviceName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("MacBook") { return "MacBook" }
        if trimmed.hasPrefix("AirPods") { return "AirPods" }
        return trimmed
    }

    private func compactDetailText(_ device: WidgetBatteryDevice) -> String? {
        if device.isCharging {
            return "充电中"
        }
        if let detail = device.detailText, !detail.isEmpty {
            return detail
        }
        return device.sourceLabel
    }

    private func symbol(for kindRaw: String) -> String {
        switch kindRaw {
        case "mac": return "laptopcomputer"
        case "iphone": return "iphone"
        case "ipad": return "ipad"
        case "airpods": return "airpodspro"
        default: return "keyboard"
        }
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

    func getSnapshot(in context: Context, completion: @escaping (AIQuotaEntry) -> Void) {
        let snapshot = WidgetSnapshotStore.loadQuota() ?? Self.sampleSnapshot
        completion(AIQuotaEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AIQuotaEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.loadQuota() ?? WidgetQuotaSnapshot(items: [], updatedAt: Date())
        let entry = AIQuotaEntry(date: Date(), snapshot: snapshot)
        // 主应用会按需重载；这里只做 30 分钟兜底重读，避免时间线本身耗尽 WidgetKit 每日预算。
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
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
    let kind = "OneBoardAIQuotaWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AIQuotaProvider()) { entry in
            AIQuotaWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("供应商额度")
        .description("实时查看 OpenAI、Google、WorkBuddy 与 DeepSeek 额度。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct AIQuotaWidgetView: View {
    let entry: AIQuotaEntry
    @Environment(\.widgetFamily) private var family

    private var displayedItems: [WidgetQuotaVendorItem] {
        let all = entry.snapshot.items
        switch family {
        case .systemSmall:
            if let active = all.first(where: { $0.isActive }) ?? all.first {
                return [active]
            }
            return []
        case .systemMedium:
            // 每个厂商优先取当前激活账号，最多展示 3 个
            var seenVendors = Set<String>()
            var result: [WidgetQuotaVendorItem] = []
            let ordered = all.sorted { ($0.isActive ? 0 : 1) < ($1.isActive ? 0 : 1) }
            for item in ordered where seenVendors.insert(item.vendorKey).inserted {
                result.append(item)
                if result.count == 3 { break }
            }
            return result
        default:
            return Array(all.prefix(6))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.blue)
                Text("供应商额度")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                if family != .systemSmall {
                    Text(updatedLabel)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }

            if displayedItems.isEmpty {
                Spacer()
                Text("打开 OneBoard 添加账号")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else if family == .systemSmall, let item = displayedItems.first {
                smallVendorView(item)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayedItems.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 {
                            Divider()
                                .opacity(0.45)
                        }
                        vendorRow(item)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
    }

    private var updatedLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return "\(formatter.string(from: entry.snapshot.updatedAt)) 更新"
    }

    private func smallVendorView(_ item: WidgetQuotaVendorItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(vendorColor(item.vendorKey))
                    .frame(width: 7, height: 7)
                Text(item.vendorTitle)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            if let subtitle = cleanAccountTitle(item), !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if !item.rings.isEmpty {
                HStack(spacing: 12) {
                    ForEach(prioritizedRings(item.rings, limit: 2)) { ring in
                        VStack(spacing: 3) {
                            WidgetQuotaRing(percent: ring.percent, isDisabled: ring.isDisabled, tint: vendorColor(item.vendorKey), size: 32)
                            Text(compactRingLabel(ring.label))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            } else if let balance = item.balanceText {
                Text(balance)
                    .font(.system(size: 16, weight: .bold).monospacedDigit())
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    private func vendorRow(_ item: WidgetQuotaVendorItem) -> some View {
        let subtitle = cleanAccountTitle(item)
        let ringLimit = family == .systemLarge ? 3 : 2
        let rings = prioritizedRings(item.rings, limit: ringLimit)

        return HStack(spacing: 8) {
            // 左侧：厂商色点 + 名称 + 精简副标
            HStack(spacing: 7) {
                Circle()
                    .fill(vendorColor(item.vendorKey))
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(item.vendorTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)

                        if item.rings.isEmpty, let tag = inlineHighlightTag(item) {
                            Text(tag)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(vendorColor(item.vendorKey))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(vendorColor(item.vendorKey).opacity(0.12), in: Capsule())
                                .lineLimit(1)
                        }
                    }

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            // 右侧：圆环或余额数字
            if !rings.isEmpty {
                HStack(spacing: 10) {
                    ForEach(rings) { ring in
                        HStack(spacing: 4) {
                            WidgetQuotaRing(percent: ring.percent, isDisabled: ring.isDisabled, tint: vendorColor(item.vendorKey), size: 22)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(compactRingLabel(ring.label))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.primary.opacity(0.88))
                                    .lineLimit(1)
                                if let reset = compactResetText(ring.resetText), !reset.isEmpty {
                                    Text(reset)
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            } else if let metric = primaryMetricText(item) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(metric.value)
                        .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.primary)
                    if let unit = metric.unit {
                        Text(unit)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.vertical, 4)
    }

    /// 过滤无效（如 "."）或与厂商名完全重复的账号名；邮箱仅保留前缀以节省横向空间
    private func cleanAccountTitle(_ item: WidgetQuotaVendorItem) -> String? {
        let raw = item.accountTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || raw == "." || raw == "-" || raw.caseInsensitiveCompare(item.vendorTitle) == .orderedSame {
            if item.vendorKey == "deepseek" { return "API 余额" }
            return nil
        }
        if let at = raw.firstIndex(of: "@") {
            return String(raw[..<at])
        }
        return raw
    }

    /// 优先展示未受限/有剩余额度的窗口，避免 0% 占满有限横向空间导致核心额度被挤掉
    private func prioritizedRings(_ rings: [WidgetQuotaRingItem], limit: Int) -> [WidgetQuotaRingItem] {
        guard rings.count > limit else { return rings }
        let active = rings.filter { !$0.isDisabled && $0.percent > 0 }
        let rest = rings.filter { $0.isDisabled || $0.percent == 0 }
        return Array((active + rest).prefix(limit))
    }

    private func compactRingLabel(_ label: String) -> String {
        var text = label
            .replacingOccurrences(of: "Gemini", with: "Gem")
            .replacingOccurrences(of: "Claude/GPT", with: "Cla")
            .replacingOccurrences(of: "Claude", with: "Cla")
            .replacingOccurrences(of: "小时", with: "h")
            .replacingOccurrences(of: "天", with: "d")
            .replacingOccurrences(of: " ", with: "")
        if text.hasPrefix("Gem") && text.count > 3 {
            text = "Gem " + text.dropFirst(3)
        } else if text.hasPrefix("Cla") && text.count > 3 {
            text = "Cla " + text.dropFirst(3)
        }
        return text
    }

    private func compactResetText(_ text: String?) -> String? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        // 例如 "12/06 02:58" -> "12/06"，"03:19" -> "03:19"
        let parts = raw.split(separator: " ")
        if parts.count >= 2, parts[0].contains("/") {
            return String(parts[0])
        }
        return raw
    }

    private func inlineHighlightTag(_ item: WidgetQuotaVendorItem) -> String? {
        guard let bal = item.balanceText else { return nil }
        if bal.contains("今日已签") {
            if let range = bal.range(of: "今日已签[^·]*", options: .regularExpression) {
                return String(bal[range]).trimmingCharacters(in: .whitespaces)
            }
            return "今日已签"
        }
        return nil
    }

    private func primaryMetricText(_ item: WidgetQuotaVendorItem) -> (value: String, unit: String?)? {
        guard let bal = item.balanceText?.trimmingCharacters(in: .whitespacesAndNewlines), !bal.isEmpty else {
            return nil
        }
        if item.vendorKey == "workbuddy", let match = bal.range(of: "固定积分\\s*([0-9]+)", options: .regularExpression) {
            let digits = bal[match].replacingOccurrences(of: "固定积分", with: "").trimmingCharacters(in: .whitespaces)
            return (digits, "积分")
        }
        return (bal, nil)
    }

    private func vendorColor(_ key: String) -> Color {
        switch key {
        case "codex": return .teal
        case "gemini": return .blue
        case "workbuddy": return .green
        case "deepseek": return .indigo
        default: return .blue
        }
    }
}

private struct WidgetQuotaRing: View {
    let percent: Int
    let isDisabled: Bool
    let tint: Color
    var size: CGFloat = 22

    private var clamped: Int { isDisabled ? 0 : max(0, min(100, percent)) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.09), lineWidth: 2.6)
            Circle()
                .trim(from: 0, to: CGFloat(clamped) / 100.0)
                .stroke(isDisabled ? .secondary : (clamped <= 20 ? .orange : tint), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(clamped)")
                .font(.system(size: size >= 30 ? 9.5 : 7.5, weight: .bold).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.88))
        }
        .frame(width: size, height: size)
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
        WidgetCenter.shared.reloadTimelines(ofKind: "OneBoardScheduleWidget")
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
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(1800))))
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
    let kind = "OneBoardScheduleWidget"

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
