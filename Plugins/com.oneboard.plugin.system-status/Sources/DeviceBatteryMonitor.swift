import Foundation
import UserNotifications

/// 维护每台设备的低电量通知冷却状态（进入阈值仅提醒一次，充电或回升 5% 后重置）。
struct LowBatteryAlertTracker: Sendable {
    private var alertedKeys: Set<String> = []

    mutating func devicesToNotify(
        from snapshots: [DeviceBatterySnapshot],
        enabled: Bool,
        threshold: Int,
        now: Date = Date()
    ) -> [DeviceBatterySnapshot] {
        guard enabled else {
            alertedKeys.removeAll()
            return []
        }

        var triggered: [DeviceBatterySnapshot] = []
        for device in snapshots {
            let key = "\(device.kind.rawValue):\(device.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
            if device.isCharging || device.level >= threshold + 5 {
                alertedKeys.remove(key)
                continue
            }
            if !device.isStale(relativeTo: now),
               device.level <= threshold,
               alertedKeys.insert(key).inserted {
                triggered.append(device)
            }
        }
        return triggered
    }
}

@MainActor
final class DeviceBatteryMonitor: ObservableObject {
    static let shared = DeviceBatteryMonitor()

    nonisolated static let usbDirectRetention: TimeInterval = 5 * 60
    nonisolated static let wifiDirectRetention: TimeInterval = 30 * 60
    nonisolated static let bluetoothRetention: TimeInterval = 30 * 60
    nonisolated static let cloudRetention: TimeInterval = 24 * 3600

    @Published private(set) var devices: [DeviceBatterySnapshot] = []

    private var pollingTask: Task<Void, Never>?
    private var isRefreshing = false
    private var alertTracker = LowBatteryAlertTracker()

    private init() {
        let cached = Self.loadCachedDirectDevices()
        devices = Self.mergeDevices(MacLocalBatteryCollector.collect(), previous: cached)
    }

    func start() {
        guard pollingTask == nil else { return }
        if UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.deviceBatteryUSBWiFiEnabled) as? Bool ?? true {
            MobileDeviceBatteryCollector.startDiscovery {
                Task { @MainActor in
                    await DeviceBatteryMonitor.shared.refreshNow()
                }
            }
        }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshNow()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refreshNow() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let defaults = UserDefaults.standard
        let usbWiFiEnabled = defaults.object(forKey: Constants.UserDefaultsKeys.deviceBatteryUSBWiFiEnabled) as? Bool ?? true
        let alertEnabled = defaults.bool(forKey: Constants.UserDefaultsKeys.deviceBatteryLowAlertEnabled)
        let rawThreshold = defaults.integer(forKey: Constants.UserDefaultsKeys.deviceBatteryLowAlertThreshold)
        let threshold = rawThreshold > 0 ? rawThreshold : 20
        let shouldSyncICloud = defaults.bool(forKey: Constants.UserDefaultsKeys.iCloudSyncEnabled)
            && FolderAccessStore().hasRecord(.iCloud)

        if usbWiFiEnabled {
            MobileDeviceBatteryCollector.startDiscovery {
                Task { @MainActor in
                    await DeviceBatteryMonitor.shared.refreshNow()
                }
            }
        }

        let currentDevices = devices
        let merged = await Task.detached(priority: .utility) { () -> [DeviceBatterySnapshot] in
            let now = Date()
            var collected: [DeviceBatterySnapshot] = []
            let localMac = MacLocalBatteryCollector.collect(now: now)
            collected.append(contentsOf: localMac)
            collected.append(contentsOf: BluetoothBatteryCollector.collect(now: now))
            if usbWiFiEnabled {
                collected.append(contentsOf: MobileDeviceBatteryCollector.collect(now: now))
            }
            if FolderAccessStore().hasRecord(.iCloud),
               let access = try? FolderAccessStore().resolve(.iCloud) {
                withExtendedLifetime(access) {
                    let backupRoot = ICloudBackupStore.resolvedBackupDirectory(from: access.url)
                    if shouldSyncICloud, let macSnapshot = localMac.first {
                        ICloudDeviceBatteryCollector.publishLocalMac(macSnapshot, to: backupRoot)
                    }
                    collected.append(contentsOf: ICloudDeviceBatteryCollector.loadRemoteDevices(
                        from: backupRoot,
                        localMacName: localMac.first?.name
                    ))
                }
            }
            return Self.mergeDevices(collected, previous: currentDevices, now: now)
        }.value

