import XCTest
@testable import OneBoardKit

final class DeviceBatteryTests: XCTestCase {
    func testBluetoothJSONParsesAirPodsBreakdownAndAccessories() throws {
        let json = """
        {
          "SPBluetoothDataType": [
            {
              "device_connected": [
                {
                  "Magic Mouse": {
                    "device_minorType": "Mouse",
                    "device_batteryLevelMain": "76%"
                  }
                }
              ],
              "device_not_connected": [
                {
                  "AirPods Pro": {
                    "device_batteryLevelCase": "48%",
                    "device_batteryLevelLeft": "100%",
                    "device_batteryLevelRight": "90%"
                  }
                }
              ]
            }
          ]
        }
        """
        let parsed = BluetoothBatteryCollector.parseBluetoothJSON(Data(json.utf8))
        XCTAssertEqual(parsed.count, 2)

        let mouse = try XCTUnwrap(parsed.first { $0.name == "Magic Mouse" })
        XCTAssertEqual(mouse.kind, .accessory)
        XCTAssertEqual(mouse.level, 76)
        XCTAssertNil(mouse.airPods)

        let airPods = try XCTUnwrap(parsed.first { $0.name == "AirPods Pro" })
        XCTAssertEqual(airPods.kind, .airpods)
        XCTAssertEqual(airPods.level, 90)
        XCTAssertEqual(airPods.airPods, AirPodsBatteryBreakdown(left: 100, right: 90, caseLevel: 48))
        XCTAssertEqual(airPods.airPods?.summaryText, "L 100% · R 90% · 盒 48%")
        XCTAssertNil(BluetoothBatteryCollector.parsePercent(-1))
        XCTAssertNil(BluetoothBatteryCollector.parsePercent("-1%"))
    }

    func testICloudPayloadParsesBothCanonicalAndSimplifiedShortcutJSON() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let shortcutJSON = """
        {
          "device": "Lan's iPhone",
          "type": "iphone",
          "battery": "82%",
          "charging": true
        }
        """
        let parsedShortcut = ICloudDeviceBatteryCollector.parseSnapshot(
            from: Data(shortcutJSON.utf8),
            fileName: "iphone.json",
            fallbackDate: now
        )
        XCTAssertEqual(parsedShortcut?.name, "Lan's iPhone")
        XCTAssertEqual(parsedShortcut?.kind, .iphone)
        XCTAssertEqual(parsedShortcut?.level, 82)
        XCTAssertEqual(parsedShortcut?.isCharging, true)
        XCTAssertEqual(parsedShortcut?.source, .iCloud)
        XCTAssertEqual(parsedShortcut?.updatedAt, now)

