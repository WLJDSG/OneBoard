import XCTest
@testable import OneBoardKit

final class ProcessRunnerTests: XCTestCase {
    func testRunCapturesStdoutAndExitCode() {
        let result = ProcessRunner.run(
            executablePath: "/bin/echo",
            arguments: ["hello-oneboard"],
            timeout: 5
        )
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines), "hello-oneboard")
    }

    func testRunCapturesStderrAndNonZeroExit() {
        let result = ProcessRunner.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "echo err-msg >&2; exit 42"],
            timeout: 5
        )
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.exitCode, 42)
        XCTAssertEqual(result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines), "err-msg")
    }

    func testRepeatedLaunchFailureDoesNotStartPipeReaders() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for _ in 0..<24 {
            let result = ProcessRunner.run(executablePath: missing.path, timeout: 1)
            XCTAssertEqual(result.exitCode, -1)
            XCTAssertFalse(result.timedOut)
            XCTAssertTrue(result.stdoutData.isEmpty && result.stderrData.isEmpty)
        }
        XCTAssertEqual(ProcessRunner.run(executablePath: "/usr/bin/true").exitCode, 0)
    }

    func testBothPipesDrainBeyondKernelCapacity() {
        let result = ProcessRunner.run(executablePath: "/bin/sh", arguments: [
            "-c", "/usr/bin/head -c 262144 /dev/zero >&2; /usr/bin/head -c 262144 /dev/zero"
        ], timeout: 5)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdoutData.count, 262144)
        XCTAssertEqual(result.stderrData.count, 262144)
    }

    func testRunTerminatesTimedOutProcess() {
        let start = Date()
        let result = ProcessRunner.run(
            executablePath: "/bin/sleep",
            arguments: ["10"],
            timeout: 0.3
        )
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.exitCode, -1)
        XCTAssertLessThan(elapsed, 3.0)
    }
}
