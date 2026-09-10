// Adapted from Thaw 2.0.1 CaptureBoundsValidationTests / CapturedImageScaleTests.
// Copyright (Ice) © 2023–2025 Jordan Baird
// Copyright (Thaw) © 2026 Toni Förster
// Licensed under the GNU GPLv3. OneBoard adaptation: XCTest assertions.
import AppKit
import XCTest
@testable import OneBoardKit

final class ThawWindowCaptureTests: XCTestCase {
    func testHiddenNegativeCoordinatesAreValidButDegenerateBoundsAreNot() {
        XCTAssertTrue(ThawWindowCapture.isValidCaptureBounds(CGRect(x: -10000, y: 0, width: 34, height: 39), scale: 2))
        for size in [CGSize(width: 0, height: 39), CGSize(width: -1, height: 39),
                     CGSize(width: 34, height: 0), CGSize(width: 34, height: -1)] {
            XCTAssertFalse(ThawWindowCapture.isValidCaptureBounds(CGRect(origin: .zero, size: size)))
        }
        XCTAssertFalse(ThawWindowCapture.isValidCaptureBounds(.infinite))
        XCTAssertFalse(ThawWindowCapture.isValidCaptureBounds(CGRect(x: CGFloat.nan, y: 0, width: 34, height: 39)))
    }

    func testTextureLimitIsCheckedInPixelsBeforeCallingWindowServer() {
        XCTAssertTrue(ThawWindowCapture.isValidCaptureBounds(CGRect(x: 0, y: 0, width: 8192, height: 39), scale: 2))
        XCTAssertFalse(ThawWindowCapture.isValidCaptureBounds(CGRect(x: 0, y: 0, width: 8193, height: 39), scale: 2))
        for scale in [CGFloat.nan, .infinity, 0, -1] {
            XCTAssertFalse(ThawWindowCapture.isValidCaptureBounds(CGRect(x: 0, y: 0, width: 34, height: 39), scale: scale))
        }
    }

    func testMixedDisplayCaptureUsesActualPixelScale() {
        XCTAssertEqual(ThawWindowCapture.resolvedScale(imagePixelWidth: 68, boundsWidth: 34, expected: 1), 2)
        XCTAssertEqual(ThawWindowCapture.resolvedScale(imagePixelWidth: 34, boundsWidth: 34, expected: 2), 1)
        XCTAssertNil(ThawWindowCapture.resolvedScale(imagePixelWidth: 90, boundsWidth: 34, expected: 2))
        XCTAssertNil(ThawWindowCapture.resolvedScale(imagePixelWidth: 0, boundsWidth: 34, expected: 2))
    }

    func testEmptyWindowListCannotCallCapture() {
        XCTAssertNil(ThawWindowCapture.createCGWindowArray(with: []))
        XCTAssertNil(ThawWindowCapture.createCGWindowArray(with: [0]))
    }
}
