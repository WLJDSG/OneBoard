import AppKit
import XCTest
@testable import Thaw

final class AdaptiveMenuBarGlyphTests: XCTestCase {
    private func image(_ pixels: [UInt8]) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 3, height: 1,
                bitsPerComponent: 8, bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let data = try XCTUnwrap(context.data)
            pixels.withUnsafeBytes { data.copyMemory(from: $0.baseAddress!, byteCount: 12) }
            return try XCTUnwrap(context.makeImage())
        }
    func testOnlyUniformNeutralGlyphsBecomeTemplates() throws {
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
    func testTranslucentWifiMaskPreservesDisconnectedOpacityAndSignalLevels() throws {
        let original = try image([0,0,0,0, 48,48,48,48, 24,24,24,24])
        let mask = try XCTUnwrap(MenuBarGlyphAppearance.wifiTemplateMask(original))
        let context = try XCTUnwrap(CGContext(data: nil, width: 3, height: 1,
            bitsPerComponent: 8, bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(mask, in: CGRect(x: 0,y: 0,width: 3,height: 1))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(bytes[3], 0)
        XCTAssertEqual(bytes[7], 48)
        XCTAssertEqual(Int(bytes[11]), 24, accuracy: 1)
        XCTAssertNil(MenuBarGlyphAppearance.wifiTemplateMask(try image([0,0,0,0, 255,0,0,255, 255,255,255,255])))
        XCTAssertNil(MenuBarGlyphAppearance.wifiTemplateMask(try image([255,255,255,255, 255,255,255,255, 255,255,255,255])))
    }
}
