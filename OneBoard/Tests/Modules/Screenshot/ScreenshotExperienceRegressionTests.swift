import AppKit
import XCTest
@testable import OneBoardKit

final class ScreenshotExperienceRegressionTests: XCTestCase {
    @MainActor
    func testFontSizeClampsLegacyValuesToCurrentRange() {
        let service = AnnotationService()
        service.selectedTool = .text
        service.fontSize = 30
        service.incrementStyleValue()
        XCTAssertEqual(service.fontSize, 25)
        service.decrementStyleValue()
        XCTAssertEqual(service.fontSize, 24)
        service.fontSize = 12
        service.decrementStyleValue()
        XCTAssertEqual(service.fontSize, 15)
        service.incrementStyleValue()
        XCTAssertEqual(service.fontSize, 16)
    }

    func testStationaryRepeatedRowsWithLiveBadgeDoNotAppend() {
        let first = repeatedPage(changed: false)
        let second = repeatedPage(changed: true)
        let shift = LongScreenshotStitcher.verticalShift(first, second)
        XCTAssertTrue(shift == nil || shift == 0, "局部状态变化不能产生滚动：\(String(describing: shift))")
    }

    private func repeatedPage(changed: Bool) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 240, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 480, bitsPerPixel: 32)!
        for y in 0..<240 { for x in 0..<120 {
            var value: CGFloat = y % 24 < 3 && x > 12 && x < 108 ? 0.15 : 1
            if changed && y > 200 && y < 215 && x > 40 && x < 80 { value = 0.5 }
            rep.setColor(NSColor(deviceRed: value, green: value, blue: value, alpha: 1), atX: x, y: y)
        } }
        let image = NSImage(size: CGSize(width: 120, height: 240)); image.addRepresentation(rep); return image
    }
}

