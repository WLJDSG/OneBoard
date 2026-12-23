import AppKit

// 与插件 SDK 和截图插件 Sources/*.swift 一起编译。需要图形会话，不取屏、不发送系统级事件。
@main
struct ScreenshotOverlayFocusChecks {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor
    static func main() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        do {
            try checkOverlay()
            print("PASS: overlay focus, first frame, edge cursors, screen ownership, drag and Escape")
            try checkSmallSelection()
            print("PASS: small selections, zero-area magnifier retention, window snap click, and handle hit-testing")
            try checkToolbarKeys()
            try checkAdjustableAnnotations()
            try checkDrawingTools()
            try await checkTextEditor()
            try await checkScreenshotPNG()
            try checkPinnedScreenshot()
            try await checkInlineOCR()
        } catch {
            fputs("FAIL: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func checkScreenshotPNG() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let writer = ScreenshotPNGWriter()
        func solid(_ color: CGColor) throws -> CGImage {
            guard let ctx = CGContext(data: nil, width: 48, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw Failure(description: "No screenshot bitmap")
            }
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 24))
            guard let image = ctx.makeImage() else { throw Failure(description: "No test image") }
            return image
        }
        let a = try await writer.encode(solid(CGColor(red: 1, green: 0, blue: 0, alpha: 1)))
        let b = try await writer.encode(solid(CGColor(red: 0, green: 1, blue: 0, alpha: 1)))
        let first = try ScreenshotPNGWriter.writeDesktopPNG(a, to: directory, date: date)
        let second = try ScreenshotPNGWriter.writeDesktopPNG(b, to: directory, date: date)
        guard first != second, a != b, try Data(contentsOf: first) == a, try Data(contentsOf: second) == b,
              let source = CGImageSourceCreateWithURL(second as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == 48, image.height == 24 else {
            throw Failure(description: "Saving twice in the same second overwrote a PNG or changed its dimensions")
        }
        print("PASS: concurrent-second saves retain both PNGs and pixel dimensions")
    }

