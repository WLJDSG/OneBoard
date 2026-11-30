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

    func testMergeDevicesRetainsMissingBluetoothBrieflyAndExpiresOldSnapshots() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recentAirPods = DeviceBatterySnapshot(
            id: "bt-airpods",
            name: "AirPods Pro",
            kind: .airpods,
            level: 80,
            source: .bluetooth,
            updatedAt: now.addingTimeInterval(-120)
        )
        let staleAirPods = DeviceBatterySnapshot(
            id: "bt-airpods-old",
            name: "AirPods Max",
            kind: .airpods,
            level: 50,
            source: .bluetooth,
            updatedAt: now.addingTimeInterval(-360)
        )
        let mac = DeviceBatterySnapshot(
            id: "local-mac",
            name: "MacBook Pro",
            kind: .mac,
            level: 90,
            source: .localMac,
            updatedAt: now
        )

        let merged = DeviceBatteryMonitor.mergeDevices([mac], previous: [recentAirPods, staleAirPods], now: now)
        XCTAssertEqual(merged.map(\.name), ["MacBook Pro", "AirPods Pro"])
    }
}
