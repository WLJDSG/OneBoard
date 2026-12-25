import XCTest
@testable import OneBoardMobile

final class MobileViewportTests: XCTestCase {
    func testMacTrackpadGestures() {
        func gesture(_ count: Int, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat = 80) -> PadGesture? {
            PadGesture.resolve(fingers: count, dx: x, dy: y, initial: 80, radius: radius)
        }
        for count in 3...4 {
            XCTAssertEqual(gesture(count, 1, -32), .desktop(.missionControl))
            XCTAssertEqual(gesture(count, 2, 38), .desktop(.appWindows))
            XCTAssertEqual(gesture(count, -44, 4), .desktop(.spaceRight))
            XCTAssertEqual(gesture(count, 52, -6), .desktop(.spaceLeft))
            XCTAssertNil(gesture(count, 28, -28))
            XCTAssertNil(gesture(count, 2, 3))
        }
        XCTAssertEqual(gesture(4, -3, -30, 55), .launchpad)
        XCTAssertEqual(gesture(4, 12, 4, 112), .desktop(.showDesktop))
        XCTAssertEqual(gesture(5, 5, 6, 46), .applications)
        XCTAssertNil(gesture(4, 0, -27, 65))
        XCTAssertNil(gesture(2, 0, -80))
    }

    @MainActor
    func testQualityDefaultsToFullHDAndPersistsOnlyTheSelectedCap() throws {
        let suite = "OneBoardTests.quality." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let first = RemoteSession(videoPreferences: store)
        defer { first.stop() }
        XCTAssertEqual(first.videoQuality, .p1080)
        first.videoQuality = .p720
        let next = RemoteSession(videoPreferences: store)
        defer { next.stop() }
        XCTAssertEqual(next.videoQuality, .p720)
        XCTAssertNil(next.confirmedVideoQuality)
        store.set(-1, forKey: RemoteVideoQuality.preferenceKey)
        let invalid = RemoteSession(videoPreferences: store)
        defer { invalid.stop() }
        XCTAssertEqual(invalid.videoQuality, .p1080)
        XCTAssertNil(invalid.confirmedVideoQuality)
        XCTAssertEqual(invalid.videoFrameRate, .fps60)
        invalid.videoQuality = .p2160
        invalid.videoFrameRate = .fps120
        let reloaded = RemoteSession(videoPreferences: store)
        defer { reloaded.stop() }
        XCTAssertEqual(reloaded.videoQuality, .p2160)
        XCTAssertEqual(reloaded.videoFrameRate, .fps120)
        store.set(-1, forKey: RemoteVideoFrameRate.preferenceKey)
        let resetFPS = RemoteSession(videoPreferences: store)
        defer { resetFPS.stop() }
        XCTAssertEqual(resetFPS.videoFrameRate, .fps60)
    }

    @MainActor
    func testTouchCannotCrossControlGrants() {
        let session = RemoteSession()
        defer { session.stop() }
        let link = session.add(name: "Synthetic", cloudID: nil)
        session.connected = true
        let viewport = MobileViewport()
        let bridge = MobileSurface(session: session, viewport: viewport).makeCoordinator()
        let view = MobileSurface.SurfaceView()
        view.coordinator = bridge
        view.synchronizeGestures()
        view.beginSequence()
        link.epoch = 1
        session.controlling = true
        XCTAssertFalse(view.authorized)
        view.beginSequence()
        XCTAssertTrue(view.authorized)
        session.controlling = false
        XCTAssertFalse(view.authorized)
        link.epoch = 2
        session.controlling = true
        XCTAssertFalse(view.authorized)
        view.beginSequence()
        XCTAssertTrue(view.authorized)
        viewport.endGesture()
        XCTAssertFalse(view.authorized)
        view.synchronizeGestures()
        view.beginSequence()
        XCTAssertTrue(view.authorized)
    }

    func testNoInputOutsideFrameAndNoInputWithoutVideo() async {
        await MainActor.run {
            let model = MobileViewport()
            let size = CGSize(width: 320, height: 320)
            let middle = CGPoint(x: 160, y: 160)
            XCTAssertNil(model.position(middle, in: size))
            model.media = CGSize(width: 1280, height: 720)
            XCTAssertNil(model.position(CGPoint(x: 160, y: 69), in: size))
            XCTAssertNil(model.position(CGPoint(x: 160, y: 251), in: size))
            XCTAssertEqual(model.position(middle, in: size), CGPoint(x: 0.5, y: 0.5))
        }
    }

