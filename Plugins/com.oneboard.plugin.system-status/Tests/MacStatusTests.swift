import XCTest
@testable import OneBoardKit

final class MacStatusTests: XCTestCase {
    func testDiskCapacityUsesDecimalUnits() {
        XCTAssertEqual(MacStatusView.diskBytes(494_384_795_648), ByteCountFormatter.string(fromByteCount: 494_384_795_648, countStyle: .file))
        XCTAssertEqual(MacStatusView.diskBytes(216_584_196_096), ByteCountFormatter.string(fromByteCount: 216_584_196_096, countStyle: .file))
    }

    func testAvailableCapacityIncludesReclaimableSpace() {
        let disk = DiskCapacity(total: 494_380_000_000, free: 49_590_000_000, important: 270_960_000_000)
        XCTAssertEqual(disk.bytes, 270_960_000_000)
        XCTAssertEqual(disk.label, "可用")
    }

    func testUnavailableOrInvalidEstimateFallsBackToFreeSpace() {
        for estimate: Int64? in [nil, 0, -1, 40, 501] {
            let disk = DiskCapacity(total: 500, free: 50, important: estimate)
            XCTAssertEqual(disk.bytes, 50)
            XCTAssertEqual(disk.label, "空闲")
        }
    }

    @MainActor
    func testLiveSystemSamplingReturnsRealCapacityAndHistory() async throws {
        let model = MacStatusModel()
        await model.sampleDisk()
        XCTAssertGreaterThan(model.usedMemory, 0)
        XCTAssertGreaterThan(model.totalDisk, 0)
        XCTAssertGreaterThan(model.freeDisk, 0)
        XCTAssertLessThanOrEqual(model.freeDisk, model.totalDisk)
        model.start()
        try await Task.sleep(nanoseconds: 1_200_000_000)
        model.stop()
        XCTAssertFalse(model.history.isEmpty)
        XCTAssertTrue((0...1).contains(model.cpu))
        XCTAssertTrue((0...1).contains(model.memory))
    }

    func testEnclosingAppBundleExtractionResolvesHelperSubprocesses() {
        let helperPath = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        XCTAssertEqual(MacStatusModel.enclosingAppBundleURL(fromExecutablePath: helperPath)?.path, "/Applications/Google Chrome.app")
        XCTAssertNil(MacStatusModel.enclosingAppBundleURL(fromExecutablePath: "/usr/libexec/nsurlsessiond"))
    }

    func testRolling24HourTrafficTrackerAccumulatesAndExpiresOldBuckets() {
        var tracker = Rolling24HourTrafficTracker()
        let app = ResolvedNetworkApp(id: "com.test.player", name: "测试播放器", appURL: nil, isSystemService: false)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 首次基线不计入累计
        let first = tracker.recordSample(rawRows: [("player.100", 1_000, 500, app)], at: t0)
        XCTAssertEqual(first[app.id]?.received ?? 0, 0)

        // 10 秒后新增 4000 / 2000 字节
        let second = tracker.recordSample(rawRows: [("player.100", 5_000, 2_500, app)], at: t0.addingTimeInterval(10))
        XCTAssertEqual(second[app.id]?.received, 4_000)
        XCTAssertEqual(second[app.id]?.sent, 2_000)

        // 25 小时后旧桶过期淘汰，仅保留 24 小时内的新增流量
        let expired = tracker.recordSample(rawRows: [("player.100", 6_000, 3_000, app)], at: t0.addingTimeInterval(25 * 3600))
        XCTAssertEqual(expired[app.id]?.received, 1_000)
        XCTAssertEqual(expired[app.id]?.sent, 500)
    }
}
