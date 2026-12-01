import AppKit
import XCTest
@testable import OneBoardKit

final class LongScreenshotOverlayRegressionTests: XCTestCase {
    // 模拟聊天页底部固定渐隐区及跳到底部按钮，内容本身随页面滚动。
    private func frame(offset: Int, footer: Bool = true) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 240,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 480, bitsPerPixel: 32)!
        for y in 0..<240 {
            for x in 0..<120 {
                let value: CGFloat = ((y + offset) * 7919 + x * 37 + (y + offset) * x * 17) % 251 < 80 ? 0 : 1
                var color = NSColor(deviceRed: value, green: value, blue: value, alpha: 1)
                if footer && y >= 216 {
                    color = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
                    if y == 216 || (x >= 54 && x < 66 && y >= 220 && y < 236) {
                        color = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
                    }
                }
                rep.setColor(color, atX: x, y: y)
            }
        }
        let image = NSImage(size: CGSize(width: 120, height: 240))
        image.addRepresentation(rep)
        return image
    }

    func testFixedFooterDoesNotStopScrollMatching() throws {
        for offset in [20, 40, 80, 120] {
            let shift = try XCTUnwrap(LongScreenshotStitcher.verticalShift(frame(offset: 0), frame(offset: offset)))
            XCTAssertEqual(shift, CGFloat(offset), accuracy: 0.01)
        }
    }

    func testAppendReplacesOldFooterWithUnobscuredOverlap() throws {
        var output = frame(offset: 0)
        for offset in [40, 80, 120] {
            output = LongScreenshotStitcher.append(output, frame: frame(offset: offset), height: 40)
        }
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(output.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        XCTAssertEqual(bitmap.pixelsHigh, 360)
        // 只允许最后一帧底部保留固定控件；之前所有接缝必须恢复真实内容。
        for y in 0..<336 {
            for x in [24, 60, 96] {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                let expected: CGFloat = (y * 7919 + x * 37 + y * x * 17) % 251 < 80 ? 0 : 1
                XCTAssertEqual(color.greenComponent, expected, accuracy: 0.02, "第 \(y) 行仍残留旧帧遮挡")
            }
        }
    }

    func testFastScrollLargeShiftStillMatches() throws {
        let shift = try XCTUnwrap(LongScreenshotStitcher.verticalShift(frame(offset: 0, footer: false), frame(offset: 170, footer: false)))
        XCTAssertEqual(shift, 170, accuracy: 1.0)
    }

    func testNoisyPatchDoesNotBreakScrollMatching() throws {
        let base = frame(offset: 0, footer: false)
        let moved = frame(offset: 60, footer: false)
        // 在 moved 上模拟一个窄滚动条或光标噪点区域
        if let cg = moved.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let rep = NSBitmapImageRep(cgImage: cg)
            for y in 60..<90 {
                for x in 110..<118 {
                    rep.setColor(.systemBlue, atX: x, y: y)
                }
            }
            let noisy = NSImage(size: moved.size)
            noisy.addRepresentation(rep)
            let shift = try XCTUnwrap(LongScreenshotStitcher.verticalShift(base, noisy))
            XCTAssertEqual(shift, 60, accuracy: 1.0)
        }
    }

    func testDarkSparseScreenMultiStepScrollPreservesExactLength() throws {
        func darkSparseFrame(offset: Int) -> NSImage {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 240,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 640, bitsPerPixel: 32)!
            for y in 0..<240 {
                let virtualY = y + offset
                let isTextBand = (virtualY % 28) >= 6 && (virtualY % 28) <= 13
                for x in 0..<160 {
                    let isGlyph = isTextBand && x >= 20 && x <= 120 && ((virtualY * 131 + x * 17) % 13 < 7)
                    let v: CGFloat = isGlyph ? 0.92 : 0.08
                    rep.setColor(NSColor(deviceRed: v, green: v, blue: v, alpha: 1), atX: x, y: y)
                }
            }
            let image = NSImage(size: CGSize(width: 160, height: 240))
            image.addRepresentation(rep)
            return image
        }

        var output = darkSparseFrame(offset: 0)
        var prior = output
        for stepOffset in [45, 90, 135] {
            let next = darkSparseFrame(offset: stepOffset)
            let shift = try XCTUnwrap(LongScreenshotStitcher.verticalShift(prior, next))
            XCTAssertEqual(shift, 45, accuracy: 1.0)
            output = LongScreenshotStitcher.append(output, frame: next, height: shift)
            prior = next
        }
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(output.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        XCTAssertEqual(bitmap.pixelsHigh, 240 + 135, accuracy: 2)
    }

    func testRetinaSmoothTextScrollDoesNotFalseRejectWithNarrowPeakTolerance() throws {
        func retinaFrame(offset: Int) -> NSImage {
            let w = 240, h = 600
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)!
            for y in 0..<h {
                let vy = y + offset
                let band = (vy % 40) >= 8 && (vy % 40) <= 22
                for x in 0..<w {
                    let glyph = band && x >= 30 && x <= 200 && ((vy / 3 * 131 + x * 17) % 13 < 7)
                    let v: CGFloat = glyph ? 0.88 : 0.10
                    rep.setColor(NSColor(deviceRed: v, green: v, blue: v, alpha: 1), atX: x, y: y)
                }
            }
            let image = NSImage(size: CGSize(width: 120, height: 300))
            image.addRepresentation(rep)
            return image
        }

        let shift = try XCTUnwrap(LongScreenshotStitcher.verticalShift(retinaFrame(offset: 0), retinaFrame(offset: 90)))
        XCTAssertEqual(shift, 45, accuracy: 1.5)
    }

    func testDeferredSegmentComposeMatchesTotalPixelHeight() throws {
        func cgFrame(height: Int) -> CGImage {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 320, bitsPerPixel: 32)!
            return rep.cgImage!
        }
        let segs = [
            LongCaptureSegment(image: cgFrame(height: 200), addedPixels: 200),
            LongCaptureSegment(image: cgFrame(height: 200), addedPixels: 80),
            LongCaptureSegment(image: cgFrame(height: 200), addedPixels: 90),
        ]
        let composed = try XCTUnwrap(LongScreenshotStitcher.compose(segments: segs, logicalWidth: 80))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(composed.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        XCTAssertEqual(bitmap.pixelsHigh, 370)
    }
}
