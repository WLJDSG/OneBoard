import XCTest
@testable import OneBoardKit

final class WidgetSnapshotTests: XCTestCase {
    func testAirPodsRingUsesAvailableEarAndNeverSubstitutesCase() {
        XCTAssertEqual(WidgetAirPodsBattery(left: 92, right: 78, caseLevel: 12).earLevel, 78)
        XCTAssertEqual(WidgetAirPodsBattery(left: nil, right: 0, caseLevel: 85).earLevel, 0)
        XCTAssertNil(WidgetAirPodsBattery(left: nil, right: nil, caseLevel: 66).earLevel)
        let old = WidgetBatteryDevice(id: "pods", name: "AirPods", kindRaw: "airpods", percent: 80,
            isCharging: false, detailText: "L 92% · R 80% · 盒 66%", sourceLabel: "实时")
        XCTAssertEqual(old.resolvedAirPods?.earLevel, 80)
        XCTAssertEqual(old.resolvedAirPods?.caseLevel, 66)
    }

    func testQuotaGroupsKeepAllPeriodsAndZeroValues() throws {
        func ring(_ id: String, _ name: String, _ window: String, _ percent: Int) -> WidgetQuotaRingItem {
            .init(id: id, label: name, percent: percent, isDisabled: percent == 0, resetText: nil, window: window)
        }
        let item = WidgetQuotaVendorItem(id: "g", vendorKey: "gemini", vendorTitle: "Google",
            accountTitle: "工作 · sample@example.com", isActive: true, rings: [
                ring("1", "Gemini Models", "weekly", 100),
                ring("2", "Claude and GPT models", "5h", 0),
                ring("3", "Gemini Models", "5h", 91),
                ring("4", "Claude and GPT models", "weekly", 18),
            ], badgeText: "Pro", balanceText: nil)
        let decoded = try JSONDecoder().decode(WidgetQuotaVendorItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded.accountLabel, "sample@example.com")
        XCTAssertEqual(decoded.quotaRows.map(\.name), ["Gemini", "Claude/GPT"])
        XCTAssertEqual(decoded.quotaRows.map { $0.short?.percent }, [91, 0])
        XCTAssertEqual(decoded.quotaRows.map { $0.weekly?.percent }, [100, 18])
    }

    func testQuotaLegacyWindowIsNotGuessedAndPeriodChangesRefresh() throws {
        let data = Data(#"{"id":"g","label":"Gemini Models","percent":40,"isDisabled":false}"#.utf8)
        var ring = try JSONDecoder().decode(WidgetQuotaRingItem.self, from: data)
        XCTAssertNil(ring.period)
        func snapshot(_ ring: WidgetQuotaRingItem) -> WidgetQuotaSnapshot {
            WidgetQuotaSnapshot(items: [.init(id: "g", vendorKey: "gemini", vendorTitle: "Google",
                accountTitle: "user", isActive: true, rings: [ring], badgeText: nil, balanceText: nil)], updatedAt: Date())
        }
        let legacy = snapshot(ring)
        XCTAssertTrue(try XCTUnwrap(legacy.items.first?.quotaRows.first).hasUnknownPeriod)
        ring.window = "weekly"
        let new = snapshot(ring)
        XCTAssertNotEqual(legacy.displaySignature, new.displaySignature)
        XCTAssertNil(new.items.first?.quotaRows.first?.short)
        XCTAssertEqual(new.items.first?.quotaRows.first?.weekly?.percent, 40)
        XCTAssertEqual(WidgetQuotaRingItem(id: "w", label: "7 天", percent: 10, isDisabled: false, resetText: nil).period, "weekly")
    }

    func testScheduleSnapshotDecodesCountdownWithAndWithoutTodos() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for hasTodo in [true, false] {
            let item = hasTodo ? #"{"id":"1","title":"A","isOverdue":false,"isCompleted":false}"# : ""
            let json = """
            {"todayDateText":"今天","lunarText":"","updatedAt":"2026-12-21T00:00:00Z",
             "countdowns":[{"id":"2","title":"B","daysRemaining":1,"targetDateText":"2026/12/22"}],
             "todos":[\(item)],"pendingCount":\(hasTodo ? 1 : 0)}
            """
            let snapshot = try decoder.decode(WidgetScheduleSnapshot.self, from: Data(json.utf8))
            XCTAssertEqual(snapshot.countdowns.map(\.id), ["2"])
            XCTAssertEqual(snapshot.todos.map(\.id), hasTodo ? ["1"] : [])
            XCTAssertEqual(snapshot.pendingCount, snapshot.todos.count)
        }
    }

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

