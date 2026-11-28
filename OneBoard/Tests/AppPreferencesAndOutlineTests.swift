import AppKit
import XCTest
import ScreenCaptureKit
@testable import OneBoardKit

final class AppPreferencesAndOutlineTests: XCTestCase {
    func testLanguagesTranslateInterfaceButPreserveUnknownContent() {
        XCTAssertEqual(L10n.translate("App 设置", language: "en"), "App Settings")
        XCTAssertEqual(L10n.translate("剪贴板", language: "zh-Hant"), "剪貼板")
        XCTAssertEqual(L10n.translate("App 设置", language: "zh-Hans"), "App 设置")
        XCTAssertEqual(L10n.translate("my-provider-key", language: "en"), "my-provider-key")
        XCTAssertEqual(L10n.format("完成：%@", "软件 %@ $1"), "完成：软件 %@ $1")
    }

    func testEnglishFormatPlaceholdersMatchSource() {
        for (key, value) in L10n.english {
            XCTAssertEqual(key.components(separatedBy: "%@").count, value.components(separatedBy: "%@").count, key)
        }
    }

    func testActualAlphaOutlinePreservesAsymmetricCorners() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 10, y: 0, width: 90, height: 100))
        ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 90))
        let cg = try XCTUnwrap(ctx.makeImage())
        let rect = CGRect(x: 20, y: 30, width: 100, height: 100)
        let path = try XCTUnwrap(ScreenshotWindowOutline.path(image: cg, in: rect))
        XCTAssertFalse(path.contains(CGPoint(x: 21, y: 129)), "透明的左上角不能被当作窗口内容")
        XCTAssertTrue(path.contains(CGPoint(x: 21, y: 31)), "方形左下角不能被统一圆角裁掉")
        XCTAssertTrue(path.contains(CGPoint(x: 119, y: 129)))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let image = NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: rect.size)
        let masked = ScreenshotWindowOutline.mask(image, selection: rect, outline: path)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(masked.tiffRepresentation)))
        XCTAssertEqual(bitmap.pixelsWide, 100)
        XCTAssertEqual(bitmap.pixelsHigh, 100)
        XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: 1, y: 1)).alphaComponent, 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: 1, y: 98)).alphaComponent, 1, accuracy: 0.01)
    }

    func testTranslucentWindowMaterialDoesNotCollapseToOpaqueText() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 80, height: 80, bitsPerComponent: 8,
            bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.3))
        ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 20, y: 30, width: 40, height: 10))
        let rect = CGRect(x: 0, y: 0, width: 80, height: 80)
        let path = try XCTUnwrap(ScreenshotWindowOutline.path(image: try XCTUnwrap(ctx.makeImage()), in: rect))
        XCTAssertEqual(path.boundingBoxOfPath, rect)
        XCTAssertTrue(path.contains(CGPoint(x: 5, y: 5)))
    }

    func testDisconnectedAlphaRowsDoNotBridgeTransparentGap() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 80, height: 80, bitsPerComponent: 8,
            bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 5, y: 5, width: 20, height: 20))
        ctx.fill(CGRect(x: 55, y: 55, width: 20, height: 20))
        let path = try XCTUnwrap(ScreenshotWindowOutline.path(image: try XCTUnwrap(ctx.makeImage()), in: CGRect(x: 0, y: 0, width: 80, height: 80)))
        XCTAssertFalse(path.contains(CGPoint(x: 40, y: 40)))
        XCTAssertTrue(path.contains(CGPoint(x: 15, y: 15)))
        XCTAssertTrue(path.contains(CGPoint(x: 65, y: 65)))
    }

    func testCrossDisplayOutlineStaysInsideLocalCandidate() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 80, height: 80, bitsPerComponent: 8,
            bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        let full = CGRect(x: -40, y: -20, width: 80, height: 80)
        let local = CGRect(x: 0, y: 0, width: 40, height: 60)
        let path = try XCTUnwrap(ScreenshotWindowOutline.path(image: try XCTUnwrap(ctx.makeImage()), in: full, clippingTo: local))
        XCTAssertEqual(path.boundingBoxOfPath, local)
        XCTAssertFalse(path.contains(CGPoint(x: -10, y: 10)))
        XCTAssertTrue(path.contains(CGPoint(x: 10, y: 10)))
    }

    func testWindowCaptureUsesFilterScaleAndFillsOutputCanvas() {
        for scale: CGFloat in [1, 2] {
            let config = ScreenshotWindowOutline.configuration(contentSize: CGSize(width: 2560, height: 1410), pointPixelScale: scale)
            XCTAssertEqual(config.width, Int(2560 * scale))
            XCTAssertEqual(config.height, Int(1410 * scale))
            XCTAssertTrue(config.scalesToFit, "禁止因输出画布大于原生内容而产生四分之一轮廓")
            XCTAssertTrue(config.ignoreShadowsSingleWindow)
            XCTAssertEqual(config.backgroundColor.alpha, 0)
        }
    }

    func testCaptureBackgroundSurvivesConfigurationCopy() throws {
        let config = SCStreamConfiguration()
        autoreleasepool { config.backgroundColor = ScreenshotWindowOutline.captureBackgroundColor }
        for _ in 0..<100 {
            let copy = try XCTUnwrap(config.copy() as? SCStreamConfiguration)
            XCTAssertEqual(copy.backgroundColor.alpha, 0)
        }
    }

    func testOpaqueWindowKeepsSquareCorners() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let path = try XCTUnwrap(ScreenshotWindowOutline.path(image: try XCTUnwrap(ctx.makeImage()), in: CGRect(x: 0, y: 0, width: 40, height: 40)))
        XCTAssertTrue(path.contains(CGPoint(x: 0.5, y: 0.5)))
        XCTAssertTrue(path.contains(CGPoint(x: 39.5, y: 39.5)))
    }

    func testWindowOutlineIgnoresOuterShadowHaloAndTightensSelectionRect() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 120, height: 120, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // 外围淡阴影光晕（alpha = 0.08，约 20/255）
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.08))
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        // 内部真实窗口主体（60x60）
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 30, y: 30, width: 60, height: 60))

        let full = CGRect(x: 100, y: 200, width: 120, height: 120)
        let path = try XCTUnwrap(ScreenshotWindowOutline.path(image: try XCTUnwrap(ctx.makeImage()), in: full))
        let tight = ScreenshotWindowOutline.tightSelectionRect(for: full, outline: path)
        XCTAssertEqual(tight, CGRect(x: 130, y: 230, width: 60, height: 60))
    }
}
