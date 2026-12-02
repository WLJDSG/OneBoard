import CoreGraphics
import Foundation

/// 启动台拖拽命中结果：区分无命中、自身占位、合并热区与重排目标槽位。
enum LaunchpadDragTarget: Equatable, Sendable {
    case none
    case overSelf
    case merge(index: Int)
    case reorder(targetIndex: Int)
}

/// 纯数学 O(1) 启动台网格几何计算器：替代逐图标 GeometryReader + PreferenceKey 回流。
struct LaunchpadGridGeometry: Equatable, Sendable {
    let containerSize: CGSize
    let columns: Int
    let rows: Int
    let topPadding: CGFloat

    let horizontalInset: CGFloat
    let gridWidth: CGFloat
    let gridHeight: CGFloat
    let cellWidth: CGFloat
    let cellHeight: CGFloat
    let iconSize: CGFloat
    let tileWidth: CGFloat
    let tileHeight: CGFloat
    let rowSpacing: CGFloat
    let gridOriginX: CGFloat
    let gridOriginY: CGFloat

    init(
        containerSize: CGSize,
        columns: Int,
        rows: Int,
        topPadding: CGFloat = 12
    ) {
        let safeWidth = max(1, containerSize.width)
        let safeHeight = max(1, containerSize.height)
        let safeCols = max(1, columns)
        let safeRows = max(1, rows)

        self.containerSize = CGSize(width: safeWidth, height: safeHeight)
        self.columns = safeCols
        self.rows = safeRows
        self.topPadding = topPadding

        let hInset = max(48, safeWidth * 0.10)
        let gWidth = max(420, safeWidth - hInset * 2)
        let gHeight = max(280, safeHeight - topPadding * 2)
        let cWidth = gWidth / CGFloat(safeCols)
        let cHeight = gHeight / CGFloat(safeRows)
        let iSize = min(92, max(52, min(cWidth * 0.56, cHeight * 0.54)))
        let tWidth = min(112, cWidth)
        let tHeight = iSize + 36
        let rSpacing = max(12, (gHeight - CGFloat(safeRows) * tHeight) / CGFloat(safeRows))

        self.horizontalInset = hInset
        self.gridWidth = gWidth
        self.gridHeight = gHeight
        self.cellWidth = cWidth
        self.cellHeight = cHeight
        self.iconSize = iSize
        self.tileWidth = tWidth
        self.tileHeight = tHeight
        self.rowSpacing = rSpacing
        self.gridOriginX = (safeWidth - gWidth) / 2
        self.gridOriginY = topPadding
    }

    func tileCenter(at index: Int) -> CGPoint {
        let safeIndex = max(0, index)
        let row = safeIndex / columns
        let col = safeIndex % columns
        let x = gridOriginX + (CGFloat(col) + 0.5) * cellWidth
        let y = gridOriginY + CGFloat(row) * (tileHeight + rowSpacing) + tileHeight / 2
        return CGPoint(x: x, y: y)
    }

    func iconCenter(at index: Int) -> CGPoint {
        let center = tileCenter(at: index)
        return CGPoint(x: center.x, y: center.y - 12)
    }

    func tileFrame(at index: Int) -> CGRect {
        let center = tileCenter(at: index)
        return CGRect(
            x: center.x - tileWidth / 2,
            y: center.y - tileHeight / 2,
            width: tileWidth,
            height: tileHeight
        )
    }

