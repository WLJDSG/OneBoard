import AppKit
import SwiftUI

struct ScreenshotDisplayCapturePlan: Equatable {
    let displayNumber: Int
    let screenFrame: CGRect

    static func make(screenFrames: [CGRect]) -> [ScreenshotDisplayCapturePlan] {
        screenFrames.enumerated().map { index, frame in
            ScreenshotDisplayCapturePlan(displayNumber: index + 1, screenFrame: frame)
        }
    }
}

private final class ScreenshotOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// 截图捕获服务 — 自定义全屏遮罩 + 框选区域
@MainActor
final class ScreenshotCaptureService: NSObject {

    private var overlayWindows: [NSWindow] = []
    private var pointerMonitor: Any?
    private var overlayEventManagers: [OverlayEventManager] = []

    /// 捕获屏幕截图（静默全屏截图 → 自定义遮罩框选）
    func captureRegion() async -> ScreenshotResult? {
        // 每块显示器独立截图，避免混合 Retina/非 Retina 像素后按主屏尺寸误裁。
        let windowFrames = ScreenshotWindowCandidate.snapshot()
        async let pendingOutlineSource = ScreenshotWindowOutlineSource.make(targets: windowFrames)
        let screens = NSScreen.screens
        let plans = ScreenshotDisplayCapturePlan.make(screenFrames: screens.map(\.frame))
        let images = await Self.captureDisplays(plans: plans) { [self] plan in
            await captureDisplay(displayNumber: plan.displayNumber)
        }
        let captures = zip(zip(screens, plans), images).compactMap { pair, image -> (screen: NSScreen, plan: ScreenshotDisplayCapturePlan, image: NSImage)? in
            guard let image else { return nil }
            return (pair.0, pair.1, image)
        }
        // 所有捕获都完成后才激活遮罩，保留临时菜单的真实轮廓。
        let outlineSource = await pendingOutlineSource
        guard !captures.isEmpty else {
            AppLogger.screenshot.error("[Screenshot] 所有显示器截图均失败")
            return nil
        }

        ScreenshotColorSampler.shared.surfaces = captures.compactMap { ScreenshotColorSurface(image: $0.image, frame: $0.screen.frame) }
        // 每块显示器各放一个遮罩窗口；在哪块屏幕框选，就裁哪块屏幕的截图。
        let result: ScreenshotResult? = await withCheckedContinuation { continuation in
            DispatchQueue.main.async { [weak self] in
                guard let self else { continuation.resume(returning: nil); return }
                var didResume = false
                let finish: (ScreenshotResult?) -> Void = { [weak self] result in
                    guard !didResume else { return }
                    didResume = true
                    DispatchQueue.main.async {
                        self?.closeOverlay()
                        continuation.resume(returning: result)
                    }
                }

                for capture in captures {
                    let eventManager = OverlayEventManager()
                    let overlayView = ScreenshotOverlayContentView(
                        screenshot: capture.image,
                        eventManager: eventManager,
                        windowTargets: ScreenshotWindowCandidate.localTargets(windowFrames, screenFrame: capture.plan.screenFrame, includeScreenFallback: true),
                        toolbarVisibleFrame: capture.screen.visibleFrame.offsetBy(dx: -capture.plan.screenFrame.minX, dy: -capture.plan.screenFrame.minY),
                        precomputedOutlines: outlineSource?.cachedOutlines(for: capture.plan.screenFrame) ?? [:]
                    )
                    overlayView.onPointerRefresh = { [weak self] in self?.refreshPointer() }
                    overlayView.outlineProvider = { target in
                        await outlineSource?.outline(for: target, screenFrame: capture.plan.screenFrame)
                    }
                    overlayView.onConfirmPayload = { img, rect, action, baseImg, layers in
                        finish(ScreenshotResult(
                            image: img,
                            selectionRect: rect,
                            action: action,
                            baseImage: baseImg,
                            layers: layers,
                            displaySize: rect.size
                        ))
                    }
                    overlayView.onCancel = { finish(nil) }

                    let window = ScreenshotOverlayWindow(
                        contentRect: capture.plan.screenFrame,
                        styleMask: .borderless,
                        backing: .buffered,
                        defer: false
                    )
                    window.level = NSWindow.Level(Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
                    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                    window.isOpaque = true
                    window.backgroundColor = .black
                    window.hasShadow = false
                    window.acceptsMouseMovedEvents = true
                    window.isReleasedWhenClosed = false
                    overlayView.frame = NSRect(origin: .zero, size: capture.plan.screenFrame.size)
                    overlayView.autoresizingMask = [.width, .height]
                    window.contentView = overlayView
                    window.orderFrontRegardless()

                    self.overlayWindows.append(window)
                    self.overlayEventManagers.append(eventManager)
                }

                self.pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                    self?.refreshPointer()
                    return event
                }
                let mouseLocation = NSEvent.mouseLocation
                let activeWindow = self.overlayWindows.first { ScreenshotWindowCandidate.containsInclusive($0.frame, point: mouseLocation) }
                    ?? self.overlayWindows.first
                NSApp.activate(ignoringOtherApps: true)
                activeWindow?.makeKeyAndOrderFront(nil)
                if let overlay = activeWindow?.contentView as? ScreenshotOverlayContentView {
                    activeWindow?.makeFirstResponder(overlay)
                    overlay.refreshPointerHover()
                }
            }
        }
        return result
    }

