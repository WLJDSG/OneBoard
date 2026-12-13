import XCTest
@testable import OneBoardKit

final class SingleInstanceLockTests: XCTestCase {
    func testAcquirePreventsDuplicateLockUntilReleased() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardLockTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lockURL = tempDir.appendingPathComponent("instance.lock")

        let first = SingleInstanceLock.acquire(lockURL: lockURL)
        XCTAssertNotNil(first)

        let second = SingleInstanceLock.acquire(lockURL: lockURL)
        XCTAssertNil(second)

        first?.release()

        let third = SingleInstanceLock.acquire(lockURL: lockURL)
        XCTAssertNotNil(third)
        third?.release()
    }

    func testAcquireRetriesUntilLockReleased() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardLockRetryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lockURL = tempDir.appendingPathComponent("instance.lock")
        let first = try XCTUnwrap(SingleInstanceLock.acquire(lockURL: lockURL))

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.2) {
            first.release()
        }

        let retried = SingleInstanceLock.acquire(lockURL: lockURL, retryTimeout: 1.5)
        XCTAssertNotNil(retried)
        retried?.release()
    }
}
