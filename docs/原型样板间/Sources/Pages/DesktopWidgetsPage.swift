import SwiftUI
import WidgetKit

/// 对照检查不同设备数量、左右耳电量和账号长度。
struct DesktopWidgetsPage: View {
    @ObservedObject var state: PrototypeState
    @Environment(\.colorScheme) private var scheme

    @State private var family: WidgetFamily
    @State private var deviceCount: Int
    @State private var balanced: Bool

    init(state: PrototypeState) {
        self.state = state
        let args = CommandLine.arguments
        switch args.firstIndex(of: "--widget-size").flatMap({ args.dropFirst($0 + 1).first }) {
        case "small": _family = State(initialValue: .systemSmall)
        case "large": _family = State(initialValue: .systemLarge)
        default: _family = State(initialValue: .systemMedium)
        }
        let count = args.firstIndex(of: "--device-count").flatMap { args.dropFirst($0 + 1).first }.flatMap(Int.init)
        let limit = _family.wrappedValue == .systemSmall ? 2 : (_family.wrappedValue == .systemLarge ? 8 : 4)
        _deviceCount = State(initialValue: min(limit, max(1, count ?? 4)))
        _balanced = State(initialValue: !args.contains("--split-pods"))
    }

    private var devices: [WidgetBatteryDevice] {
        [
            .init(id: "mac", name: "MacBook", kindRaw: "mac", percent: 100, isCharging: true, detailText: nil, sourceLabel: "充电中"),
            .init(id: "phone", name: "iPhone", kindRaw: "iphone", percent: 100, isCharging: false, detailText: nil, sourceLabel: "Wi-Fi"),
            .init(id: "pad", name: "iPad Pro M4", kindRaw: "ipad", percent: 14, isCharging: false, detailText: nil, sourceLabel: "Wi-Fi"),
            .init(id: "pods", name: "AirPods", kindRaw: "airpods", percent: balanced ? 100 : 78, isCharging: false, detailText: nil,
                  sourceLabel: "实时", airPods: .init(left: balanced ? 100 : 92, right: balanced ? 100 : 78, caseLevel: 66)),
            .init(id: "keyboard", name: "Keyboard", kindRaw: "accessory", percent: 56, isCharging: false, detailText: nil, sourceLabel: "实时"),
            .init(id: "mini", name: "iPad mini", kindRaw: "ipad", percent: 76, isCharging: false, detailText: nil, sourceLabel: "Wi-Fi"),
            .init(id: "backup", name: "iPhone SE", kindRaw: "iphone", percent: 18, isCharging: true, detailText: nil, sourceLabel: "USB"),
            .init(id: "buds", name: "耳机", kindRaw: "airpods", percent: 85, isCharging: false, detailText: nil, sourceLabel: "实时"),
        ]
    }

    private var counts: [Int] {
        switch family {
        case .systemSmall: return [1, 2]
        case .systemLarge: return [1, 2, 4, 5, 8]
        default: return [1, 2, 4]
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button { state.showcaseOverlay = "" } label: {
                    Label("日程与状态", systemImage: "chevron.left")
                }
                Spacer()
                SettingsSegmentedPicker(selection: $family, options: [
                    SettingsPickerOption(WidgetFamily.systemSmall, "小"),
                    SettingsPickerOption(WidgetFamily.systemMedium, "中"),
                    SettingsPickerOption(WidgetFamily.systemLarge, "大")
                ], compact: true)
                .onChange(of: family) { _, _ in
                    if !counts.contains(deviceCount) { deviceCount = counts.last ?? 2 }
                }
                Toggle("双耳同电量", isOn: $balanced).toggleStyle(.switch).controlSize(.small)
                SettingsSegmentedPicker(
                    selection: $deviceCount,
                    options: counts.map { SettingsPickerOption($0, "\($0) 台") },
                    compact: true
                )
            }
            .frame(width: 736)
            HStack(spacing: 16) {
                card {
                    AIQuotaWidgetView(snapshot: quotas, family: family)
                }
                card {
                    let snapshot = WidgetBatterySnapshot(devices: Array(devices.prefix(deviceCount)),
                        uptimeText: "2 天 13 小时", updatedAt: Date())
                    DeviceBatteryWidgetView(snapshot: snapshot, family: family)
                }
            }
            .padding(16)
            .background(scheme == .dark ? Color(red: 0.09, green: 0.12, blue: 0.17) :
                            Color(red: 0.79, green: 0.83, blue: 0.89), in: RoundedRectangle(cornerRadius: 32))
        }
        .fixedSize()
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(15)
            .frame(width: family == .systemSmall ? 164 : 344, height: family == .systemLarge ? 344 : 164)
            .background(scheme == .dark ? Color(white: 0.15) : Color(white: 0.985),
                        in: RoundedRectangle(cornerRadius: 31, style: .continuous))
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private var quotas: WidgetQuotaSnapshot {
        func pair(_ label: String, _ short: Int, _ next: String, _ week: Int, _ reset: String) -> [WidgetQuotaRingItem] {
            [
                .init(id: label + "-5h", label: label, percent: short, isDisabled: false, resetText: next, window: "5h"),
                .init(id: label + "-7d", label: label, percent: week, isDisabled: false, resetText: reset, window: "weekly")
            ]
        }
        let time = Calendar.current.date(bySettingHour: 3, minute: 8, second: 0, of: Date()) ?? Date()
        return WidgetQuotaSnapshot(items: [
            .init(id: "open", vendorKey: "codex", vendorTitle: "OpenAI", accountTitle: "studio20261018@example.com",
                  isActive: true, rings: pair("Codex", 82, "06:18", 41, "12/26 02:58"), badgeText: "Plus", balanceText: nil),
            .init(id: "google", vendorKey: "gemini", vendorTitle: "Google", accountTitle: "luna20261018@gmail.com",
                  isActive: true, rings: pair("Gemini Models", 100, "08:07", 100, "12/27 03:07")
                    + pair("Claude and GPT models", 65, "07:10", 18, "12/25 18:20"), badgeText: "Pro", balanceText: nil),
            .init(id: "deepseek", vendorKey: "deepseek", vendorTitle: "DeepSeek", accountTitle: "个人 API",
                  isActive: true, rings: [], badgeText: "可用", balanceText: "2.02 CNY"),
        ], updatedAt: time)
    }
}