    func testPointerProjectionAfterZoomAndPan() async {
        await MainActor.run {
            let model = MobileViewport()
            model.media = CGSize(width: 1280, height: 720)
            let viewport = CGSize(width: 320, height: 180)
            model.zoom = 2
            model.shift(CGPoint(x: 300, y: -120), viewport: viewport)
            XCTAssertEqual(model.offset, CGPoint(x: 160, y: -90))
            let point = CGPoint(x: 0.25, y: 0.75)
            let screen = CGPoint(x: 160, y: 90)
            XCTAssertEqual(model.position(screen, in: viewport), point)
            model.fit()
            XCTAssertEqual(model.zoom, 1)
            XCTAssertEqual(model.offset, .zero)
        }
    }

    @MainActor
    func testPinchPreservesOffCenterPixelUpToLimits() throws {
        let model = MobileViewport()
        model.media = CGSize(width: 1280, height: 720)
        let viewport = CGSize(width: 320, height: 180)
        let anchor = CGPoint(x: 80, y: 45)
        let pixel = try XCTUnwrap(model.position(anchor, in: viewport))
        for (factor, expected): (CGFloat, CGFloat) in [(1.5, 1.5), (10, 8), (2, 8), (0.5, 4), (0.1, 1)] {
            model.scale(by: factor, anchor: anchor, viewport: viewport)
            XCTAssertEqual(model.zoom, expected, accuracy: 0.0001)
            let actual = try XCTUnwrap(model.position(anchor, in: viewport))
            XCTAssertEqual(actual.x, pixel.x, accuracy: 0.0001)
            XCTAssertEqual(actual.y, pixel.y, accuracy: 0.0001)
        }
        XCTAssertEqual(model.offset, .zero)
    }

    @MainActor
    func testMovingPinchCenterAndRotationClamp() throws {
        let model = MobileViewport()
        model.media = CGSize(width: 1280, height: 720)
        let landscape = CGSize(width: 320, height: 180)
        let first = CGPoint(x: 80, y: 45)
        let second = CGPoint(x: 110, y: 55)
        let third = CGPoint(x: 90, y: 60)
        let pixel = try XCTUnwrap(model.position(first, in: landscape))
        model.transform(by: 2, from: first, to: second, viewport: landscape)
        XCTAssertEqual(model.position(second, in: landscape), pixel)
        model.transform(by: 1, from: second, to: third, viewport: landscape)
        XCTAssertEqual(model.position(third, in: landscape), pixel)
        model.shift(CGPoint(x: 1000, y: 1000), viewport: landscape)
        XCTAssertEqual(model.offset, CGPoint(x: 160, y: 90))
        let portrait = CGSize(width: 180, height: 320)
        model.shift(.zero, viewport: portrait)
        XCTAssertEqual(model.offset, CGPoint(x: 90, y: 0))
        XCTAssertNil(model.position(CGPoint(x: 90, y: 58), in: portrait))
        XCTAssertNotNil(model.position(CGPoint(x: 90, y: 59), in: portrait))
    }

    @MainActor
    func testInvalidPinchAndLetterboxNeverCreateInput() {
        let model = MobileViewport()
        let square = CGSize(width: 320, height: 320)
        let anchor = CGPoint(x: 80, y: 30)
        model.scale(by: 2, anchor: anchor, viewport: square)
        XCTAssertEqual(model.zoom, 1)
        model.media = CGSize(width: 1280, height: 720)
        model.scale(by: 1.5, anchor: anchor, viewport: square)
        XCTAssertNil(model.position(CGPoint(x: 80, y: 24), in: square))
        XCTAssertNotNil(model.position(CGPoint(x: 80, y: 26), in: square))
        for invalid in [CGFloat.nan, .infinity, 0, -1] {
            model.scale(by: invalid, anchor: anchor, viewport: square)
        }
        model.scale(by: 2, anchor: CGPoint(x: CGFloat.nan, y: 10), viewport: square)
        model.scale(by: 2, anchor: anchor, viewport: .zero)
        model.shift(CGPoint(x: 1, y: CGFloat.infinity), viewport: square)
        XCTAssertEqual(model.zoom, 1.5)
        XCTAssertEqual(model.offset, CGPoint(x: 40, y: 0))
    }
}
