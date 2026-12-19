import XCTest
@testable import OneBoardKit

final class WidgetSnapshotTests: XCTestCase {
    func testScheduleAdvancesAcrossMidnightWithoutPluginWrite() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let snapshot = WidgetScheduleSnapshot(todayDateText: "旧日期", lunarText: "昨日",
            countdowns: [.init(id: "a", title: "A", daysRemaining: 99, targetDateText: "2026/03/09")],
            todos: [], pendingCount: 0, updatedAt: now)
        let today = snapshot.forDisplay(at: now, calendar: calendar)
        XCTAssertTrue(today.todayDateText.contains("3月8日"))
        XCTAssertEqual(today.lunarText, "")
        XCTAssertEqual(today.countdowns.first?.daysRemaining, 1)
        let midnight = try XCTUnwrap(calendar.dateInterval(of: .day, for: now)?.end)
        XCTAssertEqual(snapshot.forDisplay(at: midnight, calendar: calendar).countdowns.first?.daysRemaining, 0)
    }

    func testBatterySnapshotRoundTripCodable() throws {
        let snapshot = WidgetBatterySnapshot(
            devices: [
                WidgetBatteryDevice(
                    id: "mac-1",
                    name: "MacBook Air",
                    kindRaw: "mac",
                    percent: 75,
                    isCharging: false,
                    detailText: nil,
                    sourceLabel: "实时"
                ),
                WidgetBatteryDevice(
                    id: "airpods-1",
                    name: "AirPods Pro",
                    kindRaw: "airpods",
                    percent: 100,
                    isCharging: false,
                    detailText: "L 100% · R 100% · 盒 100%",
                    sourceLabel: "实时"
                ),
            ],
            uptimeText: "3 天 23 小时",
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(WidgetBatterySnapshot.self, from: data)
        XCTAssertEqual(decoded.devices.count, 2)
        XCTAssertEqual(decoded.devices[1].detailText, "L 100% · R 100% · 盒 100%")
        XCTAssertEqual(decoded.uptimeText, "3 天 23 小时")
    }

    func testQuotaSnapshotRoundTripCodable() throws {
        let snapshot = WidgetQuotaSnapshot(
            items: [
                WidgetQuotaVendorItem(
                    id: "gemini-1",
                    vendorKey: "gemini",
                    vendorTitle: "Google",
                    accountTitle: "user@gmail.com",
                    isActive: true,
                    rings: [
                        WidgetQuotaRingItem(id: "r1", label: "Gemini 5h", percent: 71, isDisabled: false, resetText: "03:19"),
                    ],
                    badgeText: nil,
                    balanceText: nil
                ),
            ],
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(WidgetQuotaSnapshot.self, from: data)
        XCTAssertEqual(decoded.items.count, 1)
        XCTAssertEqual(decoded.items[0].rings.first?.percent, 71)
    }

    func testBatteryDisplaySignatureIgnoresTimestampButTracksVisibleContent() {
        let devices = [
            WidgetBatteryDevice(id: "mac", name: "MacBook Air", kindRaw: "mac", percent: 75, isCharging: false, detailText: nil, sourceLabel: "实时"),
        ]
        let first = WidgetBatterySnapshot(devices: devices, uptimeText: "3 天 23 小时", updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let timestampOnly = WidgetBatterySnapshot(devices: devices, uptimeText: "3 天 23 小时", updatedAt: Date(timeIntervalSince1970: 1_800_000_030))
        XCTAssertEqual(first.displaySignature, timestampOnly.displaySignature)

        let changed = WidgetBatterySnapshot(
            devices: [
                WidgetBatteryDevice(id: "mac", name: "MacBook Air", kindRaw: "mac", percent: 74, isCharging: false, detailText: nil, sourceLabel: "实时"),
            ],
            uptimeText: "3 天 23 小时",
            updatedAt: first.updatedAt
        )
        XCTAssertNotEqual(first.displaySignature, changed.displaySignature)
    }

    func testQuotaDisplaySignatureIgnoresTimestampButTracksRings() {
        let rings = [
            WidgetQuotaRingItem(id: "r1", label: "Gemini 5h", percent: 71, isDisabled: false, resetText: "03:19"),
        ]
        let item = WidgetQuotaVendorItem(
            id: "gemini-1",
            vendorKey: "gemini",
            vendorTitle: "Google",
            accountTitle: "user@gmail.com",
            isActive: true,
            rings: rings,
            badgeText: nil,
            balanceText: nil
        )
        let first = WidgetQuotaSnapshot(items: [item], updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let timestampOnly = WidgetQuotaSnapshot(items: [item], updatedAt: Date(timeIntervalSince1970: 1_800_000_030))
        XCTAssertEqual(first.displaySignature, timestampOnly.displaySignature)

        let changedRing = WidgetQuotaSnapshot(
            items: [
                WidgetQuotaVendorItem(
                    id: "gemini-1",
                    vendorKey: "gemini",
                    vendorTitle: "Google",
                    accountTitle: "user@gmail.com",
                    isActive: true,
                    rings: [WidgetQuotaRingItem(id: "r1", label: "Gemini 5h", percent: 70, isDisabled: false, resetText: "03:19")],
                    badgeText: nil,
                    balanceText: nil
                ),
            ],
            updatedAt: first.updatedAt
        )
        XCTAssertNotEqual(first.displaySignature, changedRing.displaySignature)
    }

    @MainActor
    func testHandleExternalSnapshotsIgnoresDuplicateSignaturesWithinBudgetWindow() {
        let publisher = WidgetSnapshotPublisher.shared
        let now = Date()
        let battery = WidgetBatterySnapshot(
            devices: [
                WidgetBatteryDevice(
                    id: "mac-throttle-test",
                    name: "MacBook",
                    kindRaw: "mac",
                    percent: 88,
                    isCharging: true,
                    detailText: nil,
                    sourceLabel: "实时"
                )
            ],
            uptimeText: "1 天 2 小时",
            updatedAt: now
        )
        // 首次签名触发后，以不同 updatedAt 重复写入相同显示内容不应绕过节流窗口再次触发立即重载
        publisher.handleExternalSnapshots(battery: battery, quota: nil, schedule: nil)
        let laterSameDisplay = WidgetBatterySnapshot(
            devices: battery.devices,
            uptimeText: battery.uptimeText,
            updatedAt: now.addingTimeInterval(30)
        )
        XCTAssertEqual(battery.displaySignature, laterSameDisplay.displaySignature)
        publisher.handleExternalSnapshots(battery: laterSameDisplay, quota: nil, schedule: nil)
    }

    func testWidgetReloadIsThrottledToBudgetWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: .distantPast, now: now), 0)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: now.addingTimeInterval(-19 * 60), now: now), 60, accuracy: 0.001)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: now.addingTimeInterval(-5 * 60), now: now), 15 * 60, accuracy: 0.001)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: now.addingTimeInterval(-30 * 60), now: now), 0)
    }

    func testAirPodsStructuredBreakdownAndLegacyFallback() throws {
        let structured = WidgetBatteryDevice(
            id: "airpods-1",
            name: "AirPods Pro",
            kindRaw: "airpods",
            percent: 62,
            isCharging: false,
            detailText: "L 62% · R 100% · 盒 98%",
            sourceLabel: "实时",
            airPods: WidgetAirPodsBattery(left: 62, right: 100, caseLevel: 98)
        )
        let data = try JSONEncoder().encode(structured)
        let decoded = try JSONDecoder().decode(WidgetBatteryDevice.self, from: data)
        XCTAssertEqual(decoded.resolvedAirPods, WidgetAirPodsBattery(left: 62, right: 100, caseLevel: 98))

        // 兼容单耳使用时仅上报右耳与耳机仓、且旧版快照未写入结构化 airPods 字段的场景
        let legacySingleBud = WidgetBatteryDevice(
            id: "airpods-2",
            name: "AirPods Pro",
            kindRaw: "airpods",
            percent: 74,
            isCharging: false,
            detailText: "R 74% · 盒 88%",
            sourceLabel: "实时"
        )
        XCTAssertEqual(legacySingleBud.resolvedAirPods, WidgetAirPodsBattery(left: nil, right: 74, caseLevel: 88))

        // 三端中任意一端（如仅耳机仓）电量变化，displaySignature 也必须变化以触发刷新
        let snapA = WidgetBatterySnapshot(devices: [structured], uptimeText: "1 天", updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let caseDropped = WidgetBatteryDevice(
            id: "airpods-1",
            name: "AirPods Pro",
            kindRaw: "airpods",
            percent: 62,
            isCharging: false,
            detailText: "L 62% · R 100% · 盒 98%",
            sourceLabel: "实时",
            airPods: WidgetAirPodsBattery(left: 62, right: 100, caseLevel: 85)
        )
        let snapB = WidgetBatterySnapshot(devices: [caseDropped], uptimeText: "1 天", updatedAt: snapA.updatedAt)
        XCTAssertNotEqual(snapA.displaySignature, snapB.displaySignature)
    }
}
