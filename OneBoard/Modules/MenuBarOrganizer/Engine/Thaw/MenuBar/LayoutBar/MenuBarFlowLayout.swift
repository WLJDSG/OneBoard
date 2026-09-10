// OneBoard menu-bar wrapping geometry. GPL-3.0.
import SwiftUI

nonisolated enum MenuBarFlowGeometry {
    struct Result {
        let frames: [CGRect]
        let size: CGSize
    }

    /// AppKit editor coordinates: choose the nearest row before comparing x positions.
    static func nearestIndex(to point: CGPoint, frames: [CGRect]) -> Int? {
        frames.indices.min {
            let dy0 = abs(frames[$0].midY - point.y)
            let dy1 = abs(frames[$1].midY - point.y)
            if abs(dy0 - dy1) > 1 { return dy0 < dy1 }
            return abs(frames[$0].midX - point.x) < abs(frames[$1].midX - point.x)
        }
    }

    static func finiteWidth(_ proposed: CGFloat) -> CGFloat {
        proposed.isFinite ? max(1, proposed) : 400
    }

    static func arrange(sizes: [CGSize], maxWidth: CGFloat, spacing: CGFloat, rowSpacing: CGFloat) -> Result {
        let limit = finiteWidth(maxWidth)
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var width: CGFloat = 0
        for size in sizes {
            let itemWidth = min(limit, max(0, size.width))
            if x > 0 && x + itemWidth > limit {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: itemWidth, height: size.height))
            width = max(width, x + itemWidth)
            rowHeight = max(rowHeight, size.height)
            x += itemWidth + spacing
        }
        return Result(frames: frames, size: CGSize(width: width, height: y + rowHeight))
    }
}

struct MenuBarFlowLayout: Layout {
    var maxWidth: CGFloat
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    private func arrangement(_ proposal: ProposedViewSize, _ subviews: Subviews) -> MenuBarFlowGeometry.Result {
        MenuBarFlowGeometry.arrange(
            sizes: subviews.map { $0.sizeThatFits(.unspecified) },
            maxWidth: min(maxWidth, proposal.width ?? maxWidth),
            spacing: spacing, rowSpacing: rowSpacing
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(proposal, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangement(ProposedViewSize(width: bounds.width, height: nil), subviews)
        for (view, frame) in zip(subviews, result.frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}
