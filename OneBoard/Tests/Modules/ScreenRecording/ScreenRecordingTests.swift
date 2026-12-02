import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

@MainActor
final class ScreenRecordingTests: XCTestCase {
    func testScreenRecordingStateAndFormattedElapsed() {
        let engine = ScreenRecordingEngine.shared
        XCTAssertFalse(ScreenRecordingState.idle.isRecording)
        XCTAssertFalse(ScreenRecordingState.selecting.isRecording)
        XCTAssertFalse(ScreenRecordingState.preparing(CGRect(x: 0, y: 0, width: 100, height: 100)).isRecording)
        XCTAssertTrue(ScreenRecordingState.recording(startedAt: Date()).isRecording)
        XCTAssertFalse(ScreenRecordingState.finishing.isRecording)

        let originalElapsed = engine.elapsedSeconds
        engine.elapsedSeconds = 125
        XCTAssertEqual(engine.formattedElapsed, "02:05")
        engine.elapsedSeconds = originalElapsed
    }

    func testScreenRecordingConfigDefaults() {
        let config = ScreenRecordingConfig()
        XCTAssertEqual(config.region, .zero)
        XCTAssertTrue(config.captureSystemAudio)
        XCTAssertFalse(config.captureMicrophone)
        XCTAssertEqual(config.fps, 60)
    }

    func testRecordingAnnotationStoreTextCommitCancelAndUndo() {
        let store = RecordingAnnotationStore.shared
        store.reset()

        store.pendingTextPoint = CGPoint(x: 40, y: 60)
        store.pendingTextDraft = "   \n  "
        store.commitPendingText()
        XCTAssertTrue(store.items.isEmpty, "Blank text draft should be ignored")
        XCTAssertNil(store.pendingTextPoint)

        store.pendingTextPoint = CGPoint(x: 80, y: 120)
        store.pendingTextDraft = "Cancelled"
        store.cancelPendingText()
        XCTAssertNil(store.pendingTextPoint)
        XCTAssertEqual(store.pendingTextDraft, "")
        XCTAssertTrue(store.items.isEmpty)

        store.pendingTextPoint = CGPoint(x: 80, y: 120)
        store.pendingTextDraft = "Keep"
        store.commitPendingText()
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.text, "Keep")

        store.pendingTextPoint = CGPoint(x: 10, y: 10)
        store.undo()
        XCTAssertNil(store.pendingTextPoint, "Undo with pending text should dismiss pending text first")
        XCTAssertEqual(store.items.count, 1)

        store.undo()
        XCTAssertTrue(store.items.isEmpty)
        store.reset()
    }

    func testRecordingAnnotationColorSwatches() {
        XCTAssertEqual(RecordingAnnotationStore.colorSwatches.count, 4)
        for hex in RecordingAnnotationStore.colorSwatches {
            let item = RecordingAnnotationItem(tool: .rectangle, colorHex: hex)
            _ = item.swiftUIColor
        }
    }
}
