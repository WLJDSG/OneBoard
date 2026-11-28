import AppKit
import SwiftUI

struct MacStatusSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.macStatusShowInMenuBar) private var showInMenuBar = true
    @AppStorage("macStatus.menuMode") private var mode = "network"
    @AppStorage(Constants.UserDefaultsKeys.deviceBatteryUSBWiFiEnabled) private var usbWiFiEnabled = true
    @AppStorage(Constants.UserDefaultsKeys.deviceBatteryLowAlertEnabled) private var lowAlertEnabled = false
    @AppStorage(Constants.UserDefaultsKeys.deviceBatteryLowAlertThreshold) private var lowAlertThreshold = 20
    @ObservedObject private var batteryMonitor = DeviceBatteryMonitor.shared
    @State private var showingShortcutsGuide = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsForm {
            Section {
                Toggle(L10n.tr("在菜单栏显示 Mac 状态"), isOn: $showInMenuBar)
                SettingsSegmentedPicker(
                    title: L10n.tr("菜单栏显示"),
                    selection: $mode,
                    options: [
                        SettingsPickerOption("network", L10n.tr("上传 / 下载速度")),
                        SettingsPickerOption("cpu", L10n.tr("CPU 使用率")),
                        SettingsPickerOption("memory", L10n.tr("内存使用率")),
                    ]
                )
                HStack {
                    Text(L10n.tr("菜单栏预览"))
                    Spacer()
                    Image(nsImage: previewImage)
                        .renderingMode(.template)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        .opacity(showInMenuBar ? 1 : 0.4)
                        .id(mode)
                        .transition(reduceMotion ? .identity : .opacity)
                }
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.85), value: mode)
                .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: showInMenuBar)
            }

            Section {
                Toggle(L10n.tr("USB / Wi-Fi 读取已配对 iPhone / iPad"), isOn: $usbWiFiEnabled)
                Toggle(L10n.tr("低电量提醒通知"), isOn: Binding(
                    get: { lowAlertEnabled },
                    set: { newValue in
                        if newValue {
                            lowAlertEnabled = true
                            if !PermissionManager.shared.hasNotificationPermissionSyncFallback {
                                SystemCapabilityViewModel.shared.setNotificationEnabled(true)
                            }
                        } else {
                            lowAlertEnabled = false
                        }
                    }
                ))
                if lowAlertEnabled {
                    SettingsSegmentedPicker(
                        title: L10n.tr("提醒阈值"),
                        selection: $lowAlertThreshold,
                        options: [
                            SettingsPickerOption(15, "15%"),
                            SettingsPickerOption(20, "20%"),
                            SettingsPickerOption(30, "30%"),
                        ]
                    )
                }
                Button(L10n.tr("配置 iPhone / iPad 快捷指令同步…")) {
                    showingShortcutsGuide = true
                    Task { await batteryMonitor.refreshNow() }
                }
            } header: {
                Text(L10n.tr("多设备电量"))
            }
        }
        .onAppear {
            if mode == "icon" { mode = "network" }
            if lowAlertThreshold <= 0 { lowAlertThreshold = 20 }
            batteryMonitor.start()
        }
        .onChange(of: showInMenuBar) { _, _ in MenuBarManager.shared.updateMacStatusItemVisibility() }
        .onChange(of: usbWiFiEnabled) { _, _ in
            Task { await batteryMonitor.refreshNow() }
        }
        .sheet(isPresented: $showingShortcutsGuide) {
            DeviceBatteryShortcutsGuideSheet()
        }
    }

    private var previewImage: NSImage {
        switch mode {
        case "cpu":
            return MenuBarManager.macStatusMetricImage(symbolName: "cpu", text: "24%", reservedTemplate: "100%")
        case "memory":
            return MenuBarManager.macStatusMetricImage(symbolName: "memorychip", text: "58%", reservedTemplate: "100%")
        default:
            return MenuBarManager.networkImage(upload: 128_000, download: 2_400_000)
        }
    }
}

private struct DeviceBatteryShortcutsGuideSheet: View {
    @ObservedObject private var batteryMonitor = DeviceBatteryMonitor.shared
    @ObservedObject private var cloudSync = CloudSyncViewModel.shared
    @Environment(\.dismiss) private var dismiss
    @State private var copiedTemplate = false

    private let jsonTemplate = """
    {
      "name": "iPhone",
      "kind": "iphone",
      "level": 85,
      "isCharging": false
    }
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L10n.tr("配置 iPhone / iPad 快捷指令同步…"))
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }
                    .buttonStyle(SettingsActionStyle())
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr("同步目录"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(syncFolderLabel)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("配置方法（Apple 快捷指令自动化）"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("1. iPhone / iPad 打开「快捷指令 → 自动化 → 新建」，触发条件选择「充电器连接/断开」或「电池电量」。\n2. 添加操作「获取电池电量」并构造下方 JSON（替换 level 与 isCharging）。\n3. 添加「存储文件」保存为同步目录中的 iphone.json / ipad.json（开启覆盖现有文件）。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)

                HStack {
                    Button(copiedTemplate ? L10n.tr("已复制模板") : L10n.tr("复制 JSON 模板")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(jsonTemplate, forType: .string)
                        copiedTemplate = true
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    Spacer()
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("已发现设备"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                if batteryMonitor.devices.isEmpty {
                    Text(L10n.tr("暂未发现设备"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(batteryMonitor.devices) { device in
                        HStack(spacing: 8) {
                            Image(systemName: device.kind.symbolName)
                                .foregroundStyle(SettingsPalette.accent)
                            Text(device.name)
                            Spacer()
                            Text(device.freshnessLabel())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(device.level)%")
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle()
        }
        .padding(22)
        .frame(width: 520)
        .background(SettingsBackdrop())
    }

    private var syncFolderLabel: String {
        if let path = cloudSync.backupFolderDisplayPath {
            return "\(path) / devices"
        }
        return L10n.tr("请先在“iCloud 同步”中选择备份文件夹")
    }
}

private extension PermissionManager {
    var hasNotificationPermissionSyncFallback: Bool {
        UserDefaults.standard.bool(forKey: Constants.UserDefaultsKeys.notificationPermissionEnabled)
    }
}
