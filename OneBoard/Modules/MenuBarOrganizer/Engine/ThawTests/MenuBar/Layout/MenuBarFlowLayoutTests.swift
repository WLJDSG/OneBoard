// OneBoard wrapping regressions. GPL-3.0.
import SwiftUI
import Testing
@testable import Thaw

@Suite("Menu bar wrapping")
struct MenuBarFlowLayoutTests {
    @Test func wrapsWithoutOverlapAndPreservesOrder() {
        let sizes = [CGSize(width: 32, height: 32), CGSize(width: 100, height: 32), CGSize(width: 32, height: 32), CGSize(width: 32, height: 32)]
        let result = MenuBarFlowGeometry.arrange(sizes: sizes, maxWidth: 160, spacing: 12, rowSpacing: 12)
        #expect(result.frames[0].origin == .zero)
        #expect(result.frames[1].minX == 44)
        #expect(result.frames[2].origin == CGPoint(x: 0, y: 44))
        #expect(result.frames[3].origin == CGPoint(x: 44, y: 44))
        #expect(result.size.height == 76)
        for i in result.frames.indices {
            #expect(result.frames[i].maxX <= 160)
            for j in result.frames.indices where j > i { #expect(!result.frames[i].intersects(result.frames[j])) }
        }
    }

    @Test func unboundedSwiftUIProbesNeverReachAutoLayout() {
        for width in [CGFloat.infinity, -.infinity, .nan, 0, -1, 480] {
            let finite = MenuBarFlowGeometry.finiteWidth(width)
            #expect(finite.isFinite)
            #expect(finite > 0)
        }
        #expect(MenuBarFlowGeometry.finiteWidth(480) == 480)
    }

    @Test func exactFitDoesNotCreateExtraRow() {
        let result = MenuBarFlowGeometry.arrange(sizes: Array(repeating: CGSize(width: 32, height: 32), count: 3), maxWidth: 120, spacing: 12, rowSpacing: 12)
        #expect(result.size == CGSize(width: 120, height: 32))
    }

    @Test func wideItemIsBoundedAndNextItemWraps() {
        let result = MenuBarFlowGeometry.arrange(sizes: [CGSize(width: 800, height: 32), CGSize(width: 32, height: 32)], maxWidth: 240, spacing: 12, rowSpacing: 12)
        #expect(result.frames[0].width == 240)
        #expect(result.frames[1].minY == 44)
    }

    @Test func emptyAndNarrowWidthsRemainFinite() {
        let empty = MenuBarFlowGeometry.arrange(sizes: [], maxWidth: 0, spacing: 12, rowSpacing: 12)
        #expect(empty.size == .zero)
        let narrow = MenuBarFlowGeometry.arrange(sizes: [CGSize(width: 32, height: 32)], maxWidth: 0, spacing: 12, rowSpacing: 12)
        #expect(narrow.frames[0].width == 1)
        #expect(narrow.size.height == 32)
    }

    @Test func dropTargetsSecondRowAndRowEnds() {
        let frames = [CGRect(x: 0, y: 44, width: 32, height: 32), CGRect(x: 44, y: 44, width: 32, height: 32), CGRect(x: 0, y: 0, width: 32, height: 32), CGRect(x: 44, y: 0, width: 32, height: 32)]
        #expect(MenuBarFlowGeometry.nearestIndex(to: CGPoint(x: 16, y: 16), frames: frames) == 2)
        #expect(MenuBarFlowGeometry.nearestIndex(to: CGPoint(x: 160, y: 16), frames: frames) == 3)
        #expect(MenuBarFlowGeometry.nearestIndex(to: CGPoint(x: 16, y: 60), frames: frames) == 0)
        #expect(MenuBarFlowGeometry.nearestIndex(to: .zero, frames: []) == nil)
    }
}
