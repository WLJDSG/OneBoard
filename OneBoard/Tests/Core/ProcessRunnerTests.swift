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
