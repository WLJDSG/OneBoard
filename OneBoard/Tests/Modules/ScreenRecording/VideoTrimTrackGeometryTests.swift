import XCTest
@testable import OneBoardKit

final class VideoTrimTrackGeometryTests: XCTestCase {
    func testSecondsAndCoordinateRoundTrip() {
        let width: CGFloat = 600
        let duration = 16.0
        XCTAssertEqual(VideoTrimTrackGeometry.x(forSeconds: 0, duration: duration, width: width), 0, accuracy: 0.001)
        XCTAssertEqual(VideoTrimTrackGeometry.x(forSeconds: 16, duration: duration, width: width), 600, accuracy: 0.001)
        XCTAssertEqual(VideoTrimTrackGeometry.seconds(atX: 300, duration: duration, width: width), 8.0, accuracy: 0.001)
        XCTAssertEqual(VideoTrimTrackGeometry.seconds(atX: -20, duration: duration, width: width), 0.0, accuracy: 0.001)
        XCTAssertEqual(VideoTrimTrackGeometry.seconds(atX: 680, duration: duration, width: width), 16.0, accuracy: 0.001)
    }

    func testHitTestIdentifiesStartEndAndScrub() {
        let width: CGFloat = 600
        let duration = 20.0
        XCTAssertEqual(
            VideoTrimTrackGeometry.hitTest(x: 8, start: 0, end: 20, duration: duration, width: width),
            .start
        )
        XCTAssertEqual(
            VideoTrimTrackGeometry.hitTest(x: 592, start: 0, end: 20, duration: duration, width: width),
            .end
        )
        XCTAssertEqual(
            VideoTrimTrackGeometry.hitTest(x: 300, start: 0, end: 20, duration: duration, width: width),
            .scrub
        )
    }

    func testUpdatedRangeRespectsMinGapAndBounds() {
        let width: CGFloat = 600
        let duration = 10.0

        let movedStart = VideoTrimTrackGeometry.updatedRange(
            mode: .start,
            x: 150,
            start: 0,
            end: 10,
            duration: duration,
            width: width
        )
        XCTAssertEqual(movedStart.start, 2.5, accuracy: 0.001)
        XCTAssertEqual(movedStart.end, 10.0, accuracy: 0.001)
        XCTAssertEqual(movedStart.preview, 2.5, accuracy: 0.001)

        // 起点不能超过终点减去最小间隔 0.2s
        let clampedStart = VideoTrimTrackGeometry.updatedRange(
            mode: .start,
            x: 590,
            start: 0,
            end: 5.0,
            duration: duration,
            width: width
        )
        XCTAssertEqual(clampedStart.start, 4.8, accuracy: 0.001)

        let movedEnd = VideoTrimTrackGeometry.updatedRange(
            mode: .end,
            x: 450,
            start: 2.0,
            end: 10.0,
            duration: duration,
            width: width
        )
        XCTAssertEqual(movedEnd.end, 7.5, accuracy: 0.001)
        XCTAssertEqual(movedEnd.preview, 7.5, accuracy: 0.001)
    }

    func testTickStepKeepsRulerReadable() {
        XCTAssertEqual(VideoTrimTrackGeometry.tickStep(duration: 8), 1)
        XCTAssertEqual(VideoTrimTrackGeometry.tickStep(duration: 20), 2)
        XCTAssertEqual(VideoTrimTrackGeometry.tickStep(duration: 60), 5)
        XCTAssertEqual(VideoTrimTrackGeometry.tickStep(duration: 150), 10)
        XCTAssertEqual(VideoTrimTrackGeometry.tickStep(duration: 400), 30)
        XCTAssertEqual(VideoTrimTrackGeometry.tickStep(duration: 3600), 60)
    }
}
