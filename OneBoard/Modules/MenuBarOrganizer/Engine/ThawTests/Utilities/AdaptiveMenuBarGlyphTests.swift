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
    func testTransparentCapturePaddingIsTrimmedWithoutChangingArtwork() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 60,
            bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 30, y: 20, width: 20, height: 20))
        let cropped = MenuBarGlyphAppearance.trimmingTransparentMargins(try XCTUnwrap(context.makeImage()))
        XCTAssertEqual(cropped.width, 24)
        XCTAssertEqual(cropped.height, 24)
        XCTAssertFalse(MenuBarGlyphAppearance.isNeutralGlyph(cropped))
        let size = MenuBarGlyphAppearance.presentationSize(for: CGSize(width: cropped.width, height: cropped.height))
        XCTAssertEqual(size, CGSize(width: 22, height: 22))
    }

    func testOpaqueAndEmptyCapturesKeepTheirBounds() throws {
        for alpha: CGFloat in [0, 1] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 60,
                bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(NSColor.black.withAlphaComponent(alpha).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
            let result = MenuBarGlyphAppearance.trimmingTransparentMargins(try XCTUnwrap(context.makeImage()))
            XCTAssertEqual(result.width, 80)
            XCTAssertEqual(result.height, 60)
        }
    }

    func testWideStatusTextKeepsAspectRatioAndReadableHeight() {
        let size = MenuBarGlyphAppearance.presentationSize(for: CGSize(width: 120, height: 16))
        XCTAssertEqual(size.height, 16)
        XCTAssertEqual(size.width / size.height, 7.5)
    }

}
