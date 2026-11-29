import AppKit
import CoreGraphics
@testable import OneBoardKit
import XCTest

final class ScreenshotOverlayCropTests: XCTestCase {
    func testCapturePlanCreatesIndependentEntryForRightExternalDisplay() {
        let frames = [
            CGRect(x: 0, y: 0, width: 1512, height: 982),
            CGRect(x: 1512, y: 0, width: 2560, height: 1440),
        ]

        let plans = ScreenshotDisplayCapturePlan.make(screenFrames: frames)

        XCTAssertEqual(plans.count, 2)
        XCTAssertEqual(plans[0].displayNumber, 1)
        XCTAssertEqual(plans[0].screenFrame, frames[0])
        XCTAssertEqual(plans[1].displayNumber, 2)
        XCTAssertEqual(plans[1].screenFrame, frames[1])
    }

    func testScreenRectKeepsTopSelectionAtTopOfScreen() {
        let screenFrame = CGRect(x: -1440, y: 120, width: 1440, height: 900)
        let overlayRect = CGRect(x: 100, y: 700, width: 400, height: 120)

        let result = ScreenshotCropMapper.screenRect(
            forOverlayRect: overlayRect,
            screenFrame: screenFrame
        )

        XCTAssertEqual(result, CGRect(x: -1340, y: 820, width: 400, height: 120))
    }

    func testCropRectStillFlipsYForCGImagePixels() {
        let result = ScreenshotCropMapper.cropRect(
            forOverlayRect: CGRect(x: 100, y: 700, width: 400, height: 120),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            imagePixelSize: CGSize(width: 2880, height: 1800)
        )

        XCTAssertEqual(result, CGRect(x: 200, y: 160, width: 800, height: 240))
    }

    func testCropRectClampsSelectionToCapturedImageBounds() {
        let crop = ScreenshotCropMapper.cropRect(
            forOverlayRect: CGRect(x: 980, y: 700, width: 80, height: 80),
            screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 750),
            imagePixelSize: CGSize(width: 2000, height: 1500)
        )

        XCTAssertEqual(crop, CGRect(x: 1960, y: 0, width: 40, height: 100))
    }

    func testMaskWithTightSelectionRectDoesNotDoubleCropMenuContent() throws {
        // 模拟 NSMenu：外框 200x160，左右各有 20pt 透明阴影留白，实际内容区在 x: 20..<180
        let windowRect = CGRect(x: 100, y: 100, width: 200, height: 160)
        let contentRect = CGRect(x: 120, y: 110, width: 160, height: 140)
        let outline = CGPath(rect: contentRect, transform: nil)
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: windowRect, outline: outline)
        XCTAssertEqual(effectiveRect, contentRect)

        // 生成已按 effectiveRect 裁剪好的图像（160x140 不透明白色）
        let width = Int(effectiveRect.width)
        let height = Int(effectiveRect.height)
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let croppedImage = NSImage(cgImage: cg, size: effectiveRect.size)

        // 使用 effectiveRect 做 mask，左边缘像素 (x=5) 应保持完全不透明
        let masked = ScreenshotWindowOutline.mask(croppedImage, selection: effectiveRect, outline: outline)
        let maskedCG = try XCTUnwrap(masked.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: maskedCG)
        let leftEdgeAlpha = try XCTUnwrap(rep.colorAt(x: 5, y: height / 2)).alphaComponent
        let rightEdgeAlpha = try XCTUnwrap(rep.colorAt(x: width - 5, y: height / 2)).alphaComponent
        XCTAssertGreaterThan(leftEdgeAlpha, 0.9)
        XCTAssertGreaterThan(rightEdgeAlpha, 0.9)
    }
}