        let canonical = DeviceBatterySnapshot(
            id: "ipad-pro",
            name: "iPad Pro",
            kind: .ipad,
            level: 64,
            isCharging: false,
            source: .iCloud,
            updatedAt: now
        )
        let encoded = try? ICloudDeviceBatteryCollector.encodeSnapshot(canonical)
        let decoded = encoded.flatMap {
            ICloudDeviceBatteryCollector.parseSnapshot(from: $0, fileName: "ipad.json", fallbackDate: Date())
        }
        XCTAssertEqual(decoded, canonical)
    }

    func testMergeDevicesDeduplicatesDirectOverICloudAndSortsByKind() {
        let older = Date(timeIntervalSince1970: 1_800_000_000)
        let newer = Date(timeIntervalSince1970: 1_800_001_000)
        let snapshots = [
            DeviceBatterySnapshot(id: "bt-airpods", name: "AirPods Pro", kind: .airpods, level: 95, source: .bluetooth, updatedAt: older),
            DeviceBatterySnapshot(id: "icloud-iphone", name: "My iPhone", kind: .iphone, level: 40, source: .iCloud, updatedAt: newer),
            DeviceBatterySnapshot(id: "mobile-iphone", name: "my iphone", kind: .iphone, level: 55, isCharging: true, source: .wifi, updatedAt: older),
            DeviceBatterySnapshot(id: "local-mac", name: "MacBook Pro", kind: .mac, level: 70, source: .localMac, updatedAt: older),
        ]

        let merged = DeviceBatteryMonitor.mergeDevices(snapshots)
        XCTAssertEqual(merged.map(\.kind), [.mac, .iphone, .airpods])
        XCTAssertEqual(merged[1].level, 55)
        XCTAssertEqual(merged[1].source, .wifi)
        XCTAssertEqual(merged[1].isCharging, true)
    }

    func testLowBatteryAlertTrackerNotifiesOnceUntilChargedOrRecovered() {
        var tracker = LowBatteryAlertTracker()
        let now = Date()
        let lowPhone = DeviceBatterySnapshot(id: "p1", name: "iPhone", kind: .iphone, level: 18, isCharging: false, source: .wifi, updatedAt: now)
        let chargingPad = DeviceBatterySnapshot(id: "p2", name: "iPad", kind: .ipad, level: 10, isCharging: true, source: .usb, updatedAt: now)

        let first = tracker.devicesToNotify(from: [lowPhone, chargingPad], enabled: true, threshold: 20, now: now)
        XCTAssertEqual(first.map(\.id), ["p1"])

        // 同一低电量周期不再重复提醒
        let second = tracker.devicesToNotify(from: [lowPhone], enabled: true, threshold: 20, now: now)
        XCTAssertTrue(second.isEmpty)

        // 充电回升至 threshold + 5 后重置冷却，下次跌回阈值再提醒
        let recovered = DeviceBatterySnapshot(id: "p1", name: "iPhone", kind: .iphone, level: 26, isCharging: false, source: .wifi, updatedAt: now)
        _ = tracker.devicesToNotify(from: [recovered], enabled: true, threshold: 20, now: now)
        let relapsed = tracker.devicesToNotify(from: [lowPhone], enabled: true, threshold: 20, now: now)
        XCTAssertEqual(relapsed.map(\.id), ["p1"])
    }

    func testMergeDevicesRetainsDirectDevicesAndExpiresBeyondRetention() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recentAirPods = DeviceBatterySnapshot(
            id: "bt-airpods",
            name: "AirPods Pro",
            kind: .airpods,
            level: 80,
            source: .bluetooth,
            updatedAt: now.addingTimeInterval(-120)
        )
        let expiredAirPods = DeviceBatterySnapshot(
            id: "bt-airpods-old",
            name: "AirPods Max",
            kind: .airpods,
            level: 50,
            source: .bluetooth,
            updatedAt: now.addingTimeInterval(-3 * 3600)
        )
        let sleepingIPad = DeviceBatterySnapshot(
            id: "mobile-ipad",
            name: "iPad Pro",
            kind: .ipad,
            level: 64,
            source: .wifi,
            updatedAt: now.addingTimeInterval(-10 * 60)
        )
        let mac = DeviceBatterySnapshot(
            id: "local-mac",
            name: "MacBook Pro",
            kind: .mac,
            level: 90,
            source: .localMac,
            updatedAt: now
        )

        let merged = DeviceBatteryMonitor.mergeDevices(
            [mac],
            previous: [recentAirPods, expiredAirPods, sleepingIPad],
            now: now
        )
        // Wi-Fi iPad 休眠 10 分钟后仍保留最后已知电量，避免小组件/卡片时有时无。
        XCTAssertEqual(merged.map(\.name), ["MacBook Pro", "iPad Pro", "AirPods Pro"])
        XCTAssertEqual(merged[1].level, 64)
        XCTAssertTrue(merged[1].isStale(relativeTo: now))
    }

    func testDirectDeviceFreshnessLabelsAndStaleness() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let freshWiFi = DeviceBatterySnapshot(
            id: "wifi-fresh", name: "iPhone", kind: .iphone, level: 80,
            source: .wifi, updatedAt: now.addingTimeInterval(-30)
        )
        let cachedWiFi = DeviceBatterySnapshot(
            id: "wifi-cached", name: "iPad", kind: .ipad, level: 70,
            source: .wifi, updatedAt: now.addingTimeInterval(-6 * 60)
        )
        let cachedBluetooth = DeviceBatterySnapshot(
            id: "bt-cached", name: "AirPods", kind: .airpods, level: 60,
            source: .bluetooth, updatedAt: now.addingTimeInterval(-6 * 60)
        )
        let oldCloud = DeviceBatterySnapshot(
            id: "cloud-old", name: "iPhone", kind: .iphone, level: 50,
            source: .iCloud, updatedAt: now.addingTimeInterval(-25 * 3600)
        )
        let mac = DeviceBatterySnapshot(
            id: "local-mac", name: "MacBook Pro", kind: .mac, level: 90,
            source: .localMac, updatedAt: now.addingTimeInterval(-3600)
        )

        XCTAssertFalse(freshWiFi.isStale(relativeTo: now))
        XCTAssertEqual(freshWiFi.freshnessLabel(relativeTo: now), DeviceBatterySource.wifi.shortLabel)

        XCTAssertTrue(cachedWiFi.isStale(relativeTo: now))
        XCTAssertEqual(cachedWiFi.freshnessLabel(relativeTo: now), "\(DeviceBatterySource.wifi.shortLabel) · \(L10n.format("%@ 分钟前", "6"))")

        XCTAssertTrue(cachedBluetooth.isStale(relativeTo: now))
        XCTAssertEqual(cachedBluetooth.freshnessLabel(relativeTo: now), "\(L10n.tr("蓝牙")) · \(L10n.format("%@ 分钟前", "6"))")

        XCTAssertTrue(oldCloud.isStale(relativeTo: now))
        XCTAssertEqual(oldCloud.freshnessLabel(relativeTo: now), L10n.tr("超过 1 天"))

        XCTAssertFalse(mac.isStale(relativeTo: now))
        XCTAssertEqual(mac.freshnessLabel(relativeTo: now), "实时")
    }

    func testPublishLocalMacSkipsUnchangedSnapshotWithinHeartbeat() throws {
        ICloudDeviceBatteryCollector.resetPublishThrottleCacheForTesting()
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("OneBoard.BatteryThrottle.\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let initial = DeviceBatterySnapshot(
            id: "local-mac",
            name: "MacBook Air",
            kind: .mac,
            level: 85,
            isCharging: false,
            source: .localMac,
            updatedAt: t0
        )
        ICloudDeviceBatteryCollector.publishLocalMac(initial, to: tempRoot, minHeartbeatInterval: 600, fileManager: fm)

        let targetFile = tempRoot.appendingPathComponent("devices/MacBook Air.json")
        XCTAssertTrue(fm.fileExists(atPath: targetFile.path))
        let firstInode = (try fm.attributesOfItem(atPath: targetFile.path)[.systemFileNumber]) as? NSNumber

        // 60 秒后相同电量与充电状态：跳过写入，inode 不变
        let withinHeartbeat = DeviceBatterySnapshot(
            id: "local-mac",
            name: "MacBook Air",
            kind: .mac,
            level: 85,
            isCharging: false,
            source: .localMac,
            updatedAt: t0.addingTimeInterval(60)
        )
        ICloudDeviceBatteryCollector.publishLocalMac(withinHeartbeat, to: tempRoot, minHeartbeatInterval: 600, fileManager: fm)
        let secondInode = (try fm.attributesOfItem(atPath: targetFile.path)[.systemFileNumber]) as? NSNumber
        XCTAssertEqual(secondInode, firstInode)

        // 电量变化：立即写入新文件
        let levelChanged = DeviceBatterySnapshot(
            id: "local-mac",
            name: "MacBook Air",
            kind: .mac,
            level: 84,
            isCharging: false,
            source: .localMac,
            updatedAt: t0.addingTimeInterval(90)
        )
        ICloudDeviceBatteryCollector.publishLocalMac(levelChanged, to: tempRoot, minHeartbeatInterval: 600, fileManager: fm)
        let decodedChanged = ICloudDeviceBatteryCollector.parseSnapshot(
            from: try Data(contentsOf: targetFile),
            fileName: "MacBook Air.json"
        )
        XCTAssertEqual(decodedChanged?.level, 84)

        // 超过 600 秒心跳间隔即使电量相同也会刷新
        let afterHeartbeat = DeviceBatterySnapshot(
            id: "local-mac",
            name: "MacBook Air",
            kind: .mac,
            level: 84,
            isCharging: false,
            source: .localMac,
            updatedAt: t0.addingTimeInterval(700)
        )
        ICloudDeviceBatteryCollector.publishLocalMac(afterHeartbeat, to: tempRoot, minHeartbeatInterval: 600, fileManager: fm)
        let decodedHeartbeat = ICloudDeviceBatteryCollector.parseSnapshot(
            from: try Data(contentsOf: targetFile),
            fileName: "MacBook Air.json"
        )
        XCTAssertEqual(decodedHeartbeat?.updatedAt.timeIntervalSince1970 ?? 0, t0.addingTimeInterval(700).timeIntervalSince1970, accuracy: 1)
    }

    func testCachedDirectDevicesPersistWiFiAndExpireBeyondRetention() throws {
        let suiteName = "OneBoard.DeviceBatteryCache.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshots = [
            DeviceBatterySnapshot(id: "local-mac", name: "MacBook Pro", kind: .mac, level: 95, source: .localMac, updatedAt: now),
            DeviceBatterySnapshot(id: "wifi-iphone", name: "iPhone", kind: .iphone, level: 74, source: .wifi, updatedAt: now.addingTimeInterval(-6 * 3600)),
            DeviceBatterySnapshot(id: "wifi-ipad-expired", name: "iPad Old", kind: .ipad, level: 40, source: .wifi, updatedAt: now.addingTimeInterval(-13 * 3600)),
            DeviceBatterySnapshot(id: "bt-airpods", name: "AirPods", kind: .airpods, level: 88, source: .bluetooth, updatedAt: now.addingTimeInterval(-30 * 60)),
            DeviceBatterySnapshot(id: "bt-expired", name: "Magic Trackpad", kind: .accessory, level: 50, source: .bluetooth, updatedAt: now.addingTimeInterval(-3 * 3600)),
        ]

        DeviceBatteryMonitor.saveCachedDirectDevices(snapshots, defaults: defaults)
        let loaded = DeviceBatteryMonitor.loadCachedDirectDevices(defaults: defaults, now: now)
        XCTAssertEqual(loaded.map(\.name), ["iPhone", "AirPods"])
    }
}
