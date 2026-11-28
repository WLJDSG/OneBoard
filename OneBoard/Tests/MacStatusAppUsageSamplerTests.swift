import XCTest
import Darwin
@testable import OneBoardKit

final class MacStatusAppUsageSamplerTests: XCTestCase {
    private var directory: URL!
    private var script: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoard-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        script = directory.appendingPathComponent("fixture.py")
        try """
        import os, sys, time, signal
        mode = sys.argv[1]
        if mode == 'stall':
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            with open(sys.argv[2], 'w') as f: f.write('started')
            time.sleep(30)
        elif mode == 'large': os.write(1, b'x' * 1000000)
        elif mode == 'buffered': os.write(1, b'x' * 50000)
        elif mode == 'invalid': os.write(1, b'\\xff')
        elif mode == 'failure': sys.exit(7)
        elif mode == 'success': os.write(1, b'Fixture.1,100,200\\n')
        """.write(to: script, atomically: true, encoding: .utf8)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func sampler(_ mode: String, timeout: TimeInterval = 2, limit: Int = 262_144) -> MacStatusAppUsageSampler {
        MacStatusAppUsageSampler(executableURL: URL(fileURLWithPath: "/usr/bin/python3"),
                                 arguments: [script.path, mode, directory.appendingPathComponent("started").path],
                                 timeout: timeout, outputLimit: limit)
    }
    private func assertReaped(_ sample: MacStatusAppUsageSampler.Sample, file: StaticString = #filePath, line: UInt = #line) {
        guard let identifier = sample.processIdentifier else { return XCTFail("Fixture did not launch", file: file, line: line) }
        XCTAssertEqual(Darwin.kill(identifier, 0), -1, file: file, line: line)
        XCTAssertEqual(errno, ESRCH, file: file, line: line)
    }

    func testSuccessfulOutputAndBufferedDrain() async {
        let sample = await sampler("success").sample()
        XCTAssertEqual(sample.outcome, .success)
        XCTAssertEqual(sample.output, "Fixture.1,100,200\n")
        XCTAssertEqual(sample.exitStatus, 0)
        assertReaped(sample)
        let buffered = await sampler("buffered").sample()
        XCTAssertEqual(buffered.outcome, .success)
        XCTAssertEqual(buffered.output.count, 50_000)
        assertReaped(buffered)
    }

    func testEmptySuccessRemainsDistinctFromLaunchFailure() async {
        let empty = await sampler("empty").sample()
        XCTAssertEqual(empty.outcome, .success)
        XCTAssertEqual(empty.output, "")
        assertReaped(empty)
        let failure = await MacStatusAppUsageSampler(executableURL: directory.appendingPathComponent("absent"), arguments: []).sample()
        XCTAssertEqual(failure.outcome, .launchFailed)
        XCTAssertNil(failure.processIdentifier)
        XCTAssertTrue(failure.output.isEmpty)
    }

    func testTimeoutKillsAndReapsOnlyOwnedFixture() async {
        let started = ProcessInfo.processInfo.systemUptime
        let sample = await sampler("stall", timeout: 0.2).sample()
        XCTAssertEqual(sample.outcome, .timedOut)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 2)
        XCTAssertTrue(sample.output.isEmpty)
        assertReaped(sample)
    }

    func testCancellationWaitsForOwnedFixtureCleanup() async throws {
        let sampler = sampler("stall", timeout: 5)
        let task = Task { await sampler.sample() }
        let marker = directory.appendingPathComponent("started")
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: marker.path) { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        let start = ProcessInfo.processInfo.systemUptime
        task.cancel()
        let sample = await task.value
        XCTAssertEqual(sample.outcome, .cancelled)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
        assertReaped(sample)
    }

    func testAlreadyCancelledTaskDoesNotLaunchChild() async {
        let sampler = sampler("stall")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await sampler.sample()
        }
        let sample = await task.value
        XCTAssertEqual(sample.outcome, .cancelled)
        XCTAssertNil(sample.processIdentifier)
    }

    func testOversizedAndInvalidOutputAndNonzeroExitAreUnavailable() async {
        for (mode, expected) in [("large", MacStatusAppUsageSampler.Sample.Outcome.outputLimitExceeded),
                                 ("invalid", .invalidOutput), ("failure", .failed)] {
            let sample = await sampler(mode, limit: 1024).sample()
            XCTAssertEqual(sample.outcome, expected)
            XCTAssertTrue(sample.output.isEmpty)
            assertReaped(sample)
        }
    }
}
