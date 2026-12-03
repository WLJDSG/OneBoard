import AppKit
import Carbon.HIToolbox
import Foundation
import XCTest
@testable import OneBoardKit

final class RecordingPostProcessTests: XCTestCase {
    func testTrimRangeValidation() {
        XCTAssertTrue(RecordingTrimRange(startSeconds: 1.0, endSeconds: 5.5).isValid(forTotalDuration: 10.0))
        XCTAssertFalse(RecordingTrimRange(startSeconds: 5.0, endSeconds: 5.1).isValid(forTotalDuration: 10.0))
        XCTAssertFalse(RecordingTrimRange(startSeconds: -1.0, endSeconds: 4.0).isValid(forTotalDuration: 10.0))
        XCTAssertFalse(RecordingTrimRange(startSeconds: 2.0, endSeconds: 12.0).isValid(forTotalDuration: 10.0))
    }

    func testGIFExportOptionsClamping() {
        let low = RecordingGIFExportOptions(fps: 6, maxWidth: 100)
        XCTAssertEqual(low.clampedFPS, 10)
        XCTAssertEqual(low.clampedMaxWidth, 320)

        let mid = RecordingGIFExportOptions(fps: 15, maxWidth: 960)
        XCTAssertEqual(mid.clampedFPS, 15)
        XCTAssertEqual(mid.frameDelay, 1.0 / 15.0, accuracy: 0.0001)

        let high = RecordingGIFExportOptions(fps: 60, maxWidth: 4000)
        XCTAssertEqual(high.clampedFPS, 24)
        XCTAssertEqual(high.clampedMaxWidth, 1920)
    }

    func testKeystrokeFormatterAndRepeatCollapse() {
        let cmdC = KeystrokeDisplayFormatter.format(keyCode: UInt16(kVK_ANSI_C), modifiers: [.command], characters: "c")
        XCTAssertEqual(cmdC, "⌘C")

        let backspace = KeystrokeDisplayFormatter.format(keyCode: UInt16(kVK_Delete), modifiers: [], characters: nil)
        XCTAssertEqual(backspace, "⌫")

        let t0 = Date()
        var badges: [KeystrokeBadge] = []
        badges = KeystrokeDisplayFormatter.appendBadge(label: "⌫", to: badges, now: t0)
        badges = KeystrokeDisplayFormatter.appendBadge(label: "⌫", to: badges, now: t0.addingTimeInterval(0.2))
        badges = KeystrokeDisplayFormatter.appendBadge(label: "⌫", to: badges, now: t0.addingTimeInterval(0.4))
        XCTAssertEqual(badges.count, 1)
        XCTAssertEqual(badges[0].displayText, "⌫ ×3")
    }
}
