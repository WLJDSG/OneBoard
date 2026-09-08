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
}
