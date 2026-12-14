import Foundation
import XCTest
@testable import OneBoardCore

final class ResourceManagerTests: XCTestCase {
    func testCpuSchedulerCapsBackgroundConcurrency() {
        XCTAssertEqual(ResourceManager.CpuScheduler(processorCount: 1).maxBackgroundConcurrency, 1)
        XCTAssertEqual(ResourceManager.CpuScheduler(processorCount: 8).maxBackgroundConcurrency, 2)
    }

    func testBoundedCacheRejectsOver256KBAndEvictsOnMemoryWarning() {
        let manager = ResourceManager()
        let small = Data(repeating: 0x1, count: 1024)
        let oversized = Data(repeating: 0x2, count: ResourceManager.BoundedCacheManager.maxSingleObjectBytes + 1)

        XCTAssertTrue(manager.cache.set(small, forKey: "small"))
        XCTAssertFalse(manager.cache.set(oversized, forKey: "large"))
        XCTAssertEqual(manager.cache.count, 1)

        manager.memory.reportPressure(.warning)
        XCTAssertEqual(manager.cache.count, 0)
        XCTAssertEqual(manager.cache.currentBytes, 0)
    }

    func testBoundedTaskSchedulerRejectsBeyondCapacity() {
        let scheduler = ResourceManager.BoundedTaskScheduler(capacity: 2)
        XCTAssertTrue(scheduler.tryEnqueue(taskId: "t1"))
        XCTAssertTrue(scheduler.tryEnqueue(taskId: "t2"))
        XCTAssertFalse(scheduler.tryEnqueue(taskId: "t3"))
        XCTAssertEqual(scheduler.totalDropped, 1)
        XCTAssertEqual(scheduler.dequeue(), "t1")
        XCTAssertEqual(scheduler.pendingCount, 1)
    }

    func testEngineProcessManagerCollectsIdleExpired() {
        let engineManager = ResourceManager.EngineProcessManager()
        let start = Date(timeIntervalSince1970: 1_000)
        engineManager.register(engineId: "oneboard-capture", pid: 4242, idleTimeoutSeconds: 60, now: start)

        let notYet = engineManager.collectIdleExpired(now: start.addingTimeInterval(30))
        XCTAssertTrue(notYet.isEmpty)
        XCTAssertEqual(engineManager.activeCount, 1)

        let expired = engineManager.collectIdleExpired(now: start.addingTimeInterval(61))
        XCTAssertEqual(expired.count, 1)
        XCTAssertEqual(expired.first?.engineId, "oneboard-capture")
        XCTAssertEqual(engineManager.activeCount, 0)
    }

    func testPowerManagerDegradesBackgroundInterval() {
        let power = ResourceManager.PowerManager()
        XCTAssertEqual(power.recommendedBackgroundIntervalSeconds(baseSeconds: 10, lowPowerOverride: false), 10)
        XCTAssertEqual(power.recommendedBackgroundIntervalSeconds(baseSeconds: 10, lowPowerOverride: true), 30)
    }
}