    func testExternalChangesAndReactivationShareOneBudget() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var battery = WidgetReloadBudget(kind: .battery)
        var quota = WidgetReloadBudget(kind: .quota)

        XCTAssertEqual(battery.consider("19%", now: now), .reload)
        XCTAssertEqual(battery.consider("19%", now: now.addingTimeInterval(30)), .unchanged)
        XCTAssertEqual(battery.consider("85%", now: now.addingTimeInterval(300)), .wait(900))
        // 反复激活也不能提前发出重载，且与额度的刷新窗口互不影响。
        XCTAssertEqual(battery.consider("86%", now: now.addingTimeInterval(600)), .wait(600))
        XCTAssertEqual(quota.consider("31%", now: now.addingTimeInterval(600)), .reload)
        XCTAssertEqual(battery.consider("86%", now: now.addingTimeInterval(1_200)), .reload)
        XCTAssertEqual(battery.consider("86%", now: now.addingTimeInterval(2_500)), .unchanged)
    }

    func testRevertedChangeDoesNotConsumeNextReloadWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var budget = WidgetReloadBudget(kind: .battery)
        XCTAssertEqual(budget.consider("85%", now: now), .reload)
        XCTAssertEqual(budget.consider("86%", now: now.addingTimeInterval(30)), .wait(1_170))
        XCTAssertEqual(budget.consider("85%", now: now.addingTimeInterval(60)), .unchanged)
        XCTAssertEqual(budget.consider("87%", now: now.addingTimeInterval(1_200)), .reload)
    }

    func testDeletingLastTodoCoalescesBurstWithoutWaitingForDeviceBudget() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var budget = WidgetReloadBudget(kind: .schedule)
        XCTAssertEqual(budget.consider("one", now: now), .reload)
        XCTAssertEqual(budget.consider("edited", now: now.addingTimeInterval(0.5)), .wait(1.5))
        XCTAssertEqual(budget.consider("empty", now: now.addingTimeInterval(1)), .wait(1))
        XCTAssertEqual(budget.consider("empty", now: now.addingTimeInterval(2)), .reload)
        XCTAssertEqual(budget.consider("empty", now: now.addingTimeInterval(3)), .unchanged)
        XCTAssertEqual(budget.consider("new", now: now.addingTimeInterval(4)), .reload)
        XCTAssertEqual(budget.consider("empty", now: now.addingTimeInterval(-60)), .reload)
    }

    func testWidgetConfigurationDistinguishesUnconfiguredFromQueryFailure() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cache = WidgetConfigurationCache()
        XCTAssertTrue(cache.needsRefresh(at: now))
        cache.update([], at: now)
        XCTAssertFalse(cache.contains(.battery))
        XCTAssertFalse(cache.contains(.quota))
        XCTAssertFalse(cache.needsRefresh(at: now.addingTimeInterval(60)))
        XCTAssertTrue(cache.needsRefresh(at: now.addingTimeInterval(300)))

        cache.update(["OneBoardDeviceBatteryWidget", "OneBoardDeviceBatteryWidget", "OneBoardAIQuotaWidget"], at: now)
        XCTAssertEqual(cache.kinds, Set([.battery, .quota]))
        XCTAssertFalse(cache.contains(.schedule))
        cache.update(nil, at: now)
        XCTAssertTrue(cache.contains(.battery))
        XCTAssertTrue(cache.contains(.quota))
        XCTAssertTrue(cache.needsRefresh(at: now.addingTimeInterval(60)))
    }

    func testWidgetReloadIsThrottledToBudgetWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(WidgetSnapshotStore.timelineInterval, 30 * 60)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: .distantPast, now: now), 0)
        XCTAssertEqual(WidgetSnapshotPublisher.reloadDelay(since: now.addingTimeInterval(86_400), now: now), 0)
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
