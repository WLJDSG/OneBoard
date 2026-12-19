import SwiftUI
import WidgetKit

private struct DesktopWidgetHeading: View {
    let battery: Bool
    var large = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: battery ? "battery.100percent" : "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(battery ? Color.green : Color.blue)
            Text(battery ? "设备电量" : "供应商额度")
                .font(.system(size: large ? 14 : 13, weight: .semibold))
        }
        .fixedSize()
    }
}

struct DeviceBatteryWidgetView: View {
    let snapshot: WidgetBatterySnapshot
    let family: WidgetFamily

    var body: some View {
        let large = family == .systemLarge
        let devices = snapshot.devices.prefix(large ? 8 : (family == .systemSmall ? 2 : 4))
        let expanded = large && devices.count <= 4
        let columns = expanded || family == .systemSmall ? 2 : 4
        VStack(alignment: .leading, spacing: large ? 12 : 8) {
            HStack {
                DesktopWidgetHeading(battery: true, large: large)
                Spacer(minLength: 0)
                if family != .systemSmall, !snapshot.uptimeText.isEmpty {
                    Text("运行 \(snapshot.uptimeText)")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            if devices.isEmpty {
                Text("打开 OneBoard 同步设备电量")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // 大号超过四台时从两列切换为四列，最后一行仍从第一列开始。
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: expanded ? 10 : 6),
                                         count: columns), spacing: 10) {
                    ForEach(devices) { device in
                        deviceColumn(device, expanded: expanded)
                            .frame(height: large ? 134 : nil)
                            .background(Color.primary.opacity(large ? 0.04 : 0),
                                        in: RoundedRectangle(cornerRadius: expanded ? 19 : 14, style: .continuous))
                    }
                }
                .frame(maxHeight: .infinity, alignment: large ? .top : .center)
            }
        }
        .lineLimit(1)
        .monospacedDigit()
        .padding(2)
    }

    private func deviceColumn(_ device: WidgetBatteryDevice, expanded: Bool) -> some View {
        let pods = device.resolvedAirPods
        let level = pods == nil ? device.percent : pods?.earLevel
        let caption = expanded ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 1))
        return VStack(spacing: 0) {
            gauge(pods == nil ? symbol(for: device.kindRaw) : "airpodspro",
                  level: level, charging: device.isCharging, size: expanded ? 59 : (family == .systemSmall ? 42 : 46))
            Group {
                if let pods, pods.left != pods.right {
                    HStack(spacing: 4) {
                        ear("左", pods.left, expanded)
                        ear("右", pods.right, expanded)
                    }
                    .font(.system(size: expanded ? 14 : 11, weight: .semibold))
                } else {
                    Text(percent(level))
                        .font(.system(size: expanded ? 21 : 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(levelColor(level))
                }
            }
            .frame(height: expanded ? 25 : 19).padding(.top, expanded ? 5 : 4)

            caption {
                Text(compactDeviceName(device.name))
                    .font(.system(size: expanded ? 11.5 : 10.5, weight: .medium))
                HStack(spacing: 2) {
                    if let caseLevel = pods?.caseLevel {
                        Image(systemName: "airpodspro.chargingcase.wireless.fill")
                        Text(percent(caseLevel))
                    } else if pods != nil {
                        Text(device.sourceLabel)
                    } else {
                        if device.isCharging { Image(systemName: "bolt.fill").foregroundStyle(.green) }
                        Text(compactDetailText(device) ?? "")
                    }
                }
                .font(.system(size: expanded ? 10 : 9))
                .foregroundStyle((pods?.caseLevel ?? 100) <= 20 ? Color.orange : .secondary)
                .frame(height: 12)
            }
            .padding(.top, expanded ? 4 : 3)
        }
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
    }

    private func ear(_ label: String, _ value: Int?, _ expanded: Bool) -> some View {
        let reading = expanded ? " " + percent(value) : (value.map { String(max(0, min(100, $0))) } ?? "–")
        return Text(label + reading)
            .foregroundStyle(levelColor(value))
    }

    private func percent(_ value: Int?) -> String {
        value.map { "\(max(0, min(100, $0)))%" } ?? "–"
    }

    private func levelColor(_ value: Int?) -> Color {
        guard let value else { return .secondary }
        return value <= 20 ? .orange : .primary
    }

    private func gauge(_ symbol: String, level: Int?, charging: Bool, size: CGFloat) -> some View {
        let value = max(0, min(100, level ?? 0))
        let color: Color = level == nil ? .secondary : (value <= 20 ? .orange : (value >= 98 || charging ? .green : .blue))
        let expanded = size > 46
        let stroke = StrokeStyle(lineWidth: expanded ? 4 : 3.5, lineCap: .round)
        return ZStack {
            if !expanded { Circle().fill(color.opacity(0.075)) }
            ZStack {
                Circle().stroke(Color.primary.opacity(0.09), style: stroke)
                if value > 0 {
                    Circle().trim(from: 0, to: CGFloat(value) / 100).stroke(color, style: stroke)
                }
            }
            .rotationEffect(.degrees(-90))
            .padding(stroke.lineWidth / 2)
            Image(systemName: symbol)
                .font(.system(size: expanded ? 23 : 17, weight: .medium))
                .symbolRenderingMode(expanded ? .hierarchical : .monochrome)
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

struct AIQuotaWidgetView: View {
    let snapshot: WidgetQuotaSnapshot
    let family: WidgetFamily

    private var displayedItems: [WidgetQuotaVendorItem] {
        let all = snapshot.items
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
        let items = displayedItems
        if family == .systemLarge, !items.isEmpty, items.count <= 3 {
            expandedQuota(items)
                .padding(2).lineLimit(1).monospacedDigit()
        } else {
            compactQuota(items)
        }
    }

    private func compactQuota(_ items: [WidgetQuotaVendorItem]) -> some View {
        let hasPeriods = items.contains { $0.rings.contains { $0.period == "5h" || $0.period == "weekly" } }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                DesktopWidgetHeading(battery: false)
                if family != .systemSmall {
                    Text(updateTime)
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .padding(.leading, 6)
                    Spacer(minLength: 0)
                    if hasPeriods { periodHeader }
                } else {
                    Spacer(minLength: 0)
                }
            }
            if items.isEmpty {
                Text("打开 OneBoard 添加账号")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if family == .systemSmall, let item = items.first {
                smallVendor(item)
            } else {
                ForEach(items) { item in
                    rowSpacing
                    vendor(item)
                    if item.id != items.last?.id {
                        rowSpacing
                        Divider().opacity(0.5)
                    }
                }
            }
        }
        .lineLimit(1)
        .monospacedDigit()
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(2)
    }

    private var rowSpacing: some View {
        Spacer(minLength: 1).frame(maxHeight: family == .systemLarge ? 15 : 9)
    }

    private var updateTime: String {
        snapshot.updatedAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    private func expandedQuota(_ items: [WidgetQuotaVendorItem]) -> some View {
        let showPeriods = items.contains { !$0.rings.isEmpty }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                DesktopWidgetHeading(battery: false, large: true)
                Spacer()
                Text("\(updateTime) 更新").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            .padding(.bottom, 10)
            if showPeriods {
                HStack(spacing: 12) {
                    Text("模型").frame(maxWidth: .infinity, alignment: .leading)
                    Text("5 小时").frame(width: 101, alignment: .leading)
                    Text("7 天").frame(width: 101, alignment: .leading)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary).padding(.bottom, 7)
            }
            ForEach(items) { item in
                let tint = AIVendorBrand.from(presetID: item.vendorKey).tintColor
                Divider().opacity(0.55)
                expandedSpacing
                HStack(spacing: 4) {
                    identity(item, inlineAccount: true)
                    if item.rings.isEmpty { balance(item) }
                }
                ForEach(item.quotaRows.prefix(2)) { row in
                    expandedSpacing
                    HStack(spacing: 12) {
                        Text(row.name.isEmpty ? "Codex" : row.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if row.hasUnknownPeriod {
                            metrics(row)
                        } else {
                            meter(row.short, tint)
                            meter(row.weekly, tint)
                        }
                    }
                }
                if item.id != items.last?.id { expandedSpacing }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var expandedSpacing: some View {
        Spacer(minLength: 2).frame(maxHeight: 18)
    }

    private func meter(_ ring: WidgetQuotaRingItem?, _ tint: Color) -> some View {
        let value = ring.map { $0.isDisabled ? 0 : max(0, min(100, $0.percent)) }
        let low = (value ?? 100) <= 20
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.map { "\($0)%" } ?? "–")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(low ? Color.orange : .primary)
                Spacer(minLength: 0)
                Text(ring?.resetText ?? "")
                    .font(.system(size: 9.5)).foregroundStyle(.secondary).minimumScaleFactor(0.8)
            }
            Capsule().fill(Color.primary.opacity(0.08)).frame(height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(low ? .orange : tint).frame(width: 101 * CGFloat(value ?? 0) / 100)
                }
        }
        .frame(width: 101)
    }

    private var periodHeader: some View {
        HStack(spacing: 0) {
            ForEach(["5 小时", "7 天"], id: \.self) { label in
                Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: columnWidth)
            }
        }
    }

    private var columnWidth: CGFloat { family == .systemSmall ? 37 : 78 }

    @ViewBuilder
    private func vendor(_ item: WidgetQuotaVendorItem) -> some View {
        let rows = item.quotaRows
        if item.vendorKey == "codex" {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    identity(item, inlineAccount: false)
                    account(item)
                }
                if let row = rows.first {
                    metrics(row)
                }
            }
        } else if rows.isEmpty {
            HStack(spacing: 4) {
                identity(item, inlineAccount: true)
                balance(item)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                identity(item, inlineAccount: true)
                ForEach(rows.prefix(2)) { row in
                    HStack(spacing: 0) {
                        Text(row.name).font(.system(size: 10.5, weight: .medium)).padding(.leading, 21)
                        Spacer(minLength: 0)
                        metrics(row)
                    }
                    .frame(height: family == .systemLarge ? 32 : 17)
                }
            }
        }
    }

    private func identity(_ item: WidgetQuotaVendorItem, inlineAccount: Bool) -> some View {
        let brand = AIVendorBrand.from(presetID: item.vendorKey)
        let large = family == .systemLarge
        return HStack(spacing: 6) {
            HStack(spacing: 4) {
                AIVendorBrandIcon(brand: brand, size: large ? 20 : 17)
                Text(item.vendorTitle).font(.system(size: large ? 13 : 11.5, weight: .semibold))
            }
            .fixedSize()
            if let tag = item.badgeText, !tag.isEmpty, item.vendorKey != "deepseek" {
                Text(tag).font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(brand.tintColor)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(brand.tintColor.opacity(0.12), in: Capsule())
                    .frame(maxWidth: 55, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if inlineAccount { account(item) }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func account(_ item: WidgetQuotaVendorItem) -> some View {
        if let label = item.accountLabel {
            Text(label).font(.system(size: family == .systemLarge ? 10.5 : 10)).foregroundStyle(.secondary)
                .minimumScaleFactor(0.9).truncationMode(.middle)
        }
    }

    @ViewBuilder
    private func metrics(_ row: WidgetQuotaRow) -> some View {
        if row.hasUnknownPeriod {
            // 旧插件未提供周期，读数和重置时间作为一组展示，不拆到指定周期列。
            HStack(spacing: 5) {
                ForEach(row.values.prefix(2)) { value in
                    metric(value)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            metric(row.short).frame(width: columnWidth)
            metric(row.weekly).frame(width: columnWidth)
        }
    }

    @ViewBuilder
    private func metric(_ ring: WidgetQuotaRingItem?) -> some View {
        if let ring {
            let value = ring.isDisabled ? 0 : max(0, min(100, ring.percent))
            let layout = family == .systemLarge ? AnyLayout(VStackLayout(spacing: 1)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                Text("\(value)%").font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(value <= 20 ? Color.orange : .primary)
                    .frame(width: 36, alignment: family == .systemLarge ? .center : .trailing)
                if family == .systemLarge {
                    Text(ring.resetText ?? "").font(.system(size: 10)).foregroundStyle(.secondary)
                } else if family != .systemSmall {
                    let reset = ring.resetText ?? ""
                    Text(reset.split(separator: " ").first.map(String.init) ?? "")
                        .font(.system(size: 9.5)).foregroundStyle(.secondary)
                        .frame(width: 29, alignment: .leading)
                        .accessibilityLabel(reset)
                }
            }
        } else {
            Text("–").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func balance(_ item: WidgetQuotaVendorItem) -> some View {
        if let text = item.balanceText, !text.isEmpty {
            let parts = text.split(separator: " ")
            if parts.count == 2, Double(parts[0]) != nil {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(parts[0]).font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text(parts[1]).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
                .layoutPriority(1)
            } else {
                Text(text).font(.system(size: 11, weight: .medium)).minimumScaleFactor(0.85)
            }
        }
    }

    private func smallPeriod(_ label: String, _ value: WidgetQuotaRingItem?) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            metric(value)
        }
        .frame(maxWidth: .infinity)
    }

    private func smallVendor(_ item: WidgetQuotaVendorItem) -> some View {
        let rows = item.quotaRows
        return VStack(alignment: .leading, spacing: 3) {
            identity(item, inlineAccount: false)
            account(item)
            if rows.isEmpty {
                balance(item)
            } else if item.vendorKey == "codex", let row = rows.first, !row.hasUnknownPeriod {
                HStack(spacing: 0) {
                    smallPeriod("5 小时", row.short)
                    smallPeriod("7 天", row.weekly)
                }
                .padding(.top, 6)
            } else {
                if !rows.contains(where: \.hasUnknownPeriod) {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        periodHeader
                    }
                }
                ForEach(rows.prefix(2)) { row in
                    HStack(spacing: 0) {
                        Text(row.name).font(.system(size: 9)).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        metrics(row)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }
}
