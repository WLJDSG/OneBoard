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

        let iconCenter = geometry.iconCenter(at: 8)
        let iconCenterHit = geometry.hitTest(gridPoint: iconCenter, itemCount: 20)
        XCTAssertEqual(iconCenterHit?.index, 8)
        XCTAssertEqual(iconCenterHit?.isInMergeZone, true)

        let edgePoint = CGPoint(x: frame.minX + 2, y: center.y)
        let edgeHit = geometry.hitTest(gridPoint: edgePoint, itemCount: 20)
        XCTAssertEqual(edgeHit?.index, 8)
        XCTAssertEqual(edgeHit?.isInMergeZone, false)

        let outsideEmpty = geometry.tileCenter(at: 25)
        XCTAssertNil(geometry.hitTest(gridPoint: outsideEmpty, itemCount: 20))
        XCTAssertNil(geometry.hitTest(gridPoint: CGPoint(x: 5, y: 5), itemCount: 20))
    }

    func testDragTargetEliminatesDeadZonesBetweenIcons() {
        let geometry = LaunchpadGridGeometry(containerSize: CGSize(width: 1440, height: 734), columns: 7, rows: 5)
        let leftCenter = geometry.tileCenter(at: 1)
        let rightCenter = geometry.tileCenter(at: 2)
        let gapPoint = CGPoint(x: (leftCenter.x + rightCenter.x) / 2, y: leftCenter.y)

        XCTAssertNil(geometry.hitTest(gridPoint: gapPoint, itemCount: 20))
        let target = geometry.dragTarget(gridPoint: gapPoint, itemCount: 20, draggedIndex: 5, canMerge: true)
        XCTAssertNotEqual(target, .none)
        if case .reorder = target {
            // 间隙区稳定解析为重排目标
        } else {
            XCTFail("Expected reorder in horizontal gap, got \(target)")
        }

        let row0Center = geometry.tileCenter(at: 1)
        let row1Center = geometry.tileCenter(at: 8)
        let verticalGap = CGPoint(x: row0Center.x, y: (row0Center.y + row1Center.y) / 2)
        let verticalTarget = geometry.dragTarget(gridPoint: verticalGap, itemCount: 20, draggedIndex: 5, canMerge: true)
        if case .reorder = verticalTarget {
            // 行间距区也稳定解析为重排目标
        } else {
            XCTFail("Expected reorder in vertical gap, got \(verticalTarget)")
        }
    }

    func testDragTargetRightwardAndLeftwardAdjacentSlotsAndMergeCore() {
        let geometry = LaunchpadGridGeometry(containerSize: CGSize(width: 1440, height: 734), columns: 7, rows: 5)
        let rightNeighborCenter = geometry.tileCenter(at: 2)

        // 向右拖拽到紧邻右侧图标：左半区不逃跑（overSelf），中心进入 merge，右半区触发重排到 2
        let leftHalf = CGPoint(x: rightNeighborCenter.x - geometry.iconSize * 0.4, y: rightNeighborCenter.y)
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: leftHalf, itemCount: 20, draggedIndex: 1, canMerge: true),
            .overSelf
        )
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: rightNeighborCenter, itemCount: 20, draggedIndex: 1, canMerge: true),
            .merge(index: 2)
        )
        let rightHalf = CGPoint(x: rightNeighborCenter.x + geometry.iconSize * 0.4, y: rightNeighborCenter.y)
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: rightHalf, itemCount: 20, draggedIndex: 1, canMerge: true),
            .reorder(targetIndex: 2)
        )

        // 向左拖拽到紧邻左侧图标：右半区不逃跑（overSelf），左半区触发重排到 1
        let leftNeighborCenter = geometry.tileCenter(at: 1)
        let leftNeighborRightHalf = CGPoint(x: leftNeighborCenter.x + geometry.iconSize * 0.4, y: leftNeighborCenter.y)
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: leftNeighborRightHalf, itemCount: 20, draggedIndex: 2, canMerge: true),
            .overSelf
        )
        let leftNeighborLeftHalf = CGPoint(x: leftNeighborCenter.x - geometry.iconSize * 0.4, y: leftNeighborCenter.y)
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: leftNeighborLeftHalf, itemCount: 20, draggedIndex: 2, canMerge: true),
            .reorder(targetIndex: 1)
        )

        // 文件夹拖拽（canMerge: false）在中心点也返回 reorder 而非 merge
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: rightNeighborCenter, itemCount: 20, draggedIndex: 1, canMerge: false),
            .reorder(targetIndex: 2)
        )
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: rightHalf, itemCount: 20, draggedIndex: 1, canMerge: false),
            .reorder(targetIndex: 2)
        )

        // 拖拽 App 到文件夹图标边缘（mergeFrame 外、folderDropFrame 内）也返回 merge，防止文件夹被挤走
        XCTAssertFalse(geometry.mergeFrame(at: 2).contains(rightHalf))
        XCTAssertTrue(geometry.folderDropFrame(at: 2).contains(rightHalf))
        XCTAssertEqual(
            geometry.dragTarget(
                gridPoint: rightHalf,
                itemCount: 20,
                draggedIndex: 1,
                canMerge: true,
                isFolderAtIndex: { $0 == 2 }
            ),
            .merge(index: 2)
        )
    }

    func testDragTargetTailEmptySlotAndZeroOscillationFixedPoint() {
        let geometry = LaunchpadGridGeometry(containerSize: CGSize(width: 1440, height: 734), columns: 7, rows: 5)
        let tailPoint = geometry.tileCenter(at: 25)
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: tailPoint, itemCount: 20, draggedIndex: 3, canMerge: true),
            .reorder(targetIndex: 19)
        )
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: tailPoint, itemCount: 20, draggedIndex: nil, canMerge: true),
            .reorder(targetIndex: 20)
        )

        // 不动点验证：无论在哪个格子触发 reorder，移动后在同一坐标再次查询都不会跳回原位或振荡
        for dragged in [0, 3, 10, 19] {
            for cell in 0..<20 {
                let center = geometry.tileCenter(at: cell)
                let offsets: [CGFloat] = [-geometry.cellWidth * 0.42, geometry.cellWidth * 0.42]
                for dx in offsets {
                    let pt = CGPoint(x: center.x + dx, y: center.y)
                    let first = geometry.dragTarget(gridPoint: pt, itemCount: 20, draggedIndex: dragged, canMerge: false)
                    if case .reorder(let newIndex) = first {
                        let second = geometry.dragTarget(gridPoint: pt, itemCount: 20, draggedIndex: newIndex, canMerge: false)
                        switch second {
                        case .overSelf:
                            break
                        case .reorder(let secondIndex):
                            XCTAssertEqual(secondIndex, newIndex, "Oscillation detected for dragged=\(dragged) at cell=\(cell)")
                        default:
                            XCTFail("Unexpected second target \(second) after move to \(newIndex)")
                        }
                    }
                }
            }
        }
    }

    func testActiveMergeIndexHysteresisPreventsMicroDriftReorder() {
        let geometry = LaunchpadGridGeometry(containerSize: CGSize(width: 1440, height: 734), columns: 7, rows: 5)
        let targetCenter = geometry.tileCenter(at: 2)
        let edgePoint = CGPoint(x: targetCenter.x + geometry.iconSize * 0.4, y: targetCenter.y)

        XCTAssertEqual(
            geometry.dragTarget(gridPoint: edgePoint, itemCount: 20, draggedIndex: 1, canMerge: true, activeMergeIndex: nil),
            .reorder(targetIndex: 2)
        )
        XCTAssertEqual(
            geometry.dragTarget(gridPoint: edgePoint, itemCount: 20, draggedIndex: 1, canMerge: true, activeMergeIndex: 2),
            .merge(index: 2)
        )
    }
}
