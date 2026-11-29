import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class Batch8FeatureTests: XCTestCase {
    func testRecordingAnnotationStoreDrawUndoHideAndTextCommit() {
        let store = RecordingAnnotationStore.shared
        store.reset()

        store.activeTool = .pen
        store.items.append(RecordingAnnotationItem(tool: .pen, colorHex: "#FF3B30", points: [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 50)]))
        store.pendingTextPoint = CGPoint(x: 100, y: 100)
        store.pendingTextDraft = "重点讲解"
        store.commitPendingText()

        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.last?.tool, .text)
        XCTAssertEqual(store.items.last?.text, "重点讲解")

        store.toggleVisibility()
        XCTAssertFalse(store.annotationsVisible)
        store.toggleVisibility()
        XCTAssertTrue(store.annotationsVisible)

        store.undo()
        XCTAssertEqual(store.items.count, 1)
        store.clear()
        XCTAssertTrue(store.items.isEmpty)
        store.reset()
    }

    func testWindowCandidateHitTestingAndCamelCaseInitials() {
        let c1 = RecordingWindowCandidate(windowID: 1, frame: CGRect(x: 100, y: 100, width: 400, height: 300))
        let c2 = RecordingWindowCandidate(windowID: 2, frame: CGRect(x: 50, y: 50, width: 600, height: 500))
        let hit = ScreenRecordingOverlayController.hitWindowCandidate(at: CGPoint(x: 200, y: 200), in: [c1, c2])
        XCTAssertEqual(hit?.windowID, 1)
        XCTAssertNil(ScreenRecordingOverlayController.hitWindowCandidate(at: CGPoint(x: 10, y: 10), in: [c1, c2]))

        XCTAssertTrue(QuickLaunchBindings.matchesSearchQuery("WeChat", query: "wc"))
        XCTAssertTrue(QuickLaunchBindings.matchesSearchQuery("Visual Studio Code", query: "vsc"))
    }
}