extension ScreenshotExperienceRegressionTests {
    func testSamplingUsesSRGBAndRetinaScreenCoordinates() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 16, bitsPerPixel: 32))
        for y in 0..<4 { for x in 0..<4 { bitmap.setColor(NSColor(deviceRed: y < 2 ? 1 : 0, green: 0, blue: y < 2 ? 0 : 1, alpha: 1), atX: x, y: y) } }
        let image = NSImage(size: CGSize(width: 2, height: 2)); image.addRepresentation(bitmap)
        let surface = try XCTUnwrap(ScreenshotColorSurface(image: image, frame: CGRect(x: -100, y: 40, width: 2, height: 2)))
        let top = try XCTUnwrap(surface.sample(at: CGPoint(x: -99.5, y: 41.5)))
        let bottom = try XCTUnwrap(surface.sample(at: CGPoint(x: -99.5, y: 40.5)))
        XCTAssertGreaterThan(top.red, 240); XCTAssertLessThan(top.blue, 20)
        XCTAssertGreaterThan(bottom.blue, 240); XCTAssertLessThan(bottom.red, 20)
        XCTAssertNil(surface.sample(at: .zero))
        XCTAssertEqual(ScreenshotSampledColor(red: 1, green: 20, blue: 255).text, "RGB(1, 20, 255)")
    }

    @MainActor
    func testCalloutKeepsTargetWhenMovingLabelAndUndoesTogether() throws {
        let service = AnnotationService()
        let target = CGRect(x: 20, y: 20, width: 100, height: 80)
        let label = CalloutGeometry.textRect(for: target, canvas: CGSize(width: 600, height: 400), fontSize: 18)
        service.addCallout(target: target, label: label, text: "这里需要修改")
        let layer = try XCTUnwrap(service.layers.first)
        service.updateTextLayer(id: layer.id, rect: label.offsetBy(dx: 40, dy: 10))
        XCTAssertEqual(service.layers.first?.calloutRect, target)
        let connector = CalloutGeometry.connector(target: target, label: label)
        XCTAssertEqual(connector.end.y, target.maxY, accuracy: 0.01)
        service.undo(); XCTAssertTrue(service.layers.isEmpty)
        service.redo(); XCTAssertEqual(service.layers.count, 1)
        XCTAssertEqual(service.layers.first?.text, "这里需要修改")
    }

    func testPopupCandidatesPreserveFrontToBackOrdering() {
        func info(_ rect: CGRect, layer: Int, alpha: Double = 1) -> [String: Any] {
            [kCGWindowBounds as String: rect.dictionaryRepresentation, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha]
        }
        let popup = CGRect(x: 200, y: 200, width: 220, height: 180)
        let back = CGRect(x: 100, y: 100, width: 600, height: 500)
        let frames = ScreenshotWindowCandidate.frames(from: [info(back, layer: 0, alpha: 0), info(popup, layer: 101), info(back, layer: 0)], primaryScreenHeight: 900)
        XCTAssertEqual(frames, [popup, back].map { ScreenshotWindowCandidate.appKitRect(from: $0, primaryScreenHeight: 900) })
    }

    func testMenuBarSurfacesAreExcludedWithoutDroppingPopupWindows() {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        func info(id: Int, layer: Int, rect: CGRect) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowBounds as String: rect.dictionaryRepresentation,
             kCGWindowLayer as String: layer, kCGWindowAlpha as String: 1]
        }
        let targets = ScreenshotWindowCandidate.targets(from: [
            info(id: 1, layer: 25, rect: CGRect(x: 1408, y: 0, width: 24, height: 39)),
            info(id: 2, layer: 24, rect: CGRect(x: 0, y: 0, width: 1710, height: 44)),
            info(id: 3, layer: 101, rect: CGRect(x: 1200, y: 39, width: 300, height: 400)),
            info(id: 4, layer: 25, rect: CGRect(x: 100, y: 200, width: 400, height: 300))
        ], primaryScreenHeight: screen.height, screenFrames: [screen])
        XCTAssertEqual(targets.map(\.windowID), [3, 4])
        XCTAssertEqual(ScreenshotWindowCandidate.localTargets(targets, screenFrame: screen).map(\.windowID), [3, 4])
    }

    func testDockFullScreenSurfaceDoesNotMaskAppOrCalendarCandidates() {
        func info(_ rect: CGRect, layer: Int, pid: Int32) -> [String: Any] {
            [kCGWindowBounds as String: rect.dictionaryRepresentation, kCGWindowLayer as String: layer,
             kCGWindowAlpha as String: 1, kCGWindowOwnerPID as String: pid]
        }
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let wechat = CGRect(x: 292, y: 121, width: 1135, height: 766)
        let calendar = CGRect(x: 740, y: 47, width: 960, height: 590)
        let background = CGRect(x: 0, y: 39, width: 1710, height: 1008)
        let dock = info(screen, layer: 20, pid: 100)
        for foreground in [info(wechat, layer: 0, pid: 200), info(calendar, layer: 3, pid: 300)] {
            for backdrop in [[], [info(background, layer: 0, pid: 400)]] {
                let candidates = ScreenshotWindowCandidate.frames(from: [dock, foreground] + backdrop,
                    primaryScreenHeight: screen.height, excludedOwnerPIDs: [100])
                let target = CGRect(dictionaryRepresentation: foreground[kCGWindowBounds as String] as! CFDictionary)!
                let expected = ScreenshotWindowCandidate.appKitRect(from: target, primaryScreenHeight: screen.height)
                XCTAssertEqual(candidates.first { $0.contains(CGPoint(x: expected.midX, y: expected.midY)) }, expected)
                XCTAssertEqual(candidates.count, 1 + backdrop.count)
            }
        }
        // 同层的第三方浮窗必须保留，不能以 layer == 20 作为排除条件。
        let appPanel = ScreenshotWindowCandidate.frames(from: [info(calendar, layer: 20, pid: 300)],
            primaryScreenHeight: screen.height, excludedOwnerPIDs: [100])
        XCTAssertEqual(appPanel.count, 1)
    }

    func testInclusiveBoundsAndScreenFallbackCoverScreenEdgesAndEmptyDesktop() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertTrue(ScreenshotWindowCandidate.containsInclusive(screen, point: CGPoint(x: 1440, y: 900)))
        XCTAssertTrue(ScreenshotWindowCandidate.containsInclusive(screen, point: CGPoint(x: 0, y: 0)))
        XCTAssertFalse(ScreenshotWindowCandidate.containsInclusive(screen, point: CGPoint(x: 1441, y: 450)))

        let targets = ScreenshotWindowCandidate.localTargets([], screenFrame: screen, includeScreenFallback: true)
        XCTAssertEqual(targets.count, 1)
        XCTAssertTrue(targets[0].isScreenFallback)
        XCTAssertEqual(targets[0].rect, screen)

        let launchpadInfo: [String: Any] = [
            kCGWindowNumber as String: 99,
            kCGWindowBounds as String: screen.dictionaryRepresentation,
            kCGWindowLayer as String: NSWindow.Level.screenSaver.rawValue,
            kCGWindowAlpha as String: 1.0
        ]
        let occludedTargets = ScreenshotWindowCandidate.targets(from: [launchpadInfo], primaryScreenHeight: screen.height, screenFrames: [screen])
        XCTAssertEqual(occludedTargets.count, 1)
        XCTAssertTrue(occludedTargets[0].blocksOcclusion)
        XCTAssertFalse(occludedTargets[0].requiresOutlineForHitTest)
    }

    @MainActor
    func testFullScreenFloatingOverlayPenetratesTransparentRegionToForegroundWindow() {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        func info(id: Int, layer: Int, rect: CGRect) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowBounds as String: rect.dictionaryRepresentation,
             kCGWindowLayer as String: layer, kCGWindowAlpha as String: 1.0]
        }
        let notificationQuartzRect = screen
        let geminiQuartzRect = CGRect(x: 341, y: 124, width: 1028, height: 900)
        let backdropQuartzRect = CGRect(x: 0, y: 38, width: 1710, height: 1074)
        let targets = ScreenshotWindowCandidate.targets(from: [
            info(id: 28, layer: 23, rect: notificationQuartzRect),
            info(id: 4775, layer: 0, rect: geminiQuartzRect),
            info(id: 4727, layer: 0, rect: backdropQuartzRect),
            info(id: 99, layer: NSWindow.Level.screenSaver.rawValue, rect: screen)
        ], primaryScreenHeight: screen.height, screenFrames: [screen])

        XCTAssertEqual(targets.count, 4)
        XCTAssertFalse(targets[0].blocksOcclusion)
        XCTAssertTrue(targets[0].requiresOutlineForHitTest)
        XCTAssertFalse(targets[1].blocksOcclusion)
        XCTAssertFalse(targets[1].requiresOutlineForHitTest)
        XCTAssertTrue(targets[2].blocksOcclusion)
        XCTAssertFalse(targets[2].requiresOutlineForHitTest)
        XCTAssertTrue(targets[3].blocksOcclusion)
        XCTAssertFalse(targets[3].requiresOutlineForHitTest)

        let localTargets = ScreenshotWindowCandidate.localTargets(Array(targets.prefix(3)), screenFrame: screen, includeScreenFallback: true)
        let notificationLocalRect = localTargets[0].rect
        let geminiLocalRect = localTargets[1].rect
        let bannerRect = CGRect(x: 1350, y: 980, width: 340, height: 110)
        let bannerPath = CGPath(rect: bannerRect, transform: nil)
        let image = NSImage(size: screen.size)

        let viewWithOutline = ScreenshotOverlayContentView(
            screenshot: image,
            eventManager: OverlayEventManager(),
            windowTargets: localTargets,
            precomputedOutlines: [28: bannerPath]
        )
        viewWithOutline.frame = screen
        viewWithOutline.updatePointer(at: CGPoint(x: geminiLocalRect.midX, y: geminiLocalRect.midY))
        XCTAssertEqual(viewWithOutline.hoveredWindowRectForTesting, geminiLocalRect)

        viewWithOutline.updatePointer(at: CGPoint(x: bannerRect.midX, y: bannerRect.midY))
        XCTAssertEqual(viewWithOutline.hoveredWindowRectForTesting, notificationLocalRect)

        let viewWithoutOutline = ScreenshotOverlayContentView(
            screenshot: image,
            eventManager: OverlayEventManager(),
            windowTargets: localTargets,
            precomputedOutlines: [:]
        )
        viewWithoutOutline.frame = screen
        viewWithoutOutline.updatePointer(at: CGPoint(x: geminiLocalRect.midX, y: geminiLocalRect.midY))
        XCTAssertEqual(viewWithoutOutline.hoveredWindowRectForTesting, geminiLocalRect)
    }

    func testAppendPreservesEveryRowWithoutDuplicatingOverlap() throws {
        func frame(offset: Int) -> NSImage {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 32, bitsPerPixel: 32)!
            for y in 0..<40 { for x in 0..<8 {
                let value = CGFloat(y + offset) / 100
                rep.setColor(NSColor(deviceRed: value, green: value, blue: value, alpha: 1), atX: x, y: y)
            } }
            let image = NSImage(size: CGSize(width: 8, height: 40)); image.addRepresentation(rep); return image
        }
        let output = LongScreenshotStitcher.append(frame(offset: 0), frame: frame(offset: 13), height: 13)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(output.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        XCTAssertEqual(bitmap.pixelsHigh, 53)
        for y in 0..<53 {
            let color = try XCTUnwrap(bitmap.colorAt(x: 4, y: y)?.usingColorSpace(.deviceRGB))
            XCTAssertEqual(color.redComponent, CGFloat(y) / 100, accuracy: 0.015, "拼接第 \(y) 行错位")
        }
    }
}

