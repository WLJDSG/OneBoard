import SwiftUI

struct MouseScrollSettingsView: View {
    @ObservedObject private var service = MouseScrollService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func binding<Value>(_ keyPath: WritableKeyPath<MouseScrollConfiguration, Value>) -> Binding<Value> {
        Binding(get: { service.configuration[keyPath: keyPath] }, set: { value in
            var settings = service.configuration
            settings[keyPath: keyPath] = value
            service.update(settings)
        })
    }

    var body: some View {
        SettingsForm {
            Section {
                Toggle(L10n.tr("启用鼠标滚动调整"), isOn: binding(\.enabled))
                if service.configuration.enabled && service.status != "已启用" && service.status != "已关闭" {
                    HStack {
                        Text(L10n.tr(service.status)).foregroundStyle(.secondary)
                        Spacer()
                        if service.configuration.enabled && !PermissionManager.shared.hasAccessibilityPermission {
                            Button(L10n.tr("辅助功能授权")) { PermissionManager.shared.promptAccessibilityPermission() }
                            Button(L10n.tr("重试")) { service.refresh() }
                        }
                    }
                }
            }
            Section {
                Toggle(L10n.tr("平滑滚动"), isOn: binding(\.smooth))
                Toggle(L10n.tr("反转滚轮方向"), isOn: binding(\.reverse))
            } header: { Text(L10n.tr("滚动效果")) }
            Section {
                parameter("最短步长", detail: "控制每次滚轮输入的最小距离（像素）", value: binding(\.minimumStep), range: 1...100, step: 1)
                parameter("速度增益", detail: "按倍率调整每次滚动距离", value: binding(\.speed), range: 0.1...5, step: 0.1)
                parameter("持续时间", detail: "控制停止滚轮后的缓动时间（秒）", value: binding(\.duration), range: 0.1...2, step: 0.05)
                Button(L10n.tr("恢复默认参数")) {
                    var value = MouseScrollConfiguration()
                    value.enabled = service.configuration.enabled
                    value.smooth = service.configuration.smooth
                    value.reverse = service.configuration.reverse
                    service.update(value)
                }
            } header: { Text(L10n.tr("平滑参数")) }
                .disabled(!service.configuration.smooth)
                .opacity(service.configuration.smooth ? 1 : 0.45)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88), value: service.configuration.enabled)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88), value: service.configuration.smooth)
        .onAppear { service.refresh() }
    }

    private func parameter(_ title: String, detail: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Text(L10n.tr(title)).frame(width: 80, alignment: .leading)
                Spacer(minLength: 20)
                Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ( $0 / step ).rounded() * step }), in: range).frame(maxWidth: 280).accessibilityLabel(L10n.tr(title))
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(step == 1 ? 0 : 2))))
                    .monospacedDigit().frame(width: 48, alignment: .trailing)
                Stepper(L10n.tr(title), value: value, in: range, step: step).labelsHidden()
            }

        }.help(L10n.tr(detail))
    }
}