        devices = merged
        if NSClassFromString("XCTestCase") == nil {
            Self.saveCachedDirectDevices(merged)
            SystemStatusWidgetPublisher.publishBattery(from: merged)
        }

        let alerts = alertTracker.devicesToNotify(from: merged, enabled: alertEnabled, threshold: threshold)
        for device in alerts {
            sendLowBatteryNotification(for: device)
        }
    }

    nonisolated static func loadCachedDirectDevices(
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> [DeviceBatterySnapshot] {
        guard let data = defaults.data(forKey: Constants.UserDefaultsKeys.deviceBatteryCachedDevices) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([DeviceBatterySnapshot].self, from: data) else {
            return []
        }
        return decoded.filter { snapshot in
            switch snapshot.source {
            case .usb:
                return now.timeIntervalSince(snapshot.updatedAt) <= Self.usbDirectRetention
            case .wifi:
                return now.timeIntervalSince(snapshot.updatedAt) <= Self.wifiDirectRetention
            case .bluetooth:
                return now.timeIntervalSince(snapshot.updatedAt) <= Self.bluetoothRetention
            case .localMac, .iCloud:
                return false
            }
        }
    }

    nonisolated static func saveCachedDirectDevices(
        _ snapshots: [DeviceBatterySnapshot],
        defaults: UserDefaults = .standard
    ) {
        let directOnly = snapshots.filter {
            $0.source == .usb || $0.source == .wifi || $0.source == .bluetooth
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(directOnly) {
            defaults.set(data, forKey: Constants.UserDefaultsKeys.deviceBatteryCachedDevices)
        }
    }

    /// 按设备类型与归一化名称合并多个来源的快照，实时/直连来源优先于 iCloud 缓存；
    /// 对短暂轮询缺失的直连设备保留上一次快照，避免 iPad/iPhone 等 Wi-Fi 设备休眠/锁屏时卡片闪烁。
    /// 保留值会按 `updatedAt` 计算新鲜度并由界面降级标注，不能当作实时数据。
    nonisolated static func mergeDevices(
        _ snapshots: [DeviceBatterySnapshot],
        previous: [DeviceBatterySnapshot] = [],
        now: Date = Date()
    ) -> [DeviceBatterySnapshot] {
        // Wi-Fi iOS 设备与蓝牙外设短时断连保留 30 分钟；USB 直连保留 5 分钟；
        // iCloud 快照由快捷指令低频更新，保留 24 小时与 `isStale` 的阈值一致。
        var bestByKey: [String: DeviceBatterySnapshot] = [:]
        for snapshot in snapshots {
            let normalizedName = snapshot.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = "\(snapshot.kind.rawValue):\(normalizedName)"
            if let existing = bestByKey[key] {
                if shouldReplace(existing: existing, with: snapshot) {
                    bestByKey[key] = snapshot
                }
            } else {
                bestByKey[key] = snapshot
            }
        }
        for prev in previous {
            let normalizedName = prev.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = "\(prev.kind.rawValue):\(normalizedName)"
            guard bestByKey[key] == nil else { continue }
            let retention: TimeInterval
            switch prev.source {
            case .localMac:
                continue
            case .iCloud:
                retention = Self.cloudRetention
            case .usb:
                retention = Self.usbDirectRetention
            case .wifi:
                retention = Self.wifiDirectRetention
            case .bluetooth:
                retention = Self.bluetoothRetention
            }
            if now.timeIntervalSince(prev.updatedAt) <= retention {
                bestByKey[key] = prev
            }
        }
        return bestByKey.values.sorted { lhs, rhs in
            if lhs.kind.sortPriority != rhs.kind.sortPriority {
                return lhs.kind.sortPriority < rhs.kind.sortPriority
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private nonisolated static func shouldReplace(existing: DeviceBatterySnapshot, with candidate: DeviceBatterySnapshot) -> Bool {
        if candidate.source.priority != existing.source.priority {
            return candidate.source.priority < existing.source.priority
        }
        return candidate.updatedAt > existing.updatedAt
    }

    private func sendLowBatteryNotification(for device: DeviceBatterySnapshot) {
        let content = UNMutableNotificationContent()
        content.title = L10n.tr("设备电量不足")
        if let airPods = device.airPods, !airPods.summaryText.isEmpty {
            content.body = "\(device.name) · \(airPods.summaryText)"
        } else {
            content.body = "\(device.name) \(device.level)%"
        }
        content.sound = .default
        let safeID = ICloudDeviceBatteryCollector.safeDeviceFileName(device.id)
        let request = UNNotificationRequest(
            identifier: "device-battery-low-\(safeID)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