extension ScreenshotExperienceRegressionTests {
    @MainActor
    func testDisplayCapturesStartTogetherAndKeepFailedDisplaySlot() async {
        let plans = ScreenshotDisplayCapturePlan.make(screenFrames: [
            CGRect(x: 0, y: 0, width: 100, height: 100),
            CGRect(x: 100, y: 0, width: 200, height: 100)
        ])
        let started = expectation(description: "Both captures start before either completes")
        started.expectedFulfillmentCount = 2
        var pending: [Int: CheckedContinuation<NSImage?, Never>] = [:]
        let image = NSImage(size: CGSize(width: 200, height: 100))
        var released = false
        let task = Task { @MainActor in
            await ScreenshotCaptureService.captureDisplays(plans: plans) { plan in
                if released { return nil }
                return await withCheckedContinuation { continuation in
                    pending[plan.displayNumber] = continuation
                    started.fulfill()
                }
            }
        }
        await fulfillment(of: [started], timeout: 1)
        released = true
        pending[2]?.resume(returning: image)
        pending[1]?.resume(returning: nil)
        let results = await task.value
        XCTAssertEqual(results.count, 2)
        XCTAssertNil(results[0])
        XCTAssertTrue(results[1] === image)
    }

    @MainActor
    func testLayerZeroTransientPopoverMarkedForOutlinePrecomputation() {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        func info(id: Int, layer: Int, pid: Int32, name: String, rect: CGRect) -> [String: Any] {
            [
                kCGWindowNumber as String: id,
                kCGWindowLayer as String: layer,
                kCGWindowOwnerPID as String: pid,
                kCGWindowName as String: name,
                kCGWindowBounds as String: rect.dictionaryRepresentation,
                kCGWindowAlpha as String: 1.0
            ]
        }

        let popoverQuartz = CGRect(x: 260, y: 380, width: 420, height: 180)
        let finderMainQuartz = CGRect(x: 120, y: 140, width: 980, height: 680)
        let backgroundBrowserQuartz = CGRect(x: 600, y: 200, width: 900, height: 700)

        let targets = ScreenshotWindowCandidate.targets(from: [
            info(id: 301, layer: 0, pid: 500, name: "", rect: popoverQuartz),
            info(id: 302, layer: 0, pid: 500, name: "wenlanjun", rect: finderMainQuartz),
            info(id: 303, layer: 0, pid: 600, name: "Browser", rect: backgroundBrowserQuartz)
        ], primaryScreenHeight: screen.height, screenFrames: [screen], frontmostOwnerPID: 500)

        XCTAssertEqual(targets.map(\.windowID), [301, 302, 303])
        XCTAssertTrue(targets[0].shouldPrecomputeOutline)
        XCTAssertFalse(targets[0].blocksOcclusion)
        XCTAssertFalse(targets[0].requiresOutlineForHitTest)
        XCTAssertFalse(targets[1].shouldPrecomputeOutline)
        XCTAssertFalse(targets[2].shouldPrecomputeOutline)

        let localTargets = ScreenshotWindowCandidate.localTargets(targets, screenFrame: screen, includeScreenFallback: true)
        let popoverLocal = localTargets[0].rect
        let finderLocal = localTargets[1].rect
        // 模拟气泡主体（剔除左侧小三角外围透明边角区域）
        let bubbleBody = CGRect(x: popoverLocal.minX + 20, y: popoverLocal.minY + 12,
                                width: popoverLocal.width - 24, height: popoverLocal.height - 24)
        let bubblePath = CGPath(roundedRect: bubbleBody, cornerWidth: 12, cornerHeight: 12, transform: nil)

        let view = ScreenshotOverlayContentView(
            screenshot: NSImage(size: screen.size),
            eventManager: OverlayEventManager(),
            windowTargets: localTargets,
            precomputedOutlines: [301: bubblePath]
        )
        view.frame = screen

        view.updatePointer(at: CGPoint(x: bubbleBody.midX, y: bubbleBody.midY))
        XCTAssertEqual(view.hoveredWindowRectForTesting, popoverLocal)

        // 悬停在气泡外接矩形的透明边角处，应穿透命中后方 Finder 主窗口
        view.updatePointer(at: CGPoint(x: popoverLocal.minX + 4, y: popoverLocal.minY + 4))
        XCTAssertEqual(view.hoveredWindowRectForTesting, finderLocal)
    }