    @MainActor
    private static func checkToolbarKeys() throws {
        let frame = CGRect(x: -16000, y: -16000, width: 980, height: 600)
        let base = NSImage(size: frame.size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        for action in [ScreenshotSelectionAction.save, .longCapture, .copy] {
            let panel = ScreenshotOverlayPanel(screenFrame: frame)
            let view = ScreenshotOverlayContentView(screenshot: base, eventManager: OverlayEventManager())
            panel.contentView = view
            defer { view.closeOverlayWindow() }
            var results = [ScreenshotSelectionAction]()
            view.onConfirmPayload = { _, _, action, _, _ in results.append(action) }
            view.selectionModel = ScreenshotSelectionModel(rect: CGRect(x: 120, y: 190, width: 680, height: 300))
            view.showSelectionToolbarIfNeeded()
            func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: code)!
                return view.handleSelectionKey(event)
            }
            if action == .longCapture {
                guard !key(19, .command), key(19), view.isAnnotationLocked,
                      view.annotationService?.selectedTool == .rectangle else {
                    throw Failure(description: "Could not choose a tool before drawing")
                }
                view.annotationService?.addRectangle(CGRect(x: 12, y: 10, width: 32, height: 34))
                view.finishSelection(.longCapture)
                guard results.isEmpty else { throw Failure(description: "Long capture discarded annotations") }
                view.annotationService?.undo()
                view.finishSelection(.longCapture)
            } else if action == .save {
                guard key(1, .command) else { throw Failure(description: "Cmd+S not handled") }
            } else {
                guard key(76) else { throw Failure(description: "Keypad Enter not handled") }
            }
            guard results == [action] else { throw Failure(description: "Wrong toolbar output") }
        }
        print("PASS: initial tool shortcut, Cmd+S, keypad Enter and locked long capture")
    }

    @MainActor
    private static func checkOverlay() throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw Failure(description: message) }
        }
        guard let original = NSWorkspace.shared.frontmostApplication, !NSApp.isActive else {
            throw Failure(description: "Run from a graphical session with another application in front")
        }
        func checkFrontmost() throws {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            // 非激活面板取得键盘时，AppKit 允许面板进程的 isActive 同时为真。
            // 核对真正需要保留的原应用可见性、激活状态和工作区前台身份。
            try require(!original.isHidden && original.isActive &&
                        NSWorkspace.shared.frontmostApplication?.processIdentifier == original.processIdentifier,
                        "Overlay changed the active application")
        }

        var panels: [ScreenshotOverlayPanel] = []
        var views: [ScreenshotOverlayContentView] = []
        var cancellations: [Int] = []
        defer {
            panels.forEach { $0.close() }
            ScreenshotColorSampler.shared.surfaces = []
            NSCursor.arrow.set()
        }
        for index in 0..<2 {
            let frame = CGRect(x: -16000 + index * 320, y: -16000, width: 320, height: 200)
            let panel = ScreenshotOverlayPanel(screenFrame: frame)
            try require(panel.animationBehavior == .none, "Screenshot panels must not animate")
            panel.setFrame(frame, display: false)
            panels.append(panel)
            try require(panel.styleMask.contains(.nonactivatingPanel) && panel.canBecomeKey && !panel.canBecomeMain
                        && !panel.hidesOnDeactivate && !panel.becomesKeyOnlyIfNeeded, "Invalid panel activation policy")
            let sample = NSImage(size: frame.size, flipped: false) { rect in
                NSColor.gray.setFill()
                rect.fill()
                return true
            }
            let surface = ScreenshotColorSurface(image: sample, frame: frame)!
            ScreenshotColorSampler.shared.surfaces.append(surface)
            let view = ScreenshotOverlayContentView(screenshot: sample, eventManager: OverlayEventManager())
            view.frame = CGRect(origin: .zero, size: frame.size)
            view.onCancel = { cancellations.append(index) }
            panel.contentView = view
            let local = CGPoint(x: 50, y: 20)
            let global = CGPoint(x: local.x + frame.minX, y: local.y + frame.minY)
            try require(view.magnifierSurface?.pixelPosition(at: local) == surface.pixelPosition(at: global)
                        && view.magnifierSurface?.sample(at: local) == surface.sample(at: global),
                        "A shared color surface changed its pixel coordinates")
            views.append(view)
        }

        // 同一应用的不可共享主窗口、正常浮窗与其下方的普通窗口，不能按应用整体过滤。
        func entry(_ id: Int, _ owner: Int, _ sharing: Int?, _ box: CGRect) -> [String: Any] {
            var row: [String: Any] = [
                kCGWindowNumber as String: id, kCGWindowOwnerPID as String: owner,
                kCGWindowBounds as String: box.dictionaryRepresentation, kCGWindowLayer as String: 0
            ]
            if let sharing { row[kCGWindowSharingState as String] = sharing }
            return row
        }
        let full = CGRect(x: 0, y: 0, width: 320, height: 200)
        let rows = [entry(10, 1, 1, CGRect(x: 24, y: 24, width: 60, height: 60)),
                    entry(11, 1, 0, full.insetBy(dx: 8, dy: 8)), entry(12, 2, 1, full),
                    entry(13, 3, nil, full)]
        let candidates = ScreenshotWindowCandidate.targets(from: rows, primaryScreenHeight: full.height,
                                                            screenFrames: [full], frontmostOwnerPID: 1)
        try require(candidates.map(\.windowID) == [10, 12, 13], "Incorrect sharing or stacking order")
        let targetView = ScreenshotOverlayContentView(screenshot: views[0].screenshot,
            eventManager: OverlayEventManager(), windowTargets: candidates)
        try require(targetView.windowTarget(at: CGPoint(x: 140, y: 132))?.windowID == 12 &&
                    targetView.windowTarget(at: CGPoint(x: 45, y: 155))?.windowID == 10,
                    "An invisible frame intercepted selection or hid a shareable sibling")
        let onlyPrivate = ScreenshotWindowCandidate.targets(from: [rows[1]], primaryScreenHeight: full.height)
        let fallback = ScreenshotWindowCandidate.localTargets(onlyPrivate, screenFrame: full, includeScreenFallback: true)
        try require(fallback.count == 1 && fallback[0].isScreenFallback, "Missing desktop fallback")
        print("PASS: protected window skipped, shareable sibling, underlying window and desktop fallback")

        let left = CGPoint(x: panels[0].frame.midX, y: panels[0].frame.midY)
        let seam = CGPoint(x: panels[1].frame.minX, y: panels[1].frame.midY)
        ScreenshotCaptureService.presentOverlays(panels, at: left)
        try require(views[0].magnifierPoint == CGPoint(x: 160, y: 100) && views[1].magnifierPoint == nil,
                    "First frame was not prepared for the pointer screen")
        try checkFrontmost()
        try require(panels[0].isKeyWindow && panels[0].firstResponder === views[0], "Initial key window missing")
        let rect = CGRect(x: 40, y: 32, width: 232, height: 132)
        let view = views[0]
        view.selectionModel = ScreenshotSelectionModel(rect: rect)
        view.magnifierDismissed = true
        func hover(_ point: CGPoint) {
            ScreenshotCaptureService.routePointer(at: panels[0].convertPoint(toScreen: point), windows: panels)
        }
        for handle in ScreenshotResizeHandle.allCases {
            let center = handle.center(in: rect)
            hover(center)
            try require(!views.contains { $0.isMagnifierVisible }, "Selection restarted the magnifier")
            switch handle {
            case .left, .right: try require(NSCursor.current === NSCursor.resizeLeftRight, "Expected horizontal cursor")
            case .top, .bottom: try require(NSCursor.current === NSCursor.resizeUpDown, "Expected vertical cursor")
            default: try require(NSCursor.current !== NSCursor.arrow && NSCursor.current !== NSCursor.openHand
                                && NSCursor.current !== NSCursor.crosshair, "Expected diagonal cursor")
            }
            view.selectionModel.begin(at: center, bounds: view.bounds)
            try require(view.selectionModel.resizingHandle == handle, "Resize and cursor hit targets differ")
            view.selectionModel.end(at: center, bounds: view.bounds)
        }
        views.forEach { $0.needsDisplay = false }
        for i in 0..<500 { hover(CGPoint(x: rect.minX, y: rect.midY + CGFloat(i % 28))) }
        try require(!views.contains { $0.needsDisplay }, "Edge hover dirtied a full-screen image")
        hover(CGPoint(x: rect.midX, y: rect.midY))
        try require(NSCursor.current === NSCursor.openHand, "Interior move cursor missing")
        view.selectionModel = ScreenshotSelectionModel()
        view.magnifierDismissed = false
        views[0].isPointerPressed = true
        ScreenshotCaptureService.routePointer(at: seam, windows: panels)
        try require(panels[0].isKeyWindow, "Cross-screen drag moved keyboard focus")
        views[0].isPointerPressed = false
        ScreenshotCaptureService.routePointer(at: seam, windows: panels)
        try require(panels[1].isKeyWindow && panels[1].firstResponder === views[1], "Pointer did not transfer keyboard focus")
        try checkFrontmost()
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: panels[1].windowNumber, context: nil, characters: "\u{1b}",
                                      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        NSApp.sendEvent(escape)
        try require(cancellations == [1], "Escape did not cancel exactly the active overlay")
        panels.forEach { $0.close() }
        panels.removeAll()
        try checkFrontmost()
    }

    @MainActor
    private static func checkSmallSelection() throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw Failure(description: message) }
        }
        let frame = CGRect(x: -16000, y: -16000, width: 400, height: 300)
        let fullWindow = CGRect(origin: .zero, size: frame.size)
        let base = NSImage(size: frame.size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        func makeMouseEvent(_ type: NSEvent.EventType, window: NSWindow, at point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            )!
        }
        func makeOverlay() -> (ScreenshotOverlayPanel, ScreenshotOverlayContentView) {
            let panel = ScreenshotOverlayPanel(screenFrame: frame)
            let view = ScreenshotOverlayContentView(
                screenshot: base,
                eventManager: OverlayEventManager(),
                windowTargets: [ScreenshotWindowTarget(windowID: 42, rect: fullWindow)]
            )
            view.frame = fullWindow
            panel.contentView = view
            view.onPointerRefresh = {
                ScreenshotCaptureService.routePointer(at: panel.convertPoint(toScreen: view.bounds.center), windows: [panel])
            }
            return (panel, view)
        }

        // 1. 细长小图（120×18）、极小图（2×2）和 1×1 均能保留，不会失效吸附到整窗
        for expected in [CGRect(x: 40, y: 60, width: 120, height: 18),
                         CGRect(x: 40, y: 60, width: 2, height: 2),
                         CGRect(x: 40, y: 60, width: 1, height: 1)] {
            let (panel, view) = makeOverlay()
            defer { view.closeOverlayWindow() }
            var copiedImages: [NSImage] = []
            view.onConfirmPayload = { image, _, action, _, _ in
                if action == .copy { copiedImages.append(image) }
            }
            let start = CGPoint(x: expected.minX, y: expected.minY)
            let end = CGPoint(x: expected.maxX, y: expected.maxY)
            view.mouseDown(with: makeMouseEvent(.leftMouseDown, window: panel, at: start))
            if hypot(end.x - start.x, end.y - start.y) <= 4 {
                // 通过 >4pt 的位移突破窗口点击阈值，再拉回目标极小尺寸
                view.mouseDragged(with: makeMouseEvent(.leftMouseDragged, window: panel, at: CGPoint(x: start.x + 20, y: start.y + 20)))
            }
            view.mouseDragged(with: makeMouseEvent(.leftMouseDragged, window: panel, at: end))
            view.mouseUp(with: makeMouseEvent(.leftMouseUp, window: panel, at: end))

            try require(view.selectionRect == expected, "Expected selection \(expected), got \(String(describing: view.selectionRect))")
            try require(view.selectionModel.phase == .adjusting, "Small selection did not stay adjusting")
            try require(view.hoveredWindowRectForTesting == nil, "Small selection snapped back to window hover")
            try require(view.magnifierDismissed, "Valid small selection did not dismiss magnifier")
            try require(view.selectionToolbarView?.isHidden == false, "Small selection did not show toolbar")
            try require(view.canCropSelectionForTesting, "Small selection could not be cropped")
            view.finishSelection(.copy)
            try require(copiedImages.count == 1 && copiedImages[0].size.width >= 1 && copiedImages[0].size.height >= 1,
                        "Small selection failed to finish copy")
        }

        // 2. 零高度拖拽会被作废，但不关闭放大镜
        do {
            let (panel, view) = makeOverlay()
            defer { view.closeOverlayWindow() }
            let start = CGPoint(x: 50, y: 80)
            let end = CGPoint(x: 110, y: 80)
            view.mouseDown(with: makeMouseEvent(.leftMouseDown, window: panel, at: start))
            view.mouseDragged(with: makeMouseEvent(.leftMouseDragged, window: panel, at: end))
            view.mouseUp(with: makeMouseEvent(.leftMouseUp, window: panel, at: end))
            try require(view.selectionRect == nil, "Zero-height drag should be discarded")
            try require(!view.magnifierDismissed, "Zero-height discarded drag must keep magnifier visible")
        }

        // 3. 单击窗口（位移 <= 4pt）仍正常吸附整窗
        do {
            let (panel, view) = makeOverlay()
            defer { view.closeOverlayWindow() }
            let point = CGPoint(x: 120, y: 120)
            view.mouseDown(with: makeMouseEvent(.leftMouseDown, window: panel, at: point))
            view.mouseUp(with: makeMouseEvent(.leftMouseUp, window: panel, at: CGPoint(x: point.x + 2, y: point.y + 1)))
            try require(view.selectionRect == fullWindow && view.snappedRect == fullWindow,
                        "Single click should still snap to the window candidate")
        }

        // 4. 小选区内部仍可命中移动区，外侧仍保留边缘/角点拉伸，缩放可缩至 1×1
        for rect in [CGRect(x: 50, y: 50, width: 120, height: 18), CGRect(x: 50, y: 50, width: 4, height: 4)] {
            let model = ScreenshotSelectionModel(rect: rect)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            try require(model.handle(at: center, in: rect, hitRadius: ScreenshotSelectionModel.handleHitRadius) == nil,
                        "Center of small rect \(rect) should remain movable")
            try require(model.handle(at: CGPoint(x: rect.minX, y: rect.maxY), in: rect, hitRadius: ScreenshotSelectionModel.handleHitRadius) == .topLeft,
                        "Top-left corner handle missing for \(rect)")
            if rect.width >= 24 {
                try require(model.handle(at: CGPoint(x: rect.midX, y: rect.maxY + 4), in: rect, hitRadius: ScreenshotSelectionModel.handleHitRadius) == .top,
                            "Outer top edge handle missing for \(rect)")
            } else {
                try require(model.handle(at: CGPoint(x: rect.midX, y: rect.maxY + 4), in: rect, hitRadius: ScreenshotSelectionModel.handleHitRadius) != nil,
                            "Outer top handle missing for \(rect)")
            }
            let shrunk = ScreenshotSelectionGeometry.resized(
                rect,
                handle: .topRight,
                to: CGPoint(x: rect.minX, y: rect.minY),
                inside: fullWindow,
                minimumSize: ScreenshotSelectionModel.minimumSize
            )
            try require(shrunk.size == CGSize(width: 1, height: 1),
                        "Expected resize minimum 1x1, got \(shrunk.size)")
        }
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
