import CoreGraphics
import Foundation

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

        let mergeZone = frame.insetBy(dx: frame.width * 0.14, dy: frame.height * 0.14)
        return (index: index, isInMergeZone: mergeZone.contains(gridPoint))
    }
}