    @MainActor
    func testClosedPopoverLazyNilOutlineKeepsPopoverTargetSnapped() async {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let popoverQuartz = CGRect(x: 260, y: 380, width: 420, height: 180)
        let finderMainQuartz = CGRect(x: 120, y: 140, width: 980, height: 680)
        let targets = ScreenshotWindowCandidate.targets(from: [
            [
                kCGWindowNumber as String: 401,
                kCGWindowLayer as String: 0,
                kCGWindowOwnerPID as String: Int32(500),
                kCGWindowName as String: "",
                kCGWindowBounds as String: popoverQuartz.dictionaryRepresentation,
                kCGWindowAlpha as String: 1.0
            ],
            [
                kCGWindowNumber as String: 402,
                kCGWindowLayer as String: 0,
                kCGWindowOwnerPID as String: Int32(500),
                kCGWindowName as String: "wenlanjun",
                kCGWindowBounds as String: finderMainQuartz.dictionaryRepresentation,
                kCGWindowAlpha as String: 1.0
            ]
        ], primaryScreenHeight: screen.height, screenFrames: [screen], frontmostOwnerPID: 500)

        let localTargets = ScreenshotWindowCandidate.localTargets(targets, screenFrame: screen, includeScreenFallback: true)
        let popoverLocal = localTargets[0].rect

        let view = ScreenshotOverlayContentView(
            screenshot: NSImage(size: screen.size),
            eventManager: OverlayEventManager(),
            windowTargets: localTargets,
            precomputedOutlines: [:]
        )
        var outlineRequested = false
        view.outlineProvider = { _ in
            outlineRequested = true
            return nil
        }
        view.frame = screen
        view.updatePointer(at: CGPoint(x: popoverLocal.midX, y: popoverLocal.midY))
        XCTAssertEqual(view.hoveredWindowRectForTesting, popoverLocal)

        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(outlineRequested)
        XCTAssertEqual(view.hoveredWindowRectForTesting, popoverLocal)
    }
}