    func rootPoint(fromGridPoint point: CGPoint, gridTopOffset: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: point.y + gridTopOffset)
    }

    func gridPoint(fromRootPoint point: CGPoint, gridTopOffset: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: point.y - gridTopOffset)
    }

    func mergeFrame(at index: Int) -> CGRect {
        let tCenter = tileCenter(at: index)
        let iCenter = iconCenter(at: index)
        let width = iconSize * 0.64
        let minY = iCenter.y - iconSize * 0.34
        let maxY = tCenter.y + iconSize * 0.28
        return CGRect(
            x: tCenter.x - width / 2,
            y: minY,
            width: width,
            height: max(1, maxY - minY)
        )
    }

    func mergeHoldFrame(at index: Int) -> CGRect {
        folderDropFrame(at: index)
    }

    func folderDropFrame(at index: Int) -> CGRect {
        let tCenter = tileCenter(at: index)
        let iCenter = iconCenter(at: index)
        let width = iconSize * 0.96
        let minY = iCenter.y - iconSize * 0.50
        let maxY = tCenter.y + iconSize * 0.42
        return CGRect(
            x: tCenter.x - width / 2,
            y: minY,
            width: width,
            height: max(1, maxY - minY)
        )
    }

    func dragTarget(
        gridPoint: CGPoint,
        itemCount: Int,
        draggedIndex: Int?,
        canMerge: Bool,
        activeMergeIndex: Int? = nil,
        isFolderAtIndex: ((Int) -> Bool)? = nil
    ) -> LaunchpadDragTarget {
        let rowStride = tileHeight + rowSpacing
        guard rowStride > 0, cellWidth > 0 else { return .none }

        let minX = gridOriginX - cellWidth * 0.5
        let maxX = gridOriginX + gridWidth + cellWidth * 0.5
        let minY = gridOriginY - 32
        let maxY = gridOriginY + CGFloat(rows) * rowStride + 32
        guard gridPoint.x >= minX, gridPoint.x <= maxX,
              gridPoint.y >= minY, gridPoint.y <= maxY else {
            return .none
        }

        let col = min(columns - 1, max(0, Int(floor((gridPoint.x - gridOriginX) / cellWidth))))
        let row = min(rows - 1, max(0, Int(floor((gridPoint.y - gridOriginY + rowSpacing / 2) / rowStride))))
        let cellIndex = row * columns + col

        if itemCount == 0 {
            return .reorder(targetIndex: 0)
        }
        if cellIndex >= itemCount {
            let tailTarget = draggedIndex != nil
                ? itemCount - 1
                : min(itemCount, columns * rows - 1)
            return .reorder(targetIndex: tailTarget)
        }
        if draggedIndex == cellIndex {
            return .overSelf
        }
        if canMerge {
            let isTargetFolder = isFolderAtIndex?(cellIndex) ?? false
            let hitFrame = (isTargetFolder || activeMergeIndex == cellIndex)
                ? mergeHoldFrame(at: cellIndex)
                : mergeFrame(at: cellIndex)
            if hitFrame.contains(gridPoint) {
                return .merge(index: cellIndex)
            }
        }

        let center = tileCenter(at: cellIndex)
        let isRightHalf = gridPoint.x >= center.x
        let targetIndex: Int
        if let draggedIndex {
            if draggedIndex < cellIndex {
                targetIndex = isRightHalf ? cellIndex : cellIndex - 1
            } else {
                targetIndex = isRightHalf ? cellIndex + 1 : cellIndex
            }
            if targetIndex == draggedIndex {
                return .overSelf
            }
        } else {
            targetIndex = isRightHalf ? min(cellIndex + 1, itemCount) : cellIndex
        }
        return .reorder(targetIndex: targetIndex)
    }

    func hitTest(gridPoint: CGPoint, itemCount: Int) -> (index: Int, isInMergeZone: Bool)? {
        guard itemCount > 0 else { return nil }
        let colFloat = (gridPoint.x - gridOriginX) / cellWidth
        let rowStride = tileHeight + rowSpacing
        guard rowStride > 0 else { return nil }
        let rowFloat = (gridPoint.y - gridOriginY) / rowStride

        let col = Int(floor(colFloat))
        let row = Int(floor(rowFloat))
        guard col >= 0, col < columns, row >= 0, row < rows else { return nil }

        let index = row * columns + col
        guard index >= 0, index < itemCount else { return nil }

        let frame = tileFrame(at: index)
        guard frame.contains(gridPoint) else { return nil }

        return (index: index, isInMergeZone: mergeFrame(at: index).contains(gridPoint))
    }
}
