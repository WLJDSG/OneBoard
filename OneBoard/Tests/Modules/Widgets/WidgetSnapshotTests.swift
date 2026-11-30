import XCTest
@testable import OneBoardKit

final class WidgetSnapshotTests: XCTestCase {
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

    func testWidgetReloadIsThrottledToBudgetWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: .distantPast, now: now), 0)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: now.addingTimeInterval(-19 * 60), now: now), 60, accuracy: 0.001)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: now.addingTimeInterval(-5 * 60), now: now), 15 * 60, accuracy: 0.001)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: now.addingTimeInterval(-30 * 60), now: now), 0)
    }
}
