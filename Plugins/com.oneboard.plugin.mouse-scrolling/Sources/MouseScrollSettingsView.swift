import SwiftUI

/// 可复用的鼠标滚动配置卡片，供宿主「启动与交互」设置页通过 `PluginSlotHostView` 嵌入展示。
public struct MouseScrollSettingsCard: View {
    public init() {}
    @ObservedObject private var service = MouseScrollService.shared
    @State private var showAdvanced = false
    @State private var pendingEnableAfterAuth = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func binding<Value>(_ keyPath: WritableKeyPath<MouseScrollConfiguration, Value>) -> Binding<Value> {
        Binding(get: { service.configuration[keyPath: keyPath] }, set: { value in
            var settings = service.configuration
            settings[keyPath: keyPath] = value
            service.update(settings)
        })
    }

    private enum ScrollPreset: String, CaseIterable {
        case gentle, standard, responsive

        var title: String {
            switch self {
            case .gentle: return "柔和"
            case .standard: return "标准"
            case .responsive: return "跟手"
            }
        }

        var values: (step: Double, speed: Double, duration: Double) {
            switch self {
            case .gentle: return (18, 0.85, 0.45)
            case .standard: return (25, 1.0, 0.35)
            case .responsive: return (36, 1.45, 0.22)
            }
        }
    }

    private var currentPreset: ScrollPreset? {
        let cfg = service.configuration
        return ScrollPreset.allCases.first { preset in
            let v = preset.values
            return abs(cfg.minimumStep - v.step) < 0.5
                && abs(cfg.speed - v.speed) < 0.06
                && abs(cfg.duration - v.duration) < 0.03
        }
    }

    private func applyPreset(_ preset: ScrollPreset) {
        let v = preset.values
        var settings = service.configuration
        settings.minimumStep = v.step
        settings.speed = v.speed
        settings.duration = v.duration
        service.update(settings)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PluginHostBridge.localize("鼠标滚动"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            PluginSettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(PluginHostBridge.localize("启用鼠标滚动调整"), isOn: Binding(
                        get: { service.configuration.enabled },
                        set: { next in
                            if next {
                                if PluginHostBridge.hasAccessibilityPermission() {
                                    pendingEnableAfterAuth = false
                                    var settings = service.configuration
                                    settings.enabled = true
                                    service.update(settings)
                                } else {
                                    pendingEnableAfterAuth = true
                                    PluginHostBridge.promptAccessibilityPermission()
                                }
                            } else {
                                pendingEnableAfterAuth = false
                                var settings = service.configuration
                                settings.enabled = false
                                service.update(settings)
                            }
                        }
                    ))

                    if service.configuration.enabled && service.status != "已启用" && service.status != "已关闭" {
                        HStack {
                            Text(PluginHostBridge.localize(service.status))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if service.configuration.enabled && !PluginHostBridge.hasAccessibilityPermission() {
                                Button(PluginHostBridge.localize("辅助功能授权")) {
                                    PluginHostBridge.promptAccessibilityPermission()
                                }
                                .buttonStyle(PluginActionStyle())
                                Button(PluginHostBridge.localize("重试")) {
                                    service.refresh()
                                }
                                .buttonStyle(PluginActionStyle())
                            }
                        }
                    }

                    if service.configuration.enabled {
                        Divider()
                        Toggle(PluginHostBridge.localize("平滑滚动"), isOn: binding(\.smooth))
                        Toggle(PluginHostBridge.localize("反转滚轮方向"), isOn: binding(\.reverse))

                        if service.configuration.smooth {
                            HStack {
                                Text(PluginHostBridge.localize("手感预设"))
                                    .font(.system(size: 13))
                                Spacer()
                                HStack(spacing: 4) {
                                    ForEach(ScrollPreset.allCases, id: \.self) { preset in
                                        let selected = currentPreset == preset
                                        Button(PluginHostBridge.localize(preset.title)) {
                                            applyPreset(preset)
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? PluginPalette.accent : .secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            selected ? PluginPalette.accent.opacity(0.12) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                    }
                                }
                                .padding(3)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }

                            DisclosureGroup(PluginHostBridge.localize("高级参数"), isExpanded: $showAdvanced) {
                                VStack(spacing: 10) {
                                    parameter("最短步长", detail: "控制每次滚轮输入的最小距离（像素）", value: binding(\.minimumStep), range: 1...100, step: 1, unit: "px")
                                    parameter("速度增益", detail: "按倍率调整每次滚动距离", value: binding(\.speed), range: 0.1...5, step: 0.1, unit: "x")
                                    parameter("持续时间", detail: "控制停止滚轮后的缓动时间（秒）", value: binding(\.duration), range: 0.1...2, step: 0.05, unit: "s")
                                    HStack {
                                        Spacer()
                                        Button(PluginHostBridge.localize("恢复默认参数")) {
                                            var value = MouseScrollConfiguration()
                                            value.enabled = service.configuration.enabled
                                            value.smooth = service.configuration.smooth
                                            value.reverse = service.configuration.reverse
                                            service.update(value)
                                        }
                                        .buttonStyle(PluginActionStyle())
                                        .controlSize(.small)
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88), value: service.configuration.enabled)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88), value: service.configuration.smooth)
        .onAppear { service.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            service.refresh()
            if pendingEnableAfterAuth && PluginHostBridge.hasAccessibilityPermission() {
                pendingEnableAfterAuth = false
                var settings = service.configuration
                settings.enabled = true
                service.update(settings)
            }
        }
    }

    private func parameter(_ title: String, detail: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        HStack(spacing: 12) {
            Text(PluginHostBridge.localize(title))
                .font(.system(size: 12))
                .frame(width: 68, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range)
                .accessibilityLabel(PluginHostBridge.localize(title))
            Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(step == 1 ? 0 : 2)))) \(unit)")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .trailing)
        }
        .help(PluginHostBridge.localize(detail))
    }
}