    private func refreshPointer() {
        Self.routePointer(at: NSEvent.mouseLocation, windows: overlayWindows)
    }

    /// 一次更新整个会话，不能依赖不同屏幕的 entered/exited 事件到达顺序。
    static func routePointer(at point: CGPoint, windows: [NSWindow]) {
        let views = windows.compactMap { $0.contentView as? ScreenshotOverlayContentView }
        let isDragging = views.contains { $0.isPointerPressed }
        let hasSelection = views.contains { $0.hasCompletedSelection }
        let anyActiveOrSelected = isDragging || hasSelection
        for window in windows {
            guard let view = window.contentView as? ScreenshotOverlayContentView else { continue }
            if view.suppressesHint != anyActiveOrSelected {
                view.suppressesHint = anyActiveOrSelected
                view.needsDisplay = true
            }
            if ScreenshotWindowCandidate.containsInclusive(window.frame, point: point) && !hasSelection {
                view.updatePointer(at: view.convert(window.convertPoint(fromScreen: point), from: nil), allowsHover: !isDragging)
                if !isDragging && !window.isKeyWindow { window.makeKey(); window.makeFirstResponder(view) }
            } else {
                view.updatePointer(at: nil)
            }
        }
    }

    /// 同时启动各屏捕获，并按屏幕顺序收集结果；失败不能改变屏幕与位图的对应关系。
    static func captureDisplays(
        plans: [ScreenshotDisplayCapturePlan],
        capture: @escaping @MainActor (ScreenshotDisplayCapturePlan) async -> NSImage?
    ) async -> [NSImage?] {
        let tasks = plans.map { plan in Task { @MainActor in await capture(plan) } }
        var images: [NSImage?] = []
        for task in tasks { images.append(await task.value) }
        return images
    }

    /// 标注阶段仍复用原框选遮罩；完成或取消整个截图会话时统一关闭。
    func closeOverlay() {
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerMonitor = nil
        overlayWindows.forEach { ($0.contentView as? ScreenshotOverlayContentView)?.onPointerRefresh = nil }
        ScreenshotColorSampler.shared.surfaces = []
        overlayEventManagers.forEach { $0.cleanup() }
        overlayEventManagers.removeAll()
        overlayWindows.forEach { $0.close() }
        overlayWindows.removeAll()
    }

    /// `screencapture -D` 的编号与 `NSScreen.screens` 顺序一致：主屏为 1，其余屏幕依次递增。
    func captureDisplay(displayNumber: Int) async -> NSImage? {
        let tmpPath = NSTemporaryDirectory() + "oneboard_display_\(displayNumber)_\(UUID().uuidString).png"
        let exitCode = await Task.detached(priority: .userInitiated) {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", "-D", "\(displayNumber)", "-t", "png", tmpPath]
            do {
                try task.run()
            } catch {
                return Int32(-1)
            }
            task.waitUntilExit()
            return task.terminationStatus
        }.value
        defer { try? FileManager.default.removeItem(atPath: tmpPath) }
        guard exitCode == 0,
              let image = NSImage(contentsOf: URL(fileURLWithPath: tmpPath)) else {
            AppLogger.screenshot.error("[Screenshot] 显示器 \(displayNumber) 截图失败, exitCode=\(exitCode)")
            return nil
        }
        AppLogger.screenshot.info("[Screenshot] 显示器 \(displayNumber) 截图完成, pixelSize=\(NSStringFromSize(AnnotationService.pixelSize(for: image)))")
        return image
    }
}
