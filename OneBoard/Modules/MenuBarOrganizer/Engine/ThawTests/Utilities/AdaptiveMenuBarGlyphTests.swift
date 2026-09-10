import AppKit
import XCTest
@testable import Thaw

final class AdaptiveMenuBarGlyphTests: XCTestCase {
    func testOnlyUniformNeutralGlyphsBecomeTemplates() throws {
        func image(_ pixels: [UInt8]) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 3, height: 1,
                bitsPerComponent: 8, bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let data = try XCTUnwrap(context.data)
            pixels.withUnsafeBytes { data.copyMemory(from: $0.baseAddress!, byteCount: 12) }
            return try XCTUnwrap(context.makeImage())
        }
        let clear: [UInt8] = [0, 0, 0, 0]
        let white: [UInt8] = [255, 255, 255, 255]
        let black: [UInt8] = [0, 0, 0, 255]
        let red: [UInt8] = [255, 0, 0, 255]
        XCTAssertTrue(MenuBarGlyphAppearance.isNeutralGlyph(try image(clear + white + white)))
        XCTAssertTrue(MenuBarGlyphAppearance.isNeutralGlyph(try image(clear + black + black)))
        XCTAssertFalse(MenuBarGlyphAppearance.isNeutralGlyph(try image(clear + red + white)))
        XCTAssertFalse(MenuBarGlyphAppearance.isNeutralGlyph(try image(clear + black + white)))
        XCTAssertFalse(MenuBarGlyphAppearance.isNeutralGlyph(try image(white + white + white)))
    }
}
