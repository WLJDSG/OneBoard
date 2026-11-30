import SwiftUI

@MainActor
final class MacStatusWindowManager {
    static let shared = MacStatusWindowManager()
    let card = HoverCardController(title: L10n.tr("Mac 状态"), size: CGSize(width: 400, height: 660)) { AnyView(MacStatusView()) }
}

struct MacStatusView: View {
    @ObservedObject private var model = MacStatusModel.shared
    @ObservedObject private var batteryMonitor = DeviceBatteryMonitor.shared
    private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .memory) }
    // 磁盘使用十进制容量；内存保留二进制格式。
    static func diskBytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }

    var body: some View {
        VStack(spacing: 0) {
            FeaturePanelHeader(title: L10n.tr("Mac 状态"), subtitle: "", icon: "desktopcomputer") {
                Label(L10n.tr("实时"), systemImage: "circle.fill").font(.system(size: 11)).foregroundStyle(.green)
            }
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(L10n.tr("实时网速")).font(.headline); Spacer(); Text(L10n.tr("近 60 次采样")).font(.caption).foregroundStyle(.secondary) }
                    HStack {
                        Label(bytes(Int64(model.upload)) + "/s", systemImage: "arrow.up").foregroundStyle(.orange)
                        Spacer()
                        Label(bytes(Int64(model.download)) + "/s", systemImage: "arrow.down").foregroundStyle(FeaturePalette.accent)
                    }.font(.system(size: 17, weight: .semibold)).monospacedDigit()
                    GeometryReader { geometry in
                        let maximum = max(1024, model.history.flatMap { [$0.0, $0.1] }.max() ?? 1024)
                        ForEach(0..<2) { line in
                            Path { path in
                                for (index, sample) in model.history.enumerated() {
                                    let point = CGPoint(x: CGFloat(index) / 59 * geometry.size.width, y: geometry.size.height * (1 - (line == 0 ? sample.0 : sample.1) / maximum))
                                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                                }
                            }.stroke(line == 0 ? Color.orange : FeaturePalette.accent, lineWidth: 2)
                        }
                    }.frame(height: 40)
                    Divider()
                    Text(L10n.tr("应用与进程网络用量")).font(.system(size: 12, weight: .semibold))
                    ForEach(Array(model.apps.prefix(3))) { app in
                        HStack {
                            Image(nsImage: appIcon(app)).resizable().frame(width: 20, height: 20)
                            Text(app.name).lineLimit(1); Spacer(); Text(bytes(Int64(app.total))).monospacedDigit()
                        }.font(.system(size: 12))
                    }
                    if model.apps.isEmpty { Text(L10n.tr("等待应用产生网络流量")).font(.caption).foregroundStyle(.secondary) }
                    Text(model.networkStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                }.padding(12).featureCardStyle()

                HStack(spacing: 8) {
                    metric("CPU", value: "\(Int(model.cpu * 100))%", progress: model.cpu, color: FeaturePalette.accent)
                    metric(L10n.tr("内存"), value: "\(Int(model.memory * 100))%", progress: model.memory, color: .teal)
                    metric(L10n.tr("温控"), value: model.thermal, progress: nil, color: .green)
                }

                Button { openStorage() } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Label("Macintosh HD", systemImage: "internaldrive"); Spacer(); Text(Self.diskBytes(model.freeDisk) + " " + model.diskLabel).foregroundStyle(FeaturePalette.accent) }.font(.system(size: 12, weight: .semibold))
                        coloredProgress(model.totalDisk > 0 ? Double(model.totalDisk - model.freeDisk) / Double(model.totalDisk) : 0, color: FeaturePalette.accent)
                        Text(L10n.format("总容量 %@ · 内存 %@ / %@", String(describing: Self.diskBytes(model.totalDisk)), String(describing: bytes(Int64(model.usedMemory))), String(describing: bytes(Int64(ProcessInfo.processInfo.physicalMemory))))).font(.system(size: 11)).foregroundStyle(.secondary)
                    }.padding(12)
                }.buttonStyle(StatusTileStyle()).help(model.diskLabel == "可用" ? L10n.tr("可用空间包含系统预计可清理空间；点击打开系统存储空间设置") : L10n.tr("暂无法获取系统可用容量，显示不含可清理空间的空闲容量；点击打开系统存储空间设置"))

                devicesBatteryCard
                Spacer(minLength: 0)
            }.padding(.horizontal, InterfaceMetrics.panelInset).padding(.bottom, InterfaceMetrics.panelInset)
        }.frame(width: 400, height: 660)
            .featurePanelStyle()
            .task {
                model.start()
                batteryMonitor.start()
            }
    }

    private var devicesBatteryCard: some View {
        let visibleDevices = Array(batteryMonitor.devices.prefix(4))
        let columns = visibleDevices.count <= 1
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.tr("设备电量"), systemImage: "battery.100percent")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(L10n.tr("运行 ") + MacStatusModel.uptimeText(ProcessInfo.processInfo.systemUptime))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if visibleDevices.isEmpty {
                Text(model.battery)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(visibleDevices) { device in
                        deviceTile(device)
                    }
                }
            }
        }
        .padding(12)
        .featureCardStyle()
    }

    private func deviceTile(_ device: DeviceBatterySnapshot) -> some View {
        let stale = device.isStale()
        let barColor: Color = device.isCharging ? .green : (device.level <= 20 ? .orange : FeaturePalette.accent)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: device.kind.symbolName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(stale ? Color.secondary : barColor)
                Text(device.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if device.isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(.green)
                        .help(L10n.tr("正在充电"))
                        .accessibilityLabel(L10n.tr("正在充电"))
                }
                Text("\(device.level)%")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(stale ? Color.secondary : (device.level <= 20 && !device.isCharging ? Color.orange : Color.primary))
            }
            coloredProgress(Double(device.level) / 100.0, color: stale ? Color.secondary.opacity(0.45) : barColor)
            if let airPods = device.airPods, !airPods.summaryText.isEmpty {
                Text(airPods.summaryText)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if device.source == .iCloud || device.source == .usb || device.source == .wifi {
                Text(device.freshnessLabel())
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .opacity(stale ? 0.55 : 1)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
    }

    private func appIcon(_ app: AppNetworkUsage) -> NSImage {
        let pid = app.id.split(separator: ".").last.flatMap { Int32($0) }
        return pid.flatMap { NSRunningApplication(processIdentifier: $0)?.icon }
            ?? NSImage(systemSymbolName: "app", accessibilityDescription: app.name)!
    }
    private func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
    private func openStorage() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") else { return }
        NSWorkspace.shared.open(url)
    }
    private func coloredProgress(_ value: Double, color: Color) -> some View {
        GeometryReader { geometry in
            Capsule().fill(Color.primary.opacity(0.08))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: geometry.size.width * min(1, max(0, value)))
                }
        }.frame(height: 5)
    }
    private func metric(_ title: String, value: String, progress: Double?, color: Color) -> some View {
        Button { openActivityMonitor() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: title == "CPU" ? "cpu" : title == L10n.tr("内存") ? "memorychip" : "thermometer.medium").font(.caption).foregroundStyle(color)
                Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                if let progress { coloredProgress(progress, color: color) }
                else { Text(L10n.tr("系统状态")).font(.system(size: 11)).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 58).padding(10)
        }.buttonStyle(StatusTileStyle()).help(L10n.tr("打开活动监视器"))
    }
}

private struct StatusTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration)
    }
    private struct Tile: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .contentShape(RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
                .background(hovered ? FeaturePalette.hover : FeaturePalette.surface, in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius).stroke(hovered ? FeaturePalette.accent.opacity(0.35) : FeaturePalette.border))
                .opacity(configuration.isPressed ? 0.75 : 1)
                .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
                .onHover { hovered = $0 }
        }
    }
}
