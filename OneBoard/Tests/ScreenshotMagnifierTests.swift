import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class ScreenshotMagnifierTests: XCTestCase {
    private func image() throws -> NSImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1600, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1, 0, 0, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 1200))
        ctx.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0, 0, 1, 1])!)
        ctx.fill(CGRect(x: 800, y: 0, width: 800, height: 1200))
        return NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: CGSize(width: 800, height: 600))
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                       windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testMagnifierFollowsDragAndDisappearsOnlyOnMouseUp() throws {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let view = ScreenshotOverlayContentView(screenshot: try image(), eventManager: OverlayEventManager())
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.mouseMoved(with: try mouse(.mouseMoved, CGPoint(x: 100, y: 100)))
        XCTAssertTrue(view.isMagnifierVisible)
        XCTAssertEqual(view.magnifierColorText, "RGB(255, 0, 0)")
        view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 100)))
        XCTAssertTrue(view.isMagnifierVisible)
        view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 500, y: 400)))
        XCTAssertTrue(view.isMagnifierVisible)
        XCTAssertEqual(view.magnifierColorText, "RGB(0, 0, 255)")
        let shift = try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: .shift,
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56))
        view.flagsChanged(with: shift)
        view.flagsChanged(with: shift) // 同一次按下不能重复切换。
        XCTAssertEqual(view.magnifierColorText, "#0000FF")
        view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 500, y: 400)))
        XCTAssertFalse(view.isMagnifierVisible)
        view.mouseMoved(with: try mouse(.mouseMoved, CGPoint(x: 120, y: 120)))
        XCTAssertFalse(view.isMagnifierVisible)
    }

    func testPointerCrossesDisplaysWithoutWaitingForOldExitEvent() throws {
        let frames = [CGRect(x: 0, y: 0, width: 800, height: 600), CGRect(x: 800, y: -100, width: 800, height: 600)]
        let candidate = CGRect(x: 20, y: 20, width: 700, height: 500)
        let views = try frames.map { _ in ScreenshotOverlayContentView(screenshot: try image(), eventManager: OverlayEventManager(), windowCandidates: [candidate]) }
        let windows = zip(frames, views).map { frame, view in
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            return window
        }
        defer { windows.forEach { $0.close() } }
        ScreenshotCaptureService.routePointer(at: CGPoint(x: 100, y: 100), windows: windows)
        XCTAssertTrue(views[0].isMagnifierVisible)
        XCTAssertEqual(views[0].hoveredWindowRectForTesting, candidate)
        XCTAssertFalse(views[1].isMagnifierVisible)
        // 不发送旧屏 mouseExited，新屏事件本身必须清除旧屏预览。
        ScreenshotCaptureService.routePointer(at: CGPoint(x: 900, y: 100), windows: windows)
        XCTAssertFalse(views[0].isMagnifierVisible)
        XCTAssertNil(views[0].hoveredWindowRectForTesting)
        XCTAssertTrue(views[1].isMagnifierVisible)
        XCTAssertEqual(views[1].hoveredWindowRectForTesting, candidate)
        ScreenshotCaptureService.routePointer(at: CGPoint(x: 100, y: 100), windows: windows)
        XCTAssertTrue(views[0].isMagnifierVisible)
        XCTAssertFalse(views[1].isMagnifierVisible)
        XCTAssertNil(views[1].hoveredWindowRectForTesting)
        // 已按下的选择不能跨屏重新吸附；只有放大镜跟随指针。
        views[0].mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 100)))
        ScreenshotCaptureService.routePointer(at: CGPoint(x: 900, y: 100), windows: windows)
        XCTAssertFalse(views[0].isMagnifierVisible)
        XCTAssertTrue(views[1].isMagnifierVisible)
        XCTAssertNil(views[1].hoveredWindowRectForTesting)
    }

    func testMagnifierRendersOriginalPixelsAndReadablePanel() throws {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let source = try image()
        let surface = try XCTUnwrap(ScreenshotColorSurface(image: source, frame: bounds))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        source.draw(in: bounds)
        ScreenshotMagnifier.draw(surface: surface, at: CGPoint(x: 400, y: 300), in: bounds, hex: false)
        NSGraphicsContext.restoreGraphicsState()
        let rendered = try XCTUnwrap(ctx.makeImage())
        XCTAssertEqual(rendered.width, 800)
        let panel = ScreenshotMagnifier.panelFrame(at: CGPoint(x: 400, y: 300), in: bounds)
        let data = try XCTUnwrap(ctx.data?.assumingMemoryBound(to: UInt8.self))
        let center = (Int(600 - panel.maxY + 90) * ctx.bytesPerRow) + Int(panel.midX) * 4
        XCTAssertEqual(data[center + 2], 255)
        XCTAssertEqual(data[center], 0)
        if let path = ProcessInfo.processInfo.environment["ONEBOARD_MAGNIFIER_RENDER_PATH"] {
            try XCTUnwrap(NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: path))
        }
    }

    func testMagnifierRetinaCenterAndScreenEdges() throws {
        let surface = try XCTUnwrap(ScreenshotColorSurface(image: image(), frame: CGRect(x: -800, y: 100, width: 800, height: 600)))
        XCTAssertEqual(surface.pixelPosition(at: CGPoint(x: -700, y: 600)), CGPoint(x: 200, y: 200))
        let edge = try XCTUnwrap(surface.magnifiedRegion(at: CGPoint(x: -800, y: 699.9)))
        XCTAssertEqual(edge.offset, CGPoint(x: 12, y: 12))
        XCTAssertEqual(edge.image.width, 13)
        XCTAssertEqual(edge.image.height, 13)
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        for point in [CGPoint(x: 1, y: 1), CGPoint(x: 799, y: 599), CGPoint(x: 1, y: 599), CGPoint(x: 799, y: 1)] {
            XCTAssertTrue(bounds.contains(ScreenshotMagnifier.panelFrame(at: point, in: bounds)))
        }
    }
}
