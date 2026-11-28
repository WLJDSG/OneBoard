import XCTest
@testable import OneBoardKit

private actor ControlledAppUsage {
    private var continuations: [Int: CheckedContinuation<String, Never>] = [:]
    private(set) var calls = 0
    private var finished = false

    func sample() async -> String {
        guard !finished else { return "" }
        let index = calls
        calls += 1
        return await withCheckedContinuation { continuations[index] = $0 }
    }
    func release(_ index: Int, output: String) { continuations.removeValue(forKey: index)?.resume(returning: output) }
    func finish() {
        finished = true
        for continuation in continuations.values { continuation.resume(returning: "") }
        continuations.removeAll()
    }
}

final class MacStatusSamplingLifecycleTests: XCTestCase {
    private func waitForCalls(_ producer: ControlledAppUsage, _ expected: Int) async throws {
        for _ in 0..<200 {
            if await producer.calls >= expected { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Controlled producer did not receive the expected request")
    }

    @MainActor
    func testPendingProducerDoesNotBlockFastSampling() async throws {
        let producer = ControlledAppUsage()
        let model = MacStatusModel(appUsageProvider: { await producer.sample() }, samplingInterval: 0.02, appSamplingEvery: 1)
        model.start()
        try await waitForCalls(producer, 1)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertGreaterThanOrEqual(model.history.count, 3, "Fast observations must continue while app usage is pending")
        model.stop()
        await producer.finish()
    }

    @MainActor
    func testStopDoesNotPublishLateResult() async throws {
        let producer = ControlledAppUsage()
        let model = MacStatusModel(appUsageProvider: { await producer.sample() }, samplingInterval: 0.02, appSamplingEvery: 1)
        model.start()
        try await waitForCalls(producer, 1)
        model.stop()
        model.networkStatus = "stopped-marker"
        model.apps = [AppNetworkUsage(id: "marker", name: "marker", received: 1, sent: 1)]
        await producer.release(0, output: "Fixture.1,100,100\n")
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(model.networkStatus, "stopped-marker")
        XCTAssertEqual(model.apps.map(\.id), ["marker"])
        await producer.finish()
    }

    @MainActor
    func testRestartRetainsSlotAndRejectsOldBaseline() async throws {
        let producer = ControlledAppUsage()
        let model = MacStatusModel(appUsageProvider: { await producer.sample() }, samplingInterval: 0.02, appSamplingEvery: 1)
        model.start()
        try await waitForCalls(producer, 1)
        model.stop()
        model.networkStatus = "restart-marker"
        model.start()
        try await Task.sleep(nanoseconds: 80_000_000)
        let pendingCalls = await producer.calls
        XCTAssertEqual(pendingCalls, 1, "Restart must retain the slot until the old producer finishes")
        await producer.release(0, output: "Fixture.1,100,100\n")
        try await waitForCalls(producer, 2)
        XCTAssertEqual(model.networkStatus, "restart-marker")
        await producer.release(1, output: "Fixture.1,200,200\n")
        try await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertTrue(model.apps.isEmpty, "The cancelled result must not establish the restarted baseline")
        model.stop()
        await producer.finish()
    }

    @MainActor
    func testRepeatedStartDoesNotCreateAnotherProducer() async throws {
        let producer = ControlledAppUsage()
        let model = MacStatusModel(appUsageProvider: { await producer.sample() }, samplingInterval: 0.02, appSamplingEvery: 1)
        model.start()
        try await waitForCalls(producer, 1)
        for _ in 0..<10 { model.start() }
        try await Task.sleep(nanoseconds: 80_000_000)
        let calls = await producer.calls
        XCTAssertEqual(calls, 1)
        model.stop()
        await producer.finish()
    }

    @MainActor
    func testUsageRemainsCumulativeSinceFirstSuccessfulBaseline() async throws {
        let producer = ControlledAppUsage()
        let model = MacStatusModel(appUsageProvider: { await producer.sample() }, samplingInterval: 0.02, appSamplingEvery: 1)
        model.start()
        for (index, output) in ["Fixture.1,100,200\n", "Fixture.1,110,220\n", "Fixture.1,120,240\n"].enumerated() {
            try await waitForCalls(producer, index + 1)
            await producer.release(index, output: output)
            try await waitForCalls(producer, index + 2)
        }
        XCTAssertEqual(model.apps.first?.received, 20)
        XCTAssertEqual(model.apps.first?.sent, 40)
        model.stop()
        await producer.finish()
        await model.stopAndDrain()
        XCTAssertFalse(model.isSamplingAppUsage)
    }

    @MainActor
    func testUnavailableProviderDoesNotPreventFastSampling() async throws {
        let model = MacStatusModel(appUsageProvider: { "" }, samplingInterval: 0.02, appSamplingEvery: 1)
        model.start()
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertGreaterThanOrEqual(model.periodicObservations, 3)
        XCTAssertEqual(model.networkStatus, "应用用量暂不可用")
        XCTAssertTrue(model.apps.isEmpty)
        await model.stopAndDrain()
        let stopped = model.periodicObservations
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(model.periodicObservations, stopped)
        XCTAssertFalse(model.isSamplingAppUsage)
    }
}
