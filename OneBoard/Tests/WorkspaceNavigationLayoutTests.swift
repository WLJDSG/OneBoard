import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class WorkspaceNavigationLayoutTests: XCTestCase {
    @MainActor
    func testLongSidebarTitlesKeepSingleRowWhenSelected() {
        for title in ["Claude Code 账号", "Claude Code Accounts", "文件与 Finder"] {
            let heights = [false, true].map { selected in
                let view = NSHostingView(rootView: WorkspaceNavigationItem(
                    title: title, icon: "person.crop.rectangle.stack", selected: selected, action: {}
                ).frame(width: 186))
                return view.fittingSize.height
            }
            XCTAssertEqual(heights[0], heights[1], accuracy: 0.5, title)
            XCTAssertLessThanOrEqual(heights[1], 40, title)
        }
    }
}
