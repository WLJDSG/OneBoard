import Network
import XCTest
@testable import OneBoardMobile

/// Feed the published Bonjour results directly. No listener, identity writes or cloud requests.
final class MobileDiscoveryTests: XCTestCase {
    private let device = SavedRemote(id: "0123456789abcdef0123456789abcdef", name: "Test Mac", host: false,
                                     remotePublic: Data(), signingPublic: Data())
    private let endpoint = NWEndpoint.hostPort(host: "::1", port: 4321)

    private var match: RemoteDevice {
        RemoteDevice(id: "target", name: device.serviceName, endpoint: endpoint)
    }

    @MainActor
    func testDelayedDiscoveryIgnoresOtherMacsAndResolvesOnce() async {
        let session = RemoteSession()
        defer { session.stop() }
        let found = expectation(description: "exact service found")
        session.locateSaved(device) { link, address in
            XCTAssertTrue(session.viewer === link)
            XCTAssertEqual(address, self.endpoint)
            XCTAssertNil(link.discovery)
            XCTAssertTrue(session.nearby.isEmpty)
            found.fulfill()
        }
        XCTAssertTrue(session.connecting)
        XCTAssertNotNil(session.viewer?.discovery)
        session.nearby = [RemoteDevice(id: "other", name: device.name,
                                       endpoint: .hostPort(host: "::1", port: 4322))]
        await Task.yield()
        session.nearby = [match]
        session.nearby = [match]
        await fulfillment(of: [found], timeout: 1)
    }

    @MainActor
    func testTimeoutSelectsFallbackOnceAndIgnoresLateLocalResult() async {
        let session = RemoteSession()
        defer { session.stop() }
        let fallback = expectation(description: "discovery expired")
        session.locateSaved(device, timeout: .milliseconds(40)) { link, address in
            XCTAssertNil(address)
            XCTAssertNil(link.discovery)
            fallback.fulfill()
        }
        await fulfillment(of: [fallback], timeout: 1)
        session.nearby = [match]
        await Task.yield()
        XCTAssertTrue(session.connecting)
        XCTAssertNil(session.viewer?.discovery)
    }

    @MainActor
    func testStopCancelsPendingAndQueuedResultsBeforeForegroundRetry() async throws {
        let session = RemoteSession()
        defer { session.stop() }
        let cancelled = expectation(description: "cancelled lookup must not resolve")
        cancelled.isInverted = true
        for queued in [false, true] {
            if queued { session.nearby = [match] }
            session.locateSaved(device, timeout: .milliseconds(40)) { _, _ in cancelled.fulfill() }
            let link = try XCTUnwrap(session.viewer)
            session.stop()
            XCTAssertNil(link.discovery)
            XCTAssertFalse(session.connecting)
            XCTAssertNil(session.viewer)
        }
        let retry = expectation(description: "cached result after retry")
        session.nearby = [match]
        session.locateSaved(device) { _, address in
            XCTAssertEqual(address, self.endpoint)
            retry.fulfill()
        }
        await fulfillment(of: [retry], timeout: 1)
        await fulfillment(of: [cancelled], timeout: 0.12)
    }
}
