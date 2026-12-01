import XCTest
@testable import OneBoardKit

final class LaunchpadGridGeometryTests: XCTestCase {
    func testIconSizeAndNonOverlappingFramesAcrossDisplays() {
        let sizes = [
            CGSize(width: 1440, height: 734),
            CGSize(width: 2560, height: 1274),
        ]

        for size in sizes {
            let geometry = LaunchpadGridGeometry(containerSize: size, columns: 7, rows: 5)
            XCTAssertGreaterThanOrEqual(geometry.iconSize, 52)
            XCTAssertLessThanOrEqual(geometry.iconSize, 92)

            let frames = (0..<35).map { geometry.tileFrame(at: $0) }
            for i in 0..<frames.count {
                for j in (i + 1)..<frames.count {
                    XCTAssertFalse(
                        frames[i].intersects(frames[j]),
                        "Frames \(i) and \(j) overlapped for size \(size)"
                    )
                }
            }
        }
    }

    func testTileCenterMonotonicity() {
        let geometry = LaunchpadGridGeometry(containerSize: CGSize(width: 1440, height: 734), columns: 7, rows: 5)
        for col in 0..<6 {
            XCTAssertLessThan(geometry.tileCenter(at: col).x, geometry.tileCenter(at: col + 1).x)
            XCTAssertEqual(geometry.tileCenter(at: col).y, geometry.tileCenter(at: col + 1).y, accuracy: 0.001)
        }
        for row in 0..<4 {
            let top = geometry.tileCenter(at: row * 7)
            let bottom = geometry.tileCenter(at: (row + 1) * 7)
            XCTAssertEqual(top.x, bottom.x, accuracy: 0.001)
            XCTAssertLessThan(top.y, bottom.y)
        }
    }

    func testHitTestDistinguishesMergeZoneAndReorderRing() {
        let geometry = LaunchpadGridGeometry(containerSize: CGSize(width: 1440, height: 734), columns: 7, rows: 5)
        let center = geometry.tileCenter(at: 8)
        let frame = geometry.tileFrame(at: 8)

        let centerHit = geometry.hitTest(gridPoint: center, itemCount: 20)
        XCTAssertEqual(centerHit?.index, 8)
        XCTAssertEqual(centerHit?.isInMergeZone, true)

        let edgePoint = CGPoint(x: frame.minX + 2, y: center.y)
        let edgeHit = geometry.hitTest(gridPoint: edgePoint, itemCount: 20)
        XCTAssertEqual(edgeHit?.index, 8)
        XCTAssertEqual(edgeHit?.isInMergeZone, false)

        let outsideEmpty = geometry.tileCenter(at: 25)
        XCTAssertNil(geometry.hitTest(gridPoint: outsideEmpty, itemCount: 20))
        XCTAssertNil(geometry.hitTest(gridPoint: CGPoint(x: 5, y: 5), itemCount: 20))
    }
}
