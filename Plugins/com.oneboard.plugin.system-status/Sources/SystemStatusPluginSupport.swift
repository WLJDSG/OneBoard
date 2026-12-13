import AppKit
import Foundation
import OSLog
import SwiftUI

enum L10n {
    static func tr(_ key: String) -> String {
        PluginHostBridge.localize(key)
    }

    static func format(_ key: String, _ args: String...) -> String {
        var result = tr(key)
        for arg in args {
            if let range = result.range(of: "%@") {
                result.replaceSubrange(range, with: arg)
            }
        }
        return result
    }
}

enum AppLogger {
    static let systemStatus = Logger(subsystem: "com.oneboard.mac", category: "SystemStatus")
    static let shared = systemStatus
}

enum Constants {
    enum UserDefaultsKeys {
        static let macStatusShowInMenuBar = "macStatus.showInMenuBar"
        static let deviceBatteryUSBWiFiEnabled = "device_battery_usb_wifi_enabled"
        static let deviceBatteryLowAlertEnabled = "device_battery_low_alert_enabled"
        static let deviceBatteryLowAlertThreshold = "device_battery_low_alert_threshold"
        static let deviceBatteryCachedDevices = "device_battery_cached_devices"
        static let iCloudSyncEnabled = "icloud_sync_enabled"
        static let notificationPermissionEnabled = "notification_permission_enabled"
    }
}

typealias FeaturePalette = PluginPalette
typealias SettingsPalette = PluginPalette
typealias InterfaceMetrics = PluginMetrics
typealias SettingsPickerOption = PluginPickerOption
typealias SettingsSegmentedPicker = PluginSegmentedPicker
typealias SettingsActionStyle = PluginActionStyle
typealias SettingsBackdrop = PluginBackdrop
typealias SettingsForm = PluginSettingsForm
typealias SettingsSectionCard = PluginSectionCard

struct ProcessRunnerResult: Sendable {
    let exitCode: Int32
    let stdoutData: Data
    let stderrData: Data
    var timedOut: Bool { exitCode == -1 }
    var stdoutString: String { String(data: stdoutData, encoding: .utf8) ?? "" }
    var stderrString: String { String(data: stderrData, encoding: .utf8) ?? "" }
}

enum ProcessRunner {
    static func run(executablePath: String, arguments: [String] = [], timeout: TimeInterval = 10) -> ProcessRunnerResult {
        let res = PluginProcessRunner.run(executablePath: executablePath, arguments: arguments, timeout: timeout)
        return ProcessRunnerResult(exitCode: res.exitCode, stdoutData: res.stdoutData, stderrData: res.stderrData)
    }
}

enum FolderAccessKind {
    case iCloud
}

struct FolderAccessToken {
    let url: URL
}

struct FolderAccessStore {
    private static let bookmarkKey = "icloud_folder_bookmark"

    func hasRecord(_ kind: FolderAccessKind) -> Bool {
        UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil
    }

    func resolve(_ kind: FolderAccessKind) throws -> FolderAccessToken {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else {
            throw NSError(domain: "FolderAccessStore", code: -1)
        }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        _ = url.startAccessingSecurityScopedResource()
        return FolderAccessToken(url: url)
    }
}

enum ICloudBackupStore {
    static func resolvedBackupDirectory(from root: URL) -> URL {
        root.appendingPathComponent("OneBoardBackup", isDirectory: true)
    }
}

private struct PluginWidgetAirPodsBattery: Codable {
    let left: Int?
    let right: Int?
    let caseLevel: Int?
}

private struct PluginWidgetBatteryDevice: Codable {
    let id: String
    let name: String
    let kindRaw: String
    let percent: Int
    let isCharging: Bool
    let detailText: String?
    let sourceLabel: String
    let airPods: PluginWidgetAirPodsBattery?
}

private struct PluginWidgetBatterySnapshot: Codable {
    let devices: [PluginWidgetBatteryDevice]
    let uptimeText: String
    let updatedAt: Date
}

enum SystemStatusWidgetPublisher {
    @MainActor
    static func publishBattery(from devices: [DeviceBatterySnapshot]) {
        let sorted = devices.sorted {
            if $0.kind.sortPriority != $1.kind.sortPriority {
                return $0.kind.sortPriority < $1.kind.sortPriority
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let items = sorted.map { device in
            PluginWidgetBatteryDevice(
                id: device.id,
                name: device.name,
                kindRaw: device.kind.rawValue,
                percent: device.level,
                isCharging: device.isCharging,
                detailText: device.airPods?.summaryText ?? (device.source == .localMac ? nil : device.freshnessLabel()),
                sourceLabel: device.freshnessLabel(),
                airPods: device.airPods.map {
                    PluginWidgetAirPodsBattery(left: $0.left, right: $0.right, caseLevel: $0.caseLevel)
                }
            )
        }
        let snapshot = PluginWidgetBatterySnapshot(
            devices: items,
            uptimeText: MacStatusModel.uptimeText(ProcessInfo.processInfo.systemUptime),
            updatedAt: Date()
        )
        PluginAppGroupStore.writeJSON(snapshot, fileName: "widget_battery_snapshot.json", reloadWidgets: true)
    }
}
